# Agrona counter compatibility specification

Status: active

Agrona baseline: `d4a47c67258f85b39910c4999da346ead655b736`

Aeron C cross-check: `e44cd27a3b357c27ad37f6107a957f46d95552ac`

Applicable profile: Julia 1.10 or later on maintained Linux, macOS, and
Windows hosts with native aligned 64-bit atomic operations.

## Authority and scope

This document is the normative compatibility contract for
AgronaCounters.jl. Agrona Java's `org.agrona.concurrent.status` package is the
behavioral authority. Aeron C is an independent layout and native-ordering
cross-check. The package owns the two generic Agrona counter regions and their
operations; an embedding system owns its container file, component type IDs,
and component-specific key schemas.

Uppercase requirement terms use the meanings defined by BCP 14 (RFC 2119 and
RFC 8174). Lowercase forms are ordinary prose.

## Binary layout

### CTR-ABI-001 — Record sizes

AgronaCounters.jl MUST use 128-byte values records and 512-byte metadata records.

### CTR-ABI-002 — Values fields

AgronaCounters.jl MUST encode signed native-endian 64-bit value, registration ID, owner ID, and reference ID fields at values-record offsets 0, 8, 16, and 24.

### CTR-ABI-003 — Metadata fields

AgronaCounters.jl MUST encode signed native-endian state, type ID, reuse deadline, 112-byte key, label length, and at most 380 label bytes at metadata-record offsets 0, 4, 8, 16, 128, and 132.

### CTR-ABI-004 — Addressing

AgronaCounters.jl MUST expose zero-based counter IDs and zero-based public byte offsets while retaining Julia's one-based collection indexing.

### CTR-ABI-005 — Record states

AgronaCounters.jl MUST encode unused, allocated, and reclaimed metadata states as signed 32-bit values 0, 1, and -1.

Verification intent: inspect constants and raw bytes independently of reader
accessors; validate empty, single-record, multi-record, and maximum field
values against the pinned Java implementation.

## Buffer validation and access

### CTR-VALID-001 — Region validation

Reader and manager construction MUST reject non-contiguous, non-`UInt8`, non-unit-stride, misaligned, partial-record, or undersized metadata and values regions before atomic access.

### CTR-VALID-002 — Counter ID validation

Every direct reader, manager, counter, position, and status operation MUST reject negative or out-of-capacity counter IDs before memory access.

### CTR-VALID-003 — Published label validation

Every label read or append MUST reject a published encoded length outside `0:MAX_LABEL_LENGTH` before forming a byte view or copying bytes.

### CTR-MAP-001 — Backing storage lifetime

Every reader, manager, counter, position, and status handle MUST retain its backing byte vector for the handle lifetime and MUST document that attached storage cannot be resized or unmapped.

Verification intent: exercise empty, exact, partial, insufficient, deliberately
misaligned, malformed-label, negative-ID, and out-of-range cases using vectors,
views, and shared mappings.

## Reader semantics

### CTR-PUB-001 — Allocation publication

A manager MUST initialize type ID, key bytes, reuse deadline, encoded label bytes, and label length before release-storing `RECORD_ALLOCATED`.

### CTR-PUB-002 — Label publication

A manager MUST copy replacement or appended encoded label bytes before release-storing the new label length.

### CTR-PUB-003 — Dense enumeration

Enumeration and search MUST acquire-load record state, visit allocated records in increasing counter-ID order, skip reclaimed records, stop at the first unused record, and never scan beyond values-derived capacity.

### CTR-READ-001 — Value and identity reads

Reader value and registration-ID access MUST use Agrona volatile semantics; owner-ID and reference-ID access MUST preserve Agrona plain semantics.

### CTR-LABEL-001 — Label encoding

String label writes MUST support UTF-8 and US-ASCII, truncate encoded bytes at 380 bytes, and label reads MUST replace malformed or incomplete encoded input with U+FFFD.

Verification intent: check direct reads, first-match search, enumeration order,
first-unused termination, reclaimed-record skipping, malformed input, maximum
labels and keys, and concurrent release/acquire publication.

## Manager lifecycle

