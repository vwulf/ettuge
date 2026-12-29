import LMProof.SpeculativeSampling
import LMProofKv.Speculative

/-!
# Speculative decoding in one pass, sampling

`LMProof.SpeculativeSampling` with `Batch.forward` as the model, which checks a round's
guesses in one pass.

* `sample_mean`: every output is exactly as likely as when `LMProof.Decode`'s model draws one
  token at a time from the same weights, whatever makes the guesses.
* `sample_caches`: after every round, whatever was drawn, both models' caches are those that
  `LMProof.Decode` would have after the text so far without its last token.
* `sample_accepts`: a model that drafts for itself has every guess kept.

Core Lean only.
-/

namespace LMProofKv.Batch

open LMProof.Model LMProof.Decode LMProof.Draws LMProof.SpeculativeSampling
open LMProof.Speculative (start start_holds logitsAfter)

variable {c : Config} {ps : Params}

/-- **Sampling with guesses is sampling without.** The average of any function `f` of the
output is the same, so the probability of every output is. The probabilities are exact, from
the whole-number weights that `weights` makes of the logits. -/
theorem sample_mean (hdvd : c.nHeads % c.nKv = 0) (s : Sampling) {δ : Type} (D : Drafter δ) (drafter : Array Nat → δ)
    (k : Nat) {prompt : Array Nat} (h0 : prompt ≠ #[]) (n : Nat) (stop : Nat → Bool) (f : Array Nat → Rat) :
    (write (onePass c (Weights.of c ps)) (weights s) D (Cache.empty c) drafter k prompt n stop).mean (fun r => f r.1) =
      (LMProof.SpeculativeSampling.plain (fun t => weights s (logitsAfter c ps t)) stop n prompt.toList).mean fun ys => f ys.toArray :=
  LMProof.SpeculativeSampling.write_mean (onePass_lawful hdvd) same_empty drafter k h0 n stop f

/-- At temperature 0 it is `LMProof.Decode.generate`, for certain. -/
theorem sample_greedy (hdvd : c.nHeads % c.nKv = 0) {s : Sampling} (hs : s.temperature ≤ 0) {δ : Type} (D : Drafter δ)
    (drafter : Array Nat → δ) (k : Nat) {prompt : Array Nat} (h0 : prompt ≠ #[]) (n seed : Nat) (stop : List Nat)
    (f : Array Nat → Rat) :
    (write (onePass c (Weights.of c ps)) (weights s) D (Cache.empty c) drafter k prompt n stop.contains).mean (fun r => f r.1) =
      f (LMProof.Decode.generate c ps prompt n s seed stop) :=
  LMProof.SpeculativeSampling.greedy_mean (onePass_lawful hdvd) same_empty drafter k h0 n hs seed stop f

/-- **Both caches are right after every round**, whatever was drawn: a model `c'` drafts for a
model `c`. -/
theorem sample_caches (hdvd : c.nHeads % c.nKv = 0) {c' : Config} {ps' : Params} (hdvd' : c'.nHeads % c'.nKv = 0)
    (s : Sampling) {prompt : Array Nat} (h0 : prompt ≠ #[]) (ks : List Nat) :
    let M := onePass c (Weights.of c ps)
    let M' := onePass c' (Weights.of c' ps')
    (rounds M (weights s) (drafted M' (weights s)) (start M (Cache.empty c) (M'.add (Cache.empty c')) prompt) ks).Always fun s =>
      s.text ≠ #[] ∧ Same c ps s.model s.text.toList.dropLast ∧ Same c' ps' s.drafter s.text.toList.dropLast :=
  LMProof.SpeculativeSampling.rounds_hold (onePass_lawful hdvd)
    (LMProof.SpeculativeSampling.drafted_lawful (onePass_lawful hdvd')) ks h0
    (start_holds (onePass_lawful hdvd) same_empty _ prompt)
    (by simpa [start] using (onePass_lawful (ps := ps') hdvd').add prompt.pop same_empty)

/-- A model that drafts for itself has every guess kept, in every round, whatever is drawn. -/
theorem sample_accepts (hdvd : c.nHeads % c.nKv = 0) (s : Sampling) {prompt : Array Nat} (h0 : prompt ≠ #[])
    (ks : List Nat) (k : Nat) :
    let M := onePass c (Weights.of c ps)
    let D := drafted M (weights s)
    ((rounds M (weights s) D (start M (Cache.empty c) (M.add (Cache.empty c)) prompt) ks).bind
      fun st => round M (weights s) D k st).Always fun ((_, stats), _) => stats = (k, k) :=
  Rand.always_bind ((sample_caches (ps := ps) (ps' := ps) hdvd hdvd s h0 ks).imp fun _ ⟨a, b, d⟩ =>
    LMProof.SpeculativeSampling.accepts_all (onePass_lawful hdvd) (onePass_lawful hdvd) (fun _ => rfl) k a b d)

end LMProofKv.Batch
