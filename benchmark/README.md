# AgronaCounters.jl benchmarks

Set up the isolated benchmark environment and run the suite from the repository
root:

```sh
julia --startup-file=no --project=benchmark benchmark/setup.jl
julia --startup-file=no --project=benchmark benchmark/runbenchmarks.jl
```

The setup records this checkout as the relative path `..`; benchmark-only
dependencies do not enter the package runtime or test environments.

BenchmarkTools measures warmed primitive instruction costs for reader loads,
counter loads and updates, positions, and status indicators. Statistics
computes exact percentiles from BenchmarkTools' retained raw samples outside
the timed operation. The report includes sample count, p50, p90, p99, p99.9,
maximum, memory, and allocation counts.

This is a closed-loop microbenchmark. It does not establish fixed-arrival-rate
latency, cross-process latency, contention behavior, or production capacity.

Capture raw per-sample latency and GC data for later comparison with:

```sh
julia --startup-file=no --project=benchmark \
    benchmark/runbenchmarks.jl --output=benchmark-samples.csv
```

Full runs default to 100,000 samples and one second per case. Override them
with `AGRONACOUNTERS_BENCHMARK_SAMPLES` and
`AGRONACOUNTERS_BENCHMARK_SECONDS`. Compare repeated runs only on the same
controlled host; the report records the source revision and dirty state,
runtime, project, CPU, OS/kernel, architecture, and Julia thread count.

CI runs `--smoke` only to verify the environment, correctness oracle, and
reporting path. It deliberately applies no latency threshold on shared
runners.
