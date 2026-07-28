# Compatibility and release plans

These documents control the compatibility claim and its promotion:

- [`compatibility.md`](compatibility.md) is the canonical normative counter
  specification and defines support and claim limits.
- [`counter_traceability.toml`](counter_traceability.toml) maps every
  requirement to implementation, verification, evidence state, surfaces, and
  the release gate.
- [`counter_evidence.md`](counter_evidence.md) records candidate-specific
  results and residual gaps.
- [`configuration_matrix.md`](configuration_matrix.md) maps behavior-changing
  Julia, platform, storage, encoding, ownership, and ordering permutations to
  maintained tests.
- [`atomic_ordering.md`](atomic_ordering.md) records the source-level mapping
  from Agrona memory semantics to Julia pointer atomics and ownership rules.
- [`upstream_test_parity.md`](upstream_test_parity.md) maps all 44 tests in the
  pinned Agrona Java status suite to maintained Julia evidence.

The [usage guide](../usage.md) is descriptive user documentation. It does not
override the normative compatibility specification.
