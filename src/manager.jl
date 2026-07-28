# Copyright 2026 Darryl Gamroth
# SPDX-License-Identifier: Apache-2.0

"""Abstract supertype shared by single-owner and locked counter managers."""
abstract type AbstractCountersManager end

@inline _system_epoch_millis() = floor(Int64, time() * 1_000)

"""
    CountersManager(metadata, values; label_encoding=:utf8,
                    epoch_clock=_system_epoch_millis,
                    free_to_reuse_timeout_ms=0)

Create the single-owner Agrona counters allocator. Only one manager may allocate
from a given pair of buffers. Readers and counter handles may be shared freely.
Use [`ConcurrentCountersManager`](@ref) when several Julia tasks or threads can
call manager mutation methods.
"""
mutable struct CountersManager{
    R<:CountersReader,
    C,
} <: AbstractCountersManager
    reader::R
    epoch_clock::C
    free_to_reuse_timeout_ms::Int64
    high_water_mark_id::Int
    free_list::Vector{Int}
end

function CountersManager(
    metadata::AbstractVector{UInt8},
    values::AbstractVector{UInt8};
    label_encoding::Symbol = :utf8,
    epoch_clock = _system_epoch_millis,
    free_to_reuse_timeout_ms::Integer = 0,
)
    reader = CountersReader(
        metadata, values; label_encoding = label_encoding
    )

    return CountersManager(
        reader,
        epoch_clock,
        Int64(free_to_reuse_timeout_ms),
        -1,
        Int[],
    )
end

"""
    ConcurrentCountersManager(args...; kwargs...)

Serialize allocation, reclamation, and metadata mutation with a `ReentrantLock`.
Counter value operations remain lock-free.
"""
struct ConcurrentCountersManager{M<:CountersManager} <:
       AbstractCountersManager
    manager::M
    lock::ReentrantLock
end

ConcurrentCountersManager(manager::CountersManager) =
    ConcurrentCountersManager(manager, ReentrantLock())

function ConcurrentCountersManager(
    metadata::AbstractVector{UInt8},
    values::AbstractVector{UInt8};
    kwargs...,
)
    return ConcurrentCountersManager(CountersManager(metadata, values; kwargs...))
end

@inline _reader(manager::CountersManager) = manager.reader
@inline _reader(manager::ConcurrentCountersManager) = manager.manager.reader
@inline _base_manager(manager::CountersManager) = manager
@inline _base_manager(manager::ConcurrentCountersManager) = manager.manager

for function_name in (
    :max_counter_id,
    :metadata_buffer,
    :values_buffer,
    :counter_value,
    :counter_registration_id,
    :counter_owner_id,
    :counter_reference_id,
    :counter_state,
    :counter_type_id,
    :free_for_reuse_deadline,
    :counter_label,
    :counter_key,
    :find_by_registration_id,
    :find_by_type_id_and_registration_id,
)
    @eval @inline function $function_name(
        manager::AbstractCountersManager, args...
    )
        return $function_name(_reader(manager), args...)
    end
end

@inline foreach_label(f, manager::AbstractCountersManager) =
    foreach_label(f, _reader(manager))
@inline foreach_counter(f, manager::AbstractCountersManager) =
    foreach_counter(f, _reader(manager))
@inline foreach_metadata(f, manager::AbstractCountersManager) =
    foreach_metadata(f, _reader(manager))

"""Return the number of records addressable by a counter manager."""
@inline capacity(manager::AbstractCountersManager) =
    max_counter_id(manager) + 1

function _available(manager::CountersManager)
    reusable_count = 0
    if !isempty(manager.free_list)
        now_ms = Int64(manager.epoch_clock())
        for counter_id in manager.free_list
            if now_ms >= free_for_reuse_deadline(manager, counter_id)
                reusable_count += 1
            end
        end
    end
    return (capacity(manager) - manager.high_water_mark_id - 1) + reusable_count
end

"""Return the number of counter records immediately available for allocation."""
available(manager::CountersManager) = _available(manager)
available(manager::ConcurrentCountersManager) =
    lock(() -> _available(manager.manager), manager.lock)

