# ele-props: property tests for Ele

Random programs and inputs for [Ele](../ele), checked with
[Plausible](https://github.com/leanprover-community/plausible) (Apache-2.0).
What is checked, and how to read it, is in
[Ele's README](../ele/README.md#property-tests-and-soaks-ele-props).

    lake exe ele-props                     # 500 inputs per property
    lake exe ele-props --seed 42           # repeat a run
    lake exe ele-props --soak 600          # ten minutes, new seeds, one process

`EleProps/Handlers.lean` runs programs on the real channels, files, clock and
meters, and five handlers that are broken on purpose. `EleProps/Web.lean` does
the same for `Http`, against a small server in the same process whose answers
are known, and which refuses, stalls and breaks off.

The random programs also run on real threads with a recorder on, and each trace
is replayed on the model ([Traces](../ele/README.md#traces-tying-real-runs-to-the-model-eletrace)).

It is a separate package so that Ele depends only on core Lean.
