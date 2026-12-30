import Ele.Nearest
import Std.Data.HashMap
import Std.Data.HashSet

/-!
# Keywords: search by shared words

BM25, the usual keyword search. A document scores for each word of the question that it
holds: more if few documents hold that word, more (but less and less) if it holds the
word often, and less if it is long. It needs no model, and it is the measure that a
search by meaning (`Ele.Vectors`) has to beat.

What counts as a word is the caller's choice: documents and questions come in as lists
of words. The score is computed in floats and rounded once, to millionths, so that the
order of the answers is a fact about integers and `search_best` applies.
-/

namespace Ele

structure Keywords where
  /-- How often each word is in each document. -/
  counts : Array (Std.HashMap String Nat) := #[]
  /-- Words in each document. -/
  lengths : Array Nat := #[]
  /-- In how many documents each word is. -/
  spread : Std.HashMap String Nat := {}
  /-- Words in all documents together. -/
  total : Nat := 0

namespace Keywords

def count (k : Keywords) : Nat := k.counts.size

/-- How often each word is among `words`. -/
def tally (words : List String) : Std.HashMap String Nat :=
  words.foldl (fun m w => m.insert w (m.getD w 0 + 1)) {}

/-- `spread`, with one more document. -/
def addSpread (spread : Std.HashMap String Nat) (tf : Std.HashMap String Nat) : Std.HashMap String Nat :=
  tf.fold (fun m w _ => m.insert w (m.getD w 0 + 1)) spread

/-- Add a document, given as its words. -/
def push (k : Keywords) (words : List String) : Keywords :=
  let tf := tally words
  { counts := k.counts.push tf
    lengths := k.lengths.push words.length
    spread := addSpread k.spread tf
    total := k.total + words.length }

/-- A count as a float, through a machine integer: it is needed for each word found. -/
@[inline] def float (n : Nat) : Float := n.toUInt64.toFloat

/-- What a word is worth: `ln(1 + (N - n + ½) / (n + ½))`, if `n` of `N` documents hold it. -/
def worthOf (count : Nat) : Option Nat → Float
  | none => 0
  | some n => (1 + (float count - float n + 0.5) / (float n + 0.5)).log

def worth (k : Keywords) (word : String) : Float := worthOf k.count k.spread[word]?

/-- The question's words, each once, with their worth. -/
def ask (k : Keywords) (words : List String) : List (String × Float) :=
  (Std.HashSet.ofList words).toList.map fun w => (w, k.worth w)

/-- What a word adds to the score of a document of `length` words that holds it `c` times,
with the usual `k₁ = 1.2` and `b = 0.75`. -/
@[inline] def gain (count total : Nat) (worth : Float) (c length : Nat) : Float :=
  worth * float c * 2.2 / (float c + 1.2 * (0.25 + 0.75 * float length * float count / float total))

/-- A score in millionths. -/
def rounded (x : Float) : Int := (x * 1000000).round.toInt64.toInt

/-- Document `i`'s score. -/
def score (k : Keywords) (question : List (String × Float)) (i : Nat) : Int :=
  rounded (question.foldl (init := 0.0) fun s (w, worth) =>
    match k.counts[i]![w]? with
    | none => s
    | some c => s + gain k.count k.total worth c k.lengths[i]!)

/-- The `n` documents that score highest, best first. -/
def search (k : Keywords) (n : Nat) (words : List String) : List Nearest.Hit :=
  let question := k.ask words
  Nearest.search n k.count (k.score question)

/-- **These are the `n` best by the score above**: none that was left out has a higher one. -/
theorem search_best (k : Keywords) (n : Nat) (words : List String) :
    Nearest.Best n k.count (k.score (k.ask words)) (k.search n words) :=
  Nearest.search_best ..

private def three : Keywords :=
  ["the cat sat", "the dog sat on the cat", "a bird"].foldl (fun k s => k.push (s.splitOn " ")) {}

#guard (three.search 3 ["cat"]).map (·.id) == [0, 1, 2]
#guard (three.search 1 ["the", "dog"]).map (·.id) == [1]
#guard ((three.search 3 ["fish"]).map (·.score)) == [0, 0, 0]

end Keywords
end Ele
