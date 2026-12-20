import EleAi.Schema
import EleRlm.Plan

/-!
# λ-RLM's symbolic layer on text

The combinators of the paper's library (SPLIT, PEEK, CONCAT, CROSS, REDUCE),
the task taxonomy and its composition operators, the planner, and the
instructions the neural calls are given. Nothing here calls a model: these
are plain functions, and their types say so, as in kyo-lambda-rlm, where none
of them returns `< LLM`.

The instructions are kyo-lambda-rlm's, word for word, including the two fixes
its live runs led to: a Search leaf answers with a `found` flag (issue #2),
and every call that reads combined partial results is told so (issue #1).
-/

namespace EleRlm

open Lean EleAi

/-! ## Task types and composition -/

/-- What kind of work a request asks for: the paper's taxonomy (Table 1,
Panel B). Each description is the option's text in task detection. -/
inductive TaskType where
  /-- The request asks for one specific fact, value or passage that appears somewhere in the document. -/
  | search
  /-- The request asks for a label on each item in the document, item by item. -/
  | classify
  /-- The request asks for a count, total or list gathered from across the whole document. -/
  | aggregate
  /-- The request asks about relationships between pairs of items in the document, such as matches or conflicts. -/
  | pairwise
  /-- The request asks for a summary or overview of the document's content as a whole. -/
  | summarise
  /-- The request needs several facts from the document combined in a chain, where one fact leads to the next. -/
  | multiHop
  deriving ToJson, FromJson, BEq, DecidableEq, Repr, Inhabited

-- Derived here, after the declaration, so that the descriptions above are
-- attached when the schema is made.
deriving instance JsonSchema for TaskType

def TaskType.all : List TaskType := [.search, .classify, .aggregate, .pairwise, .summarise, .multiHop]

/-- How partial results are combined. All but `synth` are symbolic: they cost
no model call (the paper's `C_⊕ = 0`). -/
inductive ComposeOp where
  | concat | best | merge | cross | synth
  deriving BEq, DecidableEq, Repr, Inhabited

def TaskType.composeOp : TaskType → ComposeOp
  | .search    => .best
  | .classify  => .concat
  | .aggregate => .merge
  | .pairwise  => .cross
  | .summarise => .synth
  | .multiHop  => .synth

/-! ## Combinators -/

/-- The separator CONCAT puts between results, so that a later level can split
them apart again. -/
def separator : String := "\n\n---\n\n"

/-- SPLIT on text: at most `k` contiguous pieces (see `split`). -/
def splitText (k : Nat) (s : String) : List String := (split k s.toList).map String.ofList

/-- PEEK: the characters from `start` to `stop`, clamped to the text. -/
def peek (s : String) (start stop : Nat) : String := String.ofList ((s.toList.drop start).take (stop - start))

/-- CONCAT: join results with the separator. -/
def concat (rs : List String) : String := separator.intercalate rs

/-- CROSS: the cartesian product, symbolic however large. -/
def cross {α β : Type} (as : List α) (bs : List β) : List (α × β) := as.flatMap fun a => bs.map (a, ·)

def isBlank (s : String) : Bool := s.all Char.isWhitespace

/-- The longest non-blank result, the first of equals; `""` if none. -/
def best (rs : List String) : String :=
  (rs.filter (!isBlank ·)).foldl (fun acc r => if r.length > acc.length then r else acc) ""

/-- REDUCE: fold partial results with the composition operator. `synth`'s
follow-up model call is made by the executor, not here. -/
def reduce : ComposeOp → List String → String
  | .best, rs => best rs
  | _, rs => concat rs

def trim (s : String) : String := s.trimAscii.toString

/-- The root's symbolic combination: a pairwise task splits the partial
results back into labels and pairs the distinct ones (CROSS); every other
operator is REDUCE. -/
def combine : ComposeOp → List String → String
  | .cross, parts =>
    let labels := ((parts.flatMap (·.splitOn separator)).map trim).filter (!·.isEmpty) |>.eraseDups
    "\n".intercalate ((cross labels labels).filterMap fun (a, b) =>
      if a != b then some s!"({a} | {b})" else none)
  | op, parts => reduce op parts

/-! ## The plan -/

/-- Planning parameters, fixed before any model call (the paper's
Algorithm 1, phase 4). -/
structure PlanParams where
  /-- Branching factor; 2 is optimal under the linear cost model (Theorem 4). -/
  k       : Nat
  /-- Leaf threshold in characters: a piece this long or shorter is a leaf. -/
  tau     : Nat
  /-- The least `d` with `n ≤ τ·kᵈ`, that is `⌈log_k(n/τ)⌉`. -/
  depth   : Nat
  compose : ComposeOp
  deriving Repr, BEq

/-- `kᵈ` leaves and one typed root call (Theorem 1). Task detection, when
made, is one more. -/
def PlanParams.totalCalls (p : PlanParams) : Nat := branching p.k ^ p.depth + 1

/-- The plan for a text of `n` characters, a leaf threshold `τ`, and a task. -/
def plan (n τ : Nat) (task : TaskType) (k : Nat := 2) : PlanParams :=
  { k := branching k, tau := threshold τ, depth := depth n τ k, compose := task.composeOp }

/-- Characters per token, to turn a window in tokens into a threshold in
characters. Conservative on purpose: too low costs extra leaves, too high
overflows the window. -/
def charsPerToken : Nat := 3

/-- Tokens held back for instructions and the model's reply. -/
def reservedTokens : Nat := 8192

/-- τ in characters for a context window of `tokens`. -/
def leafThreshold (tokens : Nat) : Nat := max (tokens - reservedTokens) 1024 * charsPerToken

/-! ## What the neural calls are told -/

/-- A Search leaf's answer. `found = false` marks a chunk without the answer,
so Best drops it by a flag instead of guessing from its length: a chunk that
lacks the answer tends to say so at length. -/
structure Finding where
  /-- Whether this text contains the answer. -/
  found  : Bool
  /-- The answer, if found; otherwise empty. -/
  answer : String
  deriving ToJson, FromJson, BEq, Repr

deriving instance JsonSchema for Finding

/-- The partial result a Finding contributes: its answer when found, otherwise
nothing. -/
def findingText (f : Finding) : String := if f.found then trim f.answer else ""

def findingInstruction (si : String) : String :=
  let task := if si.isEmpty then "Answer the question asked in the text." else si
  s!"{task}

Set `found` to true only if this text contains the answer, and put the answer in `answer`.
If it does not, set `found` to false and leave `answer` empty."

/-- The system message for a call that reads combined partial results instead
of the document. Without it the model judges the results against the original
question as if they were the source, and rejects a bare answer for "not
mentioning" what was asked (kyo-lambda-rlm issue #1). -/
def evidenceInstruction (si : String) (extra : String := "") : String :=
  let task := if si.isEmpty then "Answer the question the partial results were extracted for." else si
  s!"You are combining partial results. A long document was split into consecutive chunks, each chunk was read
independently for the task below, and the input you receive holds what those readings produced (blank results
and chunks that found nothing are omitted). The original document is not available to you.

Treat the partial results as reliable findings from the document. Answer the task using them; do not reject
them because they lack surrounding context. Wherever the task says \"this text\", \"this log\", \"the document\" or
similar, it means the original document, not the partial results: if a partial result answers the task, the
document contains that answer.

{if extra.isEmpty then "" else extra ++ "\n\n"}Task: {task}"

/-! ## Where a partial result comes from

A summary (or any non-Search reading) of one chunk tends to describe the chunk
as if it were the whole document: "this log covers entries 300–599". The
combining call is then told that partial results are reliable findings about
the document, so it takes that chunk's extent for the document's, and the
final answer favours one leaf. kyo-lambda-rlm has the same gap. So, unlike
it, a non-Search leaf is told which chunk of how many it reads, and a
synthesis call gets every partial result under a heading that says which
chunks it covers, and is told the results together cover the whole document.
Search is unchanged: its answer is a single fact, and its prompts (and so its
committed cassettes) stay as they were. -/

/-- The chunks `a` to `b` (from 1) of `n`, as a heading. -/
def coverageLabel (a b n : Nat) : String :=
  if a == b then s!"[Chunk {a} of {n}]" else s!"[Chunks {a}–{b} of {n}]"

/-- Partial results under their coverage headings, joined as CONCAT joins
them. `spans` gives, for each result, the first and last chunk it covers. -/
def labelParts (n : Nat) (spans : List (Nat × Nat)) (parts : List String) : String :=
  concat ((spans.zip parts).map fun ((a, b), r) => s!"{coverageLabel a b n}\n{trim r}")

/-- What a non-Search leaf is told besides the task: that it reads one chunk
of `n`, and must not describe the chunk as the whole document. -/
def chunkNote (i n : Nat) : String :=
  s!"You are reading chunk {i} of {n}: one of {n} consecutive chunks of a longer document, which is not shown to you.
Report only what this chunk contains. Do not describe the chunk as the whole document, and do not guess at
what the other chunks hold."

/-- A non-Search leaf's system message: the chunk note, then the task. -/
def chunkSystem (i n : Nat) (si : String) : String :=
  if si.isEmpty then chunkNote i n else s!"{chunkNote i n}\n\n{si}"

/-- The paragraph every labelled synthesis call is given about the headings. -/
def coverageNote : String :=
  "Each partial result is headed by the chunks it was read from, such as [Chunks 1–2 of 4]. A range, count or
extent that one partial result states (\"entries 300–599\", \"this section\", even \"the full log\") describes only
the chunks under its heading, never the whole document."

/-- What a synthesis below the root is told: it holds chunks `a`–`b` of `n`,
and its answer is itself a partial result about those chunks only. Without
this, the evidence framing ("this log" means the original document) makes a
node call its half "the full log", and the root believes it. -/
def nodeNote (a b n : Nat) : String :=
  s!"These partial results come from chunks {a}–{b} of {n} only, not the whole document. Your answer is itself a
partial result for those chunks, which a later step combines with the rest: describe only what chunks {a}–{b} hold,
say \"chunks {a}–{b}\" where you would say \"the log\" or \"the document\", do not call them the whole document, and say
nothing about the other chunks."

/-- What the root synthesis is told: the results cover all `n` chunks. -/
def rootNote (n : Nat) : String :=
  s!"Together the partial results cover all {n} chunks of the document, 1 to {n}, so your answer must cover all of
them, giving each its due. If your answer gives a range or extent, give the whole document's, from the first
chunk to the last; never repeat one partial result's range as if it were the whole."

/-- Where a synthesis sits: below the root, over chunks `a`–`b` of `n`; at
the root, over all `n`; or over partial results with no headings. -/
inductive Scope where
  | node (a b n : Nat)
  | root (n : Nat)
  | unlabelled
  deriving BEq, Repr

/-- The system message for a synthesis call: the evidence framing, plus what
the headings mean and how much of the document the call holds. -/
def synthesisInstruction (si : String) : Scope → String
  | .node a b n => evidenceInstruction si s!"{coverageNote}\n\n{nodeNote a b n}"
  | .root n => evidenceInstruction si s!"{coverageNote}\n\n{rootNote n}"
  | .unlabelled => evidenceInstruction si

/-- What a neural call reads: a slice of the caller's document, or partial
results combined from it. -/
inductive Input where
  | source | evidence
  deriving BEq, Repr

/-- The system message for a call, given the caller's instruction. -/
def systemFor (si : String) : Input → String
  | .source => si
  | .evidence => evidenceInstruction si

/-! ## Task detection -/

/-- The detection question when the caller states the request. -/
def detectionQuestion : String := "What kind of work does `request` ask for?"

/-- The detection question when the request is part of the document. -/
def detectionQuestionInDocument : String := "What kind of work does the request in `document_start` ask for?"

def previewNote : String :=
  "`document_start` is the first 500 characters of a much longer document that the request is about."

/-- The one message task detection sends: the question, then the state it
refers to by field name, as kyo-ai's `Decider.choose` lays it out. -/
def detectionMessage (prompt si : String) : String :=
  let preview := peek prompt 0 500
  let (question, state) :=
    if si.isEmpty then
      (detectionQuestionInDocument, Json.mkObj [("document_start", .str preview), ("note", .str previewNote)])
    else
      (detectionQuestion, Json.mkObj [("request", .str si), ("document_start", .str preview), ("note", .str previewNote)])
  s!"{question}\n\n{state.pretty}"

end EleRlm
