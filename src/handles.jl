# Copyright 2026 Darryl Gamroth
# SPDX-License-Identifier: Apache-2.0

"""Abstract interface for readable signed 64-bit positions."""
abstract type ReadablePosition end
"""Abstract readable-and-writable signed 64-bit position interface."""
abstract type Position <: ReadablePosition end
"""Abstract interface for ordered reads of a status indicator."""
abstract type StatusIndicatorReader end
"""Abstract status-indicator interface adding ordered writes."""
abstract type StatusIndicator <: StatusIndicatorReader end

@inline function _validate_value_handle(buffer, counter_id::Integer)
    id = Int(counter_id)
    max_id =
        length(buffer) < sizeof(Int64) ? -1 :
        (length(buffer) - sizeof(Int64)) ÷ COUNTER_LENGTH
    0 <= id <= max_id ||
        throw(ArgumentError(
            "counter id $id out of range: 0 - max_counter_id=$max_id"
        ))
    _validate_buffer(buffer, "values")
    return id
end

"""
    AtomicCounter(values, counter_id[, manager])

Attach atomic operations to one Agrona value record. A handle created without a
manager does not reclaim its slot on `close`. A handle returned by
[`new_counter`](@ref) does.
"""
mutable struct AtomicCounter{B<:AbstractVector{UInt8}}
    values::B
    id::Int
    offset::Int
    manager::Union{Nothing,AbstractCountersManager}
    closed::Bool
end

function AtomicCounter(
    values::B,
    counter_id::Integer,
    manager::Union{Nothing,AbstractCountersManager} = nothing,
) where {B<:AbstractVector{UInt8}}
    id = _validate_value_handle(values, counter_id)
    return AtomicCounter{B}(
        values, id, counter_offset(id), manager, false
    )
end

"""
    UnsafeBufferPosition(values, counter_id[, manager])

An Agrona position backed by a counter value record. Plain operations are for
same-thread access; release/acquire is the usual single-writer publication pair.
"""
mutable struct UnsafeBufferPosition{B<:AbstractVector{UInt8}} <: Position
    values::B
    id::Int
    offset::Int
    manager::Union{Nothing,AbstractCountersManager}
    closed::Bool
end

function UnsafeBufferPosition(
    values::B,
    counter_id::Integer,
    manager::Union{Nothing,AbstractCountersManager} = nothing,
) where {B<:AbstractVector{UInt8}}
    id = _validate_value_handle(values, counter_id)
    return UnsafeBufferPosition{B}(
        values, id, counter_offset(id), manager, false
    )
end

"""
    AtomicLongPosition([id[, initial_value]])

A process-local position useful for tests and agent state. It has the same
memory-order operations as Agrona's `AtomicLongPosition` but no shared record.
"""
mutable struct AtomicLongPosition <: Position
    storage::Vector{UInt8}
    id::Int
    closed::Bool
end

function AtomicLongPosition(
    id::Integer = 0, initial_value::Integer = 0
)
    storage = zeros(UInt8, sizeof(Int64))
    _plain_store!(storage, Int64(initial_value), 0)
    return AtomicLongPosition(storage, Int(id), false)
end

"""
    UnsafeBufferStatusIndicator(values, counter_id)

A non-owning status indicator mapped over an Agrona value record.
"""
struct UnsafeBufferStatusIndicator{B<:AbstractVector{UInt8}} <:
       StatusIndicator
    values::B
    id::Int
    offset::Int
end

function UnsafeBufferStatusIndicator(
    values::B, counter_id::Integer
) where {B<:AbstractVector{UInt8}}
    id = _validate_value_handle(values, counter_id)
    return UnsafeBufferStatusIndicator{B}(
        values, id, counter_offset(id)
    )
end

const BufferValueHandle = Union{
    AtomicCounter,
    UnsafeBufferPosition,
    UnsafeBufferStatusIndicator,
}
const ClosableCounterHandle = Union{AtomicCounter,UnsafeBufferPosition}

"""Return the zero-based ID associated with a counter, position, or status handle."""
@inline counter_id(handle::Union{
    BufferValueHandle,AtomicLongPosition
}) = handle.id

