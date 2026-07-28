@testset "complete-region validation and bounded traversal" begin
    @test_throws ArgumentError CountersReader(
        zeros(UInt8, METADATA_LENGTH),
        zeros(UInt8, COUNTER_LENGTH - 1),
    )
    @test_throws ArgumentError CountersReader(
        zeros(UInt8, METADATA_LENGTH - 1),
        zeros(UInt8, COUNTER_LENGTH),
    )
    @test_throws ArgumentError CountersReader(
        zeros(UInt8, METADATA_LENGTH),
        zeros(UInt8, 2 * COUNTER_LENGTH),
    )

    metadata_storage = zeros(UInt8, METADATA_LENGTH + 1)
    misaligned_metadata = @view metadata_storage[2:end]
    @test_throws ArgumentError CountersReader(
        misaligned_metadata,
        zeros(UInt8, COUNTER_LENGTH),
    )

    strided_storage = zeros(UInt8, 2 * METADATA_LENGTH)
    strided_metadata = @view strided_storage[1:2:end]
    @test_throws ArgumentError CountersReader(
        strided_metadata,
        zeros(UInt8, COUNTER_LENGTH),
    )

    metadata = zeros(UInt8, 2 * METADATA_LENGTH)
    values = zeros(UInt8, COUNTER_LENGTH)
    manager = CountersManager(metadata, values)
    id = allocate!(manager, "visible")
    put_int32!(metadata, metadata_offset(1), RECORD_ALLOCATED)
    put_int32!(metadata, metadata_offset(1) + LABEL_OFFSET, 6)
    copyto!(
        metadata,
        metadata_offset(1) + LABEL_OFFSET + sizeof(Int32) + 1,
        codeunits("hidden"),
        1,
        6,
    )

    labels = Pair{Int,String}[]
    foreach_label(manager) do counter_id, current_label
        push!(labels, counter_id => current_label)
    end
    @test labels == [id => "visible"]
    @test find_by_registration_id(manager, DEFAULT_REGISTRATION_ID) == id
end

@testset "counter ID rejection across concrete surfaces" begin
    metadata = zeros(UInt8, 2 * METADATA_LENGTH)
    values = zeros(UInt8, 2 * COUNTER_LENGTH)
    manager = CountersManager(metadata, values)

    @test_throws ArgumentError free!(manager, -1)
    @test_throws ArgumentError free!(manager, 2)
    @test_throws ErrorException free!(manager, 0)
    @test_throws ArgumentError set_counter_value!(manager, -1, 1)
    @test_throws ArgumentError set_counter_label!(manager, 2, "invalid")

    for constructor in (
        AtomicCounter,
        UnsafeBufferPosition,
        UnsafeBufferStatusIndicator,
    )
        @test_throws ArgumentError constructor(values, -1)
        @test_throws ArgumentError constructor(values, 2)
    end
end

@testset "malformed published labels and append boundary" begin
    metadata = zeros(UInt8, METADATA_LENGTH)
    values = zeros(UInt8, COUNTER_LENGTH)
    manager = CountersManager(metadata, values)
    id = allocate!(manager, "valid")

    for invalid_length in (Int32(-1), Int32(MAX_LABEL_LENGTH + 1))
        put_int32!(metadata, LABEL_OFFSET, invalid_length)
        @test_throws ArgumentError counter_label(manager, id)
        @test_throws ArgumentError foreach_label((_, _) -> nothing, manager)
        @test_throws ArgumentError append_to_label!(manager, id, "suffix")
    end

    set_counter_label!(manager, id, repeat("x", MAX_LABEL_LENGTH - 2))
    append_to_label!(manager, id, "abcd")
    @test ncodeunits(counter_label(manager, id)) == MAX_LABEL_LENGTH
    @test endswith(counter_label(manager, id), "xxab")
    append_to_label!(manager, id, "ignored")
    @test ncodeunits(counter_label(manager, id)) == MAX_LABEL_LENGTH
end

