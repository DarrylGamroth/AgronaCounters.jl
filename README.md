# AgronaCounters.jl

[![CI](https://github.com/DarrylGamroth/AgronaCounters.jl/actions/workflows/ci.yml/badge.svg)](https://github.com/DarrylGamroth/AgronaCounters.jl/actions/workflows/ci.yml)
[![codecov](https://codecov.io/gh/DarrylGamroth/AgronaCounters.jl/branch/main/graph/badge.svg)](https://codecov.io/gh/DarrylGamroth/AgronaCounters.jl)
[![Julia 1.10+](https://img.shields.io/badge/Julia-1.10%2B-9558B2.svg?logo=julia)](https://julialang.org)
[![License](https://img.shields.io/badge/license-Apache%202.0-blue.svg)](LICENSE)

AgronaCounters.jl is a pure Julia implementation of Agrona's shared-memory
counter system. It targets exact compatibility with the binary records,
lifecycle rules, and atomic memory-order semantics used by Aeron while
presenting an idiomatic Julia API. There are no runtime dependencies.

The package is pre-release. Compatibility promotion is governed by the
[counter specification](docs/plans/compatibility.md) and its
[release traceability gate](docs/plans/counter_traceability.toml); configured
CI is not itself release evidence until it passes for an identified candidate
revision.

The package implements the generic counter substrate. It deliberately does not
invent a container header, type IDs, or key schemas: Aeron's CnC file is one
container for these buffers, and an application can define another. This keeps
component-specific diagnostics separate from the stable Agrona wire format.

## Quick start

```julia
using AgronaCounters

counter_count = 1_024
metadata = zeros(UInt8, counter_count * METADATA_LENGTH)
values = zeros(UInt8, counter_count * COUNTER_LENGTH)

# Exactly one allocator owns a buffer pair.
manager = CountersManager(metadata, values)

counter = new_counter(
    manager,
    "control-loop cycles";
    type_id=1001,
    key=key -> begin
        put_int32!(key, 0, 7)   # Component-specific, zero-based key offset.
        put_int64!(key, 8, 42)
    end,
)

# Single-writer publication, observed by any number of readers.
increment_release!(counter)

reader = CountersReader(metadata, values)
foreach_counter(reader) do current_value, counter_id, label
    println("$counter_id $label = $current_value")
end

close(counter) # Reclaims the record because new_counter attached its manager.
```

Counter IDs and byte offsets are zero-based, matching Agrona. Julia collection
indices remain one-based.

See the [usage guide](docs/usage.md) for manager ownership, discovery,
memory-order selection, lifecycle, and mapped-file integration.

## Memory-mapped use

The core accepts contiguous `AbstractVector{UInt8}` buffers, including
`Mmap.mmap` results and aligned views into a larger mapped container:

```julia
using AgronaCounters, Mmap

counter_count = 1_024
metadata_length = counter_count * METADATA_LENGTH
values_length = counter_count * COUNTER_LENGTH

io = open("diagnostics.dat", "w+")
truncate(io, metadata_length + values_length)
mapped = Mmap.mmap(
    io,
    Vector{UInt8},
    metadata_length + values_length;
    shared=true,
)

metadata = @view mapped[1:metadata_length]
values = @view mapped[(metadata_length + 1):end]
manager = CountersManager(metadata, values)
```

Every reader and handle retains its buffer, preventing the mapping from being
garbage-collected while in use. Do not resize or unmap an attached buffer.
Cross-process value readers/writers are supported on coherent shared mappings.
There must still be only one manager for a buffer pair across all processes;
`ConcurrentCountersManager` serializes manager calls only within one Julia
process.

## Record format

Each values record is 128 bytes:

| Byte offset | Size | Field |
|---:|---:|---|
| 0 | 8 | counter value |
| 8 | 8 | registration ID |
| 16 | 8 | owner ID |
| 24 | 8 | reference ID |
| 32 | 96 | cache-line padding |

Each metadata record is 512 bytes:

| Byte offset | Size | Field |
|---:|---:|---|
| 0 | 4 | state: unused `0`, allocated `1`, reclaimed `-1` |
| 4 | 4 | type ID |
| 8 | 8 | free-for-reuse deadline in epoch milliseconds |
| 16 | 112 | component-specific key |
| 128 | 4 | encoded label length |
| 132 | 380 | encoded label bytes |

Integers use native byte order, as Agrona does. Processes sharing a file must
therefore use the same byte order and compatible atomic hardware. Buffer starts
are checked for eight-byte alignment.

Labels default to UTF-8 and can use `label_encoding=:ascii`. Encoding truncates
to 380 bytes exactly as Agrona does; decoding replaces malformed or incomplete
input with U+FFFD.

## Memory-order choices

The unqualified atomic counter operations (`increment!`, `decrement!`,
`get_and_add!`, `get_and_set!`, `compare_and_set!`, `value`, and `set_value!`)
use sequentially consistent atomics and support multiple writers.

The lower-cost variants preserve Agrona's intended contracts:

| Suffix | Julia ordering | Intended ownership |
|---|---|---|
| `_release!` / `_acquire` | release store / acquire load | one writer, many readers |
| `_opaque!` / `_opaque` | monotonic atomic access | one writer, relaxed observation |
| `_plain!` / `_plain` | non-atomic access | same thread |

Release, opaque, and plain increment/add operations perform a non-atomic
read-modify-write and can lose updates with multiple writers. This is
intentional Agrona behavior.

All repeated value/position/status reads and writes are allocation-free after
compilation. Allocation, label decoding, key callbacks, and enumeration are
control/diagnostic paths and are not covered by that contract.

## Benchmarks

An isolated [benchmark environment](benchmark/README.md) measures warmed
reader, counter, position, and status primitives and can preserve raw
per-sample latency data. CI runs only its correctness-oriented smoke mode and
does not enforce latency thresholds on shared runners.

## Verification

The maintained release checks include:

- Julia 1.10 and current stable on Linux x86-64, Linux AArch64, macOS
  AArch64, and Windows x86-64;
- strict region, lifecycle, malformed-input, publication, concurrency, and
  zero-allocation tests;
- public docstring coverage and Aqua;
- bidirectional interoperability with pinned Agrona Java;
- Codecov reporting, traceability validation, and a benchmark smoke oracle.

See the [evidence record](docs/plans/counter_evidence.md) for the exact
distinction between local evidence, pending CI surfaces, and a releasable
candidate.

## API correspondence

| Agrona Java type | Julia type |
|---|---|
| `CountersReader` | `CountersReader` |
| `CountersManager` | `CountersManager` |
| `ConcurrentCountersManager` | `ConcurrentCountersManager` |
| `AtomicCounter` | `AtomicCounter` |
| `ReadablePosition` / `Position` | `ReadablePosition` / `Position` |
| `AtomicLongPosition` | `AtomicLongPosition` |
| `UnsafeBufferPosition` | `UnsafeBufferPosition` |
| `StatusIndicatorReader` / `StatusIndicator` | `StatusIndicatorReader` / `StatusIndicator` |
| `UnsafeBufferStatusIndicator` | `UnsafeBufferStatusIndicator` |

Java camel-case operations become snake-case Julia functions, and mutating
operations end in `!`. For example, `getAndAddRelease` is
`get_and_add_release!`, `proposeMaxOpaque` is `propose_max_opaque!`, and
`findByTypeIdAndRegistrationId` is
`find_by_type_id_and_registration_id`.

See [the compatibility contract](docs/plans/compatibility.md) for the
normative requirements and verification map.

## License

AgronaCounters.jl is licensed under the Apache License, Version 2.0. The design
and implementation are adapted from
[Agrona](https://github.com/aeron-io/agrona), copyright Real Logic Limited.
See [LICENSE](LICENSE) and [NOTICE](NOTICE).