function _next_counter_id!(manager::CountersManager)
    if !isempty(manager.free_list)
        now_ms = Int64(manager.epoch_clock())
        for index in eachindex(manager.free_list)
            counter_id = manager.free_list[index]
            if now_ms >= free_for_reuse_deadline(manager, counter_id)
                deleteat!(manager.free_list, index)
                offset = counter_offset(counter_id)

                _atomic_store!(
                    values_buffer(manager),
                    DEFAULT_REGISTRATION_ID,
                    offset + REGISTRATION_ID_OFFSET,
                    :release,
                )
                _plain_store!(
                    values_buffer(manager),
                    DEFAULT_OWNER_ID,
                    offset + OWNER_ID_OFFSET,
                )
                _plain_store!(
                    values_buffer(manager),
                    DEFAULT_REFERENCE_ID,
                    offset + REFERENCE_ID_OFFSET,
                )
                _atomic_store!(
                    values_buffer(manager), Int64(0), offset, :release
                )
                return counter_id
            end
        end
    end

    next_id = manager.high_water_mark_id + 1
    next_id <= max_counter_id(manager) ||
        error(
            "unable to allocate counter, buffer is full: " *
            "max_counter_id=$(max_counter_id(manager))",
        )
    manager.high_water_mark_id = next_id
    return next_id
end

function _ascii_label_bytes!(
    destination, destination_offset::Int, text::AbstractString, limit::Int
)
    written = 0
    for character in text
        written == limit && break
        destination[destination_offset + written + 1] =
            isascii(character) ? UInt8(character) : UInt8('?')
        written += 1
    end
    return written
end

function _put_label!(
    manager::CountersManager, record_offset::Int, text::AbstractString
)
    destination = metadata_buffer(manager)
    byte_offset = record_offset + LABEL_OFFSET + sizeof(Int32)
    written = if _reader(manager).label_encoding === :ascii
        _ascii_label_bytes!(
            destination, byte_offset, text, MAX_LABEL_LENGTH
        )
    else
        bytes = codeunits(text)
        count = min(length(bytes), MAX_LABEL_LENGTH)
        _copy_bytes!(destination, byte_offset, bytes, 0, count)
        count
    end
    _atomic_store!(
        destination,
        Int32(written),
        record_offset + LABEL_OFFSET,
        :release,
    )
    return written
end

function _append_label!(
    manager::CountersManager, record_offset::Int, suffix::AbstractString
)
    destination = metadata_buffer(manager)
    existing_length = Int(
        _atomic_load(
            destination,
            Int32,
            record_offset + LABEL_OFFSET,
            :sequentially_consistent,
        ),
    )
    0 <= existing_length <= MAX_LABEL_LENGTH ||
        throw(ArgumentError("invalid existing label length $existing_length"))
    remaining = MAX_LABEL_LENGTH - existing_length
    byte_offset =
        record_offset + LABEL_OFFSET + sizeof(Int32) + existing_length
    suffix_length = if _reader(manager).label_encoding === :ascii
        _ascii_label_bytes!(destination, byte_offset, suffix, remaining)
    else
        bytes = codeunits(suffix)
        count = min(length(bytes), remaining)
        _copy_bytes!(destination, byte_offset, bytes, 0, count)
        count
    end
    _atomic_store!(
        destination,
        Int32(existing_length + suffix_length),
        record_offset + LABEL_OFFSET,
        :release,
    )
    return nothing
end

function _allocate!(
    manager::CountersManager,
    label::AbstractString,
    type_id::Int32,
    key,
)
    counter_id = _next_counter_id!(manager)
    record_offset = metadata_offset(counter_id)

    try
        _plain_store!(
            metadata_buffer(manager),
            type_id,
            record_offset + TYPE_ID_OFFSET,
        )
        if key isa Function
            key_first = record_offset + KEY_OFFSET + 1
            key(@view metadata_buffer(manager)[
                key_first:(key_first + MAX_KEY_LENGTH - 1)
            ])
        elseif key !== nothing
            key isa AbstractVector{UInt8} ||
                throw(ArgumentError(
                    "key must be nothing, a callback, or a byte vector"
                ))
            count = min(length(key), MAX_KEY_LENGTH)
            _copy_bytes!(
                metadata_buffer(manager),
                record_offset + KEY_OFFSET,
                key,
                0,
                count,
            )
        end
        _plain_store!(
            metadata_buffer(manager),
            NOT_FREE_TO_REUSE,
            record_offset + FREE_FOR_REUSE_DEADLINE_OFFSET,
        )
        _put_label!(manager, record_offset, label)

        # Publication barrier: readers cannot observe partially initialized
        # metadata once they acquire-load RECORD_ALLOCATED.
        _atomic_store!(
            metadata_buffer(manager),
            RECORD_ALLOCATED,
            record_offset,
            :release,
        )
    catch
        push!(manager.free_list, counter_id)
        rethrow()
    end

    return counter_id
