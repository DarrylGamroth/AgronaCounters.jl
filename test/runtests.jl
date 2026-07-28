using AgronaCounters
using Aqua
using Mmap
using Test

include("test_layout_reader.jl")
include("test_manager.jl")
include("test_handles.jl")
include("test_concurrency_allocations.jl")
include("test_mmap.jl")
include("test_public_api.jl")
include("test_release_hardening.jl")

@testset "package quality" begin
    Aqua.test_all(AgronaCounters)
end
