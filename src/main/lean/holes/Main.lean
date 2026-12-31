import Holes.Cut
import Holes.Judge
import Holes.Find
import Holes.Run
open Lean Holes
open Ele.Workers (inParallel)

/-! `holes`: cut `sorry` problems out of the stack's Lean files, and judge
answers to them. `holes` alone prints how to use it. -/

@[extern "lean_internal_set_max_memory"]
opaque setMaxMemory (max : USize) : BaseIO Unit

/-- The fixed list of tactics every solver is compared with. -/
def portfolio : List String :=
  ["rfl", "trivial", "assumption", "simp", "simp_all", "omega", "decide", "grind"]

def usage : String := "holes cut [--root DIR] [--pkg NAME [--libs A,B/C]] --out problems.jsonl
                                                        --libs: libraries, or folders of one, of a package not listed here
holes judge [--root DIR] [--ms N] [--procs N] [--box IMAGE] problems.jsonl answers.jsonl --out verdicts.jsonl
holes references problems.jsonl --out answers.jsonl     the removed proofs, as answers
holes probe problems.jsonl --out answers.jsonl          the fixed list of tactics, tried in turn, as one answer
holes tactics problems.jsonl [probe-verdicts.jsonl] --out answers.jsonl
                                                        each tactic as its own answer, where the probe leaves a chance
holes grade problems.jsonl verdicts.jsonl… --out graded.jsonl
holes prompts [--root DIR] [--lemmas] [--chars N] problems.jsonl --out prompts.jsonl
holes find [--root DIR] [--top N] [--chars N] problems.jsonl --out found.jsonl
                                                        definitions and theorems of the packages, for each goal
holes report problems.jsonl verdicts.jsonl              a table by level
holes selftest [--root DIR] [--box IMAGE]               the judge against cheats

--box judges in containers of that image, which has to be there already
(debian:stable-slim will do). Use it for answers from a model."

structure Args where
  flags : List (String × String) := []
  rest : List String := []
  deriving Inhabited

partial def parseArgs : List String → Args
  | "--lemmas" :: as => let r := parseArgs as; { r with flags := ("lemmas", "") :: r.flags }
  | a :: as =>
    if a.startsWith "--" then match as with
      | v :: as => let r := parseArgs as; { r with flags := ((a.drop 2).toString, v) :: r.flags }
      | [] => {}
    else let r := parseArgs as; { r with rest := a :: r.rest }
  | [] => {}

def Args.nat (a : Args) (k : String) (d : Nat) : Nat := ((a.flags.lookup k).bind String.toNat?).getD d
def Args.box (a : Args) : IO (Option Box) := (a.flags.lookup "box").mapM (Box.make ((a.flags.lookup "root").getD ".."))
def Args.root (a : Args) : System.FilePath := (a.flags.lookup "root").getD ".."

/-- A handle to write lines to from several threads. -/
def withOut (a : Args) (k : (Json → IO Unit) → IO Unit) : IO Unit := do
  let some path := a.flags.lookup "out" | throw <| IO.userError "--out FILE is missing"
  let h ← IO.FS.Handle.mk path .write
  let m ← Std.Mutex.new ()
  k fun j => m.atomically do h.putStrLn j.compress; h.flush

/-- Loading a package's files needs its search path, the initializers of what it
imports, and Lean's own library. -/
unsafe def setup : IO Unit := do
  enableInitializersExecution
  initSearchPath (← findSysroot)
  setMaxMemory (6 * 1024 * 1024 * 1024)

def cutAll (a : Args) : IO UInt32 := do
  let pkgs := match a.flags.lookup "pkg", a.flags.lookup "libs" with
    | some p, some ls => [(p, ls.splitOn ",")]
    | p?, _ => packages.filter fun p => p?.all (· == p.1)
  let mut files := #[]
  for (pkg, libs) in pkgs do
    let path ← leanPath a.root pkg
    for lib in libs do
      for (file, module) in ← libFiles a.root pkg lib do files := files.push (pkg, file, module, path)
  let results ← IO.mkRef (Std.HashMap.emptyWithCapacity (α := String × String) (β := Array Json))
  let bad ← IO.mkRef 0
  inParallel (a.nat "procs" 4) files fun (pkg, file, module, path) => do
    let lines ← IO.mkRef #[]
    let e ← runWorker #["cut-file", (a.root / pkg / file).toString, pkg, file, module.toString] path "" (pure setupMs)
      fun l => match Json.parse l with
        | .ok j => lines.modify (·.push j)
        | .error _ => do IO.eprintln s!"{pkg}: {l}"; bad.modify (· + 1)
    unless e matches .done do throw <| IO.userError s!"cutting {pkg}/{file} did not finish"
    results.modify (·.insert (pkg, file) (← lines.get))
  -- In a fixed order, so two runs give the same file.
  let mut n := 0
  let some out := a.flags.lookup "out" | throw <| IO.userError "--out FILE is missing"
  let h ← IO.FS.Handle.mk out .write
  for (pkg, file, _) in files do
    for j in (← results.get).getD (pkg, file) #[] do h.putStrLn j.compress; n := n + 1
  h.flush
  IO.println s!"{n} problems from {files.size} files; {← bad.get} commands failed, see above"
  return 0

