# λ-RLM cassettes

Recorded model calls for `ele-rlm`, one JSON line per call (`EleAi.Cassette`).
CI replays every `*.jsonl` here with no provider, key or network, and fails if
the needle is not found or the run makes more model calls than λ-RLM's bound
allows.

- `fake-model-search.jsonl`: the default run (1,200 lines, 20,000-token
  window) against `EleRlm/fake-model.js`.
- `gemini-3.5-flash-lite.jsonl`: a live run against Gemini 3.5 Flash-Lite
  (Dec 16 2026): the needle found in 6 calls, λ-RLM's tight count.
- `gemini-3.5-flash-lite-jev.jsonl`: the same with Jev (`jev-1.14.0`) detecting
  the task (Dec 20 2026), 5 calls. Jev's answer is not on a cassette, so CI
  replays every `*-jev.jsonl` with `RLM_TASK=search`.

To add a live session, record it with the default settings and commit the
file here:

    ELE_CASSETTE_RECORD=EleRlm/cassettes/<provider>-<model>.jsonl lake exe ele-rlm

A cassette keeps each completion in full but only a short preview of each
request (message count, tool names, the first 160 characters of the last user
message). Look it over before committing it.
