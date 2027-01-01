# EleAi: Language Models, Tools and MCP as Effects

*Jan 1, 2027 · Vishwas*

> A component of [The Lean Stack](../Essays/lean-stack). The paper is [EleAi: Language Models, Tools, MCP and Speech as Effects in Lean](eleai-paper.pdf) (PDF, draft; [LaTeX source](https://github.com/vwulf/ettuge/tree/master/src/main/tex/eleai-paper)). The code is in [`ele/EleAi`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/ele/EleAi).

EleAi is a library for agents, built on [Ele](ele-effects). A language model is an effect with one operation, and the conversation is state.

- **Models.** OpenAI-compatible servers (llama-server for local Liquid models, Ollama), Anthropic and Gemini are handlers of the same `LLM` effect, streaming included. Retries, logs, budgets and recorded runs are handlers too.
- **Typed answers.** The JSON schema is derived from a Lean type.
- **Tools** run in the program's own row of effects.
- **MCP** works in both directions, as a server and as a client, for the stateless 2026-07-28 protocol and for the older `initialize`-based one.
- **Speech** is a second effect, with Gemini, OpenAI-compatible and ElevenLabs handlers. [EleTts](eletts) is written against it.
- **Lookup** answers from a store of documents with a citation, or says that nothing fits. It has [a page of its own](lookup).

## What is proved {#proved}

- A citation cannot be built without proofs that its passage was found, that it scored high enough, and that the quote stands in it.
- Unless it may also answer from memory, the lookup asks the model at most once after the search.

## What is tested {#tested}

- The MCP server and client are checked against the official SDK.
- Recorded runs of real providers replay in CI without a network.

## Related pages {#related}

- [Ele](ele-effects): the effect system underneath.
- [ele-λ](ele-lambda) and [EleTts](eletts): the two programs built on EleAi that have papers of their own.
- [Why the Lean Stack](lean-stack-why#agentic) shows EleAi code for tools, an MCP server and typed answers.
- [The Ledger](lean-ledger): every claim of the package, marked proved, tested, trusted or open.