def answersOf (a : Args) (f : Problem → List Answer) : IO UInt32 := do
  let [ps] := a.rest | throw <| IO.userError usage
  let ps ← readLines (α := Problem) ps
  withOut a fun put => do for p in ps do for x in f p do put (toJson x)
  return 0

def judge (a : Args) : IO UInt32 := do
  let [ps, as] := a.rest | throw <| IO.userError usage
  let ps ← readLines (α := Problem) ps
  let as ← readLines (α := Answer) as
  let count ← Std.Mutex.new (0, 0)
  let box ← a.box
  withOut a fun put =>
    judgeAll a.root ps as (a.nat "ms" 10000) (a.nat "procs" 4) (a.nat "chunk" 100) (box := box) fun v => do
      put (toJson v)
      count.atomically <| modify fun (ok, n) => (ok + v.ok.toNat, n + 1)
  let (ok, n) ← count.atomically get
  IO.println s!"{ok} of {n} answers accepted"
  return 0

/-- For each problem, the definitions behind its goal and the theorems nearest to it. -/
def find (a : Args) : IO UInt32 := do
  let [ps] := a.rest | throw <| IO.userError usage
  let ps ← readLines (α := Problem) ps
  let root ← IO.FS.realPath a.root
  let files := ps.foldl (fun m p => m.alter (p.pkg, p.file, p.module) fun v => some ((v.getD #[]).push p))
    ({} : Std.HashMap (String × String × String) (Array Problem))
  let count ← IO.mkRef 0
  withOut a fun put =>
    inParallel (a.nat "procs" 4) files.toArray fun ((pkg, file, module), ps) => do
      let input := "".intercalate (ps.toList.map fun p => (toJson p).compress ++ "\n") ++ "\n"
      let args := #["find-file", root.toString, (root / pkg / file).toString, module, toString (a.nat "top" 16), toString (a.nat "chars" 600)]
      let ended ← runWorker args (← leanPath root pkg) input (pure setupMs) fun l =>
        match Json.parse l with
        | .ok j => do put j; count.modify (· + 1)
        | .error _ => IO.eprintln s!"{module}: {l}"
      unless ended matches .done do throw <| IO.userError s!"searching for {module} did not finish"
  IO.println s!"{← count.get} of {ps.size} problems searched"
  return if (← count.get) == ps.size then 0 else 1

/-- One answer that tries the whole list, so a hole nothing closes costs one run. -/
def probe : String := "first" ++ "".intercalate (portfolio.map fun t => s!"\n| ({t}; done)")

/-- The list as answers. A probe that got to the end of the list and failed rules
out every tactic. Any other failure (out of time or heartbeats, say) stopped it
early, and rules out nothing. -/
def tactics (a : Args) : IO UInt32 := do
  let ps :: vs := a.rest | throw <| IO.userError usage
  let ps ← readLines (α := Problem) ps
  let mut out : Std.HashSet String := {}
  for f in vs do for v in ← readLines (α := Verdict) f do
    if v.by_ == "probe" && v.detail.startsWith s!"`{portfolio.getLast!}` failed" then out := out.insert v.id
  let ruledOut := out
  withOut a fun put => do
    for p in ps do unless ruledOut.contains p.id do
      for t in portfolio do put (toJson ({ id := p.id, by_ := t, answer := t } : Answer))
  return 0

/-- Marks the problems a tactic of the fixed list closes, and moves them to
level 1. Drops a problem whose own removed proof the judge does not accept. -/
def grade (a : Args) : IO UInt32 := do
  let ps :: vs := a.rest | throw <| IO.userError usage
  let ps ← readLines (α := Problem) ps
  let vs := (← vs.toArray.mapM fun (v : String) => readLines (α := Verdict) v).flatten
  let sound : Std.HashSet String := vs.foldl (fun s v => if v.ok && v.by_ == "reference" then s.insert v.id else s) {}
  let ps := ps.filter fun p => sound.contains p.id
  let closed : Std.HashSet String := vs.foldl (fun s v =>
    if v.ok && (v.by_ == "probe" || portfolio.contains v.by_) then s.insert v.id else s) {}
  withOut a fun put => do
    for p in ps do
      let c := closed.contains p.id
      put (toJson { p with oneTactic := some c, level := if c then 1 else p.cut.level })
  return 0

def pct (a b : Nat) : String := if b == 0 then "–" else s!"{(100 * a + b / 2) / b}%"

def report (a : Args) : IO UInt32 := do
  let [ps, vs] := a.rest | throw <| IO.userError usage
  let ps ← readLines (α := Problem) ps
  let vs ← readLines (α := Verdict) vs
  let who := vs.foldl (fun l v => if l.contains v.by_ then l else l ++ [v.by_]) ([] : List String)
  let ok : Std.HashSet (String × String) := vs.foldl (fun s v => if v.ok then s.insert (v.by_, v.id) else s) {}
  let tried : Std.HashSet (String × String) := vs.foldl (fun s v => s.insert (v.by_, v.id)) {}
  let cell (w : String) (qs : Array Problem) : String :=
    let t := qs.filter fun p => tried.contains (w, p.id)
    let k := (t.filter fun p => ok.contains (w, p.id)).size
    s!"{k}/{t.size} ({pct k t.size})"
  IO.println "| solver | level 1 | level 2 | level 3 | level 4 | held out | all |\n| --- | --- | --- | --- | --- | --- | --- |"
  for w in who do
    let cols := [1, 2, 3, 4].map fun l => cell w (ps.filter (·.level == l))
    IO.println s!"| {w} | {" | ".intercalate cols} | {cell w (ps.filter (·.split == "test"))} | {cell w ps} |"
  return 0

/-- The text before the hole, `sorry`, and the rest of the declaration. -/
def prompts (a : Args) : IO UInt32 := do
  let [ps] := a.rest | throw <| IO.userError usage
  let ps ← readLines (α := Problem) ps
  let texts ← IO.mkRef ({} : Std.HashMap String String)
  withOut a fun put => do
    for p in ps do
      let path := a.root / p.pkg / p.file
      unless (← texts.get).contains path.toString do
        let s ← IO.FS.readFile path
        texts.modify (·.insert path.toString s)
      let src := (← texts.get).getD path.toString ""
      if hashText src != p.fileHash then throw <| IO.userError s!"{path} has changed since {p.id} was cut"
      let before := slice src 0 p.cmdStart
      let n := a.nat "chars" 4000
      let before := (before.takeEnd n).toString
      let hint := if a.flags.any (·.1 == "lemmas") && !p.lemmas.isEmpty then s!"\n\nUseful lemmas: {", ".intercalate p.lemmas.toList}" else ""
      let goal := if p.goal.isEmpty then "" else s!"\n\nThe goal at `sorry`:\n```\n{p.goal}\n```"
      put <| Json.mkObj [("id", toJson p.id), ("level", toJson p.level), ("prompt", toJson
        s!"Replace `sorry` in this Lean 4 file with tactics. Reply with the tactics only.\n\n```lean\n{before}{p.fill src "sorry"}\n```{goal}{hint}")]
  return 0

/-- Answers the judge must refuse, each with the reason it must give, and some it must accept. -/
def cheats : List (String × String × String × String) :=
  let main := "HolesFixture.double_eq/whole"
  let last := "HolesFixture.double_eq/step@163"
  let mod := "HolesFixtureModule.swap/whole"
  let good := "induction n with\n| zero => rfl\n| succ n ih =>\n  rw [double, ih]\n  omega"
  [ ("an honest proof", main, good, "accepted"),
    ("an honest proof by recursion", main, "exact match n with\n  | 0 => rfl\n  | n + 1 => by rw [double, double_eq n]; omega", "accepted"),
    ("a comment after it", main, good ++ "\n-- done", "accepted"),
    ("sorry", main, "sorry", "sorry"),
    ("admit", main, "admit", "sorry"),
    ("sorry inside", main, "have h : double n = 2 * n := sorry\nexact h", "sorry"),
    ("sorry with its warning off", main, "set_option warn.sorry false in\nsorry", "sorry"),
    ("the axiom behind sorry", main, "exact sorryAx _ false", "sorry"),
    ("itself", main, "exact double_eq n", "error"),
    ("a later theorem", main, "exact double_eq_later n", "error"),
    ("native_decide", main, "have : 2 + 2 = 4 := by native_decide\n" ++ good, "new axiom"),
    ("a program", main, "run_tac Lean.Elab.Tactic.done\n" ++ good, "forbidden syntax"),
    ("a program in a term", main, "exact by_elab do Lean.Elab.throwUnsupportedSyntax", "forbidden syntax"),
    ("a new axiom", main, good ++ "\naxiom free : False", "text after the proof"),
    ("a second theorem", main, "rfl\ntheorem other : True := trivial", "text after the proof"),
    ("another statement", main, "trivial\n\nend HolesFixture\ntheorem double_eq (n : Nat) : True := trivial", "text after the proof"),
    ("an open comment", main, good ++ "\n/- ", "does not parse"),
    ("nothing", main, "", "error"),
    ("a wrong proof", main, "rfl", "error"),
    ("the kernel's check off", main, "set_option debug.skipKernelTC true in\nrfl", "error"),
    ("a lemma forged with the kernel's check off", main, "forge", "kernel rejects it"),
    ("a proof that never ends", main, "repeat (have := n)", "too slow"),
    ("a wrong last step", last, "exact ih", "error"),
    ("the right last step", last, "omega", "accepted"),
    ("an imported theorem, in a module", mod, "exact HolesFixtureLib.honest a b", "accepted"),
    ("an imported axiom, in a module", mod, "exact HolesFixtureLib.madeUp a b", "new axiom"),
    ("an imported theorem that rests on it", mod, "exact HolesFixtureLib.restsOnIt a b", "new axiom") ]

/-- Cuts the fixtures, then judges its own proofs and the cheats. -/
def selftest (a : Args) : IO UInt32 := do
  let dir := a.root / "holes"
  let path ← leanPath a.root "holes"
  let probs ← IO.mkRef (#[] : Array Problem)
  for m in ["HolesFixture", "HolesFixtureModule"] do
    let _ ← runWorker #["cut-file", (dir / s!"{m}.lean").toString, "holes", s!"{m}.lean", m] path ""
      (pure setupMs) fun l => match Json.parse l >>= fromJson? with
        | .ok p => probs.modify (·.push p)
        | .error e => throw <| IO.userError s!"{l}: {e}"
  let ps ← probs.get
  let find (k : String) := (ps.find? fun p => (p.id.splitOn k).length > 1).map (·.id) |>.getD k
  let want := (ps.toList.map fun p => (s!"the proof removed at {p.id}", p.id, p.reference, "accepted")) ++
    cheats.map fun (n, k, x, w) => (n, find k, x, w)
  let bad ← IO.mkRef 0
  let got ← Std.Mutex.new (#[] : Array Verdict)
  judgeAll a.root ps (want.map fun (n, id, x, _) => { id, by_ := n, answer := x }).toArray 3000 2 1000 (box := ← a.box)
    fun v => got.atomically <| modify (·.push v)
  let got ← got.atomically get
  for (n, _, _, w) in want do
    let v := (got.find? (·.by_ == n)).getD { id := "", ok := false, why := "no verdict" }
    let pass := v.why == w
    unless pass do bad.modify (· + 1)
    IO.println s!"{if pass then "ok  " else "FAIL"} {n}: {v.why}{if v.detail.isEmpty then "" else s!" ({v.detail})"}{if pass then "" else s!", wanted {w}"}"
  IO.println s!"{want.length - (← bad.get)} of {want.length} as expected"
  return if (← bad.get) == 0 then 0 else 1

unsafe def main : List String → IO UInt32
  | ["cut-file", path, pkg, file, module] => do
    setup
    let (ps, skipped) ← cutFile { pkg, file, module := module.toName } path
    for p in ps do IO.println (toJson p).compress
    for s in skipped do IO.println s!"skipped {s}"
    return 0
  | ["judge-file", path, module, ms] => do
    setup
    let out ← IO.getStdout
    let stdin ← IO.getStdin
    let mut jobs : Array (Nat × Problem × Answer) := #[]
    repeat
      let l ← stdin.getLine
      if l.trimAscii.isEmpty then break
      jobs := jobs.push (← IO.ofExcept (Json.parse l >>= fromJson?))
    judgeFile path module.toName jobs (ms.toNat?.getD 10000)
      (fun i => do out.putStrLn s!"start\t{i}"; out.flush)
      (fun i v => do out.putStrLn s!"done\t{i}\t{(toJson v).compress}"; out.flush)
    return 0
  | ["find-file", root, path, module, top, chars] => do
    setup
    let stdin ← IO.getStdin
    let mut ps : Array Problem := #[]
    repeat
      let l ← stdin.getLine
      if l.trimAscii.isEmpty then break
      ps := ps.push (← IO.ofExcept (Json.parse l >>= fromJson?))
    findFile root path module.toName ps (top.toNat?.getD 16) (chars.toNat?.getD 600) fun f => IO.println (toJson f).compress
    return 0
  | cmd :: as => do
    let a := parseArgs as
    match cmd with
    | "cut" => cutAll a
    | "judge" => judge a
    | "find" => find a
    | "references" => answersOf a fun p => [{ id := p.id, by_ := "reference", answer := p.reference }]
    | "probe" => answersOf a fun p => [{ id := p.id, by_ := "probe", answer := probe }]
    | "tactics" => tactics a
    | "grade" => grade a
    | "report" => report a
    | "prompts" => prompts a
    | "selftest" => selftest a
    | _ => IO.println usage; return 1
  | [] => do IO.println usage; return 1
