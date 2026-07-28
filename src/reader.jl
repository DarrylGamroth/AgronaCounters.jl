# Copyright 2026 Darryl Gamroth
# SPDX-License-Identifier: Apache-2.0

"""
    CountersReader(metadata, values; label_encoding=:utf8)

Attach a read-only logical view to Agrona-compatible metadata and values byte
buffers. The buffers may be ordinary vectors or memory-mapped vectors. They
must contain complete records, the metadata region must be large enough for
the values-derived capacity, and both buffers must remain fixed in size while
attached.

`label_encoding` may be `:utf8` or `:ascii`. Integers use native byte order,
matching Agrona's shared-memory ABI.
"""
struct CountersReader{M<:AbstractVector{UInt8},V<:AbstractVector{UInt8}}
    metadata::M
    values::V
    max_id::Int
    label_encoding::Symbol
end

function CountersReader(
    metadata::M,
    values::V;
    label_encoding::Symbol = :utf8,
) where {M<:AbstractVector{UInt8},V<:AbstractVector{UInt8}}
    label_encoding in (:utf8, :ascii) ||
        throw(ArgumentError("label_encoding must be :utf8 or :ascii"))
    _validate_buffer(metadata, "metadata")
    _validate_buffer(values, "values")
    length(values) % COUNTER_LENGTH == 0 ||
        throw(ArgumentError(
            "values length must be a multiple of $COUNTER_LENGTH bytes"
        ))
    length(metadata) % METADATA_LENGTH == 0 ||
        throw(ArgumentError(
            "metadata length must be a multiple of $METADATA_LENGTH bytes"
        ))
    required_metadata_length =
        (length(values) ÷ COUNTER_LENGTH) * METADATA_LENGTH
    length(metadata) >= required_metadata_length ||
        throw(ArgumentError(
            "metadata length $(length(metadata)) is smaller than the " *
            "values-derived requirement $required_metadata_length",
        ))

    return CountersReader{M,V}(
        metadata,
        values,
        (length(values) ÷ COUNTER_LENGTH) - 1,
        label_encoding,
    )
end

"""Return the greatest zero-based counter ID supported by a reader."""
@inline max_counter_id(reader::CountersReader) = reader.max_id
"""Return the metadata byte vector retained by a reader or manager."""
@inline metadata_buffer(reader::CountersReader) = reader.metadata
"""Return the values byte vector retained by a reader or manager."""
@inline values_buffer(reader::CountersReader) = reader.values

@inline function _validate_counter_id(reader::CountersReader, counter_id::Integer)
    id = Int(counter_id)
    0 <= id <= reader.max_id ||
        throw(ArgumentError(
            "counter id $id out of range: 0 - max_counter_id=$(reader.max_id)"
        ))
    return id
end

"""Atomically read a counter value through a reader or manager."""
@inline function counter_value(reader::CountersReader, counter_id::Integer)
    id = _validate_counter_id(reader, counter_id)
    return _atomic_load(
        reader.values,
        Int64,
        counter_offset(id),
        :sequentially_consistent,
    )
end

"""Atomically read a counter's signed 64-bit registration ID."""
@inline function counter_registration_id(
    reader::CountersReader, counter_id::Integer
)
    id = _validate_counter_id(reader, counter_id)
    return _atomic_load(
        reader.values,
        Int64,
        counter_offset(id) + REGISTRATION_ID_OFFSET,
        :sequentially_consistent,
    )
end

"""Read a counter's owner ID with plain memory semantics."""
@inline function counter_owner_id(reader::CountersReader, counter_id::Integer)
    id = _validate_counter_id(reader, counter_id)
    return _plain_load(
        reader.values,
        Int64,
        counter_offset(id) + OWNER_ID_OFFSET,
    )
end

"""Read a counter's reference ID with plain memory semantics."""
@inline function counter_reference_id(reader::CountersReader, counter_id::Integer)
    id = _validate_counter_id(reader, counter_id)
    return _plain_load(
        reader.values,
        Int64,
        counter_offset(id) + REFERENCE_ID_OFFSET,
    )
end

"""Atomically read a counter metadata state."""
@inline function counter_state(reader::CountersReader, counter_id::Integer)
    id = _validate_counter_id(reader, counter_id)
    return _atomic_load(
        reader.metadata,
        Int32,
        metadata_offset(id),
        :sequentially_consistent,
    )
end

