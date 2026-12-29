import Ele.Batching

/-!
# Examples: batching with a model that one can follow

The model's memory holds the tokens themselves, and its answer is worked out from the tokens in a
text's blocks alone. So a block that is wrong, or freed too early, gives a wrong output.
The first requests are those of Xuewen Yang's post
[KV cache internals](https://xuewyang.github.io/posts/kv/).
-/

namespace Ele.BatchingExamples
open Ele.Batching

/-- What the model says after a text. -/
def after (t : List Nat) : Nat := t.foldl (fun h x => (h * 31 + x + 7) % 1009) 1

/-- Four rows in a block. A row is a token; `0` is one that was never written. -/
def toy : Model Nat Nat (Array Nat) where
  pass s ps :=
    let s := ps.foldl (init := s) fun s p => (List.range p.tokens.size).foldl (init := s) fun s i =>
      let r := p.start + i
      s.set! (p.table[r / 4]! * 4 + r % 4) p.tokens[i]!
    (ps.map fun p => after ((List.range (p.start + p.tokens.size)).map fun r => s[p.table[r / 4]! * 4 + r % 4]!), s)
  copy s src dst n := (List.range n).foldl (init := s) fun s i => s.set! (dst * 4 + i) s[src * 4 + i]!

def ask (prompt : List Nat) (limit : Nat) : Request Nat Nat := { prompt := prompt.toArray, limit, pick := fun _ l => l + 1 }

def config (blocks : Nat) (rule : Prefix.Rule Nat) (chunk : Nat := 4) (order : Order Nat Nat := .arrival) : Config Nat Nat :=
  { rows := 4, blocks, slots := 3, chunk, rule, order }

/-- Run these to the end. Returns the outputs by number, whether they are what each gets alone, and the counts. -/
def run (c : Config Nat Nat) (rs : List (Request Nat Nat)) (n : Nat := 1000) : Except String (Bool × Stats) := do
  let st ← rs.foldlM (submit c) (.start c (Array.replicate (4 * c.blocks) 0))
  let st := steps c toy n st
  pure (st.done.length == rs.length && st.done.all (fun s => s.out.toList == s.ask.write after s.ask.limit [] &&
    (rs[s.id]?.map (·.prompt)) == some s.ask.prompt), st.stats)

/-- The post's five requests: the lengths of their prompts, and how much each writes. -/
def five : List (Request Nat Nat) :=
  [(5, 3), (2, 8), (7, 2), (3, 6), (4, 4)].zipIdx.map fun ((n, m), i) => ask ((List.range n).map (100 * (i + 1) + ·)) m

-- With ten blocks all is well. With four, texts have to be paused, and read some tokens again.
#guard run (config 10 .off) five matches .ok (true, { passes := _, read := 39, found := 0, paused := 0 })
#guard match run (config 4 .off) five with
  | .ok (right, s) => right && s.paused > 0 && s.read > 39
  | _ => false

/-- Six questions about one text of 17 tokens. -/
def shared : List (Request Nat Nat) := (List.range 6).map fun i => ask (List.range' 1 17 ++ [50 + i, 60 + i]) 5

def found (c : Config Nat Nat) (rs : List (Request Nat Nat)) : Option Nat :=
  match run c rs with
  | .ok (true, s) => some s.found
  | _ => none

-- What the lookups find. `blocks` finds whole blocks, 16 of the 17 tokens. `tree` finds all 17 once a text is
-- done, as only then its last block goes into the index.
#guard found (config 40 .off) shared == some 0
#guard found (config 40 .blocks) shared == some 80
#guard found (config 40 .tree) shared == some 83

-- Every rule, every order, and any number of blocks that the longest request fits into.
#guard [Prefix.Rule.off, .blocks, .tree].all fun rule => [Order.arrival, .longestKnown].all fun order =>
  [1, 3, 8, 50].all fun chunk => (List.range 12).all fun more =>
    (run (config (6 + more) rule chunk order) (shared ++ five ++ shared)) matches .ok (true, _)

-- A request that would not fit even if it were alone is refused.
#guard run (config 2 .off) five matches .error _

end Ele.BatchingExamples
