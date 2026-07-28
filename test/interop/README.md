# Agrona Java interoperability

The maintained acceptance procedure tests both directions against Agrona Java
commit `d4a47c67258f85b39910c4999da346ead655b736`:

1. Julia creates allocated, maximum-size, reused, reclaimed, and unused
   records. Agrona Java validates every field and atomically increments the
   first value; Julia validates the mutation.
2. Agrona Java creates the equivalent lifecycle records and Julia validates
   layout, state, label, key, value, identity, reset, and deadline fields.

Run with a checkout at the exact pinned revision:

```sh
python3 scripts/run_java_interop.py \
    --agrona-root ../agrona \
    --julia julia
```

The normal Julia unit suite has no Java or network dependency. CI checks out
the pinned Agrona revision and runs this procedure as a required release gate.