### CTR-LIFE-001 — Valid reclamation

A manager MUST reject reclamation of an invalid ID or a record not currently allocated.

### CTR-LIFE-002 — Reclaimed record state

Reclamation MUST release-store `RECORD_RECLAIMED`, clear all 112 key bytes, store the wrapping epoch-millisecond reuse deadline, and make the ID manager-local reusable.

### CTR-LIFE-003 — Reuse

Reuse MUST withhold a reclaimed ID until `now >= deadline` and MUST reset value, registration ID, owner ID, and reference ID to their Agrona defaults before publishing the replacement record.

### CTR-OWN-001 — Single manager ownership

Exactly one manager instance or process MUST own allocation and reclamation for a metadata and values region pair.

### CTR-OWN-002 — Concurrent manager

`ConcurrentCountersManager` MUST serialize every manager availability, allocation, reclamation, identity, key, and label mutation within one Julia process without locking counter value handles.

Verification intent: cover empty/full capacity, rollback, reuse ordering,
cooldown boundaries and wrapping deadlines, double/invalid free, key clearing,
identity resets, all mutation overloads, and contended manager calls.

## Counter, position, and status operations

### CTR-OPS-001 — Multi-writer operations

Unqualified atomic counter load, store, add, exchange, and compare-exchange operations MUST use sequentially consistent atomics, preserve signed wrapping arithmetic, and remain safe for multiple writers.

### CTR-OPS-002 — Single-writer operations

Release, ordered, opaque, plain, weak, and propose-max compound operations MUST preserve Agrona's single-writer load-then-store behavior and documented memory ordering.

### CTR-OPS-003 — Position and status families

Every concrete position and status type MUST expose and implement each applicable plain, volatile, acquire, release, ordered, and opaque operation with Agrona-equivalent return values and close behavior.

### CTR-API-001 — Complete status family

The public API MUST provide Julia counterparts for `CountersReader`, `CountersManager`, `ConcurrentCountersManager`, `AtomicCounter`, readable and writable positions, `AtomicLongPosition`, `UnsafeBufferPosition`, status reader and writer interfaces, and `UnsafeBufferStatusIndicator`.

### CTR-PERF-001 — Steady-state allocation

After compilation, repeated counter value operations, direct reader value and identity reads, position operations, and status operations MUST allocate zero Julia heap bytes unless caller-provided code allocates.

Verification intent: invoke every concrete operation family directly, exercise
wrapping boundaries, multi-writer exact counts, release/acquire publication,
idempotent close and manager disconnection, and warmed allocation probes.

## Interoperability and supported surfaces

### CTR-INTEROP-001 — Bidirectional Java interoperability

Maintained CI MUST use the pinned Agrona Java revision to read and mutate Julia-produced regions and MUST use Julia to read Java-produced regions containing layout, label, key, value, identity, lifecycle, and atomic-update evidence.

### CTR-PORT-001 — Runtime and platform matrix

Maintained CI MUST execute the complete Julia test suite on Julia 1.10 and current stable Julia across native Linux x86-64, Linux AArch64, macOS AArch64, and Windows x86-64 surfaces.

### CTR-QUALITY-001 — Release quality gate

A release candidate MUST pass tests, public-docstring coverage, Aqua, traceability validation, coverage generation, the benchmark smoke oracle, and bidirectional Java interoperability for the exact candidate revision.

Verification intent: retain the CI run URL and candidate revision in the
evidence record; do not infer AArch64, cross-process, or cross-language support
from a local x86-64 run.

## Claim limits

Compatibility covers the two Agrona counter regions on matching native-endian
systems with coherent mappings and compatible aligned atomics. It does not
define an Aeron CnC container, a cross-process allocator, application type IDs,
component key codecs, or deterministic diagnostic policy.

One manager must own allocation across all processes. The concurrent manager
coordinates Julia tasks only inside one process. Closed-loop microbenchmarks do
not establish fixed-arrival production latency or capacity.

The release compatibility gate remains partial until every requirement in
`docs/plans/counter_traceability.toml` has qualifying evidence for its claimed
surfaces and the exact release-candidate CI revision.
