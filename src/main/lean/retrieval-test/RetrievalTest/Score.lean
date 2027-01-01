import LMProofSearch.Store

/-!
# Is an answer right?

It is if it holds one of the accepted answers as whole words. Words are those of the keyword search: lower case, without
accents, punctuation, *a*, *an* and *the*. Before that, a raised or lowered letter or digit becomes a plain one, so that
"CO₂" is "co2". The first run got that from Unicode's NFKD; here it is done for the signs that are in its texts.
-/

namespace RetrievalTest

private def plainForms : Std.HashMap Char (List Char) := Id.run do
  let signs := "²³¹ʲʳᵀᵈᵏᵗᵢ⁰ⁱ⁴⁵⁶⁷⁸⁹ⁿ₀₁₂₃₄ₖₘₙₜℂℍℓℕℚℝℤⱼ𝐏𝒪𝔽𝔾"
  let plain := "231jrtdkti0i456789n01234kmntchlnqrzjpofg"
  return .ofList ((signs.toList.zip (plain.toList.map ([·]))) ++ [('½', "1/2".toList), ('⅓', "1/3".toList)])

def words (text : String) : List String :=
  LMProofSearch.words (String.ofList (text.toList.flatMap fun c =>
    if LMProof.Unicode.isSpace c then [' '] else plainForms.getD c [c]))

#guard words "two\nlines" == ["two", "lines"]
#guard words "CO₂, 10⁻³ and 3½ at the café" == ["co2", "10", "3", "and", "31", "2", "at", "cafe"]

/-- Whether the words `p` stand somewhere in `text`, next to each other. -/
def within (p : List String) : List String → Bool
  | [] => p.isEmpty
  | w :: ws => p.isPrefixOf (w :: ws) || within p ws

/-- Whether `text` holds one of `answers`. An answer without words is never held. -/
def holds (text : String) (answers : List String) : Bool :=
  let ws := words text
  answers.any fun a => let p := words a; !p.isEmpty && within p ws

#guard holds "It was the Denver Broncos." ["Broncos", "the Denver"]
#guard !holds "the lungs" ["lung"] && !holds "anything" ["the", ""]
#guard holds "In Mādhava's verse" ["madhava s verse"]

end RetrievalTest
