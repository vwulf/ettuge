/-!
# Finding checkpoints in a Lean file

A checkpoint is a module doc whose first line is a Markdown heading that starts
with `Checkpoint:`:

```lean
/-! ## Checkpoint: Softmax rows sum to one
What to look at: the `#eval` below prints each row's sum. -/
#eval ...
#guard ...
```

The checkpoint runs from that doc comment to the next module doc that opens with
a heading at the same level or above (or with another checkpoint), or to the end
of the file. The text after the heading line is the note for the reviewer.
-/

namespace LeanCheckpoint

/-- A module doc (`/-! … -/`) in the source, with 1-based, inclusive line numbers. -/
structure DocBlock where
  startLine : Nat
  endLine : Nat
  /-- The lines between the delimiters, starting with the rest of the opening line. -/
  body : Array String
deriving Inhabited

/-- The rest of the line after the opening of a module doc, if the line starts one. -/
private def opensModuleDoc (line : String) : Option String :=
  let t := line.trimAsciiStart.toString
  if t.startsWith "/-!" then some (t.drop 3).toString else none

private def closePos? (s : String) : Option String :=
  match s.splitOn "-/" with
  | [_] => none
  | first :: _ => some first
  | [] => none

/-- All module docs, in order. Nested comments inside a module doc are not handled. -/
def moduleDocs (lines : Array String) : Array DocBlock := Id.run do
  let mut out : Array DocBlock := #[]
  let mut i := 0
  while i < lines.size do
    match opensModuleDoc lines[i]! with
    | none => i := i + 1
    | some rest =>
      match closePos? rest with
      | some inner =>
        out := out.push { startLine := i + 1, endLine := i + 1, body := #[inner] }
        i := i + 1
      | none =>
        let mut body := #[rest]
        let mut j := i + 1
        let mut closed := false
        while j < lines.size && !closed do
          match closePos? lines[j]! with
          | some inner => body := body.push inner; closed := true
          | none => body := body.push lines[j]!; j := j + 1
        out := out.push { startLine := i + 1, endLine := min (j + 1) lines.size, body }
        i := j + 1
  return out

/-- The first non-blank line of a doc and the lines after it. -/
def DocBlock.headAndRest (d : DocBlock) : Option (String × Array String) :=
  match d.body.findIdx? (fun l => !l.trimAscii.toString.isEmpty) with
  | none => none
  | some k => some (d.body[k]!.trimAscii.toString, d.body.extract (k + 1) d.body.size)

/-- `## Title` gives `(2, "Title")`. -/
def heading? (line : String) : Option (Nat × String) :=
  let hashes := line.takeWhile (· == '#')
  let n := hashes.toString.length
  if n == 0 then none
  else
    let rest := (line.drop n).toString
    if rest.startsWith " " then some (n, rest.trimAscii.toString) else none

/-- `Checkpoint: Title` (any case) gives `Title`. -/
def checkpointTitle? (title : String) : Option String :=
  let pre := "checkpoint:"
  if (title.take pre.length).toString.toLower == pre then
    some (title.drop pre.length).toString.trimAscii.toString
  else none

/-- A stable id from a title: lower case, letters and digits, words joined by `-`. -/
def slug (s : String) : String :=
  let s := String.ofList (s.toList.filter fun c => c != '\'' && c != '’')
  let words := (s.toLower.map fun c => if c.isAlphanum then c else ' ').splitOn " "
  "-".intercalate (words.filter (!·.isEmpty))

/-- A checkpoint's place in the source. -/
structure Region where
  id : String
  title : String
  note : String
  /-- The checkpoint's doc comment starts here. -/
  docLine : Nat
  /-- First and last line of the code after the doc comment (may be empty: `codeEnd < codeStart`). -/
  codeStart : Nat
  codeEnd : Nat
deriving Inhabited

private def trimBlankEnd (lines : Array String) (start stop : Nat) : Nat := Id.run do
  let mut e := stop
  while e ≥ start && e > 0 && lines[e - 1]!.trimAscii.toString.isEmpty do e := e - 1
  return e

