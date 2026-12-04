/-
Worked checks. Each example is one the Kāśikā or the Siddhānta-kaumudī gives under
the sūtra named (as ashtadhyayi.com shows them), written in SLP1.
Visarga is not modelled yet, so final ḥ is left off the words.
-/
import Panini.AcSandhi
import Panini.Sutrapatha

namespace Panini.Examples

open Panini

/-! ## 1.1.71 and 1.3.3: pratyāhāras -/

theorem ac_is : ac = [.a, .i, .u, .f, .x, .e, .o, .E, .O] := by decide
theorem ik_is : ik = [.i, .u, .f, .x] := by decide
theorem yaR_is : yaR = [.y, .v, .r, .l] := by decide

#guard ak == [.a, .i, .u, .f, .x]
#guard eN == [.e, .o]
#guard ec == [.e, .o, .E, .O]
#guard aic == [.E, .O]
-- the two readings of aṇ
#guard aR1 == [.a, .i, .u]
#guard aR2 == [.a, .i, .u, .f, .x, .e, .o, .E, .O, .h, .y, .v, .r, .l]
-- hal lists h twice (hayavaraṭ and hal): 34 places, 33 distinct consonants
#guard hal.length == 34
#guard (dedup hal).length == 33
#guard jhal.length == 24
-- the it-markers 1.3.3 finds, in order
#guard (upadesa.filter (·.2)).map (·.1) == [.R, .k, .N, .c, .w, .R, .m, .Y, .z, .S, .v, .y, .r, .l]
-- the circle in 1.3.3 closes: every marker it found is a member of the hal it helps form
#guard (upadesa.filter (·.2)).all (fun p => hal.contains p.1)

/-! ## 1.1.9, 1.1.10: savarṇa -/

#guard savarna .i .I
#guard savarna .k .N                  -- the nose is not part of āsya
#guard tulyasyaPrayatna .i .S         -- 1.1.9 alone would make i and ś savarṇa
#guard !savarna .i .S                 -- 1.1.10 stops it (Kāśikā: dadhi śītam)
#guard !savarna .A .h                 -- SK on 1.1.69: hakārasyākāro na savarṇaḥ
#guard savarna .I .S                  -- SK on 6.1.101: the ban does not reach ī and ś
#guard !savarna .e .E                 -- SK on 1.1.69: e/ai not savarṇa
#guard savarna .f .x                  -- vārttika: ṛ and ḷ are savarṇa
#guard Varna.all.filter (savarna .r) == [.r]       -- Kāśikā: repha has no savarṇa
#guard Varna.all.filter (savarna .k) == [.N, .G, .g, .K, .k]

/-! ## 1.1.69, 1.1.70, 1.1.1, 1.1.2, 1.2.27 -/

#guard acS == [.a, .A, .i, .I, .u, .U, .f, .F, .x, .e, .o, .E, .O]
#guard !(acS.contains .S)             -- why 1.1.10's ac had to be the bare list
#guard grahana .f == [.f, .F, .x]     -- SK: ṛkāras triṃśataḥ (with ḷ)
#guard tapara .a == [.a]
#guard vrddhi == [.A, .E, .O]
#guard guna == [.a, .e, .o]
#guard dirgha == [.A, .I, .U, .F, .e, .o, .E, .O]

/-! ## 1.1.50 and 1.1.51 -/

#guard antaratama guna [.a, .i] == some .e
#guard antaratama guna [.a, .u] == some .o
#guard antaratama guna [.a, .f] == some .a
#guard antaratama yaR [.u] == some .v
#guard antaratama yaR [.x] == some .l
#guard rapara [.a, .f] .a == [.a, .r]
#guard rapara [.a, .x] .a == [.a, .l]

/-! ## Vowel sandhi (word boundary unless marked) -/

