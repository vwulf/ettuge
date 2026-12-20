import EleAi.AI
import Ele.Collect
import EleRlm.Combinators

/-!
# λ-RLM's executor Φ

    λ-RLM ≡ fix λf. λP. if |P| ≤ τ then M(P) else REDUCE(⊕, MAP(λpᵢ. f(pᵢ), SPLIT(P, k)))

The model is the `LLM` effect, and nothing else here can call it: the
symbolic layer (`Plan`, `Combinators`) is pure, and the only generation sites
are `subM` and `subText` below. Each runs on its own conversation, made and
dropped with `AI.run`, so no two calls share context (the conditional
independence the paper's Theorem 3 assumes), and fibers can run them in
parallel with nothing to race on.

## The recursion, as a tree of fibers

As in kyo-lambda-rlm, MAP forks a fiber per piece at every level:

1. Build the recursion tree. It is pure (`build`), so it is known before any
   call; its leaves are the pieces the model reads (Theorem 1 bounds them).
2. Walk it (`mapTree`): a leaf makes its call; a node runs its children
   through `par` (one `collectAll`, which nests, or a sequential `mapM`
   where there is no scheduler), then REDUCEs their results. For a synthesis
   task, a node whose combination fits `τ` makes one more call, as
   kyo-lambda-rlm's `phiStr` does. A subtree's synthesis starts as soon as
   its own leaves are done, without waiting for the rest of the tree.
3. At the root, combine (CROSS for pairwise tasks) and make the one typed
   call. If the combined evidence is still too long, recurse on it, but only
   while it is strictly shorter than the input, so the recursion is
   well-founded and Lean checks that it terminates.

(Before fibers could be joined by id, `collectAll` did not nest, and Φ ran
every leaf in one `collectAll` and put the tree back together by levels. The
calls and results are the same.)

So the calls are 1 for detection, one per leaf (at most `kᵈ`), one per
internal synthesis node that fits, and 1 at the root: the paper's
`N(n) = kᵈ + 1`, plus detection.
-/

namespace EleRlm

open Lean Ele EleAi

variable {es : List Sig} {α : Type}

/-- How a list of calls is run: in parallel fibers, or one after another. -/
abbrev Par (es : List Sig) := List (Pending es String) → Pending es (List String)

/-- One after another. -/
def sequential : Par es := fun xs => xs.mapM id

/-- In parallel fibers, with `collectAll`: the first failure by position is
raised once all have finished. -/
def parallel [Member Async es] [Remove (Abort AiError) es es'] [Member (Slots (Except AiError String)) es] :
    Par es :=
  Async.collectAll AiError

-- Removal evidence, rather than membership, so that the evidence extends to
-- `Conversation :: es`, the row a call's own conversation runs in.
variable {esL esA : List Sig} [Remove LLM es esL] [Remove (Abort AiError) es esA]

/-! ## sub_M: the only generation sites -/

/-- One typed call on a conversation of its own: `system`, then `input`, and
an answer of type `α` through the `result` tool. -/
def subM (α : Type) [FromJson α] [JsonSchema α] (opts : GenOptions) (system input : String) : Pending es α :=
  AI.run (es := Conversation :: es) do
    unless system.isEmpty do AI.system system
    AI.genFor α input (opts := opts)

/-- One plain call on a conversation of its own, with no tool: the answer is
the model's text. A plain completion needs no forced tool call, which small
local models do not always manage (kyo-lambda-rlm's Liquid notes). -/
def subText (opts : GenOptions) (system input : String) : Pending es String :=
  AI.run (es := Conversation :: es) do
    unless system.isEmpty do AI.system system
    AI.ask input (opts := opts)

/-- How the root answers, given its system message and input. -/
abbrev Answer (es : List Sig) (α : Type) := String → String → Pending es α

/-- A typed answer, through the `result` tool. -/
def typed (α : Type) [FromJson α] [JsonSchema α] (opts : GenOptions := {}) : Answer es α := subM α opts

/-- A plain-text answer. -/
def text (opts : GenOptions := {}) : Answer es String := subText opts

/-- One leaf, chunk `i` of `n` (from 1): a Search leaf answers with a
`Finding` and contributes its answer or nothing; any other leaf answers in
text, told which chunk it reads when it reads the source (`n > 0`). -/
def leaf (opts : GenOptions) (op : ComposeOp) (si : String) (src : Input) (piece : String)
    (i n : Nat := 0) : Pending es String :=
  if op == .best then
    (subM Finding opts (systemFor (findingInstruction si) src) piece).bind fun f => pure (findingText f)
  else subText opts (if src == .source && n > 0 then chunkSystem i n si else systemFor si src) piece

/-! ## Task detection -/

/-- The task type, from the request and a 500-character preview: one call. -/
def detect (prompt si : String) (opts : GenOptions := {}) : Pending es TaskType :=
  subM TaskType opts "" (detectionMessage prompt si)

/-! ## Φ -/

/-- The first chunk (from 0) of each tree, the trees' leaves numbered in
order from `start`. -/
def starts (start : Nat) : List (Tree Char) → List Nat
  | [] => []
  | t :: ts => start :: starts (start + t.leaves.length) ts

/-- The chunks (from 1) each tree covers, its leaves numbered from `start`. -/
def spans (start : Nat) (ts : List (Tree Char)) : List (Nat × Nat) :=
  (starts start ts).zip ts |>.map fun (s, t) => (s + 1, s + t.leaves.length)

/-- The scope of a synthesis at a node whose leaves are numbered from
`start + 1`, out of `n`: the chunks under it, and no more. `Coverage` proves
that, below the root, this is never all `n` chunks. -/
def nodeScope {α : Type} (n start : Nat) (cs : List (Tree α)) : Scope :=
  .node (start + 1) (start + (Tree.node cs).leaves.length) n

/-- How a node combines its children's results: REDUCE, except that a
synthesis over the source puts each result under the chunks it covers
(`labelParts`), out of `n` chunks in all. -/
def combineAt (op : ComposeOp) (labelled : Bool) (n start : Nat) (cs : List (Tree Char))
    (parts : List String) : String :=
  if op == .synth && labelled then labelParts n (spans start cs) parts else reduce op parts

/-- A generation site of the tree walk, before it is a prompt: what Φ asks
the model, and nothing about how. -/
inductive Call where
  /-- A leaf reads chunk `i` of `n` (`n = 0` when the chunks are not
  numbered). -/
  | leaf (i n : Nat) (piece : String)
  /-- A synthesis, scoped by `scope`, over its children's combined results. -/
  | synth (scope : Scope) (input : String)
  deriving BEq, Repr

/-- How Φ makes a call: a leaf call (`leaf`) or a plain synthesis call
(`subText`), each on a conversation of its own. -/
def siteCall (opts : GenOptions) (op : ComposeOp) (si : String) (src : Input) : Call → Pending es String
  | .leaf i n piece => leaf opts op si src piece i n
  | .synth scope input => subText opts (synthesisInstruction si scope) input

section Walk
variable {m : Type → Type} [Monad m]

mutual
/-- MAP and REDUCE over the recursion tree, in any monad, with the calls
abstract: a leaf makes its call; a node runs its children through `par`,
then REDUCEs them, and a synthesis node that fits `τ` makes one call. Over
the source (`labelled`), the leaves are numbered from `start + 1` of `n`, so
that each knows which chunk it reads and a synthesis knows what each result
covers. Φ runs it with `siteCall` in `Pending`; `Calls` runs it with a
recorder, to prove which calls it makes. -/
def mapTreeWith (call : Call → m String) (par : List (m String) → m (List String)) (op : ComposeOp)
    (τ : Nat) (labelled : Bool) (n : Nat) : Nat → Tree Char → m String
  | start, .leaf piece => call (.leaf (start + 1) n (String.ofList piece))
  | start, .node cs => do
    let parts ← par (mapChildren call par op τ labelled n start cs)
    let combined := combineAt op labelled n start cs parts
    if op == .synth && combined.length ≤ τ then
      call (.synth (if labelled then nodeScope n start cs else .unlabelled) combined)
    else pure combined

/-- The walks of sibling subtrees, their leaves numbered one after another
from `start + 1`. -/
def mapChildren (call : Call → m String) (par : List (m String) → m (List String)) (op : ComposeOp)
    (τ : Nat) (labelled : Bool) (n : Nat) : Nat → List (Tree Char) → List (m String)
  | _, [] => []
  | start, t :: ts =>
    mapTreeWith call par op τ labelled n start t ::
      mapChildren call par op τ labelled n (start + t.leaves.length) ts
end

end Walk

/-- MAP and REDUCE over the recursion tree, as a tree of fibers: `mapTreeWith`
with Φ's own calls. Over the source (`n > 0`) the chunks are numbered. -/
def mapTree (opts : GenOptions) (op : ComposeOp) (τ : Nat) (si : String) (src : Input) (par : Par es)
    (n : Nat) (start : Nat) (t : Tree Char) : Pending es String :=
  mapTreeWith (siteCall opts op si src) par op τ (src == .source && n > 0) n start t

/-- Φ: the answer for `p`, read as `src`. -/
def phi (answer : Answer es α) (opts : GenOptions) (params : PlanParams) (si : String) (par : Par es)
    (p : String) (src : Input := .source) : Pending es α :=
  if p.length ≤ params.tau then answer (systemFor si src) p
  else do
    let children := (split params.k p.toList).map (build params.k params.tau)
    -- Over the source, the leaves are the document's chunks, numbered 1 to n.
    let n := if src == .source then (children.map (·.leaves.length)).sum else 0
    let parts ← par (mapChildren (siteCall opts params.compose si src) par params.compose params.tau
      (src == .source && n > 0) n 0 children)
    let labelled := src == .source
    let synth := params.compose == .synth
    let evidence := if synth then combineAt .synth labelled n 0 children parts else combine params.compose parts
    let system := if synth then synthesisInstruction si (if labelled then .root n else .unlabelled) else systemFor si .evidence
    if _h : params.tau < evidence.length ∧ evidence.length < p.length then
      phi answer opts params si par evidence .evidence
    else answer system evidence
termination_by p.length
decreasing_by exact _h.2

/-! ## Entry points -/

/-- What a run needs besides the text. -/
structure Config where
  /-- The model's context window, in tokens. -/
  contextWindow : Nat
  /-- Branching factor; 2 by Theorem 4. -/
  k : Nat := 2
  /-- Sampling options for every call (temperature, answer length, and the
  iterations a typed call may take). -/
  gen : GenOptions := {}

/-- The plan a text and task would run with, before any call. -/
def Config.planFor (cfg : Config) (n : Nat) (task : TaskType) : PlanParams :=
  plan n (leafThreshold cfg.contextWindow) task cfg.k

/-- λ-RLM with a known task type: no detection call. -/
def runWithTask (answer : Answer es α) (cfg : Config) (prompt : String) (task : TaskType)
    (si : String := "") (par : Par es := sequential) : Pending es α :=
  phi answer cfg.gen (cfg.planFor prompt.length task) si par prompt

/-- λ-RLM: detect the task, plan, and run Φ. -/
def run (answer : Answer es α) (cfg : Config) (prompt : String) (si : String := "")
    (par : Par es := sequential) : Pending es α := do
  let task ← detect prompt si cfg.gen
  runWithTask answer cfg prompt task si par

/-- One leaf call on `piece`, as Φ makes it for `task`: what Φ would combine
(`""` for a Search piece without the answer). For inspecting a run. -/
def leafResult (piece : String) (task : TaskType) (si : String := "") (opts : GenOptions := {}) :
    Pending es String :=
  leaf opts task.composeOp si .source piece

end EleRlm