/-- The checkpoints of a file, and the page title and introduction (from the first `#` heading). -/
def regions (lines : Array String) : Array Region × Option (String × String) := Id.run do
  let docs := moduleDocs lines
  -- (doc, level, checkpoint title?) for each doc that opens with a heading
  let heads : Array (DocBlock × Nat × Option String × String × Array String) :=
    docs.filterMap fun d => do
      let (h, rest) ← d.headAndRest
      let (lvl, t) ← heading? h
      pure (d, lvl, checkpointTitle? t, t, rest)
  let mut intro : Option (String × String) := none
  for (_, lvl, cp, t, rest) in heads do
    if intro.isNone && lvl == 1 && cp.isNone then
      intro := some (t, "\n".intercalate (rest.toList.map (·.trimAscii.toString)) |>.trimAscii.toString)
  let mut out : Array Region := #[]
  let mut used : List String := []
  for k in [0:heads.size] do
    let (d, lvl, cp, _, rest) := heads[k]!
    match cp with
    | none => pure ()
    | some title =>
      -- the next heading at this level or above, or the next checkpoint
      let next := (heads.extract (k + 1) heads.size).find? fun (_, l, c, _, _) => l ≤ lvl || c.isSome
      let stop := match next with
        | some (d', _, _, _, _) => d'.startLine - 1
        | none => lines.size
      let mut codeStart := d.endLine + 1
      while codeStart ≤ stop && codeStart ≤ lines.size && lines[codeStart - 1]!.trimAscii.toString.isEmpty do
        codeStart := codeStart + 1
      let codeEnd := trimBlankEnd lines codeStart stop
      let base := if (slug title).isEmpty then s!"checkpoint-{out.size + 1}" else slug title
      let mut id := base
      let mut n := 2
      while used.contains id do
        id := s!"{base}-{n}"; n := n + 1
      used := id :: used
      out := out.push {
        id, title, docLine := d.startLine, codeStart, codeEnd
        note := ("\n".intercalate (rest.toList.map (·.trimAscii.toString))).trimAscii.toString }
  return (out, intro)

/-- The names a checkpoint is about, as written: what it declares (`theorem`,
`lemma`, `def`, `abbrev`) and what it inspects (`#print axioms`, `#check`, `#math`).
The review page shows each one's mathematics beside the code. -/
def mentionedNames (lines : Array String) : Array String := Id.run do
  let modifiers := ["private", "protected", "noncomputable", "partial", "unsafe", "nonrec"]
  let decls := ["theorem", "lemma", "def", "abbrev"]
  let isIdent (w : String) := !w.isEmpty && (w.front.isAlpha || w.front == '_' || w.front.toNat > 127)
  let mut out : Array String := #[]
  for l in lines do
    let mut t := l.trimAscii.toString
    -- drop leading attributes `@[...]`
    while t.startsWith "@[" do
      match t.splitOn "]" with
      | _ :: rest => t := ("]".intercalate rest).trimAscii.toString
      | [] => t := ""
    let ws := (t.splitOn " ").filter (!·.isEmpty)
    let ws := ws.dropWhile modifiers.contains
    let name? : Option String :=
      match ws with
      | kw :: n :: _ => if decls.contains kw then some n else none
      | _ => none
    let name? := name? <|> match ws with
      | "#print" :: "axioms" :: n :: _ => some n
      | "#check" :: n :: _ => some ((n.dropWhile (· == '@')).toString)
      | "#math" :: n :: _ => some n
      | _ => none
    if let some n := name? then
      if isIdent n && !out.contains n then out := out.push n
  return out

/-- The `import` lines at the top of a file. -/
def imports (lines : Array String) : Array String :=
  lines.filterMap fun l =>
    let t := l.trimAscii.toString
    if t.startsWith "import " then some (t.drop 7).toString.trimAscii.toString else none

end LeanCheckpoint