@testset "OpenJDK-compatible UTF-8 replacement" begin
    metadata = zeros(UInt8, METADATA_LENGTH)
    values = zeros(UInt8, COUNTER_LENGTH)
    manager = CountersManager(metadata, values)
    id = allocate!(manager, "placeholder")

    cases = [
        UInt8[0xc2, 0xa2] => "¢",
        UInt8[0xe0, 0xa0, 0x80] => "\u0800",
        UInt8[0xe2, 0x82, 0xac] => "€",
        UInt8[0xed, 0x9f, 0xbf] => "\ud7ff",
        UInt8[0xf0, 0x90, 0x80, 0x80] => "\U00010000",
        UInt8[0xf4, 0x8f, 0xbf, 0xbf] => "\U0010ffff",
        UInt8[0x80] => "�",
        UInt8[0xc2] => "�",
        UInt8[0xc2, 0x41] => "�A",
        UInt8[0xe1, 0x80] => "�",
        UInt8[0xe0, 0x80, 0x80] => "���",
        UInt8[0xe1, 0x80, 0x41] => "�A",
        UInt8[0xed, 0xa0, 0x80] => "�",
        UInt8[0xf0, 0x90, 0x80] => "�",
        UInt8[0xf0, 0x80, 0x80, 0x80] => "����",
        UInt8[0xf1, 0x80, 0x41, 0x80] => "�A�",
        UInt8[0xf1, 0x80, 0x80, 0x41] => "�A",
        UInt8[0xf4, 0x90, 0x80, 0x80] => "����",
    ]

    for (encoded, expected) in cases
        first = LABEL_OFFSET + sizeof(Int32) + 1
        fill!(@view(metadata[first:(first + MAX_LABEL_LENGTH - 1)]), 0)
        copyto!(metadata, first, encoded, 1, length(encoded))
        put_int32!(metadata, LABEL_OFFSET, length(encoded))
        @test counter_label(manager, id) == expected
    end
end

@testset "manager numeric and field boundaries" begin
    now_ms = Ref(typemax(Int64) - 5)
    metadata = zeros(UInt8, 2 * METADATA_LENGTH)
    values = zeros(UInt8, 2 * COUNTER_LENGTH)
    manager = CountersManager(
        metadata,
        values;
        epoch_clock = () -> now_ms[],
        free_to_reuse_timeout_ms = 10,
    )
    id = allocate!(manager, "boundary")

    set_counter_key!(manager, id, fill(UInt8(0xaa), MAX_KEY_LENGTH))
    set_counter_key!(manager, id, UInt8[1, 2])
    key = counter_key(manager, id)
    @test key[1:2] == UInt8[1, 2]
    @test all(==(0xaa), key[3:end])

    free!(manager, id)
    @test free_for_reuse_deadline(manager, id) == typemin(Int64) + 4
    @test all(iszero, counter_key(manager, id))
end

@testset "signed wrapping arithmetic" begin
    values = zeros(UInt8, sizeof(Int64))
    counter = AtomicCounter(values, 0)

    set_value!(counter, typemax(Int64))
    @test increment!(counter) == typemax(Int64)
    @test value(counter) == typemin(Int64)
    @test decrement!(counter) == typemin(Int64)
    @test value(counter) == typemax(Int64)

    set_value!(counter, typemax(Int64))
    @test increment_release!(counter) == typemax(Int64)
    @test value(counter) == typemin(Int64)
    set_value!(counter, typemax(Int64))
    @test increment_opaque!(counter) == typemax(Int64)
    @test value(counter) == typemin(Int64)
    set_value!(counter, typemax(Int64))
    @test increment_plain!(counter) == typemax(Int64)
    @test value(counter) == typemin(Int64)
end

function exercise_complete_position_contract(position)
    set_value!(position, 10)
    @test value(position) == 10
    set_plain!(position, 11)
    @test value_plain(position) == 11
    set_volatile!(position, 12)
    @test value_volatile(position) == 12
    set_release!(position, 13)
    @test value_acquire(position) == 13
    set_ordered!(position, 14)
    @test value_acquire(position) == 14
    set_opaque!(position, 15)
    @test value_opaque(position) == 15

    @test !propose_max!(position, 14)
    @test propose_max!(position, 16)
    @test !propose_max_release!(position, 15)
    @test propose_max_release!(position, 17)
    @test !propose_max_ordered!(position, 16)
    @test propose_max_ordered!(position, 18)
    @test !propose_max_opaque!(position, 17)
    @test propose_max_opaque!(position, 19)

    close(position)
    @test isclosed(position)
    close(position)
    @test isclosed(position)
end

@testset "every concrete position and status ordering path" begin
    exercise_complete_position_contract(AtomicLongPosition(7, 0))
    exercise_complete_position_contract(
        UnsafeBufferPosition(zeros(UInt8, COUNTER_LENGTH), 0)
    )

    values = zeros(UInt8, COUNTER_LENGTH)
    status = UnsafeBufferStatusIndicator(values, 0)
    set_volatile!(status, 20)
    @test value_volatile(status) == 20
    set_release!(status, 21)
    @test value_acquire(status) == 21
    set_ordered!(status, 22)
    @test value_acquire(status) == 22
    set_opaque!(status, 23)
    @test value_opaque(status) == 23
end

