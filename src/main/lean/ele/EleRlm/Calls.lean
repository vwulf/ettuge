import EleRlm.Coverage

/-!
# Φ's calls match the tree

`Coverage` proves what the synthesis prompts of the recursion tree say, and
`Plan` how many leaves the tree has. Both are about the tree. This file ties
them to the executor: the walk Φ runs (`mapTreeWith`, the same definition Φ
calls, with its calls left abstract) makes exactly the calls the tree
predicts.

Run the walk with a recorder for its calls: a state monad that appends each
call to a log and answers it with an arbitrary oracle `o`, and `par` run one
after another. Then, for every tree, every oracle, every composition and
threshold:

* `run_mapTreeWith`: the walk's answer and its log are `execT`'s, a pure
  function of the tree and the oracle, with no monad in it;
* `leafCalls_execT`: its leaf calls, in order, are the tree's leaves, each
  told its chunk number: leaf `i` (from `start + 1`) of `n`;
* `synthScopes_execT_sublist`: its synthesis calls, in order, are scoped as
  `Coverage.synthScopes` lists, skipping the nodes whose combination does not
  fit τ (those make no call);
* `length_execT`: so the calls number the leaves plus the syntheses, at most
  the leaves plus the inner nodes.

`phi_walk_calls` puts these together for the walk Φ makes over a document's
chunks: chunks `1 … n`, each read once and in order, and every synthesis
below the root over a proper part of them (by `phi_node_scopes_proper`).
After the walk Φ makes its one root call, which `phi` shows directly.

What is not covered: the recorder answers each call in one step, where a
real call is `subText` or `subM` and may take several completions (a typed
answer the model gets wrong is retried); and `par` is sequential here, where
`collectAll` runs the children in parallel fibers. `collectAll` returns
results by position, so the answers and the set of calls are the same; only
the order the calls reach the model differs.

Core Lean only.
-/

namespace EleRlm

/-- A synthesis call's scope; a leaf has none. -/
def Call.scope? : Call → Option Scope
  | .leaf .. => none
  | .synth s _ => some s

/-- Whether a call is a leaf's. -/
def Call.isLeaf : Call → Bool
  | .leaf .. => true
  | .synth .. => false

/-! ## The recorder -/

/-- A call, logged and answered by the oracle `o`. -/
def record (o : Call → String) (c : Call) : StateM (List Call) String :=
  modify (· ++ [c]) *> pure (o c)

/-- Children one after another. -/
def seqPar : List (StateM (List Call) String) → StateM (List Call) (List String) :=
  fun xs => xs.mapM id

/-! ## The calls, as a pure function of the tree -/

section
variable (o : Call → String) (op : ComposeOp) (τ : Nat) (labelled : Bool) (n : Nat)

mutual
/-- What the walk answers, and the calls it makes, in order. -/
def execT : Nat → Tree Char → String × List Call
  | start, .leaf p =>
    let c := Call.leaf (start + 1) n (String.ofList p)
    (o c, [c])
  | start, .node cs =>
    let r := execL start cs
    let combined := combineAt op labelled n start cs r.1
    if op == .synth && combined.length ≤ τ then
      let c := Call.synth (if labelled then nodeScope n start cs else .unlabelled) combined
      (o c, r.2 ++ [c])
    else (combined, r.2)

/-- Sibling subtrees: their answers, and their calls one after another. -/
def execL : Nat → List (Tree Char) → List String × List Call
  | _, [] => ([], [])
  | start, t :: ts =>
    let a := execT start t
    let b := execL (start + t.leaves.length) ts
    (a.1 :: b.1, a.2 ++ b.2)
end

mutual
/-- **The walk is `execT`.** Run with the recorder, `mapTreeWith` answers
what `execT` answers and appends `execT`'s calls to the log. -/
theorem run_mapTreeWith : ∀ (start : Nat) (t : Tree Char) (log : List Call),
    (mapTreeWith (record o) seqPar op τ labelled n start t).run log =
      ((execT o op τ labelled n start t).1, log ++ (execT o op τ labelled n start t).2)
  | start, .leaf p, log => by
    simp [mapTreeWith, execT, record, StateT.run, modify, modifyGet, MonadStateOf.modifyGet,
      StateT.modifyGet, SeqRight.seqRight, StateT.bind, pure, StateT.pure, bind]
  | start, .node cs, log => by
    have ih := run_mapChildren start cs log
    simp only [mapTreeWith, execT]
    rw [StateT.run_bind]
    simp only [seqPar] at ih ⊢
    rw [ih]
    simp only [bind]
    split
    · simp [record, StateT.run, modify, modifyGet, MonadStateOf.modifyGet, StateT.modifyGet,
        SeqRight.seqRight, StateT.bind, pure, StateT.pure, bind, List.append_assoc]
    · rfl

