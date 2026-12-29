import LMProof.BertText

/-!
# From a page to passages

A passage is one plain paragraph of a Markdown page, 45 to 170 words long: long enough
to say something, and short enough for a small model to read. Code, tables, headings,
lists and displayed formulas are left out. These are the rules of the retrieval test
(`src/main/python/retrieval-test/paras.py`), so that the same passages are searched.
-/

namespace LMProofSearch.Pages

/-- A passage and the page it is on. -/
structure Passage where
  page : String
  text : String
  deriving Repr, BEq, Inhabited, Lean.ToJson, Lean.FromJson

private abbrev Chars := List Char

/-- What follows the first `stop`, if there is one. -/
private def after (stop : Chars) : Chars → Option Chars
  | [] => if stop.isEmpty then some [] else none
  | c :: cs => if stop.isPrefixOf (c :: cs) then some ((c :: cs).drop stop.length) else after stop cs

/-- Without what is between three backquotes and the next three. -/
private partial def noCode : Chars → Chars
  | '`' :: '`' :: '`' :: cs =>
    match after ['`', '`', '`'] cs with
    | some rest => noCode rest
    | none => '`' :: noCode ('`' :: '`' :: cs)
  | c :: cs => c :: noCode cs
  | [] => []

/-- Without `<…>`. -/
private partial def noTags : Chars → Chars
  | '<' :: cs =>
    if cs.head? == some '>' then '<' :: noTags cs
    else match after ['>'] cs with
      | some rest => noTags rest
      | none => '<' :: noTags cs
  | c :: cs => c :: noTags cs
  | [] => []

/-- `[words](address)` becomes `words`. -/
private partial def noLinks : Chars → Chars
  | '[' :: cs =>
    let words := cs.takeWhile (· != ']')
    match cs.drop words.length with
    | ']' :: '(' :: rest =>
      match after [')'] rest with
      | some rest => words ++ noLinks rest
      | none => '[' :: noLinks cs
    | _ => '[' :: noLinks cs
  | c :: cs => c :: noLinks cs
  | [] => []

private def noFrontMatter (text : String) : String :=
  if text.startsWith "---" then
    match after "\n---\n".toList (text.toList.drop 3) with
    | some rest => String.ofList rest
    | none => text
  else text

/-- The words of a text, cut at white space. -/
def split (cs : List Char) : List String := Id.run do
  let mut out := #[]
  let mut word := ""
  for c in cs do
    if LMProof.Unicode.isSpace c then
      if !word.isEmpty then out := out.push word
      word := ""
    else word := word.push c
  return (if word.isEmpty then out else out.push word).toList

/-- The paragraphs that blank lines set apart. -/
private def paragraphs (text : String) : List String := Id.run do
  let mut out := #[]
  let mut lines : Array String := #[]
  for line in text.splitOn "\n" do
    if line.toList.all LMProof.Unicode.isSpace then
      out := out.push ("\n".intercalate lines.toList)
      lines := #[]
    else lines := lines.push line
  return (out.push ("\n".intercalate lines.toList)).toList

/-- The passages of a page. -/
def passages (page text : String) : List Passage :=
  let plain := String.ofList (noTags (noCode (noFrontMatter text).toList))
  (paragraphs plain).filterMap fun p =>
    let words := split ((noLinks p.toList).filter fun c => c != '*' && c != '`')
    let text := " ".intercalate words
    let kept := 45 ≤ words.length && words.length ≤ 170 && !"|#-{>".toList.any (text.startsWith ·.toString) &&
      (text.splitOn "$$").length == 1 && (text.splitOn "\\(").length == 1
    if kept then some { page, text } else none

private def long (n : Nat) : String := " ".intercalate (List.replicate n "word")

#guard passages "p" s!"---\ntitle: x\n---\n# Heading\n\n[a](b) *very* <b>{long 50}</b>\n\n```\n{long 60}\n```\n\nshort" ==
  [⟨"p", s!"a very {long 50}"⟩]
#guard passages "p" s!"- {long 50}\n\n{long 171}" == []

end LMProofSearch.Pages
