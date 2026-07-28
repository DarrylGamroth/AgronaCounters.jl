# Verification configuration matrix

This matrix tracks behavior-changing configurations. A configured CI job is
marked pending until it produces evidence for an identified release
candidate.

| Area | Axis | Permutations | Evidence | Status | Notes |
| --- | --- | --- | --- | --- | --- |
| Runtime | Julia version | 1.10, current stable | CI test matrix | Pending candidate | Both pass locally on Linux x86-64 |
| Platform | Native host | Linux x86-64, Linux AArch64, macOS AArch64, Windows x86-64 | CI test matrix | Pending candidate | Native execution; no emulation claim |
| Storage | Backing vector | `Vector`, aligned `SubArray`, shared `Mmap` | layout, validation, mmap, interop tests | Covered locally | Resizing and premature unmapping are prohibited |
| Encoding | Label charset | UTF-8, US-ASCII | manager and release-hardening tests | Covered locally | Includes truncation and malformed replacement |
| Ownership | Registry manager | single-owner, process-local concurrent wrapper | manager and contention tests | Covered locally | No cross-process allocator |
| Value ordering | Counter operations | volatile/atomic, acquire/release, opaque, plain/weak | handle, wrapping, publication, concurrency tests | Covered locally | Single-writer restrictions remain normative |
| Handle kind | Value facade | atomic counter, local position, buffer position, status indicator | concrete operation matrix | Covered locally | Each applicable operation invoked directly |
| Interoperability | Producer/consumer | Julia→Java, Java→Julia | pinned Java CI procedure | Pending candidate | Includes lifecycle and Java atomic mutation |
