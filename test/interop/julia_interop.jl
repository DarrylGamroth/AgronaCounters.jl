# Copyright 2026 Darryl Gamroth
# SPDX-License-Identifier: Apache-2.0

using AgronaCounters
using Mmap

const CAPACITY = 6
const METADATA_BYTES = CAPACITY * METADATA_LENGTH
const VALUES_BYTES = CAPACITY * COUNTER_LENGTH
const TOTAL_BYTES = METADATA_BYTES + VALUES_BYTES

check(condition, description) =
    condition || error("Agrona interoperability failed: $description")

function mapped_regions(path::AbstractString, mode::AbstractString)
    io = open(path, mode)
    bytes = Mmap.mmap(io, Vector{UInt8}, TOTAL_BYTES; shared = true)
    metadata = @view bytes[1:METADATA_BYTES]
    values = @view bytes[(METADATA_BYTES + 1):TOTAL_BYTES]
    return io, bytes, metadata, values
end

function generate_julia_regions(path::AbstractString)
    io = open(path, "w+")
    truncate(io, TOTAL_BYTES)
    close(io)
    io, bytes, metadata, values = mapped_regions(path, "r+")
    fill!(bytes, 0)

    now_ms = Ref{Int64}(2_000)
    manager = CountersManager(
        metadata,
        values;
        epoch_clock = () -> now_ms[],
        free_to_reuse_timeout_ms = 55,
    )

    first = allocate!(
        manager,
        "julia-alpha";
        type_id = 17,
        key = key -> put_int64!(key, 0, 0x2233445566778899),
    )
    set_counter_value!(manager, first, 142)
    set_counter_registration_id!(manager, first, 1_101)
    set_counter_owner_id!(manager, first, 2_202)
    set_counter_reference_id!(manager, first, 3_303)

    maximum = allocate!(
        manager,
        repeat("z", MAX_LABEL_LENGTH);
        type_id = -15,
        key = key -> fill!(key, 0xa6),
    )
    set_counter_value!(manager, maximum, -142)

    reused = allocate!(manager, "old")
    set_counter_value!(manager, reused, 900)
    set_counter_registration_id!(manager, reused, 901)
    set_counter_owner_id!(manager, reused, 902)
    set_counter_reference_id!(manager, reused, 903)
    free!(manager, reused)
    now_ms[] = 2_055
    check(
        allocate!(manager, "julia-reused"; type_id = 23) == reused,
        "Julia reuse",
    )

    reclaimed = allocate!(
        manager,
        "julia-reclaimed";
        key = key -> fill!(key, 0x5a),
    )
    set_counter_value!(manager, reclaimed, 77)
    free!(manager, reclaimed)

    malformed = allocate!(manager, UInt8[0xed, 0xa0, 0x80]; type_id = 101)
    check(malformed == 4, "Julia malformed-label allocation")

    Mmap.sync!(bytes)
    finalize(bytes)
    close(io)
    return nothing
end

function validate_java_regions(path::AbstractString)
    io, bytes, metadata, values = mapped_regions(path, "r+")
    reader = CountersReader(metadata, values)

    check(max_counter_id(reader) == 5, "Java capacity")
    check(counter_state(reader, 0) == RECORD_ALLOCATED, "Java allocated state")
    check(counter_type_id(reader, 0) == 7, "Java type")
    check(counter_value(reader, 0) == 42, "Java value")
    check(counter_registration_id(reader, 0) == 1_001, "Java registration")
    check(counter_owner_id(reader, 0) == 2_002, "Java owner")
    check(counter_reference_id(reader, 0) == 3_003, "Java reference")
    check(counter_label(reader, 0) == "java-alpha", "Java label")
    check(
        get_int64(counter_key(reader, 0)) == 0x1122334455667788,
        "Java key",
    )

    check(counter_state(reader, 1) == RECORD_ALLOCATED, "Java maximum state")
    check(counter_type_id(reader, 1) == -5, "Java maximum type")
    check(counter_value(reader, 1) == -42, "Java maximum value")
    check(
        counter_registration_id(reader, 1) == -1_001,
        "Java maximum registration",
    )
    check(counter_owner_id(reader, 1) == -2_002, "Java maximum owner")
    check(
        counter_reference_id(reader, 1) == -3_003,
        "Java maximum reference",
    )
    check(
        ncodeunits(counter_label(reader, 1)) == MAX_LABEL_LENGTH,
        "Java maximum label",
    )
    check(all(==(0xa5), counter_key(reader, 1)), "Java maximum key")

    check(counter_state(reader, 2) == RECORD_ALLOCATED, "Java reused state")
    check(counter_type_id(reader, 2) == 55, "Java reused type")
    check(counter_value(reader, 2) == 0, "Java reused value reset")
    check(
        counter_registration_id(reader, 2) == 0,
        "Java reused registration reset",
    )
    check(counter_owner_id(reader, 2) == 0, "Java reused owner reset")
    check(counter_reference_id(reader, 2) == 0, "Java reused reference reset")
    check(counter_label(reader, 2) == "java-reused", "Java reused label")

    check(counter_state(reader, 3) == RECORD_RECLAIMED, "Java reclaimed state")
    check(
        free_for_reuse_deadline(reader, 3) == 1_344,
        "Java reclaimed deadline",
    )
    check(all(iszero, counter_key(reader, 3)), "Java reclaimed key")
    check(counter_state(reader, 4) == RECORD_ALLOCATED, "Java malformed state")
    check(counter_label(reader, 4) == "�", "Java malformed UTF-8 replacement")
    check(counter_state(reader, 5) == RECORD_UNUSED, "Java unused state")

    finalize(bytes)
    close(io)
    return nothing
end

function validate_java_mutation(path::AbstractString)
    io, bytes, _, values = mapped_regions(path, "r+")
    counter = AtomicCounter(values, 0)
    check(value(counter) == 143, "Java atomic update of Julia region")
    finalize(bytes)
    close(io)
    return nothing
end

length(ARGS) == 2 ||
    error("usage: julia_interop.jl generate|validate-java|validate-mutation file")

if ARGS[1] == "generate"
    generate_julia_regions(ARGS[2])
elseif ARGS[1] == "validate-java"
    validate_java_regions(ARGS[2])
elseif ARGS[1] == "validate-mutation"
    validate_java_mutation(ARGS[2])
else
    error("unknown mode: $(ARGS[1])")
end
