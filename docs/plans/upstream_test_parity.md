# Pinned Agrona status-test parity

Baseline: Agrona `d4a47c67258f85b39910c4999da346ead655b736`

The pinned Java `org.agrona.concurrent.status` suite contains 44 test methods.
This map records the Julia verification location for every upstream case.
Julia tests may combine several upstream cases in one testset.

## CountersManagerTest

| Agrona Java test | Julia evidence |
| --- | --- |
| `shouldSupportEmptyManager` | `test/test_manager.jl` — manager construction |
| `shouldTruncateLongLabel` | `test/test_manager.jl` — labels, keys, and rollback |
| `shouldCopeWithExceptionKeyFunc` | `test/test_manager.jl` — labels, keys, and rollback |
| `shouldStoreLabels` | `test/test_layout_reader.jl` — reader enumeration |
| `shouldSetRegistrationId` | `test/test_layout_reader.jl` — identity fields |
| `shouldResetValueAndRegistrationIdIfReused` | `test/test_manager.jl` — reuse reset |
| `shouldSetOwnerId` | `test/test_layout_reader.jl` — identity fields |
| `shouldResetValueAndOwnerIdIfReused` | `test/test_manager.jl` — reuse reset |
| `shouldSetReferenceId` | `test/test_layout_reader.jl` — identity fields |
| `shouldResetValueAndReferenceIdIfReused` | `test/test_manager.jl` — reuse reset |
| `shouldFindByRegistrationId` | `test/test_layout_reader.jl` — search |
| `shouldFindByTypeIdAndRegistrationId` | `test/test_layout_reader.jl` — typed search |
| `shouldStoreMultipleLabels` | `test/test_layout_reader.jl` — ordered enumeration |
| `shouldFreeAndReuseCounters` | `test/test_manager.jl` — lifecycle |
| `shouldFreeAndNotReuseCountersThatHaveCooldown` | `test/test_manager.jl` — cooldown before deadline |
| `shouldFreeAndReuseCountersAfterCooldown` | `test/test_manager.jl` — cooldown at deadline |
| `shouldNotOverAllocateCounters` | `test/test_manager.jl` — exhaustion |
| `shouldMapAllocatedCounters` | `test/test_handles.jl` and `test/test_mmap.jl` |
| `shouldStoreMetaData` | `test/test_layout_reader.jl` — raw metadata |
| `shouldStoreRawData` | `test/test_manager.jl` — raw bytes |
| `shouldStoreAndLoadValue` | `test/test_layout_reader.jl` — value field |
| `shouldGetAndUpdateCounterLabel` | `test/test_handles.jl` — owned counter |
| `shouldGetAndUpdateCounterKeyUsingCallback` | `test/test_manager.jl` and `test/test_handles.jl` |
| `shouldGetAndUpdateCounterKey` | `test/test_manager.jl` and `test/test_handles.jl` |
| `shouldRejectOversizeKeys` | `test/test_manager.jl` — oversized replacement |
| `shouldAppendLabel` | `test/test_manager.jl` and `test/test_release_hardening.jl` |

## AtomicCounterTest and AtomicCountersTest

| Agrona Java test | Julia evidence |
| --- | --- |
| `canWrapDifferentKindsOfBuffers` | `test/test_handles.jl` and mapped-buffer tests |
| `testPlain` | `test/test_handles.jl` — plain family |
| `testVolatile` | `test/test_handles.jl` — atomic family |
| `testOpaque` | `test/test_handles.jl` — opaque family |
| `testReleaseAcquire` | `test/test_handles.jl` — release/acquire family |

## AtomicLongPositionTest

| Agrona Java test | Julia evidence |
| --- | --- |
| `testPlain` | `test/test_handles.jl` and complete concrete matrix |
| `testVolatile` | complete concrete matrix in `test/test_release_hardening.jl` |
| `testAcquireRelease` | complete concrete matrix in `test/test_release_hardening.jl` |
| `testOpaque` | complete concrete matrix in `test/test_release_hardening.jl` |

## UnsafeBufferPositionTest

| Agrona Java test | Julia evidence |
| --- | --- |
| `shouldWrapDirectBuffer` | `test/test_handles.jl` and `test/test_mmap.jl` |
| `testPlain` | complete concrete matrix in `test/test_release_hardening.jl` |
| `testVolatile` | complete concrete matrix in `test/test_release_hardening.jl` |
| `testAcquireRelease` | complete concrete matrix in `test/test_release_hardening.jl` |
| `testOpaque` | complete concrete matrix in `test/test_release_hardening.jl` |

## UnsafeBufferStatusIndicatorTest

| Agrona Java test | Julia evidence |
| --- | --- |
| `canWrapDifferentKindsOfBuffers` | `test/test_handles.jl` and validation tests |
| `testVolatile` | concrete status matrix in `test/test_release_hardening.jl` |
| `testReleaseAcquire` | concrete status matrix in `test/test_release_hardening.jl` |
| `testOpaque` | concrete status matrix in `test/test_release_hardening.jl` |

## Julia-specific evidence beyond upstream

Julia additionally verifies strict complete-region validation, malformed
published label lengths, OpenJDK-compatible malformed UTF-8 replacement,
excess-metadata traversal bounds, signed wrapping, 4,096-record allocation
publication, label publication, contended concurrent manager reuse, warmed
heap-allocation contracts, independent Julia-process shared mapping, complete
public docstrings, and bidirectional live Java interoperability.
