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
def evidenceInstruction (si : String) : String :=
  let task := if si.isEmpty then "Answer the question the partial results were extracted for." else si
  s!"You are combining partial results. A long document was split into consecutive chunks, each chunk was read
independently for the task below, and the input you receive holds what those readings produced (blank results
and chunks that found nothing are omitted). The original document is not available to you.

Treat the partial results as reliable findings from the document. Answer the task using them; do not reject
them because they lack surrounding context. Wherever the task says \"this text\", \"this log\", \"the document\" or
similar, it means the original document, not the partial results: if a partial result answers the task, the
document contains that answer.

Task: {task}"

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