end

function allocate!(
    manager::CountersManager,
    label::AbstractString;
    type_id::Integer = DEFAULT_TYPE_ID,
    key = nothing,
)
    return _allocate!(manager, label, Int32(type_id), key)
end

function allocate!(
    manager::ConcurrentCountersManager,
    label::AbstractString;
    kwargs...,
)
    return lock(
        () -> allocate!(manager.manager, label; kwargs...), manager.lock
    )
end

"""
    allocate!(manager, label_bytes; type_id=DEFAULT_TYPE_ID, key=nothing)

Allocate directly from encoded label and key bytes. Both inputs begin at their
first Julia element; the copied lengths are truncated to the Agrona maxima.
This is the low-allocation equivalent of Agrona's direct-buffer overload.
"""
function allocate!(
    manager::CountersManager,
    label_bytes::AbstractVector{UInt8};
    type_id::Integer = DEFAULT_TYPE_ID,
    key::Union{Nothing,AbstractVector{UInt8}} = nothing,
)
    counter_id = _next_counter_id!(manager)
    record_offset = metadata_offset(counter_id)
    try
        metadata = metadata_buffer(manager)
        _plain_store!(metadata, Int32(type_id), record_offset + TYPE_ID_OFFSET)
        _plain_store!(
            metadata,
            NOT_FREE_TO_REUSE,
            record_offset + FREE_FOR_REUSE_DEADLINE_OFFSET,
        )
        if key !== nothing
            _copy_bytes!(
                metadata,
                record_offset + KEY_OFFSET,
                key,
                0,
                min(length(key), MAX_KEY_LENGTH),
            )
        end
        label_length = min(length(label_bytes), MAX_LABEL_LENGTH)
        _copy_bytes!(
            metadata,
            record_offset + LABEL_OFFSET + sizeof(Int32),
            label_bytes,
            0,
            label_length,
        )
        _plain_store!(
            metadata,
            Int32(label_length),
            record_offset + LABEL_OFFSET,
        )
        _atomic_store!(
            metadata, RECORD_ALLOCATED, record_offset, :release
        )
    catch
        push!(manager.free_list, counter_id)
        rethrow()
    end
    return counter_id
end

function allocate!(
    manager::ConcurrentCountersManager,
    label_bytes::AbstractVector{UInt8};
    kwargs...,
)
    return lock(
        () -> allocate!(manager.manager, label_bytes; kwargs...), manager.lock
    )
end

function _free!(manager::CountersManager, counter_id::Integer)
    id = _validate_counter_id(_reader(manager), counter_id)
    offset = metadata_offset(id)
    state = _atomic_load(
        metadata_buffer(manager), Int32, offset, :sequentially_consistent
    )
    state == RECORD_ALLOCATED ||
        error("counter not allocated: id=$id")

    _atomic_store!(
        metadata_buffer(manager), RECORD_RECLAIMED, offset, :release
    )
    fill!(
        @view(metadata_buffer(manager)[
            (offset + KEY_OFFSET + 1):(offset + KEY_OFFSET + MAX_KEY_LENGTH)
        ]),
        0x00,
    )
    deadline =
        Int64(manager.epoch_clock()) + manager.free_to_reuse_timeout_ms
    _plain_store!(
        metadata_buffer(manager),
        deadline,
        offset + FREE_FOR_REUSE_DEADLINE_OFFSET,
    )
    push!(manager.free_list, id)
    return nothing
end

"""Reclaim an allocated record and schedule it for manager-controlled reuse."""
free!(manager::CountersManager, counter_id::Integer) =
    _free!(manager, counter_id)
free!(manager::ConcurrentCountersManager, counter_id::Integer) =
    lock(() -> _free!(manager.manager, counter_id), manager.lock)