"""Return whether a counter or position handle has been closed."""
@inline isclosed(handle::Union{
    ClosableCounterHandle,AtomicLongPosition
}) = handle.closed
@inline Base.isopen(handle::Union{
    ClosableCounterHandle,AtomicLongPosition
}) = !handle.closed

function Base.close(handle::ClosableCounterHandle)
    if !handle.closed
        handle.closed = true
        manager = handle.manager
        manager === nothing || free!(manager, handle.id)
    end
    return nothing
end

function Base.close(position::AtomicLongPosition)
    position.closed = true
    return nothing
end

"""Detach a counter so `close` will not reclaim its record."""
function disconnect_manager!(counter::AtomicCounter)
    counter.manager = nothing
    return counter
end

"""Return an attached counter's label, or `nothing` after disconnection."""
label(counter::AtomicCounter) =
    counter.manager === nothing ? nothing :
    counter_label(counter.manager, counter.id)

function _require_manager(counter::AtomicCounter)
    manager = counter.manager
    manager === nothing &&
        error("counter was not constructed with a CountersManager")
    return manager
end

"""Replace the label of a manager-attached `AtomicCounter`."""
function update_label!(counter::AtomicCounter, new_label::AbstractString)
    set_counter_label!(_require_manager(counter), counter.id, new_label)
    return counter
end

function append_to_label!(counter::AtomicCounter, suffix::AbstractString)
    append_to_label!(_require_manager(counter), counter.id, suffix)
    return counter
end

"""Update the key of a manager-attached `AtomicCounter`."""
function update_key!(counter::AtomicCounter, key)
    set_counter_key!(_require_manager(counter), counter.id, key)
    return counter
end

# Shared-buffer reads.
"""
    value(handle)

Perform the type's unqualified read: volatile for counters and plain for
positions.
"""
@inline value(handle::AtomicCounter) =
    _atomic_load(
        handle.values, Int64, handle.offset, :sequentially_consistent
    )
@inline value(handle::UnsafeBufferPosition) =
    _plain_load(handle.values, Int64, handle.offset)
"""Atomically load a value sequentially consistently."""
@inline value_volatile(handle::BufferValueHandle) =
    _atomic_load(
        handle.values, Int64, handle.offset, :sequentially_consistent
    )
"""Atomically load a value with acquire ordering."""
@inline value_acquire(handle::BufferValueHandle) =
    _atomic_load(handle.values, Int64, handle.offset, :acquire)
"""Atomically load a value with monotonic ordering."""
@inline value_opaque(handle::BufferValueHandle) =
    _atomic_load(handle.values, Int64, handle.offset, :monotonic)
"""Load a counter or position with non-atomic plain ordering."""
@inline value_plain(handle::Union{AtomicCounter,UnsafeBufferPosition}) =
    _plain_load(handle.values, Int64, handle.offset)
"""Alias for an `AtomicCounter` plain load."""
@inline value_weak(counter::AtomicCounter) = value_plain(counter)

# AtomicLongPosition reads.
@inline value(position::AtomicLongPosition) =
    _plain_load(position.storage, Int64, 0)
@inline value_plain(position::AtomicLongPosition) = value(position)
@inline value_volatile(position::AtomicLongPosition) =
    _atomic_load(
        position.storage, Int64, 0, :sequentially_consistent
    )
@inline value_acquire(position::AtomicLongPosition) =
    _atomic_load(position.storage, Int64, 0, :acquire)
@inline value_opaque(position::AtomicLongPosition) =
    _atomic_load(position.storage, Int64, 0, :monotonic)

# AtomicCounter stores: set_value! matches Java AtomicCounter.set (volatile).
"""
    set_value!(handle, value)

Perform the type's unqualified store: volatile for counters and plain for
positions.
"""
@inline function set_value!(counter::AtomicCounter, new_value::Integer)
    _atomic_store!(
        counter.values,
        Int64(new_value),
        counter.offset,
        :sequentially_consistent,
    )
    return nothing
end

"""Store a value sequentially consistently."""
@inline set_volatile!(counter::AtomicCounter, new_value::Integer) =
    set_value!(counter, new_value)

