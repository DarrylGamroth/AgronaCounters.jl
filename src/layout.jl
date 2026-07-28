# Copyright 2026 Darryl Gamroth
# SPDX-License-Identifier: Apache-2.0

"""Agrona's assumed cache-line length in bytes."""
const CACHE_LINE_LENGTH = 64

"""Counter type ID used when allocation does not specify one."""
const DEFAULT_TYPE_ID = Int32(0)
"""Owner ID assigned to a new or reused counter by default."""
const DEFAULT_OWNER_ID = Int64(0)
"""Reference ID assigned to a new or reused counter by default."""
const DEFAULT_REFERENCE_ID = Int64(0)
"""Registration ID assigned to a new or reused counter by default."""
const DEFAULT_REGISTRATION_ID = Int64(0)
"""Counter ID returned when a search finds no matching record."""
const NULL_COUNTER_ID = -1

"""Metadata state indicating a record that has never been allocated."""
const RECORD_UNUSED = Int32(0)
"""Metadata state indicating an initialized, published counter record."""
const RECORD_ALLOCATED = Int32(1)
"""Metadata state indicating a freed record awaiting reuse."""
const RECORD_RECLAIMED = Int32(-1)
"""Reuse-deadline sentinel used while a counter is allocated."""
const NOT_FREE_TO_REUSE = typemax(Int64)

# All offsets are byte offsets from the beginning of their record.
"""Zero-based values-record byte offset of the registration ID."""
const REGISTRATION_ID_OFFSET = 8
"""Zero-based values-record byte offset of the owner ID."""
const OWNER_ID_OFFSET = 16
"""Zero-based values-record byte offset of the reference ID."""
const REFERENCE_ID_OFFSET = 24

"""Zero-based metadata-record byte offset of the type ID."""
const TYPE_ID_OFFSET = 4
"""Zero-based metadata-record byte offset of the reuse deadline."""
const FREE_FOR_REUSE_DEADLINE_OFFSET = 8
"""Zero-based metadata-record byte offset of the component key."""
const KEY_OFFSET = 16
"""Zero-based metadata-record byte offset of the label length."""
const LABEL_OFFSET = CACHE_LINE_LENGTH * 2
"""Bytes reserved for the label length prefix and payload."""
const FULL_LABEL_LENGTH = CACHE_LINE_LENGTH * 6
"""Maximum encoded label payload size in bytes."""
const MAX_LABEL_LENGTH = FULL_LABEL_LENGTH - sizeof(Int32)
"""Maximum component-specific key size in bytes."""
const MAX_KEY_LENGTH =
    (CACHE_LINE_LENGTH * 2) - (sizeof(Int32) * 2) - sizeof(Int64)
"""Size in bytes of one counter metadata record."""
const METADATA_LENGTH = LABEL_OFFSET + FULL_LABEL_LENGTH
"""Size in bytes of one padded counter values record."""
const COUNTER_LENGTH = CACHE_LINE_LENGTH * 2

@assert MAX_KEY_LENGTH == 112
@assert MAX_LABEL_LENGTH == 380
@assert METADATA_LENGTH == 512
@assert COUNTER_LENGTH == 128

"""
    counter_offset(counter_id)

Return the zero-based byte offset of a value record. Counter IDs are deliberately
zero-based to match the Agrona wire format.
"""
@inline function counter_offset(counter_id::Integer)
    return Int(counter_id) * COUNTER_LENGTH
end

"""
    metadata_offset(counter_id)

Return the zero-based byte offset of a metadata record.
"""
@inline function metadata_offset(counter_id::Integer)
    return Int(counter_id) * METADATA_LENGTH
end

@inline function _check_byte_range(buffer, offset::Integer, count::Integer)
    offset >= 0 || throw(BoundsError(buffer, offset))
    count >= 0 || throw(ArgumentError("length must be non-negative"))
    offset <= length(buffer) - count || throw(BoundsError(buffer, (offset, count)))
    return nothing
end

