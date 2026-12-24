import LMProof.Tamev
import LMProof.Check
import LMProof.Safetensors

/-!
`lmproof-tamev`: TAMEV-Micro, a tiny decision model, checked. Exits non-zero
on a failure.

1. **Option order, on integers.** `decide_reorder` holds over any commutative
   semiring; both sides evaluated on random `Int` scores (the "inverse" a
   fixed map, the "exponential" a polynomial) and random permutations are
   equal (exact arithmetic).
2. **TAMEV-Micro**, when `scripts/fetch-tamev.sh` has fetched it, against the
   float64 PyTorch run recorded in `test/tamev.safetensors` by
   `scripts/make-tamev-fixtures.py`, for five decisions with 2 to 6 options:
   the WordPiece ids of the context and options; the pooled vectors; the
   logits, probabilities and calibrated probabilities; the chosen option.
3. **Option order, on `Float`**: every decision with its options reversed and
   rotated gives the same probabilities, reordered, to rounding.
-/

open LMProof LMProof.Check LMProof.Tamev
open LMProof.Model (Rng sci)

def relA (a b : Array Float) : Float := Id.run do
  let mut d := 0.0
  let mut m := 1e-300
  for i in [0:b.size] do
    d := max d (a[i]! - b[i]!).abs
    m := max m b[i]!.abs
  return if a.size == b.size then d / m else 1e300

def rndNat (g : Rng) (n : Nat) : Nat × Rng :=
  let (u, g') := g.uniform
  (min (n - 1) (u * n.toFloat).floor.toUInt64.toNat, g')

def rndPerm (g : Rng) (n : Nat) : Array Nat × Rng := Id.run do
  let mut a := Array.range n
  let mut g := g
  for i in [0:n] do
    let (j, g') := rndNat g (n - i)
    g := g'
    a := a.swapIfInBounds i (i + j)
  return (a, g)

def decisions : Array (String × String × Array String) := #[
  ("My transaction on a Visa card was rejected while I was travelling in Tokyo.",
   "Which service queue should handle this incident?",
   #["verify_travel_unblock", "file_fraud_dispute", "replace_damaged_card", "branch_appointment"]),
  ("Customer reports a debit card block during an overseas ATM withdrawal.",
   "Select the incident resolution playbook",
   #["Verify identity and lift the travel restriction", "Open an unauthorized-transaction fraud case",
     "Direct the customer to the nearest branch"]),
  ("The build failed on main after the last merge; two tests time out.",
   "Is this urgent?", #["Yes / True", "No / False"]),
  ("The movie was long, but the ending made it worth it.",
   "Rate the review", #["Rating 1", "Rating 2", "Rating 3", "Rating 4", "Rating 5"]),
  ("I want to move money from savings to my checking account.",
   "", #["transfer", "balance", "card_arrival", "exchange_rate", "pin_blocked", "top_up_failed"])]

def main : IO UInt32 := do
  let mut failures := 0
  -- 1: integers.
  let mut g : Rng := ⟨1729⟩
  let mut intOk := true
  for t in [0:200] do
    let n := 1 + t % 9
    let mut opts : List Int := []
    for _ in [0:n] do
      let (k, g') := rndNat g 11; g := g'
      opts := (Int.ofNat k - 5) :: opts
    let (π, g') := rndPerm g n
    g := g'
    let score := fun (x : Int) => 3 * x - 1
    let e := fun (x : Int) => x * x + 1
    let inv := fun (x : Int) => 1000 - x
    let cal := fun (x : Int) => x * x * x
    if decide score e inv cal (Bert.reorder π.toList opts) != Bert.reorder π.toList (decide score e inv cal opts) then
      intOk := false
  IO.println s!"decide on reordered options = the decision reordered, 200 random integer cases: {intOk}"
  if !intOk then IO.println "FAIL: option order on integers"; failures := failures + 1
  let dir : System.FilePath := ".lake/tamev"
  if ← System.FilePath.pathExists (dir / "model.safetensors") then
    let c ← loadConfig dir
    let w ← Safetensors.loadWeights (dir / "model.safetensors") c.specs
    let v ← loadVocab (dir / "tokenizer.json")
    let fx ← Safetensors.load "test/tamev.safetensors"
    let get := fx.data
    let nat (a : FloatArray) := a.data.map (·.toUInt64.toNat)
    let mut tokSame := true
    let mut worstVec := 0.0
    let mut worstLogit := 0.0
    let mut worstProb := 0.0
    let mut choiceSame := true
    let mut worstPerm := 0.0
    let mut ms := 0
    for ((state, question, options), i) in decisions.zipIdx do
      let p := s!"d{i}."
      let t0 ← IO.monoMsNow
      let some dc := decideText c w v state question options
        | throw (IO.userError s!"decision {i} does not tokenize")
      let t1 ← IO.monoMsNow
      ms := ms + (t1 - t0)
      -- ids
      let text := if question.isEmpty then state else (state ++ "\n" ++ question).trimAscii.toString
      let ctxIds := (tokenize v c.maxCtx text).getD #[]
      let optIds := options.map fun o => (tokenize v c.maxOpt o).getD #[]
      if ctxIds != nat (get (p ++ "ctx_ids")) then tokSame := false
      if optIds.flatten != nat (get (p ++ "opt_ids")) || optIds.map (·.size) != nat (get (p ++ "opt_lens")) then
        tokSame := false
      -- vectors
      let d := c.bert.dModel
      worstVec := max worstVec (relA dc.ctx.data (get (p ++ "ctx_vec")).data)
      let ov := (get (p ++ "opt_vecs")).data
      for (o, k) in dc.opts.zipIdx do
        worstVec := max worstVec (relA o.data (ov.extract (k * d) ((k + 1) * d)))
      worstLogit := max worstLogit (relA dc.logits (get (p ++ "logits")).data)
      worstProb := max worstProb (relA dc.probs (get (p ++ "probs")).data)
      worstProb := max worstProb (relA dc.calibrated (get (p ++ "calibrated")).data)
      let best := argmax dc.calibrated
      if best != argmax (get (p ++ "calibrated")).data then choiceSame := false
      IO.println s!"  {options.size} options: {options[best]!} ({(dc.calibrated[best]! * 100).round.toUInt64}%)"
      -- 3: reversed and rotated options.
      for π in [(Array.range options.size).reverse,
          (Array.range options.size).map fun k => (k + 1) % options.size] do
        let some dp := decideText c w v state question (π.map (options[·]!)) | pure ()
        worstPerm := max worstPerm (relA dp.calibrated (π.map (dc.calibrated[·]!)))
    IO.println s!"TAMEV-Micro ({c.bert.nLayers} layers, {c.bert.dModel} wide, head {c.proj}) vs PyTorch float64, 5 decisions with 2 to 6 options ({ms} ms): WordPiece ids same: {tokSame}; pooled vectors {sci worstVec}, logits {sci worstLogit}, probabilities {sci worstProb} (relative); same choices: {choiceSame}"
    if !(tokSame && worstVec < 1e-12 && worstLogit < 1e-12 && worstProb < 1e-12 && choiceSame) then
      IO.println "FAIL: TAMEV-Micro"; failures := failures + 1
    IO.println s!"Options reversed and rotated: probabilities reordered the same way to {sci worstPerm} (relative)"
    if !(worstPerm < 1e-14) then IO.println "FAIL: option order on Float"; failures := failures + 1
  else
    IO.println "TAMEV-Micro: skipped (run scripts/fetch-tamev.sh to fetch it)"
  if failures == 0 then IO.println "all TAMEV checks pass" else IO.println s!"{failures} failures"
  return if failures == 0 then 0 else 1
