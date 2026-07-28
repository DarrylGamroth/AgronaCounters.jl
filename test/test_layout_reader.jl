@testset "Agrona layout and reader" begin
    @test CACHE_LINE_LENGTH == 64
    @test COUNTER_LENGTH == 128
    @test METADATA_LENGTH == 512
    @test KEY_OFFSET == 16
    @test MAX_KEY_LENGTH == 112
    @test LABEL_OFFSET == 128
    @test MAX_LABEL_LENGTH == 380
    @test REGISTRATION_ID_OFFSET == 8
    @test OWNER_ID_OFFSET == 16
    @test REFERENCE_ID_OFFSET == 24

    @test counter_offset(0) == 0
    @test counter_offset(3) == 384
    @test metadata_offset(0) == 0
    @test metadata_offset(3) == 1536

    metadata = zeros(UInt8, 3 * METADATA_LENGTH)
    values = zeros(UInt8, 3 * COUNTER_LENGTH)
    reader = CountersReader(metadata, values)
    @test max_counter_id(reader) == 2
    @test metadata_buffer(reader) === metadata
    @test values_buffer(reader) === values
    @test max_counter_id(CountersReader(UInt8[], UInt8[])) == -1

    @test_throws ArgumentError CountersReader(
        metadata, values; label_encoding = :utf16
    )
    @test_throws ArgumentError counter_value(reader, -1)
    @test_throws ArgumentError counter_value(reader, 3)

    manager = CountersManager(metadata, values)
    first_id = allocate!(
        manager,
        "alpha";
        type_id = 17,
        key = key -> put_int64!(key, 0, 0x1122334455667788),
    )
    second_id = allocate!(manager, "beta"; type_id = 23)
    set_counter_value!(manager, first_id, 101)
    set_counter_registration_id!(manager, first_id, 202)
    set_counter_owner_id!(manager, first_id, 303)
    set_counter_reference_id!(manager, first_id, 404)

    # Golden field offsets: these assertions inspect the raw native-endian
    # record independently of the reader accessors.
    @test get_int32(metadata, metadata_offset(first_id)) == RECORD_ALLOCATED
    @test get_int32(
        metadata, metadata_offset(first_id) + TYPE_ID_OFFSET
    ) == 17
    @test get_int64(
        metadata,
        metadata_offset(first_id) + FREE_FOR_REUSE_DEADLINE_OFFSET,
    ) == NOT_FREE_TO_REUSE
    @test get_int64(
        metadata, metadata_offset(first_id) + KEY_OFFSET
    ) == 0x1122334455667788
    @test get_int32(
        metadata, metadata_offset(first_id) + LABEL_OFFSET
    ) == 5
    label_start = metadata_offset(first_id) + LABEL_OFFSET + sizeof(Int32) + 1
    @test metadata[label_start:(label_start + 4)] == codeunits("alpha")

    @test get_int64(values, counter_offset(first_id)) == 101
    @test get_int64(
        values, counter_offset(first_id) + REGISTRATION_ID_OFFSET
    ) == 202
    @test get_int64(
        values, counter_offset(first_id) + OWNER_ID_OFFSET
    ) == 303
    @test get_int64(
        values, counter_offset(first_id) + REFERENCE_ID_OFFSET
    ) == 404

    @test counter_value(reader, first_id) == 101
    @test counter_registration_id(reader, first_id) == 202
    @test counter_owner_id(reader, first_id) == 303
    @test counter_reference_id(reader, first_id) == 404
    @test counter_state(reader, first_id) == RECORD_ALLOCATED
    @test counter_type_id(reader, first_id) == 17
    @test counter_label(reader, first_id) == "alpha"
    @test get_int64(counter_key(reader, first_id)) == 0x1122334455667788
    @test find_by_registration_id(reader, 202) == first_id
    @test find_by_registration_id(reader, 999) == NULL_COUNTER_ID
    @test find_by_type_id_and_registration_id(reader, 17, 202) == first_id
    @test find_by_type_id_and_registration_id(reader, 23, 202) ==
          NULL_COUNTER_ID

    labels = Tuple{Int,String}[]
    foreach_label(reader) do id, text
        push!(labels, (id, text))
    end
    @test labels == [(first_id, "alpha"), (second_id, "beta")]

    counters = Tuple{Int64,Int,String}[]
    foreach_counter(reader) do current_value, id, text
        push!(counters, (current_value, id, text))
    end
    @test counters == [(101, first_id, "alpha"), (0, second_id, "beta")]

    metadata_rows = Tuple{Int,Int32,Int64,String}[]
    foreach_metadata(reader) do id, type_id, key, text
        push!(metadata_rows, (id, type_id, get_int64(key), text))
    end
    @test metadata_rows == [
        (first_id, Int32(17), Int64(0x1122334455667788), "alpha"),
        (second_id, Int32(23), Int64(0), "beta"),
    ]
end