"""Set a managed counter value with release ordering."""
function set_counter_value!(
    manager::CountersManager, counter_id::Integer, new_value::Integer
)
    id = _validate_counter_id(_reader(manager), counter_id)
    _atomic_store!(
        values_buffer(manager),
        Int64(new_value),
        counter_offset(id),
        :release,
    )
    return nothing
end

"""Set a counter registration ID with release ordering."""
function set_counter_registration_id!(
    manager::CountersManager, counter_id::Integer, registration_id::Integer
)
    id = _validate_counter_id(_reader(manager), counter_id)
    _atomic_store!(
        values_buffer(manager),
        Int64(registration_id),
        counter_offset(id) + REGISTRATION_ID_OFFSET,
        :release,
    )
    return nothing
end

"""Set a counter owner ID with Agrona-compatible plain ordering."""
function set_counter_owner_id!(
    manager::CountersManager, counter_id::Integer, owner_id::Integer
)
    id = _validate_counter_id(_reader(manager), counter_id)
    _plain_store!(
        values_buffer(manager),
        Int64(owner_id),
        counter_offset(id) + OWNER_ID_OFFSET,
    )
    return nothing
end

"""Set a counter reference ID with Agrona-compatible plain ordering."""
function set_counter_reference_id!(
    manager::CountersManager, counter_id::Integer, reference_id::Integer
)
    id = _validate_counter_id(_reader(manager), counter_id)
    _plain_store!(
        values_buffer(manager),
        Int64(reference_id),
        counter_offset(id) + REFERENCE_ID_OFFSET,
    )
    return nothing
end

"""Replace a counter label and release-publish its encoded length."""
function set_counter_label!(
    manager::CountersManager, counter_id::Integer, new_label::AbstractString
)
    id = _validate_counter_id(_reader(manager), counter_id)
    _put_label!(manager, metadata_offset(id), new_label)
    return nothing
end

"""Update a counter key through a bounded writable key-view callback."""
function set_counter_key!(
    manager::CountersManager, counter_id::Integer, key::Function
)
    id = _validate_counter_id(_reader(manager), counter_id)
    offset = metadata_offset(id) + KEY_OFFSET
    key(@view metadata_buffer(manager)[
        (offset + 1):(offset + MAX_KEY_LENGTH)
    ])
    return nothing
end

# Support Julia's `do` block convention:
# `set_counter_key!(manager, id) do key ... end`.
set_counter_key!(
    key::Function, manager::AbstractCountersManager, counter_id::Integer
) = set_counter_key!(manager, counter_id, key)

function set_counter_key!(
    manager::CountersManager,
    counter_id::Integer,
    key::AbstractVector{UInt8},
)
    length(key) <= MAX_KEY_LENGTH ||
        throw(ArgumentError(
            "key is too long: $(length(key)), max: $MAX_KEY_LENGTH"
        ))
    id = _validate_counter_id(_reader(manager), counter_id)
    _copy_bytes!(
        metadata_buffer(manager),
        metadata_offset(id) + KEY_OFFSET,
        key,
        0,
        length(key),
    )
    return nothing
end

"""Append encoded text to a label, truncating at `MAX_LABEL_LENGTH`."""
function append_to_label!(
    manager::CountersManager, counter_id::Integer, suffix::AbstractString
)
    id = _validate_counter_id(_reader(manager), counter_id)
    _append_label!(manager, metadata_offset(id), suffix)
    return manager
end

for function_name in (
    :set_counter_value!,
    :set_counter_registration_id!,
    :set_counter_owner_id!,
    :set_counter_reference_id!,
    :set_counter_label!,
    :set_counter_key!,
    :append_to_label!,
)
    @eval function $function_name(
        manager::ConcurrentCountersManager, args...
    )
        return lock(
            () -> $function_name(manager.manager, args...), manager.lock
        )
    end
end

"""Allocate a record and return a manager-owning `AtomicCounter` handle."""
function new_counter(
    manager::AbstractCountersManager,
    label_or_bytes;
    kwargs...,
)
    counter_id = allocate!(manager, label_or_bytes; kwargs...)
    return AtomicCounter(values_buffer(manager), counter_id, manager)
end
