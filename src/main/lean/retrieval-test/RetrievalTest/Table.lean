import RetrievalTest.Ask

/-!
# The table

The share of right answers by set of questions and condition, with 95% intervals of the differences, by resampling
questions.
-/

namespace RetrievalTest

/-- Rounded to a whole number, and halves to the even one. -/
def toWhole (x : Float) : Int :=
  let f := x.floor
  let n := f.toInt64.toInt
  if x - f > 0.5 || (x - f == 0.5 && n % 2 != 0) then n + 1 else n

def percent (x : Float) : String := s!"{toWhole (x * 100)}%"
def signed (x : Float) : String :=
  let n := toWhole (x * 100)
  if n == 0 && x < 0 then "-0%" else if n < 0 then s!"{n}%" else s!"+{n}%"

#guard (percent 0.125, percent 0.135, signed (-0.07), signed (-0.001), signed 0) == ("12%", "14%", "-7%", "-0%", "+0%")

def mean (xs : Array Int) : Float := Float.ofInt (xs.foldl (· + ·) 0) / xs.size.toFloat

/-- The middle 95% of the means of 2,000 resamples. -/
def interval (r : Random) (xs : Array Int) : String × Random := Id.run do
  let mut r := r
  let mut means := #[]
  for _ in [0:2000] do
    let (ys, r') := r.choices xs xs.size
    r := r'
    means := means.push (mean ys)
  let m := means.qsort (· < ·)
  return (s!"{signed m[50]!} to {signed m[1949]!}", r)

/-- Which answers are right, by question and condition. -/
abbrev Right := Std.HashMap (String × String) Bool

def judge (items : Array Item) (answers : Array Answer) : Right := Id.run do
  let accepted : Std.HashMap String (List String) := .ofList (items.map fun i => (i.id, i.answers)).toList
  let mut out := ∅
  for a in answers do
    if let some want := accepted[a.id]? then out := out.insert (a.id, a.cond) (holds a.out want)
  return out

def sets : List String := ["squad", "ettuge", "ettuge-reworded"]

/-- The conditions of a run, and the questions of a set that were asked under all of them. -/
def asked (items : Array Item) (right : Right) (set : String) : List Cond × Array Item :=
  let conds := Cond.all.filter fun c => items.any fun i => right.contains (i.id, c.name)
  let mine := items.filter fun i => i.set == set && conds.all fun c => right.contains (i.id, c.name)
  (if mine.isEmpty then [] else conds, mine)

def table (items : Array Item) (runs : List (String × Right)) : IO Unit := do
  let mut r := Random.new 1
  for (name, right) in runs do
    for set in sets do
      let (conds, mine) := asked items right set
      let score := fun (c : Cond) => mine.map fun i => if right[(i.id, c.name)]?.getD false then (1 : Int) else 0
      IO.println s!"{name}, {set}, {mine.size} questions: {", ".intercalate (conds.map fun c => s!"{c.name} {percent (mean (score c))}")}"
      let mut changes := []
      for (a, b) in [(Cond.none, Cond.right), (.right, .top1), (.top1, .top5), (.top5, .rev5)] do
        if conds.contains a && conds.contains b then
          let (text, r') := interval r ((score b).zipWith (· - ·) (score a))
          r := r'
          changes := changes ++ [s!"{a.name} to {b.name} {text}"]
      IO.println s!"    {", ".intercalate changes}"
      if conds.contains .five then
        let places := (List.range 5).map fun w =>
          let here := (mine.zip (score .five)).filter (·.1.where == w)
          s!"{here.foldl (fun n p => n + p.2) 0}/{here.size}"
        IO.println s!"    right passage at place 1 to 5 of five: {" ".intercalate places}"

/-- Two runs of the same questions side by side: the scores, on how many they disagree, and how many answers are the same text. -/
def compare (items : Array Item) (a b : Array Answer) : IO Unit := do
  let (ra, rb) := (judge items a, judge items b)
  let text : Std.HashMap (String × String) String := .ofList (b.map fun x => ((x.id, x.cond), x.out)).toList
  let mut r := Random.new 1
  let mut all := (0, 0, 0)
  for set in sets do
    for c in Cond.all do
      let mine := items.filter fun i => i.set == set && ra.contains (i.id, c.name) && rb.contains (i.id, c.name)
      if mine.isEmpty then continue
      let score := fun (r : Right) => mine.map fun i => if r[(i.id, c.name)]?.getD false then (1 : Int) else 0
      let (x, y) := (score ra, score rb)
      let d := y.zipWith (· - ·) x
      let ids := Std.HashSet.ofArray (mine.map (·.id))
      let same := (a.filter fun u => u.cond == c.name && ids.contains u.id && text[(u.id, u.cond)]? == some u.out).size
      let differ := (d.filter (· != 0)).size
      let (i, r') := interval r d
      r := r'
      all := (all.1 + mine.size, all.2.1 + same, all.2.2 + differ)
      IO.println s!"{set}, {c.name}, {mine.size} questions: {percent (mean x)} and {percent (mean y)}, change {i}; judged differently {differ}, same text {same}"
  IO.println s!"all: {all.1} answers, the same text {all.2.1}, judged differently {all.2.2}"

end RetrievalTest