"""Read a counter's signed 32-bit component type ID."""
@inline function counter_type_id(reader::CountersReader, counter_id::Integer)
    id = _validate_counter_id(reader, counter_id)
    return _plain_load(
        reader.metadata,
        Int32,
        metadata_offset(id) + TYPE_ID_OFFSET,
    )
end

"""Read the epoch-millisecond deadline after which a record may be reused."""
@inline function free_for_reuse_deadline(
    reader::CountersReader, counter_id::Integer
)
    id = _validate_counter_id(reader, counter_id)
    return _plain_load(
        reader.metadata,
        Int64,
        metadata_offset(id) + FREE_FOR_REUSE_DEADLINE_OFFSET,
    )
end

"""Decode and return a counter label using the configured encoding."""
function counter_label(reader::CountersReader, counter_id::Integer)
    id = _validate_counter_id(reader, counter_id)
    record_offset = metadata_offset(id)
    label_length = Int(
        _atomic_load(
            reader.metadata,
            Int32,
            record_offset + LABEL_OFFSET,
            :sequentially_consistent,
        ),
    )
    0 <= label_length <= MAX_LABEL_LENGTH ||
        throw(ArgumentError("invalid label length $label_length for counter $id"))
    first_index = record_offset + LABEL_OFFSET + sizeof(Int32) + 1
    bytes = @view reader.metadata[
        first_index:(first_index + label_length - 1)
    ]
    return _decode_label(bytes, reader.label_encoding)
end

@inline function _append_replacement_character!(output::Vector{UInt8})
    push!(output, 0xef, 0xbf, 0xbd)
    return nothing
end

function _decode_ascii_replacing(bytes)
    output = UInt8[]
    sizehint!(output, length(bytes))
    for byte in bytes
        if byte <= 0x7f
            push!(output, byte)
        else
            _append_replacement_character!(output)
        end
    end
    return String(output)
end

@inline _continuation(byte::UInt8) = 0x80 <= byte <= 0xbf

function _decode_utf8_replacing(bytes)
    output = UInt8[]
    sizehint!(output, length(bytes))
    index = firstindex(bytes)
    last = lastindex(bytes)

    while index <= last
        first_byte = bytes[index]
        if first_byte <= 0x7f
            push!(output, first_byte)
            index += 1
            continue
        end

        remaining = last - index + 1
        if 0xc2 <= first_byte <= 0xdf
            if remaining < 2
                _append_replacement_character!(output)
                break
            end

            second_byte = bytes[index + 1]
            if _continuation(second_byte)
                push!(output, first_byte, second_byte)
                index += 2
            else
                _append_replacement_character!(output)
                index += 1
            end
        elseif 0xe0 <= first_byte <= 0xef
            if remaining < 3
                if remaining > 1
                    second_byte = bytes[index + 1]
                    malformed_prefix =
                        (first_byte == 0xe0 && second_byte < 0xa0) ||
                        !_continuation(second_byte)
                    if malformed_prefix
                        _append_replacement_character!(output)
                        index += 1
                        continue
                    end
                end

                _append_replacement_character!(output)
                break
            end

            second_byte = bytes[index + 1]
            third_byte = bytes[index + 2]
            malformed_prefix =
                (first_byte == 0xe0 && second_byte < 0xa0) ||
                !_continuation(second_byte)
            if malformed_prefix
                _append_replacement_character!(output)
                index += 1
            elseif !_continuation(third_byte)
                _append_replacement_character!(output)
                index += 2
            elseif first_byte == 0xed && second_byte >= 0xa0
                # OpenJDK consumes a complete UTF-8 encoding of a surrogate as
                # one malformed input sequence.
                _append_replacement_character!(output)
                index += 3
            else
                push!(output, first_byte, second_byte, third_byte)
                index += 3
            end
        elseif 0xf0 <= first_byte <= 0xf4
            malformed_second(byte) =
                !_continuation(byte) ||
                (first_byte == 0xf0 && byte < 0x90) ||
                (first_byte == 0xf4 && byte > 0x8f)

            if remaining < 4
                if remaining > 1 && malformed_second(bytes[index + 1])
                    _append_replacement_character!(output)
                    index += 1
                    continue
                elseif remaining > 2 &&
                       !_continuation(bytes[index + 2])
                    _append_replacement_character!(output)
                    index += 2
                    continue
                end

                _append_replacement_character!(output)
                break
            end

            second_byte = bytes[index + 1]
            third_byte = bytes[index + 2]
            fourth_byte = bytes[index + 3]
            if malformed_second(second_byte)
                _append_replacement_character!(output)
                index += 1
            elseif !_continuation(third_byte)
                _append_replacement_character!(output)
                index += 2
            elseif !_continuation(fourth_byte)
                _append_replacement_character!(output)
                index += 3
            else
                push!(
                    output,
                    first_byte,
                    second_byte,
                    third_byte,
                    fourth_byte,
                )
                index += 4
            end
        else
            _append_replacement_character!(output)
            index += 1
        end
    end

    return String(output)
