# Eke — Ellara Kannada Romanisation

**Eke** (ಏಕೆ) is the romanisation system for Kannada used in the ettuge project. It enables precise, reversible romanisation of Kannada script using only ASCII characters.

## Files

| File | Description |
|------|-------------|
| [Reference](./reference) | Concise Eke reference — vowels, consonants, anusvara, diphthongs, examples |
| [Motivation](./motivation) | Why Eke? — design goals, DNS Bhat / Ellara Kannada influence, key choices |

## Key principles

- **Case sensitivity** — uppercase marks retroflex, long, or special: `T D N L S A I U E O H`
- **No standalone M** — anusvara ಂ always assimilates to the following consonant
- **`r` is always ರ** — never use `R` (= rare archaic ಱ) for the common r sound
- **Diphthongs as sequences** — ಐ = `ay`, ಔ = `av` (not `ai`, `au`)
- **Two modes** — full Eke preserves aspirates; Eke(ek) drops them for native word coining

## Tool and computational resource disclosure {#tool-and-computational-resource-disclosure}

Claude Sonnet 4.6 (Anthropic), used through Claude Code, was used extensively to write this page from the original specification, at the author's direction; the commits record this. The original, [Eke.md](https://github.com/vwulf/ettuge/blob/master/src/main/md/kannada/Eke.md), was written by the author, not by AI, apart from the NotebookLM output it quotes and labels as such. The author takes responsibility for the content. This statement follows the [Leiden Declaration](https://arxiv.org/abs/2609.35334) and Tao's [Mathematics in the age of AI](https://arxiv.org/abs/2608.16753): say openly which tools were used and for what, and keep credit and responsibility with humans. The AI system is therefore acknowledged here rather than listed as an author.

Full authoritative specification: [Eke.md](https://github.com/vwulf/ettuge/blob/master/src/main/md/kannada/Eke.md) (153KB).
