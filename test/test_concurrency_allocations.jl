function exercise_hot_path(counter, position, status, reader)
    previous = increment_release!(counter)
    set_release!(position, previous)
    observed = value_acquire(position)
    set_opaque!(status, observed)
    return value_opaque(status) + counter_value(reader, counter_id(counter))
end

@testset "concurrent manager and atomic updates" begin
    count = 64
    metadata = zeros(UInt8, count * METADATA_LENGTH)
    values = zeros(UInt8, count * COUNTER_LENGTH)
    manager = ConcurrentCountersManager(metadata, values)

    allocated = Vector{Int}(undef, count)
    @sync for index in eachindex(allocated)
        Threads.@spawn begin
            allocated[index] = allocate!(manager, "counter-$index")
        end
    end
    @test sort(allocated) == collect(0:(count - 1))
    @test available(manager) == 0

    counter = AtomicCounter(values, allocated[1])
    set_value!(counter, 0)
    updates_per_task = 5_000
    task_count = 8
    @sync for _ in 1:task_count
        Threads.@spawn for _ in 1:updates_per_task
            increment!(counter)
        end
    end
    @test value(counter) == task_count * updates_per_task
end

@testset "steady-state allocation contract" begin
    metadata = zeros(UInt8, METADATA_LENGTH)
    values = zeros(UInt8, COUNTER_LENGTH)
    manager = CountersManager(metadata, values)
    id = allocate!(manager, "hot")
    reader = CountersReader(metadata, values)
    counter = AtomicCounter(values, id)
    position = UnsafeBufferPosition(values, id)
    status = UnsafeBufferStatusIndicator(values, id)

    exercise_hot_path(counter, position, status, reader)
    @test @allocated(
        exercise_hot_path(counter, position, status, reader)
    ) == 0
    @test @allocated(value(counter)) == 0
    @test @allocated(increment!(counter)) == 0
    @test @allocated(set_release!(position, 1)) == 0
    @test @allocated(value_acquire(position)) == 0
    @test @allocated(set_opaque!(status, 2)) == 0
    @test @allocated(value_opaque(status)) == 0
    @test @allocated(counter_value(reader, id)) == 0
end