/-- The children's walks, one after another, are `execL`. -/
theorem run_mapChildren : ∀ (start : Nat) (ts : List (Tree Char)) (log : List Call),
    ((mapChildren (record o) seqPar op τ labelled n start ts).mapM id).run log =
      ((execL o op τ labelled n start ts).1, log ++ (execL o op τ labelled n start ts).2)
  | start, [], log => by simp [mapChildren, execL]; rfl
  | start, t :: ts, log => by
    simp only [mapChildren, execL, List.mapM_cons, id]
    rw [StateT.run_bind, run_mapTreeWith start t log]
    simp only [bind]
    show (StateT.bind _ _).run _ = _
    have := run_mapChildren (start + t.leaves.length) ts (log ++ (execT o op τ labelled n start t).2)
    simp only [StateT.run] at this ⊢
    simp only [StateT.bind, this]
    simp [List.append_assoc]; rfl
end

/-! ## The leaf calls are the chunks, in order -/

/-- The leaf call for each piece, numbered from `i`. -/
def numbered (i : Nat) (ps : List (List Char)) : List Call :=
  (ps.zipIdx i).map fun (p, j) => .leaf j n (String.ofList p)

theorem numbered_append (i : Nat) (a b : List (List Char)) :
    numbered n i (a ++ b) = numbered n i a ++ numbered n (i + a.length) b := by
  simp [numbered, List.zipIdx_append]

mutual
/-- **Every leaf is read once, in order, told its chunk.** The walk's leaf
calls are the tree's leaves, numbered from `start + 1` of `n`. -/
theorem leafCalls_execT : ∀ (start : Nat) (t : Tree Char),
    (execT o op τ labelled n start t).2.filter Call.isLeaf = numbered n (start + 1) t.leaves
  | start, .leaf p => by simp [execT, Tree.leaves, numbered, Call.isLeaf]
  | start, .node cs => by
    have ih := leafCalls_execL start cs
    simp only [execT]
    split <;> simp [List.filter_append, ih, Call.isLeaf, leaves_node]
    <;> rfl

theorem leafCalls_execL : ∀ (start : Nat) (ts : List (Tree Char)),
    (execL o op τ labelled n start ts).2.filter Call.isLeaf =
      numbered n (start + 1) (ts.map Tree.leaves).flatten
  | start, [] => by simp [execL, numbered]
  | start, t :: ts => by
    simp only [execL, List.filter_append, leafCalls_execT start t,
      leafCalls_execL (start + t.leaves.length) ts, List.map_cons, List.flatten_cons, numbered_append]
    congr 2; omega
end

/-! ## The synthesis calls are the tree's, scoped as `Coverage` says -/

mutual
/-- **The syntheses are the tree's.** Over the source, the scopes of the
walk's synthesis calls, in order, are a sublist of `synthScopes`: every node
that makes a call is scoped as `Coverage` proves, and a node whose
combination does not fit τ makes none. -/
theorem synthScopes_execT_sublist : ∀ (start : Nat) (t : Tree Char),
    ((execT o op τ true n start t).2.filterMap Call.scope?).Sublist (synthScopes n start t)
  | start, .leaf p => by simp [execT, synthScopes, Call.scope?]
  | start, .node cs => by
    have ih := synthScopes_execL_sublist start cs
    simp only [execT, synthScopes]
    split
    · simp only [List.filterMap_append, ite_true]
      exact ih.append (by simp [Call.scope?])
    · exact ih.trans (List.sublist_append_left _ _)

theorem synthScopes_execL_sublist : ∀ (start : Nat) (ts : List (Tree Char)),
    ((execL o op τ true n start ts).2.filterMap Call.scope?).Sublist (synthScopesList n start ts)
  | start, [] => by simp [execL, synthScopesList]
  | start, t :: ts => by
    simp only [execL, synthScopesList, List.filterMap_append]
    exact (synthScopes_execT_sublist start t).append
      (synthScopes_execL_sublist (start + t.leaves.length) ts)
end

/-! ## How many calls -/