end

@inline _decode_label(bytes, encoding::Symbol) =
    encoding === :ascii ? _decode_ascii_replacing(bytes) :
    _decode_utf8_replacing(bytes)

"""
    counter_key(reader, counter_id)

Return a zero-copy, 112-byte view of a counter's key region. The returned view
retains the metadata buffer. Multi-byte key fields use native byte order.
"""
function counter_key(reader::CountersReader, counter_id::Integer)
    id = _validate_counter_id(reader, counter_id)
    first_index = metadata_offset(id) + KEY_OFFSET + 1
    return @view reader.metadata[first_index:(first_index + MAX_KEY_LENGTH - 1)]
end

"""
    foreach_label(f, reader)

Invoke `f(counter_id, label)` for each allocated counter.
"""
function foreach_label(f, reader::CountersReader)
    for counter_id in 0:reader.max_id
        offset = metadata_offset(counter_id)
        state = _atomic_load(
            reader.metadata, Int32, offset, :sequentially_consistent
        )
        state == RECORD_UNUSED && break
        state == RECORD_ALLOCATED && f(counter_id, counter_label(reader, counter_id))
    end
    return nothing
end

"""
    foreach_counter(f, reader)

Invoke `f(value, counter_id, label)` for each allocated counter.
"""
function foreach_counter(f, reader::CountersReader)
    for counter_id in 0:reader.max_id
        offset = metadata_offset(counter_id)
        state = _atomic_load(
            reader.metadata, Int32, offset, :sequentially_consistent
        )
        state == RECORD_UNUSED && break
        if state == RECORD_ALLOCATED
            f(
                counter_value(reader, counter_id),
                counter_id,
                counter_label(reader, counter_id),
            )
        end
    end
    return nothing
end

"""
    foreach_metadata(f, reader)

Invoke `f(counter_id, type_id, key_view, label)` for each allocated counter.
"""
function foreach_metadata(f, reader::CountersReader)
    for counter_id in 0:reader.max_id
        offset = metadata_offset(counter_id)
        state = _atomic_load(
            reader.metadata, Int32, offset, :sequentially_consistent
        )
        state == RECORD_UNUSED && break
        if state == RECORD_ALLOCATED
            f(
                counter_id,
                counter_type_id(reader, counter_id),
                counter_key(reader, counter_id),
                counter_label(reader, counter_id),
            )
        end
    end
    return nothing
end

"""Return the first matching registration ID, or `NULL_COUNTER_ID`."""
function find_by_registration_id(
    reader::CountersReader, registration_id::Integer
)
    target = Int64(registration_id)
    for counter_id in 0:reader.max_id
        offset = metadata_offset(counter_id)
        state = _atomic_load(
            reader.metadata, Int32, offset, :sequentially_consistent
        )
        state == RECORD_UNUSED && break
        if state == RECORD_ALLOCATED &&
           counter_registration_id(reader, counter_id) == target
            return counter_id
        end
    end
    return NULL_COUNTER_ID
end

"""Return the first matching type and registration IDs, or `NULL_COUNTER_ID`."""
function find_by_type_id_and_registration_id(
    reader::CountersReader, type_id::Integer, registration_id::Integer
)
    target_type = Int32(type_id)
    target_registration = Int64(registration_id)
    for counter_id in 0:reader.max_id
        offset = metadata_offset(counter_id)
        state = _atomic_load(
            reader.metadata, Int32, offset, :sequentially_consistent
        )
        state == RECORD_UNUSED && break
        if state == RECORD_ALLOCATED &&
           counter_type_id(reader, counter_id) == target_type &&
           counter_registration_id(reader, counter_id) == target_registration
            return counter_id
        end
    end
    return NULL_COUNTER_ID
end