function _validate_buffer(buffer, name::AbstractString; alignment::Int = 8)
    Base.require_one_based_indexing(buffer)
    eltype(buffer) === UInt8 ||
        throw(ArgumentError("$name must have element type UInt8"))
    buffer isa StridedVector ||
        throw(ArgumentError("$name must be a contiguous StridedVector{UInt8}"))
    stride(buffer, 1) == 1 ||
        throw(ArgumentError("$name must have unit stride"))

    if !isempty(buffer)
        address = UInt(pointer(buffer))
        address % UInt(alignment) == 0 ||
            throw(ArgumentError("$name address must be $alignment-byte aligned"))
    end

    return buffer
end

@inline function _plain_load(buffer, ::Type{T}, offset::Integer) where {T}
    _check_byte_range(buffer, offset, sizeof(T))
    GC.@preserve buffer begin
        return unsafe_load(Ptr{T}(pointer(buffer) + offset))
    end
end

@inline function _atomic_load(
    buffer, ::Type{T}, offset::Integer, order::Symbol
) where {T}
    _check_byte_range(buffer, offset, sizeof(T))
    GC.@preserve buffer begin
        return unsafe_load(Ptr{T}(pointer(buffer) + offset), order)
    end
end

@inline function _plain_store!(buffer, value::T, offset::Integer) where {T}
    _check_byte_range(buffer, offset, sizeof(T))
    GC.@preserve buffer begin
        unsafe_store!(Ptr{T}(pointer(buffer) + offset), value)
    end
    return value
end

@inline function _atomic_store!(
    buffer, value::T, offset::Integer, order::Symbol
) where {T}
    _check_byte_range(buffer, offset, sizeof(T))
    GC.@preserve buffer begin
        unsafe_store!(Ptr{T}(pointer(buffer) + offset), value, order)
    end
    return value
end

@inline function _atomic_add!(
    buffer, increment::Int64, offset::Integer
)
    _check_byte_range(buffer, offset, sizeof(Int64))
    GC.@preserve buffer begin
        result = unsafe_modify!(
            Ptr{Int64}(pointer(buffer) + offset),
            +,
            increment,
            :sequentially_consistent,
        )
        return result.first
    end
end

@inline function _atomic_swap!(buffer, value::Int64, offset::Integer)
    _check_byte_range(buffer, offset, sizeof(Int64))
    GC.@preserve buffer begin
        return unsafe_swap!(
            Ptr{Int64}(pointer(buffer) + offset),
            value,
            :sequentially_consistent,
        )
    end
end

@inline function _atomic_cas!(
    buffer, expected::Int64, desired::Int64, offset::Integer
)
    _check_byte_range(buffer, offset, sizeof(Int64))
    GC.@preserve buffer begin
        result = unsafe_replace!(
            Ptr{Int64}(pointer(buffer) + offset),
            expected,
            desired,
            :sequentially_consistent,
            :sequentially_consistent,
        )
        return result.success
    end
end

"""
    get_int32(buffer, byte_offset=0)
    get_int64(buffer, byte_offset=0)

Read a native-endian integer using a zero-based byte offset. These helpers are
intended for component-specific Agrona key schemas.
"""
@inline get_int32(buffer, byte_offset::Integer = 0) =
    _plain_load(buffer, Int32, byte_offset)
"""Read a native-endian `Int64` at a zero-based byte offset."""
@inline get_int64(buffer, byte_offset::Integer = 0) =
    _plain_load(buffer, Int64, byte_offset)

"""
    put_int32!(buffer, byte_offset, value)
    put_int64!(buffer, byte_offset, value)

Write a native-endian integer using a zero-based byte offset.
"""
@inline put_int32!(buffer, byte_offset::Integer, value::Integer) =
    _plain_store!(buffer, Int32(value), byte_offset)
"""Write a native-endian `Int64` at a zero-based byte offset."""
@inline put_int64!(buffer, byte_offset::Integer, value::Integer) =
    _plain_store!(buffer, Int64(value), byte_offset)

@inline function _copy_bytes!(
    destination, destination_offset::Integer, source, source_offset::Integer, count::Integer
)
    _check_byte_range(destination, destination_offset, count)
    _check_byte_range(source, source_offset, count)
    count == 0 && return destination
    copyto!(
        destination,
        destination_offset + 1,
        source,
        source_offset + 1,
        count,
    )
    return destination
end