theorem length_calls (cs : List Call) :
    cs.length = (cs.filter Call.isLeaf).length + (cs.filterMap Call.scope?).length := by
  induction cs with
  | nil => rfl
  | cons c cs ih => cases c <;> simp [List.filter_cons, List.filterMap_cons, Call.isLeaf, Call.scope?, ih] <;> omega

theorem length_numbered (i : Nat) (ps : List (List Char)) : (numbered n i ps).length = ps.length := by
  simp [numbered]

/-- **The count.** Over the source, the walk makes one call per leaf and at
most one per inner node: at most `leaves + inner nodes` calls. -/
theorem length_execT (start : Nat) (t : Tree Char) :
    (execT o op τ true n start t).2.length ≤ t.leaves.length + (synthScopes n start t).length := by
  rw [length_calls, leafCalls_execT, length_numbered]
  have := (synthScopes_execT_sublist o op τ n start t).length_le
  omega

end

/-! ## The walk Φ makes over a document -/

/-- **Φ's calls match the tree.** For a document `l` above the threshold,
the walk Φ makes over its chunks (`mapChildren` from 0, `n` = the leaves,
labelled), run with any oracle:

* reads chunk `i` of `n` exactly once for each `i` from 1 to `n`, in order,
  each the `i`-th leaf of the tree;
* makes its synthesis calls only at the tree's inner nodes, in order, each
  scoped to chunks `a`–`b` of `n` with `1 ≤ a ≤ b ≤ n` and never all `n`;
* makes at most `n` + (inner nodes) calls.

Φ then makes its one root call over all `n` chunks. -/
theorem phi_walk_calls (o : Call → String) (op : ComposeOp) (k τ : Nat) (l : List Char)
    (h : threshold τ < l.length) :
    let children := (split k l).map (build k τ)
    let n := leafCount children
    let calls := (execL o op τ true n 0 children).2
    ((mapChildren (record o) seqPar op τ true n 0 children).mapM id).run [] =
      ((execL o op τ true n 0 children).1, calls) ∧
    calls.filter Call.isLeaf = numbered n 1 (children.map Tree.leaves).flatten ∧
    (∀ s ∈ calls.filterMap Call.scope?, ∃ a b, s = .node a b n ∧ 1 ≤ a ∧ b ≤ n ∧ ¬ (a = 1 ∧ b = n)) ∧
    calls.length ≤ n + (synthScopesList n 0 children).length := by
  intro children n calls
  refine ⟨?_, leafCalls_execL o op τ true n 0 children, ?_, ?_⟩
  · rw [run_mapChildren]; simp [calls]
  · intro s hs
    have hsub := synthScopes_execL_sublist o op τ n 0 children
    exact (phi_node_scopes_proper k τ l h).1 s (hsub.subset hs)
  · show (execL o op τ true n 0 children).2.length ≤ _
    rw [length_calls, leafCalls_execL, length_numbered]
    have := (synthScopes_execL_sublist o op τ n 0 children).length_le
    have hn : ((children.map Tree.leaves).flatten).length = n := by
      simp [n, leafCount, List.length_flatten, List.map_map]; rfl
    omega

-- The demo's tree: four chunks (τ = 30), every call answered "ok".
def demoChildren : List (Tree Char) := (split 2 (List.replicate 100 'x')).map (build 2 30)

def showCall : Call → String
  | .leaf i n _ => s!"leaf {i}/{n}"
  | .synth .unlabelled _ => "synth"
  | .synth (.node a b n) _ => s!"synth {a}-{b}/{n}"
  | .synth (.root n) _ => s!"synth root/{n}"

-- Over the source, the chunk headings make each pair's combination longer than τ, so the
-- nodes make no call: the four leaves only, a strict sublist of the tree's syntheses.
#guard (execL (fun _ => "ok") .synth 30 true 4 0 demoChildren).2.map showCall ==
  ["leaf 1/4", "leaf 2/4", "leaf 3/4", "leaf 4/4"]
-- Unlabelled, each pair fits, and each node synthesises right after its own leaves.
#guard (execL (fun _ => "ok") .synth 30 false 4 0 demoChildren).2.map showCall ==
  ["leaf 1/4", "leaf 2/4", "synth", "leaf 3/4", "leaf 4/4", "synth"]
-- A composition with no synthesis makes leaf calls only.
#guard (execL (fun _ => "ok") .concat 30 true 4 0 demoChildren).2.map showCall ==
  ["leaf 1/4", "leaf 2/4", "leaf 3/4", "leaf 4/4"]

end EleRlm
