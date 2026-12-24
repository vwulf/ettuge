# Podcasts

Radio scripts for the *Shannon speaks* podcast on Spotify ([show page](https://open.spotify.com/show/6T5ZixK4IqO6KSfdrGF1aJ)), one folder per podcast. Each folder holds the English script, the Ellara Kannada script, and a README with the episode's description in English and in Ellara Kannada and its Spotify links.

| Podcast | Essay | English | ಎಲ್ಲರಕನ್ನಡ |
|---------|-------|---------|------------|
| [Piṅgala](pingala/) | [Read the Verse](https://vwulf.github.io/ettuge/Essays/read-the-verse) | [Combinatorics of Pingala's tradition](https://open.spotify.com/episode/1g2oMHZEQtY8bsD5ld5zMN) | [ಪಿಂಗಳನ ಸೇರಿಕೆಯರಿಮೆ](https://open.spotify.com/episode/7zE1xyLcmw5Tn44vJ6Cpwx) |
| [No Magic](no-magic/) | [No Magic](https://vwulf.github.io/ettuge/Essays/no-magic) | [In Lean we trust](https://open.spotify.com/episode/2RK6ealjXxwpuaVa4Mf4gd) | [ಲೀನಿನಲ್ಲಿನ ನಂಬಿಕೆ](https://open.spotify.com/episode/5NmM8BqPiTVMAu7A6R27pZ) |
| [Sonne](zero-mystery/) | [Zero Speculation](https://vwulf.github.io/ettuge/kannaDa/eke/zero-speculation) | [0 mystery](https://open.spotify.com/episode/0ITwiDF1krrvmOPP1e2Dcr) | [ಸೊನ್ನೆಯ ಗುಟ್ಟು](https://open.spotify.com/episode/1xBMqelqBqehT1ag7jltac) |
| [ಅಕ್ಷರ (Akshara)](akshara/) | [From Hieroglyphs to ಕ](https://vwulf.github.io/ettuge/kannaDa/eke/script-history) | [ಅಕ್ಷರ](https://open.spotify.com/episode/6MxL2IN8DnfxqS4AQPEcaI) | [ಅಕ್ಷರ](https://open.spotify.com/episode/7wBneVNXgL9xZst8T6C6Tn) |
| [Mādhava's Pi](madhava/) | [Mādhava's Series for π](https://vwulf.github.io/ettuge/FP/madhava-read-the-verse) | [Madhava's Pi (π)](https://open.spotify.com/episode/02xBt1OTnM7ECAEF1BWlf5) | [ಮಾಧವನ ಸುತ್ತುಪಾಲು (π)](https://open.spotify.com/episode/0834vgK7cRtuU4gA5rY6uY) |
| [Bhāskara's 0/0](bhaskara/) | [Read the Verse, Almost](https://vwulf.github.io/ettuge/FP/bhaskara-read-the-verse) | [A surreal take on Bhaskara's 0/0](https://open.spotify.com/episode/7a9NGdFSGnKwvaV68JnzlJ) | [ಭಾಸ್ಕರನ 0/0: ನೆನಪಿಟ್ಟ ಸೊನ್ನೆ](https://open.spotify.com/episode/1a9PZ0zREPHHCqbsuZhDBO) |
| [ಅರಿವಿನ ಬಿಡುಕು (Knowledge Gap)](knowledge-gap/) | [Kannada Knowledge Gap](https://vwulf.github.io/ettuge/kannaDa/dnsbhat/kannada-knowledge-gap-analysis) | [The Kannada knowledge gap](https://open.spotify.com/episode/2ZuTZWS9xJFzwvmax5BGZj) | [ಅರಿವಿನ ಬಿಡುಕು](https://open.spotify.com/episode/6sj7nI2iGqRURYeT6rpkI6) |
| [Kannada grammar (two parts)](kannada-grammar/) | [Tense, Aspect, Mood](https://vwulf.github.io/ettuge/kannaDa/grammar/tense-aspect-mood) and [Book 14](https://vwulf.github.io/ettuge/kannaDa/dnsbhat/14-nijakkU-haLegannaDa-vyAkaraNa-entahadu/) | [The borrowed mirror](https://open.spotify.com/episode/2fdduaWV2znISx4MZjTJv3), [Then and not yet](https://open.spotify.com/episode/1Nl1cUILchhXUhto3b4C3u) | [ಎರವಲು ಕನ್ನಡಿ](https://open.spotify.com/episode/7ClanZjbcfxeyqCQAM1Obk), [ಆಗಿದ್ದು, ಇನ್ನೂ ಆಗದ್ದು](https://open.spotify.com/episode/1ZCADg2nBVlivjJuCloCaQ) |
| [The Lean Stack (eight parts)](lean-stack/) | [The Lean Stack](https://vwulf.github.io/ettuge/Essays/lean-stack) and [Why the Lean Stack](https://vwulf.github.io/ettuge/FP/lean-stack-why) | not voiced yet | not voiced yet |

[`episodes.json`](episodes.json) lists the same episodes as data (Spotify ids, titles, lengths, dates, which script each came from), for keeping this index in sync with Spotify.

## Voice a script

Scripts are voiced with EleTts, in [`src/main/lean/ele`](../lean/ele/):

    cd src/main/lean/ele
    lake build
    GEMINI_API_KEY=… lake exe ele-tts ../../podcasts/madhava/madhava.kn.txt madhava.kn.wav

Script format: a `Speakers: Name (voice X), …` line, a `Style instructions: …` line, `===== Section =====` headings, then one `Name: text` line per turn. `<short pause>` is a pause.

## Add a podcast

1. Make a folder `podcasts/<slug>/` with `<slug>.txt` and `<slug>.kn.txt`. The Kannada script says each technical term in English first, then the Ellara Kannada term, in hosa baraha; record coined words on [Podcast Scripts](https://vwulf.github.io/ettuge/kannaDa/wordcoining/podcasts).
2. Write `README.md` with the description in English and Ellara Kannada, in the shape of the others.
3. After upload, add the episode to the table above and to `episodes.json`.

## Syncing with Spotify

The Spotify Web API can read a show's episodes (`GET /v1/shows/{id}/episodes`: id, name, description, length, release date). It has no endpoint to edit an episode, so descriptions written here are pasted into Spotify for Creators by hand, and a sync job can only pull episode data back into `episodes.json`.
