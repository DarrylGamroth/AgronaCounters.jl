@testset "shared memory across Julia processes" begin
    metadata_length = METADATA_LENGTH
    values_length = COUNTER_LENGTH
    total_length = metadata_length + values_length

    mktemp() do path, io
        truncate(io, total_length)
        bytes = Mmap.mmap(io, Vector{UInt8}, total_length; shared = true)
        fill!(bytes, 0)
        metadata = @view bytes[1:metadata_length]
        values = @view bytes[(metadata_length + 1):total_length]

        manager = CountersManager(metadata, values)
        id = allocate!(manager, "mapped"; type_id = 71)
        counter = AtomicCounter(values, id)
        set_value!(counter, 41)
        Mmap.sync!(bytes)

        project = dirname(Base.active_project())
        child_script = """
        using AgronaCounters, Mmap
        io = open($(repr(path)), "r+")
        bytes = Mmap.mmap(io, Vector{UInt8}, $total_length; shared=true)
        metadata = @view bytes[1:$metadata_length]
        values = @view bytes[$(metadata_length + 1):$total_length]
        reader = CountersReader(metadata, values)
        @assert counter_state(reader, 0) == RECORD_ALLOCATED
        @assert counter_type_id(reader, 0) == 71
        @assert counter_label(reader, 0) == "mapped"
        counter = AtomicCounter(values, 0)
        @assert increment!(counter) == 41
        Mmap.sync!(bytes)
        close(io)
        """
        command = `$(Base.julia_cmd()) --startup-file=no --project=$project -e $child_script`
        run(command)

        @test value(counter) == 42
        # Release the mapping before mktemp removes the file (required on
        # Windows, where an active mapping prevents deletion).
        finalize(bytes)
    end
end
