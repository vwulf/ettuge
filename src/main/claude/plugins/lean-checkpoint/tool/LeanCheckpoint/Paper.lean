import Lean.Data.Json

/-!
# The paper's own statement of a result

The ettuge papers link each result to its Lean with a macro such as
`\src{Module}{line}`, defined from a GitHub base URL:

```latex
\newcommand\gh{https://github.com/vwulf/ettuge/blob/<sha>/src/main/lean/proofformer/ProofFormer/}
\newcommand\src[2]{\href{\gh #1.lean\#L#2}{\texttt{\scriptsize #1:#2}}}
```

`parse` reads a paper's preamble for those macros (and the plain `\newcommand`s,
which the review page hands to KaTeX), then every `theorem`, `proposition`,
`lemma`, `corollary` and `definition` environment with the source links inside it.
A declaration is matched to the environment that links to its file at a line
inside the declaration, so the review page can show the paper's statement beside
the Lean that proves it.
-/

namespace LeanCheckpoint.Paper
open Lean

structure Entry where
  /-- The paper's file name. -/
  paper : String
  /-- `theorem`, `lemma`, … -/
  kind : String
  title : String
  label : String
  /-- The environment's body, LaTeX, with `\leanref` and `\label` removed. -/
  body : String
  /-- `(path from the repository root, line)` of each source link in it. -/
  refs : Array (String × Nat)
deriving ToJson, FromJson, Inhabited

structure Paper where
  file : String
  entries : Array Entry
  /-- `\name` ↦ body (with `#1`, … for arguments), for KaTeX. -/
  macros : Array (String × String)

/-- Remove `%` comments (an unescaped `%` to the end of the line). -/
def stripComments (s : String) : String :=
  "\n".intercalate <| (s.splitOn "\n").map fun l => Id.run do
    let cs := l.toList.toArray
    let mut i := 0
    while i < cs.size do
      if cs[i]! == '%' && (i == 0 || cs[i - 1]! != '\\') then
        return String.ofList (cs.extract 0 i).toList
      i := i + 1
    return l

/-- The balanced group that opens at `i` with `o` (`{` or `[`): its contents and
the index after it. -/
def group (cs : Array Char) (i : Nat) (o c : Char) : Option (String × Nat) := Id.run do
  if i ≥ cs.size || cs[i]! != o then return none
  let mut depth := 0
  let mut j := i
  while j < cs.size do
    let ch := cs[j]!
    if ch == '\\' then j := j + 2; continue
    if ch == o then depth := depth + 1
    else if ch == c then
      depth := depth - 1
      if depth == 0 then return some (String.ofList (cs.extract (i + 1) j).toList, j + 1)
    j := j + 1
  return none

def skipSpace (cs : Array Char) (i : Nat) : Nat := Id.run do
  let mut j := i
  while j < cs.size && cs[j]!.isWhitespace do j := j + 1
  return j

/-- Does `pat` occur in `cs` at `i`? -/
def at? (cs : Array Char) (i : Nat) (pat : String) : Bool :=
  let p := pat.toList.toArray
  i + p.size ≤ cs.size && (List.range p.size).all fun k => cs[i + k]! == p[k]!

/-- Every index where `pat` occurs. -/
def findAll (cs : Array Char) (pat : String) : Array Nat := Id.run do
  let mut out := #[]
  for i in [0:cs.size] do
    if at? cs i pat then out := out.push i
  return out

/-- A command name `\abc` at `i`: the name with its backslash, and the index after. -/
def cmdName (cs : Array Char) (i : Nat) : Option (String × Nat) := Id.run do
  if i ≥ cs.size || cs[i]! != '\\' then return none
  let mut j := i + 1
  while j < cs.size && cs[j]!.isAlpha do j := j + 1
  if j == i + 1 then return none
  return some (String.ofList (cs.extract i j).toList, j)

