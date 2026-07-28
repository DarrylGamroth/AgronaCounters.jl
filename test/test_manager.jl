@testset "CountersManager lifecycle" begin
    counter_count = 4
    metadata = zeros(UInt8, counter_count * METADATA_LENGTH)
    values = zeros(UInt8, counter_count * COUNTER_LENGTH)
    manager = CountersManager(metadata, values; label_encoding = :ascii)

    @test capacity(manager) == counter_count
    @test available(manager) == counter_count
    ids = [
        allocate!(manager, "abc"),
        allocate!(manager, "def"),
        allocate!(manager, "ghi"),
    ]
    @test ids == [0, 1, 2]
    @test available(manager) == 1

    free!(manager, 1)
    @test counter_state(manager, 1) == RECORD_RECLAIMED
    @test all(iszero, counter_key(manager, 1))
    @test available(manager) == 2
    @test allocate!(manager, "reused") == 1
    @test counter_label(manager, 1) == "reused"

    @test allocate!(manager, "last") == 3
    @test_throws ErrorException allocate!(manager, "overflow")

    free!(manager, 1)
    @test_throws ErrorException free!(manager, 1)
end

@testset "reuse reset and cooldown" begin
    now_ms = Ref{Int64}(0)
    metadata = zeros(UInt8, 4 * METADATA_LENGTH)
    values = zeros(UInt8, 4 * COUNTER_LENGTH)
    manager = CountersManager(
        metadata,
        values;
        epoch_clock = () -> now_ms[],
        free_to_reuse_timeout_ms = 1_000,
    )

    first = allocate!(manager, "first")
    set_counter_value!(manager, first, 11)
    set_counter_registration_id!(manager, first, 22)
    set_counter_owner_id!(manager, first, 33)
    set_counter_reference_id!(manager, first, 44)
    set_counter_key!(manager, first, fill(UInt8(0xaa), 8))
    free!(manager, first)
    @test free_for_reuse_deadline(manager, first) == 1_000
    @test available(manager) == 3

    now_ms[] = 999
    second = allocate!(manager, "second")
    @test second == 1

    now_ms[] = 1_000
    reused = allocate!(manager, "third")
    @test reused == first
    @test counter_value(manager, reused) == DEFAULT_REGISTRATION_ID
    @test counter_registration_id(manager, reused) ==
          DEFAULT_REGISTRATION_ID
    @test counter_owner_id(manager, reused) == DEFAULT_OWNER_ID
    @test counter_reference_id(manager, reused) == DEFAULT_REFERENCE_ID
    @test all(iszero, counter_key(manager, reused))
end

@testset "labels, keys, and exception rollback" begin
    metadata = zeros(UInt8, 3 * METADATA_LENGTH)
    values = zeros(UInt8, 3 * COUNTER_LENGTH)
    manager = CountersManager(metadata, values)

    long_label = repeat("x", MAX_LABEL_LENGTH + 10)
    id = allocate!(manager, long_label)
    @test ncodeunits(counter_label(manager, id)) == MAX_LABEL_LENGTH

    # Agrona truncates encoded bytes, which can split the last UTF-8 scalar.
    # Its decoder replaces the incomplete sequence with U+FFFD.
    split_label = repeat("x", MAX_LABEL_LENGTH - 1) * "€"
    set_counter_label!(manager, id, split_label)
    @test counter_label(manager, id) ==
          repeat("x", MAX_LABEL_LENGTH - 1) * "�"

    update_label = "updated"
    set_counter_label!(manager, id, update_label)
    append_to_label!(manager, id, " label")
    @test counter_label(manager, id) == "updated label"

    set_counter_key!(manager, id, UInt8[1, 2, 3])
    @test collect(counter_key(manager, id)[1:3]) == UInt8[1, 2, 3]
    set_counter_key!(manager, id) do key
        put_int32!(key, 0, 99)
    end
    @test get_int32(counter_key(manager, id)) == 99
    @test_throws ArgumentError set_counter_key!(
        manager, id, zeros(UInt8, MAX_KEY_LENGTH + 1)
    )

    raw_label = collect(codeunits("raw label"))
    raw_key = collect(UInt8(1):UInt8(120))
    raw_id = allocate!(manager, raw_label; type_id = 88, key = raw_key)
    @test counter_label(manager, raw_id) == "raw label"
    @test counter_type_id(manager, raw_id) == 88
    @test collect(counter_key(manager, raw_id)) == raw_key[1:MAX_KEY_LENGTH]

    free!(manager, id)
    expected = ErrorException("key failure")
    caught = try
        allocate!(manager, "will fail"; key = _ -> throw(expected))
        nothing
    catch exception
        exception
    end
    @test caught === expected
    @test allocate!(manager, "after failure") == id

    ascii_metadata = zeros(UInt8, METADATA_LENGTH)
    ascii_values = zeros(UInt8, COUNTER_LENGTH)
    ascii_manager = CountersManager(
        ascii_metadata, ascii_values; label_encoding = :ascii
    )
    ascii_id = allocate!(ascii_manager, "AλB")
    @test counter_label(ascii_manager, ascii_id) == "A?B"

    ascii_metadata[
        LABEL_OFFSET + sizeof(Int32) + 1
    ] = 0xff
    put_int32!(ascii_metadata, LABEL_OFFSET, 1)
    @test counter_label(ascii_manager, ascii_id) == "�"
end

@testset "manager construction" begin
    @test_throws ArgumentError CountersManager(
        zeros(UInt8, METADATA_LENGTH - 1),
        zeros(UInt8, COUNTER_LENGTH),
    )

    empty_manager = CountersManager(UInt8[], UInt8[])
    @test max_counter_id(empty_manager) == -1
    @test capacity(empty_manager) == 0
    @test available(empty_manager) == 0
    @test_throws ErrorException allocate!(empty_manager, "none")
end