# Position plain stores.
@inline function set_value!(
    position::Union{UnsafeBufferPosition,AtomicLongPosition},
    new_value::Integer,
)
    buffer, offset = _storage_and_offset(position)
    _plain_store!(buffer, Int64(new_value), offset)
    return nothing
end

"""Store a counter or position with non-atomic plain ordering."""
@inline set_plain!(
    handle::Union{AtomicCounter,UnsafeBufferPosition,AtomicLongPosition},
    new_value::Integer,
) = begin
    buffer, offset = _storage_and_offset(handle)
    _plain_store!(buffer, Int64(new_value), offset)
    nothing
end

"""Alias for an `AtomicCounter` plain store."""
@inline set_weak!(counter::AtomicCounter, new_value::Integer) =
    set_plain!(counter, new_value)

@inline set_volatile!(
    handle::Union{
        UnsafeBufferPosition,
        AtomicLongPosition,
        UnsafeBufferStatusIndicator,
    },
    new_value::Integer,
) = begin
    buffer, offset = _storage_and_offset(handle)
    _atomic_store!(
        buffer, Int64(new_value), offset, :sequentially_consistent
    )
    nothing
end

"""Store a counter, position, or status value with release ordering."""
@inline set_release!(
    handle::Union{
        AtomicCounter,
        UnsafeBufferPosition,
        AtomicLongPosition,
        UnsafeBufferStatusIndicator,
    },
    new_value::Integer,
) = begin
    buffer, offset = _storage_and_offset(handle)
    _atomic_store!(buffer, Int64(new_value), offset, :release)
    nothing
end

"""Alias for `set_release!`, retained for Agrona terminology compatibility."""
@inline set_ordered!(handle, new_value::Integer) =
    set_release!(handle, new_value)

"""Store a counter, position, or status value with monotonic ordering."""
@inline set_opaque!(
    handle::Union{
        AtomicCounter,
        UnsafeBufferPosition,
        AtomicLongPosition,
        UnsafeBufferStatusIndicator,
    },
    new_value::Integer,
) = begin
    buffer, offset = _storage_and_offset(handle)
    _atomic_store!(buffer, Int64(new_value), offset, :monotonic)
    nothing
end

@inline _storage_and_offset(handle::Union{
    AtomicCounter,
    UnsafeBufferPosition,
    UnsafeBufferStatusIndicator,
}) = (handle.values, handle.offset)
@inline _storage_and_offset(position::AtomicLongPosition) =
    (position.storage, 0)

# Atomic read-modify-write operations. These are the only increment/add
# operations safe for concurrent writers.
"""Atomically increment a counter, returning its previous value."""
@inline increment!(counter::AtomicCounter) =
    _atomic_add!(counter.values, Int64(1), counter.offset)
"""Atomically decrement a counter, returning its previous value."""
@inline decrement!(counter::AtomicCounter) =
    _atomic_add!(counter.values, Int64(-1), counter.offset)
"""Atomically add to a counter, returning its previous value."""
@inline get_and_add!(counter::AtomicCounter, increment::Integer) =
    _atomic_add!(counter.values, Int64(increment), counter.offset)

@inline function _get_and_add_nonatomic!(
    counter::AtomicCounter, increment::Integer, order::Symbol
)
    current = _plain_load(counter.values, Int64, counter.offset)
    _atomic_store!(
        counter.values,
        current + Int64(increment),
        counter.offset,
        order,
    )
    return current
end

"""Non-atomically add with a plain load and release store."""
@inline get_and_add_release!(
    counter::AtomicCounter, increment::Integer
) = _get_and_add_nonatomic!(counter, increment, :release)
"""Alias for `get_and_add_release!`."""
@inline get_and_add_ordered!(
    counter::AtomicCounter, increment::Integer
) = get_and_add_release!(counter, increment)
"""Non-atomically add with a plain load and monotonic store."""
@inline get_and_add_opaque!(
    counter::AtomicCounter, increment::Integer
) = _get_and_add_nonatomic!(counter, increment, :monotonic)

"""Non-atomically add with plain ordering."""
@inline function get_and_add_plain!(
    counter::AtomicCounter, increment::Integer
)
    current = _plain_load(counter.values, Int64, counter.offset)
    _plain_store!(
        counter.values,
        current + Int64(increment),
        counter.offset,
    )
    return current