-- 6.1.77 (Kāśikā: dadhy atra, madhv atra, kartrartham)
#guard sandhi "daDi" "atra" == ("daDyatra", "6.1.77")
#guard sandhi "maDu" "atra" == ("maDvatra", "6.1.77")
#guard sandhi "kartf" "arTam" == ("kartrarTam", "6.1.77")
-- 6.1.78 inside a word (Kāśikā: cayanam, lavanam, cāyakaḥ, lāvakaḥ)
#guard sandhi "ce" "anam" false == ("cayanam", "6.1.78")
#guard sandhi "lo" "anam" false == ("lavanam", "6.1.78")
#guard sandhi "cE" "aka" false == ("cAyaka", "6.1.78")
#guard sandhi "lO" "aka" false == ("lAvaka", "6.1.78")
-- 6.1.87 (SK: upendraḥ, rameśaḥ, gaṅgodakam)
#guard sandhi "upa" "indra" == ("upendra", "6.1.87")
#guard sandhi "ramA" "ISa" == ("rameSa", "6.1.87")
#guard sandhi "gaNgA" "udakam" == ("gaNgodakam", "6.1.87")
-- 6.1.87 with 1.1.51 (SK: kṛṣṇarddhiḥ, tavalkāraḥ)
#guard sandhi "kfzRa" "fdDi" == ("kfzRardDi", "6.1.87")
#guard sandhi "tava" "xkAra" == ("tavalkAra", "6.1.87")
-- 6.1.88 (SK: kṛṣṇaikatvam, gaṅgaughaḥ)
#guard sandhi "kfzRa" "ekatvam" == ("kfzREkatvam", "6.1.88")
#guard sandhi "gaNgA" "oGa" == ("gaNgOGa", "6.1.88")
-- 6.1.101 (SK: daityāriḥ, śrīśaḥ, viṣṇūdayaḥ; Kāśikā: daṇḍāgram)
#guard sandhi "daitya" "ari" == ("daityAri", "6.1.101")
#guard sandhi "SrI" "ISa" == ("SrISa", "6.1.101")
#guard sandhi "vizRu" "udaya" == ("vizRUdaya", "6.1.101")
#guard sandhi "daRqa" "agram" == ("daRqAgram", "6.1.101")
-- 6.1.101 counter-examples: aci kim? kumārī śete; aka iti kim? agnaye
#guard sandhi "kumArI" "Sete" == ("kumArISete", "-")
#guard sandhi "agne" "e" false == ("agnaye", "6.1.78")
-- 6.1.109 (SK: hare 'va, viṣṇo 'va; avagraha is spelling, so it is not written)
#guard sandhi "hare" "ava" == ("hareva", "6.1.109")
#guard sandhi "vizRo" "ava" == ("vizRova", "6.1.109")
-- 6.1.109 counter-examples (Kāśikā: atīti kim? vāyav iti; tapara: vāyav āyāhi)
#guard sandhi "vAyo" "iti" == ("vAyaviti", "6.1.78")
#guard sandhi "vAyo" "AyAhi" == ("vAyavAyAhi", "6.1.78")

/-! ## Settling rivals -/

-- specificity, computed from the rules' domains
#guard moreSpecific r6_1_88 r6_1_87
#guard moreSpecific r6_1_97 r6_1_87
#guard moreSpecific r6_1_109 r6_1_78
#guard !moreSpecific r6_1_97 r6_1_101
#guard !moreSpecific r6_1_101 r6_1_77

-- a + a word-finally: 6.1.87 and 6.1.101 both apply, 1.4.2 gives 6.1.101
#guard applicable ⟨.a, .a, true⟩ == [⟨6, 1, 87⟩, ⟨6, 1, 101⟩]
-- pac + a + anti: three rules apply
#guard applicable ⟨.a, .a, false⟩ == [⟨6, 1, 87⟩, ⟨6, 1, 97⟩, ⟨6, 1, 101⟩]
-- 1.4.2 alone, and specificity + 1.4.2, both give the wrong *pacānti:
#guard sandhi "paca" "anti" false .para == ("pacAnti", "6.1.101")
#guard sandhi "paca" "anti" false .specific == ("pacAnti", "6.1.101")
-- only the Kāśikā's stated apavāda (6.1.97 over 6.1.101) gives pacanti
#guard sandhi "paca" "anti" false .kasika == ("pacanti", "6.1.97")
-- pace (Kāśikā under 6.1.97: 6.1.88 would apply)
#guard sandhi "paca" "e" false == ("pace", "6.1.97")

-- every vowel meeting gets exactly one rule and a non-empty result
#guard sites.all (fun s => ((choose .kasika s).map (fun r => !(r.result s).isEmpty)).getD false)

/-! ## The sūtra records match the ids used -/

#guard Sutrapatha.s6_1_77.id == r6_1_77.sutra
#guard Sutrapatha.s6_1_101.text == "अकः सवर्णे दीर्घः"
#guard Sutrapatha.used.length == 26

end Panini.Examples
