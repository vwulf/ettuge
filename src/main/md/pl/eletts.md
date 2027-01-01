# EleTts: a Podcast Voiced from Lean

*Jan 1, 2027 · Vishwas*

> A component of [The Lean Stack](../Essays/lean-stack). The paper is [EleTts: Voicing Podcast Scripts on an Effect System, with Proved Chunking](eletts-paper.pdf) (PDF, draft; [LaTeX source](https://github.com/vwulf/ettuge/tree/master/src/main/tex/eletts-paper)). The code is in [`ele/EleTts`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/ele/EleTts).

EleTts is the first application built on [Ele](ele-effects). `lake exe ele-tts script.txt out.wav` turns a script with any number of speakers into one WAV file. It voiced the [In Lean we trust](https://open.spotify.com/episode/2RK6ealjXxwpuaVa4Mf4gd) episode and the podcast series since, in English and in Kannada.

The program is written against [EleAi](eleai)'s speech effect, so Gemini, an OpenAI-compatible server or ElevenLabs can voice a script. It splits the script into requests the provider takes, makes them in parallel, keeps every finished piece so that an interrupted run resumes, and stops when a quota is spent.

## What is proved {#proved}

- The plan of requests keeps every turn exactly once and in order, with no empty request.
- No request holds more speakers than the provider allows: two for Gemini, one for the others.
- The WAV file is its header plus the pieces and the silences between them, byte for byte.

## What is tested {#tested}

- The whole program runs against a fake speech effect and, through its handler, against a fake HTTP effect, with no network.

## Related pages {#related}

- [Podcasts](../Podcasts/): the episodes and their scripts.
- [EleAi](eleai): the speech effect and its providers.
- [The Ledger](lean-ledger): every claim of the package, marked proved, tested, trusted or open.
