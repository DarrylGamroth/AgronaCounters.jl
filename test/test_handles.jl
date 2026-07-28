@testset "AtomicCounter operations" begin
    # Agrona handles require only the eight-byte value itself to be present;
    # a complete 128-byte slot is a manager/reader concern.
    values = zeros(UInt8, sizeof(Int64))
    counter = AtomicCounter(values, 0)
    @test counter_id(counter) == 0
    @test value(counter) == 0
    @test value_plain(counter) == 0
    @test value_acquire(counter) == 0
    @test value_opaque(counter) == 0

    @test increment!(counter) == 0
    @test increment_release!(counter) == 1
    @test increment_ordered!(counter) == 2
    @test increment_opaque!(counter) == 3
    @test increment_plain!(counter) == 4
    @test value(counter) == 5

    @test decrement!(counter) == 5
    @test decrement_release!(counter) == 4
    @test decrement_ordered!(counter) == 3
    @test decrement_opaque!(counter) == 2
    @test decrement_plain!(counter) == 1
    @test value(counter) == 0

    set_value!(counter, 10)
    @test get_and_add!(counter, 3) == 10
    @test get_and_add_release!(counter, 4) == 13
    @test get_and_add_ordered!(counter, 5) == 17
    @test get_and_add_opaque!(counter, 6) == 22
    @test get_and_add_plain!(counter, 7) == 28
    @test value(counter) == 35

    @test get_and_set!(counter, 40) == 35
    @test compare_and_set!(counter, 40, 41)
    @test !compare_and_set!(counter, 40, 42)
    @test value(counter) == 41

    @test !propose_max!(counter, 40)
    @test propose_max!(counter, 50)
    @test !propose_max_release!(counter, 49)
    @test propose_max_ordered!(counter, 51)
    @test propose_max_opaque!(counter, 52)
    @test value(counter) == 52

    set_release!(counter, 60)
    @test value_acquire(counter) == 60
    set_ordered!(counter, 61)
    @test value_acquire(counter) == 61
    set_opaque!(counter, 62)
    @test value_opaque(counter) == 62
    set_plain!(counter, 63)
    @test value_plain(counter) == 63
    set_weak!(counter, 64)
    @test value_weak(counter) == 64
    @test value_plain(counter) == 64
    set_volatile!(counter, 65)
    @test value_volatile(counter) == 65

    @test isopen(counter)
    close(counter)
    @test isclosed(counter)
    close(counter)
end

@testset "owned counter lifecycle" begin
    metadata = zeros(UInt8, 2 * METADATA_LENGTH)
    values = zeros(UInt8, 2 * COUNTER_LENGTH)
    manager = CountersManager(metadata, values)

    counter = new_counter(
        manager,
        "owned";
        type_id = 7,
        key = key -> put_int64!(key, 0, 123),
    )
    @test label(counter) == "owned"
    @test get_int64(counter_key(manager, counter_id(counter))) == 123
    update_label!(counter, "updated")
    append_to_label!(counter, " label")
    @test label(counter) == "updated label"
    update_key!(counter, UInt8[9, 8, 7])
    @test counter_key(manager, counter_id(counter))[1:3] == UInt8[9, 8, 7]
    id = counter_id(counter)
    close(counter)
    @test counter_state(manager, id) == RECORD_RECLAIMED
    close(counter)

    detached = new_counter(manager, "detached")
    detached_id = counter_id(detached)
    disconnect_manager!(detached)
    @test label(detached) === nothing
    @test_throws ErrorException update_label!(detached, "no")
    @test_throws ErrorException update_key!(detached, UInt8[1])
    close(detached)
    @test counter_state(manager, detached_id) == RECORD_ALLOCATED
end

@testset "positions and status indicators" begin
    values = zeros(UInt8, 3 * COUNTER_LENGTH)
    position = UnsafeBufferPosition(values, 1)
    @test counter_id(position) == 1
    set_value!(position, 10)
    @test value(position) == 10
    @test !propose_max!(position, 5)
    @test propose_max!(position, 100)
    set_volatile!(position, 101)
    @test value_volatile(position) == 101
    set_release!(position, 102)
    @test value_acquire(position) == 102
    set_opaque!(position, 103)
    @test value_opaque(position) == 103
    close(position)
    @test isclosed(position)

    local_position = AtomicLongPosition(27, 5)
    @test counter_id(local_position) == 27
    @test value(local_position) == 5
    set_value!(local_position, 10)
    @test !propose_max!(local_position, 9)
    @test propose_max_release!(local_position, 11)
    @test propose_max_ordered!(local_position, 12)
    @test propose_max_opaque!(local_position, 13)
    @test value_volatile(local_position) == 13
    close(local_position)
    @test isclosed(local_position)

    status = UnsafeBufferStatusIndicator(values, 2)
    @test counter_id(status) == 2
    set_volatile!(status, typemin(Int64))
    @test value_volatile(status) == typemin(Int64)
    set_release!(status, 10)
    @test value_acquire(status) == 10
    set_ordered!(status, 11)
    @test value_acquire(status) == 11
    set_opaque!(status, 12)
    @test value_opaque(status) == 12
end