/-- `\newcommand\name[n]{body}` and `\newcommand{\name}[n]{body}`. -/
def newcommands (cs : Array Char) : Array (String × Nat × String) := Id.run do
  let mut out := #[]
  for i in findAll cs "\\newcommand" do
    let j := skipSpace cs (i + "\\newcommand".length)
    let named : Option (String × Nat) := match group cs j '{' '}' with
      | some (n, j') => some (n.trimAscii.toString, j')
      | none => cmdName cs j
    let some (name, j) := named | continue
    if name.isEmpty then continue
    let j := skipSpace cs j
    let (nargs, j) := match group cs j '[' ']' with
      | some (n, j') => (n.trimAscii.toString.toNat?.getD 0, skipSpace cs j')
      | none => (0, j)
    if let some (body, _) := group cs j '{' '}' then out := out.push (name, nargs, body)
  return out

/-- The repository path after `/blob/<sha>/` in a GitHub URL. -/
def blobPath (url : String) : Option String :=
  match url.splitOn "/blob/" with
  | [_, rest] => match rest.splitOn "/" with
    | _ :: path => some ("/".intercalate path)
    | [] => none
  | _ => none

def envKinds : List String := ["theorem", "proposition", "lemma", "corollary", "definition"]

/-- Remove every `\cmd{…}` (one group) from `s`. -/
def dropCmd (s : String) (cmd : String) : String := Id.run do
  let cs := s.toList.toArray
  let mut out : Array Char := #[]
  let mut i := 0
  while i < cs.size do
    if at? cs i cmd then
      match group cs (skipSpace cs (i + cmd.length)) '{' '}' with
      | some (_, j) => i := j; continue
      | none => pure ()
    out := out.push cs[i]!
    i := i + 1
  return String.ofList out.toList

def parse (file : String) (text : String) : Paper := Id.run do
  let text := stripComments text
  let cs := text.toList.toArray
  let defs := newcommands cs
  -- base URL macros, then link macros that use them
  let bases := defs.filterMap fun (n, k, b) => if k == 0 then (blobPath b.trimAscii.toString).map (n, ·) else none
  let links := defs.filterMap fun (n, k, b) =>
    if k ≥ 2 then (bases.find? fun (bn, _) => (b.splitOn (bn ++ " ")).length > 1 || (b.splitOn (bn ++ "#")).length > 1).map fun (_, dir) => (n, dir)
    else none
  let macros := defs.filterMap fun (n, k, b) =>
    if (b.splitOn "\\href").length > 1 || (bases.any (·.1 == n)) then none
    else some (n, if k == 0 then b else b)
  let mut entries := #[]
  for kind in envKinds do
    let opener := s!"\\begin\{{kind}}"
    let closer := s!"\\end\{{kind}}"
    for i in findAll cs opener do
      let j := i + opener.length
      let (title, j) := match group cs (skipSpace cs j) '[' ']' with
        | some (t, j') => (t, j')
        | none => ("", j)
      let some e := (List.range (cs.size - j)).find? (fun k => at? cs (j + k) closer) | continue
      let body := String.ofList (cs.extract j (j + e)).toList
      let bcs := body.toList.toArray
      let mut refs := #[]
      for (ln, dir) in links do
        for p in findAll bcs ln do
          let q := p + ln.length
          -- `\src` must not be the start of a longer name (`\srcg`)
          if q < bcs.size && bcs[q]!.isAlpha then continue
          if let some (m, q) := group bcs (skipSpace bcs q) '{' '}' then
            if let some (l, _) := group bcs (skipSpace bcs q) '{' '}' then
              if let some n := l.trimAscii.toString.toNat? then
                refs := refs.push (dir ++ m.trimAscii.toString ++ ".lean", n)
      if refs.isEmpty then continue
      let labels := (findAll bcs "\\label").filterMap fun p => (group bcs (skipSpace bcs (p + 6)) '{' '}').map (·.1)
      let clean := dropCmd (dropCmd body "\\leanref") "\\label"
      entries := entries.push { paper := file, kind, title, label := labels[0]?.getD "",
                                body := clean.trimAscii.toString, refs }
  return { file, entries, macros := macros.map fun (n, b) => (n, b) }

/-- The entry that links to `path` at a line in `[line, endLine]`, if one does. -/
def Paper.find? (p : Paper) (path : String) (line endLine : Nat) : Option Entry :=
  p.entries.find? fun e => e.refs.any fun (f, n) => f == path && line ≤ n && n ≤ endLine

end LeanCheckpoint.Paper
