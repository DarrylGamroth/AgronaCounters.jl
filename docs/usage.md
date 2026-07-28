# Using AgronaCounters.jl

AgronaCounters.jl provides the two Agrona-compatible counter regions and the
operations over them. Your application owns the enclosing file or memory
container, chooses counter type IDs, and defines the contents of each
112-byte key.

## Installation

After the package is registered, install it from the Julia package prompt:

```julia
pkg> add AgronaCounters
```

For a source checkout, use a development dependency:

```julia
using Pkg
Pkg.develop(path="/path/to/AgronaCounters.jl")
```

The package supports Julia 1.10 and later and has no runtime dependencies.

## Create a counter registry

A registry has a 512-byte metadata record and a 128-byte values record for
each counter:

```julia
using AgronaCounters

counter_count = 1_024
metadata = zeros(UInt8, counter_count * METADATA_LENGTH)
values = zeros(UInt8, counter_count * COUNTER_LENGTH)

manager = CountersManager(metadata, values)
```

The buffers must be contiguous, fixed-size `AbstractVector{UInt8}` instances
with an eight-byte-aligned starting address. Use the same counter count for
both regions. `CountersReader` and all handles retain their backing buffers,
but you must not resize or unmap a buffer while it is attached.

Exactly one `CountersManager` owns allocation, reclamation, labels, keys, and
identity-field mutation for a region pair. Create that manager once for the
lifetime of a newly initialized registry. A new manager does not reconstruct
allocation state from an existing active registry.

If several tasks or threads in the owning Julia process can mutate the
registry, wrap it:

```julia
manager = ConcurrentCountersManager(metadata, values)
```

`ConcurrentCountersManager` serializes manager operations inside one Julia
process. It is not a cross-process allocator lock.

## Allocate and update counters

`new_counter` allocates a record and returns an `AtomicCounter` that owns the
record through its manager:

```julia
owned_counter = new_counter(
    manager,
    "control-loop cycles";
    type_id=1_001,
    key=key -> begin
        put_int32!(key, 0, 7)
        put_int64!(key, 8, 42)
    end,
)

set_value!(owned_counter, 0)
previous = increment!(owned_counter)
current = value(owned_counter)
```

Counter IDs and key byte offsets are zero-based to match Agrona. Julia
collection indices remain one-based. A key callback receives a bounded,
writable 112-byte view; `put_int32!`, `put_int64!`, `get_int32`, and
`get_int64` accept zero-based byte offsets.

The manager-level interface is useful when you do not want an owning handle:

```julia
id = allocate!(
    manager,
    "temperature samples";
    type_id=1_002,
    key=UInt8[0x01, 0x02],
)

set_counter_value!(manager, id, 10)
set_counter_registration_id!(manager, id, 4_001)
set_counter_owner_id!(manager, id, 17)
set_counter_reference_id!(manager, id, 23)
set_counter_label!(manager, id, "accepted temperature samples")
append_to_label!(manager, id, " / channel A")

set_counter_key!(manager, id) do key
    put_int32!(key, 0, 9)
end
```

Type IDs and the structure of key bytes are application-specific. Labels are
limited to 380 encoded bytes and keys to 112 bytes. UTF-8 is the default label
encoding; pass `label_encoding=:ascii` to both manager and readers when
interoperating with an Agrona registry configured for US-ASCII.

## Read and discover counters

Readers are non-owning and may be created in any process that can access the
regions:

```julia
reader = CountersReader(metadata, values)

foreach_counter(reader) do current_value, counter_id, current_label
    println("$counter_id $current_label = $current_value")
end
```

Choose the enumeration callback that matches the required data:

```julia
foreach_label(reader) do counter_id, current_label
    # ID and label
end

foreach_metadata(reader) do counter_id, type_id, key, current_label
    component_id = get_int32(key, 0)
    # ID, type, zero-copy key view, and label
end
```

Identity fields can provide stable discovery without depending on allocation
order:

```julia
id = find_by_registration_id(reader, 4_001)
id == NULL_COUNTER_ID && error("counter not found")

typed_id = find_by_type_id_and_registration_id(reader, 1_002, 4_001)
```

Direct accessors include `counter_value`, `counter_state`,
`counter_type_id`, `counter_registration_id`, `counter_owner_id`,
`counter_reference_id`, `counter_label`, and `counter_key`.

