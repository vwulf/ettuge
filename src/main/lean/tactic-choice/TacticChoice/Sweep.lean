import Lean
open Lean Meta Elab

/-!
# Tactic sweep

For each sampled theorem, state its type as a fresh goal and try each tactic of a
fixed portfolio on it, alone, with a heartbeat limit and a wall-clock limit,
recording success and time. A proof that uses the theorem itself, or anything
from a module its module does not import (so possibly proved from it), counts as
a failure, marked `leak`: the goal is posed as it was when it was proved, up to
the lemmas earlier in its own file.
One JSON object per goal goes to stdout.
-/

namespace TacticChoice

/-- The modules a module imports, transitively, with itself. -/
partial def importClosure (env : Environment) (mod : Name) : NameSet :=
  go {} [mod]
where
  go (seen : NameSet) : List Name → NameSet
    | [] => seen
    | m :: ms =>
      if seen.contains m then go seen ms else
      match env.getModuleIdx? m with
      | some i => go (seen.insert m) ((env.header.moduleData[i.toNat]!.imports.map (·.module)).toList ++ ms)
      | none => go (seen.insert m) ms

/-- How a proof found by a tactic can cheat: by using the theorem itself, or a
declaration from a module the theorem's module does not import (so one that
came later, and may have been proved from it). Auxiliary declarations the
tactic made are followed. -/
partial def leakOf (env0 env : Environment) (self : Name) (allowed : NameSet) (e : Expr) : Option String :=
  go {} e.getUsedConstants.toList
where
  go (seen : NameSet) : List Name → Option String
    | [] => none
    | n :: ns =>
      if n == self then some "uses itself"
      else if seen.contains n then go seen ns
      else if env0.contains n then
        match env0.getModuleIdxFor? n with
        | some i =>
          if allowed.contains env0.header.moduleNames[i.toNat]! then go (seen.insert n) ns
          else some s!"uses later {n}"
        | none => go (seen.insert n) ns
      else match env.find? n with
        | some ci =>
          let more := (ci.value?.map (·.getUsedConstants.toList)).getD [] ++ ci.type.getUsedConstants.toList
          go (seen.insert n) (more ++ ns)
        | none => go (seen.insert n) ns

structure Outcome where
  ok : Bool
  leak : Bool
  ms : Float
  why : String

def attempt (self : Name) (allowed : NameSet) (type : Expr) (tac : Syntax) (hb : Nat) (wallMs : UInt32) : MetaM Outcome := do
  let s ← saveState
  let env0 ← getEnv
  let tk ← IO.CancelToken.new
  let t0 ← IO.monoNanosNow
  let deadline := t0 + wallMs.toNat * 1000000
  let _ ← IO.asTask (prio := .dedicated) do
    while !(← tk.isSet) do
      if (← IO.monoNanosNow) ≥ deadline then tk.set else IO.sleep 20
  let r ← tryCatchRuntimeEx
    (withTheReader Core.Context (fun c => { c with maxHeartbeats := hb * 1000, cancelTk? := some tk }) <|
      withCurrHeartbeats do
        let mvar ← mkFreshExprMVar type (kind := .syntheticOpaque)
        let (gs, _) ← Lean.Elab.runTactic mvar.mvarId! tac
        if !gs.isEmpty then return (false, false, "goals remain")
        let pf ← instantiateMVars mvar
        if pf.hasSorry then return (false, false, "sorry")
        if pf.hasMVar then return (false, false, "mvars")
        match leakOf env0 (← getEnv) self allowed pf with
        | some why => return (false, true, why)
        | none => return (true, false, ""))
    (fun e => do
      let msg ← if e.isInterrupt then pure "wall limit" else
        if e.isMaxHeartbeat then pure "heartbeats" else
        (do let m ← e.toMessageData.toString; pure (String.ofList (((m.splitOn "\n").headD "").toList.take 80)))
      return (false, false, msg))
  let t1 ← IO.monoNanosNow
  tk.set
  s.restore
  let (ok, leak, why) := r
  return { ok, leak, ms := (t1 - t0).toFloat / 1e6, why }

/-- A stable 64-bit hash of a name, for sampling and sharding. -/
def nameHash (n : Name) : UInt64 := hash n.toString

/-- Equation, injectivity and other lemmas Lean generates, not stated by a person. -/
def isGenerated (n : Name) : Bool :=
  match n with
  | .str _ s => s.startsWith "eq_" || s ∈ ["injEq", "inj", "sizeOf_spec", "eq_def", "ext_iff", "congr_simp"]
      || s.startsWith "proof_" || s.startsWith "match_"
  | _ => true

def candidates (env : Environment) (prefixes : List Name) : Array (Name × Name) := Id.run do
  let mut out := #[]
  for (n, ci) in env.constants.map₁.toList do
    let .thmInfo _ := ci | continue
    if n.isInternal || isGenerated n || isInstanceCore env n then continue
    let some idx := env.getModuleIdxFor? n | continue
    let mod := env.header.moduleNames[idx.toNat]!
    unless prefixes.any (·.isPrefixOf mod) do continue
    out := out.push (n, mod)
  return out

def jsonOf (n mod : Name) (stmt : String) (res : Array (String × Outcome)) : Json :=
  Json.mkObj [("name", toJson n.toString), ("module", toJson mod.toString), ("goal", toJson stmt),
    ("tactics", Json.arr (res.map fun (t, o) => Json.mkObj
      [("t", toJson t), ("ok", toJson o.ok), ("leak", toJson o.leak),
       ("ms", toJson ((o.ms * 10).round / 10)), ("why", toJson o.why)]))]

/-- Sweep the sampled theorems of `shard` of `nshard`: those whose hash is `≡ shard`
modulo `nshard * every`, so `every` thins the sample. -/
def sweep (prefixes : List Name) (tactics : List String) (shard nshard every limit : Nat)
    (hb : Nat) (wallMs : UInt32) (out : System.FilePath) (maxGoalChars : Nat := 600) : MetaM Unit := do
  let env ← getEnv
  let stxs ← tactics.mapM fun t => do
    match Parser.runParserCategory env `tactic s!"(intros; {t})" with
    | .ok s => pure (t, s)
    | .error e => throwError "can't parse {t}: {e}"
  let cs := (candidates env prefixes).filter fun (n, _) =>
    (nameHash n).toNat % (nshard * every) == shard
  -- In hash order, so `limit` takes a sample rather than the alphabet's start.
  let cs := cs.qsort (fun a b => nameHash a.1 < nameHash b.1)
  let h ← IO.FS.Handle.mk out .write
  let mut done := 0
  for (n, mod) in cs do
    if done ≥ limit then break
    let some ci := env.find? n | continue
    let stmt ← withOptions (fun o => o.set `format.width (100000 : Nat)) do
      return toString (← ppExpr ci.type)
    if stmt.length > maxGoalChars then continue
    let allowed := importClosure env mod
    let mut res := #[]
    for (t, stx) in stxs do
      res := res.push (t, ← attempt n allowed ci.type stx hb wallMs)
    h.putStrLn (jsonOf n mod stmt res).compress
    h.flush
    done := done + 1

end TacticChoice