end

"""Non-atomically increment a single-writer counter with release ordering."""
@inline increment_release!(counter::AtomicCounter) =
    get_and_add_release!(counter, 1)
"""Alias for `increment_release!`."""
@inline increment_ordered!(counter::AtomicCounter) =
    increment_release!(counter)
"""Non-atomically increment a single-writer counter with monotonic ordering."""
@inline increment_opaque!(counter::AtomicCounter) =
    get_and_add_opaque!(counter, 1)
"""Non-atomically increment a same-thread counter with plain ordering."""
@inline increment_plain!(counter::AtomicCounter) =
    get_and_add_plain!(counter, 1)
"""Non-atomically decrement a single-writer counter with release ordering."""
@inline decrement_release!(counter::AtomicCounter) =
    get_and_add_release!(counter, -1)
"""Alias for `decrement_release!`."""
@inline decrement_ordered!(counter::AtomicCounter) =
    decrement_release!(counter)
"""Non-atomically decrement a single-writer counter with monotonic ordering."""
@inline decrement_opaque!(counter::AtomicCounter) =
    get_and_add_opaque!(counter, -1)
"""Non-atomically decrement a same-thread counter with plain ordering."""
@inline decrement_plain!(counter::AtomicCounter) =
    get_and_add_plain!(counter, -1)

"""Atomically exchange a counter value and return its previous value."""
@inline get_and_set!(counter::AtomicCounter, new_value::Integer) =
    _atomic_swap!(counter.values, Int64(new_value), counter.offset)
"""Atomically replace a counter value when it equals an expected value."""
@inline compare_and_set!(
    counter::AtomicCounter, expected::Integer, desired::Integer
) = _atomic_cas!(
    counter.values, Int64(expected), Int64(desired), counter.offset
)

@inline function _propose_max!(
    handle, proposed_value::Integer, order::Symbol
)
    buffer, offset = _storage_and_offset(handle)
    proposed = Int64(proposed_value)
    current = _plain_load(buffer, Int64, offset)
    if current < proposed
        if order === :plain
            _plain_store!(buffer, proposed, offset)
        else
            _atomic_store!(buffer, proposed, offset, order)
        end
        return true
    end
    return false
end

"""Store a proposed value when it exceeds the current value."""
@inline propose_max!(
    handle::Union{AtomicCounter,UnsafeBufferPosition},
    proposed_value::Integer,
) = _propose_max!(handle, proposed_value, :plain)

# Agrona's process-local AtomicLongPosition uses a volatile load and release
# store for its unqualified proposeMax operation.
@inline propose_max!(
    position::AtomicLongPosition, proposed_value::Integer
) = _propose_max_atomic_long!(position, proposed_value, :release)

"""Propose a maximum with single-writer release-store semantics."""
@inline propose_max_release!(
    handle::Union{AtomicCounter,UnsafeBufferPosition},
    proposed_value::Integer,
) = _propose_max!(handle, proposed_value, :release)

"""Alias for `propose_max_release!`."""
@inline propose_max_ordered!(handle, proposed_value::Integer) =
    propose_max_release!(handle, proposed_value)

"""Propose a maximum with single-writer monotonic-store semantics."""
@inline propose_max_opaque!(
    handle::Union{AtomicCounter,UnsafeBufferPosition},
    proposed_value::Integer,
) = _propose_max!(handle, proposed_value, :monotonic)

@inline function _propose_max_atomic_long!(
    position::AtomicLongPosition,
    proposed_value::Integer,
    store_order::Symbol,
)
    proposed = Int64(proposed_value)
    current = value_volatile(position)
    if current < proposed
        _atomic_store!(position.storage, proposed, 0, store_order)
        return true
    end
    return false
end

@inline propose_max_release!(
    position::AtomicLongPosition, proposed_value::Integer
) = _propose_max_atomic_long!(position, proposed_value, :release)
@inline propose_max_opaque!(
    position::AtomicLongPosition, proposed_value::Integer
) = _propose_max_atomic_long!(position, proposed_value, :monotonic)
