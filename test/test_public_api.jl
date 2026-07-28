@testset "public API documentation" begin
    documented_bindings = Set(
        binding.var for binding in keys(Base.Docs.meta(AgronaCounters))
    )
    for public_name in names(AgronaCounters)
        @test public_name in documented_bindings
    end
end

@testset "public type hierarchy and constants" begin
    @test CountersManager <: AbstractCountersManager
    @test ConcurrentCountersManager <: AbstractCountersManager
    @test Position <: ReadablePosition
    @test AtomicLongPosition <: Position
    @test UnsafeBufferPosition <: Position
    @test StatusIndicator <: StatusIndicatorReader
    @test UnsafeBufferStatusIndicator <: StatusIndicator

    @test DEFAULT_TYPE_ID == 0
    @test FULL_LABEL_LENGTH == 384
    @test RECORD_UNUSED == 0
    @test RECORD_ALLOCATED == 1
    @test RECORD_RECLAIMED == -1
    @test NOT_FREE_TO_REUSE == typemax(Int64)
end

@testset "manager public forwarding variants" begin
    metadata = zeros(UInt8, 3 * METADATA_LENGTH)
    values = zeros(UInt8, 3 * COUNTER_LENGTH)
    manager = ConcurrentCountersManager(metadata, values)

    counter = new_counter(
        manager,
        collect(codeunits("raw"));
        type_id = 42,
        key = UInt8[1, 2, 3],
    )
    id = counter_id(counter)
    @test id == 0
    @test metadata_buffer(manager) === metadata
    @test values_buffer(manager) === values
    @test max_counter_id(manager) == 2
    @test capacity(manager) == 3
    @test available(manager) == 2

    set_counter_value!(manager, id, 10)
    set_counter_registration_id!(manager, id, 20)
    set_counter_owner_id!(manager, id, 30)
    set_counter_reference_id!(manager, id, 40)
    set_counter_label!(manager, id, "forwarded")
    append_to_label!(manager, id, " label")
    set_counter_key!(manager, id) do key
        put_int32!(key, 0, 50)
    end

    @test counter_value(manager, id) == 10
    @test counter_registration_id(manager, id) == 20
    @test counter_owner_id(manager, id) == 30
    @test counter_reference_id(manager, id) == 40
    @test counter_state(manager, id) == RECORD_ALLOCATED
    @test counter_type_id(manager, id) == 42
    @test counter_label(manager, id) == "forwarded label"
    @test get_int32(counter_key(manager, id)) == 50
    @test free_for_reuse_deadline(manager, id) == NOT_FREE_TO_REUSE
    @test find_by_registration_id(manager, 20) == id
    @test find_by_type_id_and_registration_id(manager, 42, 20) == id

    labels = Pair{Int,String}[]
    foreach_label(manager) do counter_id, text
        push!(labels, counter_id => text)
    end
    @test labels == [id => "forwarded label"]

    counters = Tuple{Int64,Int,String}[]
    foreach_counter(manager) do current_value, counter_id, text
        push!(counters, (current_value, counter_id, text))
    end
    @test counters == [(10, id, "forwarded label")]

    rows = Tuple{Int,Int32,Int32,String}[]
    foreach_metadata(manager) do counter_id, type_id, key, text
        push!(rows, (counter_id, type_id, get_int32(key), text))
    end
    @test rows == [(id, Int32(42), Int32(50), "forwarded label")]

    close(counter)
    @test counter_state(manager, id) == RECORD_RECLAIMED
end

@testset "buffer alignment validation" begin
    storage = zeros(UInt8, COUNTER_LENGTH + 1)
    misaligned = @view storage[2:end]
    @test_throws ArgumentError AtomicCounter(misaligned, 0)
    @test_throws ArgumentError CountersReader(
        zeros(UInt8, METADATA_LENGTH), misaligned
    )
end