To perform repeated value operations without label or metadata work, attach a
non-owning handle:

```julia
attached_counter = AtomicCounter(values, id)
position = UnsafeBufferPosition(values, id)
status = UnsafeBufferStatusIndicator(values, id)
```

Closing a non-owning handle does not reclaim its record.

## Select memory ordering

Use the operation family that matches the ownership of the value:

| Situation | Write | Read | Multi-writer safe |
| --- | --- | --- | --- |
| Multiple writers update one counter | `increment!`, `decrement!`, `get_and_add!`, `get_and_set!`, `compare_and_set!` | `value` or `value_volatile` | Yes |
| One writer publishes to readers | `set_release!`, `increment_release!`, `get_and_add_release!` | `value_acquire` | Compound updates: no |
| One writer needs only atomic relaxed observation | `set_opaque!`, `increment_opaque!` | `value_opaque` | Compound updates: no |
| Same thread or external synchronization | `set_plain!`, `increment_plain!` | `value_plain` | No |

The release, opaque, and plain increment/add functions perform a load followed
by a store. They can lose updates when called by multiple writers. Use the
unqualified atomic read-modify-write operations for shared multi-writer
counters.

`UnsafeBufferPosition` is intended for position-style single-writer
publication. `AtomicLongPosition` provides the same position interface over
process-local storage. `UnsafeBufferStatusIndicator` is a non-owning shared
status facade.

## Reclaim and reuse records

Closing a counter returned by `new_counter` reclaims its record:

```julia
close(owned_counter)
@assert isclosed(owned_counter)
```

An ID returned directly by `allocate!` must be reclaimed explicitly:

```julia
free!(manager, id)
```

Set a reuse delay when readers may retain an ID briefly after reclamation:

```julia
manager = CountersManager(
    metadata,
    values;
    free_to_reuse_timeout_ms=5_000,
)
```

Reclaimed records become eligible for manager-controlled reuse at their
deadline. Reuse resets the value and identity fields before publishing the
new allocation. Accessing a record after it has been freed is an application
lifetime error.

Use `disconnect_manager!(owned_counter)` only when transferring responsibility
for the allocation elsewhere; afterwards, closing that handle will not
reclaim the record and its manager-dependent label/key update methods are
unavailable.

## Use memory-mapped regions

The package intentionally does not define a container header. The following
example stores metadata first and values second in a standalone file:

```julia
using AgronaCounters
using Mmap

counter_count = 1_024
metadata_bytes = counter_count * METADATA_LENGTH
values_bytes = counter_count * COUNTER_LENGTH
total_bytes = metadata_bytes + values_bytes

io = open("diagnostics.dat", "w+")
truncate(io, total_bytes)
mapped = Mmap.mmap(io, Vector{UInt8}, total_bytes; shared=true)

metadata = @view mapped[1:metadata_bytes]
values = @view mapped[(metadata_bytes + 1):total_bytes]
manager = CountersManager(metadata, values)
```

Another process can map the same byte ranges and construct a
`CountersReader`. All processes must agree on the exact region offsets,
capacities, label encoding, and native byte order. They must also run on
hardware with compatible aligned 64-bit atomic operations and coherent shared
mappings.

Atomic visibility between processes does not require `Mmap.sync!`.
`Mmap.sync!` is relevant when you need dirty pages flushed toward durable
storage.

For an Aeron CnC file or another existing container, obtain the metadata and
values offsets from that container's authoritative layout and pass aligned
views of those exact regions to `CountersReader`. AgronaCounters.jl does not
parse Aeron CnC headers or assign Aeron component-specific counter type IDs.

## Operational checklist

Before sharing a registry:

- define and version the container offsets, capacity, byte order, type IDs,
  key schemas, and label encoding;
- give registry mutation to exactly one manager owner;
- communicate counter identity through type/key/registration fields instead
  of assuming a fixed allocation order;
- choose atomic operations from the actual writer-ownership model;
- keep mappings and buffers alive and fixed-size for all attached handles;
- bound diagnostic enumeration outside the latency-critical control path; and
- treat labels and keys as diagnostics metadata, not synchronization payloads.

The normative compatibility limits and memory-order details are maintained in
the [release plans](plans/README.md).
