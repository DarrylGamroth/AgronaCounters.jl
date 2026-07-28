# Counter release evidence

## Baseline

- Normative contract: [`compatibility.md`](compatibility.md)
- Agrona Java: `d4a47c67258f85b39910c4999da346ead655b736`
- Aeron C cross-check: `e44cd27a3b357c27ad37f6107a957f46d95552ac`
- Candidate revision: uncommitted worktree
- Local environment: Julia 1.10.11 and 1.12.6, Linux x86-64

## Evidence state

The implementation has strong local behavioral evidence but the release gate
is partial. No release candidate exists yet, and the maintained native
platform matrix and Java interoperability job have not run for an identified
candidate revision.

Local evidence currently includes:

- 433 passing assertions on both Julia 1.10.11 and Julia 1.12.6;
- 96.65% local source-line coverage (548 of 567 executable lines);
- exact raw layout and field-offset assertions;
- an explicit map for all 44 tests in the pinned Agrona status suite;
- manager allocation, rollback, exhaustion, reclamation, cooldown, and reuse;
- complete atomic-counter operation families and multi-writer exact counts;
- position and status operations;
- warmed zero-allocation assertions;
- shared memory across independent Julia processes;
- bidirectional interoperability with the pinned Agrona Java revision,
  including lifecycle records, OpenJDK-compatible malformed UTF-8 decoding,
  and a Java atomic mutation;
- public docstrings for every exported binding; and
- Aqua package-quality checks.

The full test suite passed locally on 2026-07-28 with four Julia threads on
Julia 1.10.11 and 1.12.6. The interoperability procedure passed locally with
Julia 1.10.11, OpenJDK 21 compiling the fixture for Java 17, Linux x86-64, and
Agrona `d4a47c67258f85b39910c4999da346ead655b736`. This remains pre-candidate
evidence because the Julia worktree has no identified commit.

## Promotion rule

For a release candidate, record:

1. the exact Git revision;
2. the successful CI run URL;
3. Julia versions, OSes, and native architectures executed;
4. the pinned Agrona Java interoperability result;
5. coverage and Aqua results;
6. traceability-check result; and
7. any deviation or nonconformance.

Only then may the `COUNTERS-RELEASE` gate in
[`counter_traceability.toml`](counter_traceability.toml) become complete.
