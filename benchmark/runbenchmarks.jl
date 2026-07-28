# Copyright 2026 Darryl Gamroth
# SPDX-License-Identifier: Apache-2.0

using AgronaCounters
using BenchmarkTools
using Statistics

include("environment.jl")

const SMOKE_TEST = "--smoke" in ARGS

function output_path()
    prefix = "--output="
    for argument in ARGS
        startswith(argument, prefix) &&
            return argument[(ncodeunits(prefix) + 1):end]
    end
    return nothing
end

function percentile_ns(trial::BenchmarkTools.Trial, percentile::Float64)
    return quantile(trial.times, percentile / 100)
end

function print_trial_summary(name::AbstractString, trial::BenchmarkTools.Trial)
    println(
        rpad(name, 34),
        " samples=", length(trial.times),
        " p50=", round(percentile_ns(trial, 50.0); digits = 1),
        "ns p90=", round(percentile_ns(trial, 90.0); digits = 1),
        "ns p99=", round(percentile_ns(trial, 99.0); digits = 1),
        "ns p99.9=", round(percentile_ns(trial, 99.9); digits = 1),
        "ns max=", round(maximum(trial.times); digits = 1),
        "ns memory=", trial.memory,
        "B allocs=", trial.allocs,
    )
    return nothing
end

function write_raw_samples(path::AbstractString, results)
    open(path, "w") do io
        println(io, "operation,sample,latency_ns,gc_ns")
        for name in sort!(collect(keys(results)))
            trial = results[name]
            for sample in eachindex(trial.times)
                println(
                    io,
                    name,
                    ",",
                    sample,
                    ",",
                    trial.times[sample],
                    ",",
                    trial.gctimes[sample],
                )
            end
        end
    end
    return nothing
end

function construct_suite()
    metadata = zeros(UInt8, 4 * METADATA_LENGTH)
    values = zeros(UInt8, 4 * COUNTER_LENGTH)
    manager = CountersManager(metadata, values)
    counter_id_value = allocate!(manager, "atomic counter")
    position_id = allocate!(manager, "position")
    status_id = allocate!(manager, "status")

    reader = CountersReader(metadata, values)
    counter = AtomicCounter(values, counter_id_value)
    position = UnsafeBufferPosition(values, position_id)
    status = UnsafeBufferStatusIndicator(values, status_id)

    # Correctness oracle before timing.
    set_value!(counter, 0)
    increment!(counter) == 0 ||
        error("atomic increment returned the wrong previous value")
    value(counter) == 1 || error("atomic increment stored the wrong value")
    set_value!(counter, 0)
    set_release!(position, 11)
    value_acquire(position) == 11 ||
        error("release/acquire position publication failed")
    set_opaque!(status, 12)
    value_opaque(status) == 12 || error("opaque status access failed")

    # Compile each timed path before BenchmarkTools samples it.
    counter_value(reader, counter_id_value)
    value(counter)
    value_acquire(counter)
    value_opaque(counter)
    value_plain(counter)
    increment!(counter)
    increment_release!(counter)
    get_and_add!(counter, 1)
    value_acquire(position)
    set_release!(position, 11)
    value_opaque(status)
    set_opaque!(status, 12)

    suite = BenchmarkGroup()
    suite["reader counter_value"] =
        @benchmarkable counter_value($reader, $counter_id_value) evals = 1
    suite["counter volatile read"] =
        @benchmarkable value($counter) evals = 1
    suite["counter acquire read"] =
        @benchmarkable value_acquire($counter) evals = 1
    suite["counter opaque read"] =
        @benchmarkable value_opaque($counter) evals = 1
    suite["counter plain read"] =
        @benchmarkable value_plain($counter) evals = 1
    suite["counter atomic increment"] =
        @benchmarkable increment!($counter) evals = 1
    suite["counter release increment"] =
        @benchmarkable increment_release!($counter) evals = 1
    suite["counter atomic get-and-add"] =
        @benchmarkable get_and_add!($counter, 1) evals = 1
    suite["position acquire read"] =
        @benchmarkable value_acquire($position) evals = 1
    suite["position release write"] =
        @benchmarkable set_release!($position, 11) evals = 1
    suite["status opaque read"] =
        @benchmarkable value_opaque($status) evals = 1
    suite["status opaque write"] =
        @benchmarkable set_opaque!($status, 12) evals = 1

    return suite
end

println("AgronaCounters.jl closed-loop primitive benchmarks")
println(
    "These measure warmed in-process operation cost. They do not establish ",
    "fixed-rate latency, cross-process latency, or production capacity.",
)
print_benchmark_environment()
println("Mode: ", SMOKE_TEST ? "CI smoke test" : "measurement")

suite = construct_suite()
sample_count =
    SMOKE_TEST ? 10 :
    parse(Int, get(ENV, "AGRONACOUNTERS_BENCHMARK_SAMPLES", "100000"))
seconds_per_case =
    SMOKE_TEST ? 0.02 :
    parse(
        Float64,
        get(ENV, "AGRONACOUNTERS_BENCHMARK_SECONDS", "1.0"),
    )
sample_count > 0 ||
    throw(ArgumentError("AGRONACOUNTERS_BENCHMARK_SAMPLES must be positive"))
seconds_per_case > 0 ||
    throw(ArgumentError("AGRONACOUNTERS_BENCHMARK_SECONDS must be positive"))

results = run(
    suite;
    samples = sample_count,
    seconds = seconds_per_case,
    verbose = false,
)
for name in sort!(collect(keys(results)))
    print_trial_summary(name, results[name])
end

raw_output = output_path()
if raw_output !== nothing
    write_raw_samples(raw_output, results)
    println("Raw samples: ", abspath(raw_output))
end