@testset "allocation publication stress" begin
    record_count = 4_096
    metadata = zeros(UInt8, record_count * METADATA_LENGTH)
    values = zeros(UInt8, record_count * COUNTER_LENGTH)
    manager = CountersManager(metadata, values)
    reader = CountersReader(metadata, values)

    producer = Threads.@spawn begin
        for expected_id in 0:(record_count - 1)
            actual_id = allocate!(
                manager,
                "record-$expected_id";
                type_id = expected_id,
                key = key -> put_int64!(key, 0, expected_id),
            )
            actual_id == expected_id ||
                error("unexpected published counter ID $actual_id")
        end
    end

    consumer = Threads.@spawn begin
        for expected_id in 0:(record_count - 1)
            while counter_state(reader, expected_id) == RECORD_UNUSED
                yield()
            end
            counter_state(reader, expected_id) == RECORD_ALLOCATED ||
                error("counter $expected_id was not allocated")
            counter_type_id(reader, expected_id) == expected_id ||
                error("counter $expected_id type was not published")
            free_for_reuse_deadline(reader, expected_id) ==
            NOT_FREE_TO_REUSE ||
                error("counter $expected_id deadline was not published")
            get_int64(counter_key(reader, expected_id)) == expected_id ||
                error("counter $expected_id key was not published")
            counter_label(reader, expected_id) == "record-$expected_id" ||
                error("counter $expected_id label was not published")
        end
        return true
    end

    fetch(producer)
    @test fetch(consumer)
end

@testset "label publication stress" begin
    record_count = 1_024
    metadata = zeros(UInt8, record_count * METADATA_LENGTH)
    values = zeros(UInt8, record_count * COUNTER_LENGTH)
    manager = CountersManager(metadata, values)
    reader = CountersReader(metadata, values)
    for _ in 1:record_count
        allocate!(manager, "")
    end

    replacement_writer = Threads.@spawn begin
        for id in 0:(record_count - 1)
            set_counter_label!(manager, id, "published-$id")
        end
    end
    replacement_reader = Threads.@spawn begin
        for id in 0:(record_count - 1)
            current = counter_label(reader, id)
            while isempty(current)
                yield()
                current = counter_label(reader, id)
            end
            current == "published-$id" ||
                error("replacement label $id was partially published")
        end
        return true
    end
    fetch(replacement_writer)
    @test fetch(replacement_reader)

    append_writer = Threads.@spawn begin
        for id in 0:(record_count - 1)
            append_to_label!(manager, id, "-appended")
        end
    end
    append_reader = Threads.@spawn begin
        for id in 0:(record_count - 1)
            expected = "published-$id-appended"
            current = counter_label(reader, id)
            while current != expected
                current == "published-$id" ||
                    error("appended label $id was partially published")
                yield()
                current = counter_label(reader, id)
            end
        end
        return true
    end
    fetch(append_writer)
    @test fetch(append_reader)
end

@testset "contended concurrent-manager lifecycle" begin
    count = 64
    metadata = zeros(UInt8, count * METADATA_LENGTH)
    values = zeros(UInt8, count * COUNTER_LENGTH)
    manager = ConcurrentCountersManager(metadata, values)

    ids = Vector{Int}(undef, count)
    @sync for index in eachindex(ids)
        Threads.@spawn begin
            id = allocate!(manager, "counter-$index")
            set_counter_value!(manager, id, index)
            set_counter_registration_id!(manager, id, 1_000 + index)
            set_counter_owner_id!(manager, id, 2_000 + index)
            set_counter_reference_id!(manager, id, 3_000 + index)
            set_counter_label!(manager, id, "updated-$index")
            set_counter_key!(manager, id, UInt8[index])
            ids[index] = id
        end
    end
    @test sort(ids) == collect(0:(count - 1))

    @sync for id in ids
        Threads.@spawn free!(manager, id)
    end
    @test available(manager) == count

    reused = Vector{Int}(undef, count)
    @sync for index in eachindex(reused)
        Threads.@spawn reused[index] = allocate!(manager, "reused-$index")
    end
    @test sort(reused) == collect(0:(count - 1))
end

@testset "reader identity allocation contract" begin
    metadata = zeros(UInt8, METADATA_LENGTH)
    values = zeros(UInt8, COUNTER_LENGTH)
    manager = CountersManager(metadata, values)
    id = allocate!(manager, "identity")
    reader = CountersReader(metadata, values)

    counter_registration_id(reader, id)
    counter_owner_id(reader, id)
    counter_reference_id(reader, id)
    counter_state(reader, id)
    counter_type_id(reader, id)
    free_for_reuse_deadline(reader, id)

    @test @allocated(counter_registration_id(reader, id)) == 0
    @test @allocated(counter_owner_id(reader, id)) == 0
    @test @allocated(counter_reference_id(reader, id)) == 0
    @test @allocated(counter_state(reader, id)) == 0
    @test @allocated(counter_type_id(reader, id)) == 0
    @test @allocated(free_for_reuse_deadline(reader, id)) == 0
end
