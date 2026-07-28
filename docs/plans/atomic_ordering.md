# Atomic ordering review

Baseline: Agrona `d4a47c67258f85b39910c4999da346ead655b736`

Reviewed implementation: `src/layout.jl`, `src/reader.jl`, `src/manager.jl`,
and `src/handles.jl`.

## Ordering correspondence

| Agrona operation | Julia implementation | Ordering and ownership |
| --- | --- | --- |
| volatile value/state/length load | pointer `unsafe_load` | `:sequentially_consistent`, which includes acquire |
| volatile value store | pointer `unsafe_store!` | `:sequentially_consistent` |
| acquire load | pointer `unsafe_load` | `:acquire` |
| release/ordered store | pointer `unsafe_store!` | `:release` |
| opaque load/store | pointer atomic load/store | `:monotonic` |
| plain load/store | pointer `unsafe_load`/`unsafe_store!` | non-atomic; same-thread or externally synchronized only |
| volatile add | pointer `unsafe_modify!` | sequentially consistent atomic read-modify-write |
| volatile exchange | pointer `unsafe_swap!` | sequentially consistent atomic exchange |
| compare-and-set | pointer `unsafe_replace!` | sequentially consistent success and failure |
| release/opaque/plain compound update | load then store | intentionally single-writer and capable of losing multi-writer updates |

## Publication chains

Allocation writes type, deadline, key, label bytes, and label length before a
release store of `RECORD_ALLOCATED`. Enumeration and search load state
sequentially consistently before consuming the record.

Replacement and append copy label bytes before a release store of label
length. Label readers load length sequentially consistently before copying
the published prefix.

Reclamation release-stores `RECORD_RECLAIMED` before key clearing and deadline
storage. Readers skip reclaimed records. Reuse resets value and registration
with release stores and owner and reference with Agrona-compatible plain
stores before allocation publishes the replacement metadata.

## Platform assumptions and limits

- Every atomic address is validated to be at least eight-byte aligned.
- The supported profile requires native aligned 64-bit atomics and coherent
  shared mappings.
- Plain and single-writer compound operations are not multi-writer safe.
- One manager owns registry mutation; `ConcurrentCountersManager` supplies
  process-local serialization but no cross-process allocator lock.
- Native x86-64 evidence does not validate AArch64 ordering. The release gate
  therefore requires native Linux and macOS AArch64 execution.
