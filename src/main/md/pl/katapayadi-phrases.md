# Read the Verse: Kaṭapayādi Phrases, Do the Number-Words Also Mean Something?

*Started Dec 4, 2026 · Vishwas*

> **Work in progress: a research note.** A first count of how often kaṭapayādi phrases mean something that fits what they encode. The ratings are one reader's, from dictionary readings. The decoder is checked in Lean in [`src/main/lean/katapayadi`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/katapayadi): CI checks that it matches 111 of the 114 printed values, with the three disagreements below pinned by name. The full 186-row table is [`data/phrases.csv`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/katapayadi/data/phrases.csv) there. Related: [Mādhava's word-numerals](madhava-read-the-verse.md), [Semantics in Pāṇini and in number encodings](panini-semantics-survey.md).

<!-- section-index:begin -->
## Contents {#contents}

- [Pattern](#pattern)
- [Dates: chronograms](#dates-chronograms)
- [Tables and coefficients](#tables-and-coefficients)
- [Mēḷakarta names](#mēḷakarta-names)
- [Kumudendu Muni's Siribhūvalaya](#kumudendu-munis-siribhūvalaya)
- [Decoding notes](#decoding-notes)
- [Tool and computational resource disclosure](#tool-and-computational-resource-disclosure)
- [Sources](#sources)

*Every heading links to itself: hover (or tap the link icon) and copy the link to share a section, e.g. `#s6` for section 6.*
<!-- section-index:end -->

Of 114 attested phrases, 110 are real Sanskrit or Pali words, but the sense matches what is counted mostly in dates: 15 of 25 Kali-day chronograms fit their occasion, against 2 of 75 table values.

## Pattern {#pattern}

The question: once a number is written as a phrase, does the phrase also mean something? The second reading is real but it comes from the composer, not the code: it fits the occasion when one phrase is written for one date, and is vivid filler when a table needs dozens of fixed digit strings.

| Kind of phrase | Phrases | On-topic | Unrelated sense | Loose | Not words |
| --- | --- | --- | --- | --- | --- |
| Kali-day chronograms (dates of birth, death, completion, eras) | 25 | 15 | 5 | 5 | 0 |
| Year chronograms (Śaka, Kollam, Pali eras) | 12 | 0 | 8 | 4 | 0 |
| Astronomical tables and coefficients | 75 | 2 | 58 | 13 | 2 |
| Āryabhaṭa II (control, left to right) | 2 | 0 | 0 | 0 | 2 |
| Mēḷakarta names (only 2 syllables coded) | 72 | 0 | 72 | 0 | 0 |

Ratings: **On-topic** = the sense fits what is counted or where it sits; **Unrelated** = a clear sentence or name about something else; **Loose** = real words with no coherent sense; **Not words** = syllable strings.

- **Dates fit their place.** A closing blessing (*āyurārogyasaukhyam*), an opening invocation (*he viṣṇo nihitaṃ kṛtsnam*), the author's own voice at his birth (*tyajāmy ajñatāṃ tarkaiḥ*, "I cast off ignorance by reasoning"), and *gaṇitam etat samyak* ("this computation is correct") at the end of a mathematics text.
- **Tables read as sentences, not as astronomy.** 20 of Mādhava's 24 sine values are grammatical lines about elephants, kings and singers; only *śaśī nabhomadhye* ("the moon in mid-sky") names its own subject.
- **Zeros and long runs push toward nonsense.** *anūnanūnnānananunnanityaiḥ* for 10^10, and Āryabhaṭa II's strings, which make no attempt at sense.
- **Numeric variants are textual variants.** Candravākya 242 survives as *taruṇo* and *dharaṇo balīyān āḍhyaḥ*; both make sense and they decode to 35′26″ and 35′29″.

In short, the code carries no semantics; the encoder spends the free vowels and the 2 to 4 consonants per digit on meaning. That choice is what nobody has measured, and these counts are a first pass at it. Caveats: the ratings are my single reading, famous chronograms are the ones that get quoted (selection bias), and a few rows rest on legend or OCR (see the last sections).

A decoder script, run over all 186 rows, matches 111 of the 114 values the sources print; the other three differ by one digit and are listed under Decoding notes. A Lean version would add most where the rules are not fixed: ḷ, conjuncts and reading direction stated as explicit cases.

[↑ Contents](#contents)

## Dates: chronograms {#dates-chronograms}

Every decoding below matches the printed number. Kali days count from the Kali epoch (18 Feb 3102 BCE, Julian); year chronograms give an era year. Rows marked legend or OCR only are weaker; see the last sections.

| Phrase | Source, date | What it encodes | Decoded | Plain reading | Rating |
| --- | --- | --- | --- | --- | --- |
| *āyurārogyasaukhyam* | Nārāyaṇīyam 100.11, Mēlputtūr Nārāyaṇa Bhaṭṭatiri; Sarma 2012, 1586 | Kali day of completion | 1,712,210 | long life, health, happiness (closing blessing) | On-topic |
| *he viṣṇo nihitaṃ kṛtsnam* | Tantrasaṅgraha 1.1, Nīlakaṇṭha; Misra 2021, 1500 | Kali day work begun | 1,680,548 | O Viṣṇu, \[in you\] all is placed (opening invocation) | On-topic |
| *vijñānadīptāśayaḥ* | Sūryadeva Yajvan; Sarma 2012, 1192 | Kali day of author's birth | 1,568,004 | one whose mind is lit by knowledge (describes the person born) | On-topic |
| *ācāryavāgabhedyā* | Kerala tradition; Vielle 2016 via Kali-day register, sankara.net, 825 | Kali day, start of Kollam era | 1,434,160 | the teacher's word is not to be broken (fit depends on the tradition linking the era to a teacher) | On-topic |
| *tyajāmy ajñatāṃ tarkaiḥ* | Siddhāntadarpaṇa auto-commentary, Nīlakaṇṭha; Kali-day register, sankara.net, 1444 | Kali day of author's birth | 1,660,181 | I cast off ignorance by reasoning (in the author's own voice) | On-topic |
| *vidyātmā svar asarpat* | obituary verse for Acyuta Piṣāraṭi; Kali-day register, sankara.net, 1620 | Kali day of death | 1,724,514 | the soul of learning went to heaven | On-topic |
| *jāto'yaṃ haṃsatulye* | birth of Śaṅkara of Mahiṣamaṅgalam; Kali-day register, sankara.net, 1493 | Kali day of birth | 1,678,168 | this one was born, \[in a time\] like a swan | On-topic |
| *pāpodyallālaso'yam* | Pūrvabhāratacampū, Mānaveda; Kali-day register, sankara.net, 1644 | Kali day of composition | 1,733,111 | this one, eager … rising from sin (unclear) | Loose |
| *gaṇitam etat samyak* | Karaṇapaddhati, Putumana Somayājī; Kali-day register, sankara.net, 1733 | Kali day, closing chronogram | 1,765,653 | this computation is correct | On-topic |
| *lokāmbe siddhisevye* | Sadratnamālā, Śaṅkaravarman; Kali-day register, sankara.net, 1819 | Kali day | 1,797,313 | O mother of the world, served for success (invocation) | Unrelated |
| *darabhe dhavatsaumyaḥ* | Sphuṭanirṇayatantra flyleaf (OCR only); Kali-day register, sankara.net, 1688 | Kali day | 1,749,428 | unclear | Loose |
| *purudhīḥ samāśrayaḥ* | birth of Mēḻattōḷ Agnihotri, legend; Kali-day register, sankara.net, 343 (legend) | Kali day of birth | 1,257,921 | of great intellect, a refuge (describes the person born) | On-topic |
| *yajñasthānaṃ surakṣyam* | Agnihotri's 100th yajña, legend; Kali-day register, sankara.net, 378 (legend) | Kali day | 1,270,701 | the place of sacrifice is to be well guarded | On-topic |
| *jālāṅge dhanasevyanut* | Āśaucadīpikā colophon; Kali-day register, sankara.net, 1579 | Kali day | 1,709,338 | unclear | Loose |
| *prajñālokoddhṛtaṃ yatnāt* | Pañcabodha commentary (OCR only); Works list, sankara.net, 1529 | Kali day of completion | 1,691,302 | drawn out with effort by the light of wisdom | On-topic |
| *buddhyonmathyoddhṛtaṃ yatnāt* | Karaṇāmṛta, Citrabhānu; Works list, sankara.net, 1530 | Kali day of composition | 1,691,513 | churned by the intellect and drawn out with effort | On-topic |
| *prauḍhaśrīguṇasevya* | Puruṣottama's epoch; Kali-day register, sankara.net, 1699 | Kali day, epoch | 1,753,242 | to be served for ripe splendour and virtue | Unrelated |
| *śuddhaikadhyānadīpaḥ* | Uttaranaiṣadha, Mādhava (poet); Ulloor via Kali-day register, sankara.net, 1830 | Kali day | 1,801,195 | lamp of pure single-minded meditation | Unrelated |
| *kālindīpriyatuṣṭaḥ* | death of Govinda Bhaṭṭatiri; Hirose 2017 via Kali-day register, sankara.net, 1314 | Kali day of death | 1,612,831 | pleased with the Yamunā's beloved \[Kṛṣṇa\] | Unrelated |
| *yatnaḥ phalaprasūḥ syāt* | Prakriyāsarvasva, Nārāyaṇa Bhaṭṭatiri; Works list, sankara.net, 1616/17 | Kali day | 1,723,201 | may the effort bear fruit (end of a long grammar) | On-topic |
| *anūnajñānasādhya* | Karaṇasāra; Works list, sankara.net, 1553 | Kali day, epoch | 1,700,000 | attainable by full knowledge | Unrelated |
| *nāḷo'sau gānasampat* | Uparāgāṣṭaka; Works list, sankara.net (printed with l; the value needs ḷ = 9), 1563 | Kali day, epoch | 1,703,790 | that one is … wealth of song (unclear) | Loose |
| *prītāsyādyarasāyano* | Aharmānādigaṇita I; Works list, sankara.net, 1611 | Kali day, epoch | 1,721,162 | elixir … of a pleased face (loose) | Loose |
| *bhūmau bhūpo'yaṃ prāpya* | Kerala legend (Cēramān reign); Wikipedia "Kali ahargana", unsourced, 215 (legend) | Kali day, start of reign | 1,211,454 | this king, having reached the earth | On-topic |
| *āyātu śivalokam* | Peruvanam temple festival, legend; Wikipedia "Kali ahargana", unsourced, 583 (legend) | Kali day, start of festival | 1,345,610 | may \[one\] come to Śiva's world | On-topic |
| *rākāloke* | Kerala inscription "rākāloke śakābde"; Sarma 2012, 1389/90 | Śaka year | 1312 | in the full moon's light | Unrelated |
| *śaktyāloke* | Kāmākṣī temple, Kāñcī, Harihara II; Sarma 2012, 1392/93 | Śaka year | 1315 | in the light of Śakti | Unrelated |
| *tattvāloke* | Satyamaṅgalam plates, Devarāya II; Sarma 2012, 1424 | Śaka year | 1346 | in the light of truth | Unrelated |
| *rāghavāya* | Mangalagiri inscription v.29; Sarma 2012, 1520 | Śaka year | 1442 | to Rāghava (Rāma) | Unrelated |
| *setuvandya* | Sadāśivarāya inscription; Sarma 2012 n.28, 1545 | Śaka year | 1467 | honoured at the Bridge (Rāma's Setu) | Unrelated |
| *viṃśati* | Kerala inscription "abde kolambavarṣe viṃśati…"; Sarma 2012, 1478/79 | Kollam year | 654 | twenty (a number word that encodes a different number) | Unrelated |
| *bahisūnau* | Dṛkkaraṇa; Works list, sankara.net, 1608 | Kollam year | 783 | unclear | Loose |
| *śivaśive* | Nīlakaṇṭha's birth, Siddhāntadarpaṇa comm.; Kali-day register, sankara.net, 1444 | Kali year elapsed | 4545 | in auspicious Śivā (loose) | Unrelated |
| *raṭṭhakkhayaṃ* | Sarasaṃvegavatthudīpanī, Jāgara (Pali); Sarma 2012, 1861 | Sakkarāj year | 1222 | destruction of the kingdom | Unrelated |
| *bhānuvakkha* | same work (Pali); Sarma 2012, 1861 | Jinacakka year | 2404 | unclear | Loose |
| *guṇaggaraṃ* | Saddasāratthajālinī, Nāgita (Pali); Sarma 2012, 19th c. | Jinacakka year | 2353 | best of virtues (loose) | Loose |
| *alappayaṃ* | same work (Pali); Sarma 2012, 19th c. | Sakkarāj year (Fleet emends) | 1130 | unclear | Loose |

[↑ Contents](#contents)

## Tables and coefficients {#tables-and-coefficients}

All but three decodings match the value the source prints; *karaṅgā* and two Yuktidīpikā coefficients differ by one digit. Sine values are R·sin in arcminutes, seconds and thirds (R = 3437′44″48‴); lunar values are signs (ʳ), degrees, minutes, seconds. The last two rows are a control: Āryabhaṭa II reads left to right and makes no attempt at sense.

| Phrase | Source, date | What it encodes | Decoded | Plain reading | Rating |
| --- | --- | --- | --- | --- | --- |
| *gīr naḥ śreyaḥ* | Candravākya 1, Vararuci tradition; Sarma 2012, by 1184 | Moon's true longitude, day 1 (12°03′) | 1203 | our welfare is speech | Unrelated |
| *dhenavaḥ śriyaḥ* | Candravākya 2; Sarma 2012, by 1184 | day 2: 1ʳ 24°09′ | 12409 | cows are wealth | Unrelated |
| *śaśī nabhomadhye* | Mādhava's candravākya 247; Pai et al. 2016, c. 1400 | 15°40′55″ | 154055 | the moon in mid-sky | On-topic |
| *kaveḥ śakyam* | candravākya 247, coarse form; Pai et al. 2016 | 15°41′ | 1541 | possible for the poet | Unrelated |
| *śailālayo namyaḥ* | candravākya 242, coarse form; Pai et al. 2016 | 10ʳ 13°35′ | 101335 | the mountain-dweller \[Śiva\] is to be bowed to | Unrelated |
| *taruṇo balīyānāḍhyaḥ* | candravākya 242, Sphuṭacandrāpti 1973 reading | 10ʳ 13°35′26″ | 10133526 | a young man, strong and rich | Unrelated |
| *dharaṇo balīyānāḍhyaḥ* | candravākya 242, Pai et al. 2016 reading | 10ʳ 13°35′29″ | 10133529 | the earth-bearer, strong and rich | Unrelated |
| *yogo jñāninaḥ syāt* | candravākya 241, coarse form; Pai et al. 2016 | 10ʳ 0°31′ | 100031 | yoga belongs to the wise | Unrelated |
| *sūnuḥ kulīno'nuneyaḥ* | candravākya 241, fine form; Sphuṭacandrāpti 1973 | 10ʳ 0°31′07″ | 10003107 | a well-born son is to be won over gently | Unrelated |
| *ṣaṭkāvyajño'mbarīṣaḥ* | candravākya 234; Sphuṭacandrāpti 1973 | 6ʳ 23°1′16″ | 6230116 | Ambarīṣa, knower of six poems | Unrelated |
| *phalajñānecchā katham* | candravākya 181; Sphuṭacandrāpti 1973 | 7ʳ 17°0′32″ | 7170032 | how \[comes\] the wish to know the result? | Unrelated |
| *bālye'vajño jano vai* | candravākya 174; Sphuṭacandrāpti 1973 | 4ʳ 8°4′13″ | 4080413 | a person is surely ignorant in childhood | Unrelated |
| *vededdhajñānatuṣṭaḥ* | Vākyakaraṇa; works list, sankara.net, c. 1300 | Moon's khaṇḍa, Kali days | 1600984 | content with knowledge kindled by the Vedas | Unrelated |
| *dīnanamrānuśāsyaḥ* | Sphuṭacandrāpti and Veṇvāroha, Mādhava; works list, sankara.net, c. 1400 | Moon's khaṇḍa, Kali days | 1502008 | the humble and meek are to be taught | Unrelated |
| *śrīr guṇamitrā* | Saṅkramavākya, Laghuprakāśikā, c. 1500 | Sun enters Taurus (weekday;nāḍī;vināḍī) | 2;55;32 | wealth is a friend of virtues | Unrelated |
| *bhūr vidhipakṣā* | Saṅkramavākya | Sun enters Gemini | 6;19;44 | a land on the side of law | Unrelated |
| *strī ratiśūrā* | Saṅkramavākya | Sun enters Cancer | 2;56;22 | a woman skilled in love | Unrelated |
| *bhogavarā te* | Saṅkramavākya | Sun enters Leo | 6;24;34 | a better enjoyment for you | Unrelated |
| *bhāvacaroriḥ* | Saṅkramavākya | Sun enters Virgo | 2;26;44 | the enemy that moves in the mind | Unrelated |
| *tena vaśatvam* | Saṅkramavākya | Sun enters Libra | 4;54;06 | being under its control | Unrelated |
| *lokajabhītiḥ* | Saṅkramavākya | Sun enters Scorpio | 6;48;13 | fear born of the world | Unrelated |
| *sthūlahayo'yam* | Saṅkramavākya | Sun enters Sagittarius | 1;18;37 | this is a huge horse | Unrelated |
| *aṅgadhigāraḥ* | Saṅkramavākya | Sun enters Capricorn | 2;39;30 | unclear | Loose |
| *stambhitanābhiḥ* | Saṅkramavākya | Sun enters Aquarius | 4;06;46 | one whose navel or centre is fixed | Unrelated |
| *nityaśaśīśaḥ* | Saṅkramavākya | Sun enters Pisces | 5;55;10 | eternal lord of the moon | Unrelated |
| *yāgamayo'yam* | Saṅkramavākya | Sun enters Aries | 1;15;31 | this is full of sacrifice | Unrelated |
| *janena* | Ravyādijyāvākya (janena also in Haridatta, 683) | Sun's equation of centre, arcmin | 8 | by a person | Unrelated |
| *satyena* | Ravyādijyāvākya | same, next step | 17 | by truth | Unrelated |
| *mukhena* | Ravyādijyāvākya | same, next step | 25 | by the face | Unrelated |
| *liṅgena* | Ravyādijyāvākya | same, next step | 33 | by the sign | Unrelated |
| *śreṣṭhaṃ nāma variṣṭhānāṃ* | Mādhava sine table, c. 1400 | R·sin 3.75° | 0224′50″22‴ | the best indeed of the most excellent | Unrelated |
| *himādrir vedabhāvanaḥ* | Mādhava sine table | R·sin 7.5° | 0448′42″58‴ | the Himalaya, home of Vedic meditation | Unrelated |
| *tapano bhānusūktajño* | Mādhava sine table | R·sin 11.25° | 0670′40″16‴ | the sun, knower of the sun-hymns | Unrelated |
| *madhyamaṃ viddhi dohanam* | Mādhava sine table | R·sin 15° | 0889′45″15‴ | know the milking to be middling | Unrelated |
| *dhigājyo nāśanaṃ kaṣṭaṃ* | Mādhava sine table | R·sin 18.75° | 1105′01″39‴ | alas, \[bad\] ghee; ruin is grievous | Loose |
| *channabhogāśayāmbikā* | Mādhava sine table | R·sin 22.5° | 1315′34″07‴ | the mother whose wish for pleasure is hidden | Unrelated |
| *mṛgāhāro nareśo'yam* | Mādhava sine table | R·sin 26.25° | 1520′28″35‴ | this king lives on game | Unrelated |
| *vīro raṇajayotsukaḥ* | Mādhava sine table | R·sin 30° | 1718′52″24‴ | a hero eager for victory in battle | Unrelated |
| *mūlaṃ viśuddhaṃ nāḷasya* | Mādhava sine table | R·sin 33.75° | 1909′54″35‴ | the root of the stalk is clean | Unrelated |
| *gāneṣu viraḷā narāḥ* | Mādhava sine table | R·sin 37.5° | 2092′46″03‴ | people \[good\] at singing are rare | Unrelated |
| *aśuddhiguptā corāśrīḥ* | Mādhava sine table | R·sin 41.25° | 2266′39″50‴ | the thief's wealth, hidden by impurity | Unrelated |
| *śaṅkukarṇo nageśvaraḥ* | Mādhava sine table | R·sin 45° | 2430′51″15‴ | the peg-eared lord of mountains | Unrelated |
| *tanujo garbhajo mitraṃ* | Mādhava sine table | R·sin 48.75° | 2584′38″06‴ | a son, born of the womb, is a friend | Unrelated |
| *śrīmān atra sukhī sakhe* | Mādhava sine table | R·sin 52.5° | 2727′20″52‴ | friend, the prosperous one here is happy | Unrelated |
| *śaśī rātrau himāhārau* | Mādhava sine table | R·sin 56.25° | 2858′22″55‴ | the moon at night; snow and food | Loose |
| *vegajñaḥ pathi sindhuraḥ* | Mādhava sine table | R·sin 60° | 2977′10″34‴ | the elephant on the road knows speed | Unrelated |
| *chāyālayo gajo nīlaḥ* | Mādhava sine table | R·sin 63.75° | 3083′13″17‴ | a dark elephant living in the shade | Unrelated |
| *nirmalo nāsti satkule* | Mādhava sine table | R·sin 67.5° | 3176′03″50‴ | none is stainless in a good family | Unrelated |
| *rātrau darpaṇam abhrāṅgam* | Mādhava sine table | R·sin 71.25° | 3255′18″22‴ | at night a mirror, cloud-bodied | Loose |
| *nāgas tuṅganakho balī* | Mādhava sine table | R·sin 75° | 3320′36″30‴ | the long-clawed elephant is strong | Unrelated |
| *dhīro yuvā kathālolaḥ* | Mādhava sine table | R·sin 78.75° | 3371′41″29‴ | a steady youth fond of stories | Unrelated |
| *pūjyo nārījanair bhagaḥ* | Mādhava sine table | R·sin 82.5° | 3408′20″11‴ | Bhaga is to be worshipped by women | Unrelated |
| *kanyāgāre nāgavallī* | Mādhava sine table | R·sin 86.25° | 3430′23″11‴ | a betel vine in the maidens' quarters | Unrelated |
| *devo viśvasthalī bhṛguḥ* | Mādhava sine table | R·sin 90° | 3437′44″48‴ | the god Bhṛgu, ground of the world | Loose |
| *vidvān* | Mādhava series, Yuktidīpikā 2.437 | sine series, 11th-order term (‴) | 44 | a learned man | Unrelated |
| *tunnabalaḥ* | Mādhava series, 2.437 | sine series, 9th-order term | 3306 | whose strength is broken | Unrelated |
| *kavīśanicayaḥ* | Mādhava series, 2.437 | sine series, 7th-order term | 160541 | a gathering of master poets | Unrelated |
| *sarvārthaśīlasthiraḥ* | Mādhava series, 2.437 | sine series, 5th-order term | 2735747 | steady in conduct in all matters | Unrelated |
| *nirviddhāṅganarendraruṅ* | Mādhava series, 2.437 | sine series, 3rd-order term | 22203940 | king with pierced limbs; disease (loose) | Loose |
| *stena* | Mādhava series, 2.438 | cosine series, 12th-order term | 6 | by the thief | Unrelated |
| *strīpiśunaḥ* | Mādhava series, 2.438 | cosine series, 10th-order term | 512 | a slanderer of women | Unrelated |
| *sugandhinaganud* | Mādhava series, 2.438 | cosine series, 8th-order term | 30937 | mover of fragrant mountains (loose) | Loose |
| *bhadrāṅgabhavyāsana* | Mādhava series, 2.438 | cosine series, 6th-order term | 714324 | auspicious-bodied, fine-seated (loose) | Loose |
| *mīnāṅgo narasiṃhaḥ* | Mādhava series, 2.438 | cosine series, 4th-order term | 8720305 | Narasiṃha with a fish's body (two avatāras mixed) | Unrelated |
| *unadhanakṛd bhūr eva* | Mādhava series, 2.438 | cosine series, 2nd-order term | 42410900 | maker of little wealth; earth indeed (loose) | Loose |
| *ratnaughapuṣṭo* | Yuktidīpikā 2.457 (Sarma 1977 ed.) via sankara.net, c. 1530 | squared-sine coefficient (edition prints −12402) | 11402 | nourished by a flood of jewels | Unrelated |
| *jāyamānāndhalokena* | Yuktidīpikā 2.457 via sankara.net | squared-sine coefficient (edition prints −1390528) | 1390518 | by the blind world being born | Loose |
| *bhadrāmbudhisiddhajanmagaṇitaśraddhā sma yad bhūpagīḥ* | Sadratnamālā 4, Śaṅkaravarman; K. V. Sarma 2001 via Wikipedia, 1819 | π × 10^17 | 314159265358979324 | the king's word which trusted the reckoning born of … (loose) | Loose |
| *anūnanūnnānananunnanityaiḥ* | Karaṇapaddhati π verse; Wikipedia, c. 1733 | diameter 10^10 | 10000000000 | pseudo-syllables | Not words |
| *caṇḍāṃśucandrādhamakumbhipālaiḥ* | same verse | circumference | 31415926536 | by sun, moon, lowly elephant-keepers (loose) | Loose |
| *dāsadhirā* | Bhāskara II, Śiṣyadhīvṛddhida comm. (possibly interpolated); Sarma 2012, 12th c. | a parameter | 2978 | unclear | Loose |
| *nidhidam* | same; Sarma 2012 | a parameter | 890 | giving treasure | Unrelated |
| *karaṅgā* | same; Sarma 2012 | a parameter | 321 (printed 3321) | unclear | Not words |
| *lakuṭam* | Kaṇakkusāram (Malayalam); works list, sankara.net, 16th–17th c. | circle ratio 113 (as in 355/113) | 113 | a club | Unrelated |
| *devī* | Śrīcakrapūjākalpam, Chattampi Swamikal; works list, sankara.net, 19th c. | construction unit of the Śrīcakra | 48 | the Goddess (the Śrīcakra is hers) | On-topic |
| *ghaḍaphenanenananūnīnāḥ* | Mahāsiddhānta, Āryabhaṭa II; Misra 2021, c. 950 | Sun's revolutions per kalpa | 4320000000 (left to right) | syllable string | Not words |
| *khakhajhatajogīpanīnonāḥ* | same, Mars; Misra 2021 | Mars's revolutions per kalpa | 2296831000 (left to right) | syllable string | Not words |

[↑ Contents](#contents)

## Mēḷakarta names {#mēḷakarta-names}

Veṅkaṭamakhin's scheme of 72 parent scales (c. 1660) got kaṭapayādi names later, usually credited to Govindācārya in the 18th century. Only the first two syllables carry the number, read right to left, and the rest of the name is free. Every name is a real rāga name chosen for sound and sense, and none says anything about its number, so these show what an encoder does with the free part of a phrase.

63 of the 72 fit the standard rule. Six fit only if the first consonant of a conjunct counts, the opposite of Kerala practice, and three fit neither as usually spelled. The full list is in [`phrases.csv`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/katapayadi/data/phrases.csv), and the Lean checks pin the 63 / 6 / 3 split.

| No. | Name | Decodes to (last / first consonant) | What makes it fit |
| --- | --- | --- | --- |
| 16 | *cakravākam* | 26 / 16 | first consonant of *kra* |
| 48 | *divyamaṇi* | 18 / 48 | first consonant of *vya* |
| 54 | *viśvambharī* | 44 / 54 | first consonant of *śva* |
| 55 | *śyāmaḷāṅgī* | 51 / 55 | first consonant of *śyā* |
| 66 | *citrāmbarī* | 26 / 66 | first consonant of *trā* |
| 68 | *jyotisvarūpiṇī* | 61 / 68 | first consonant of *jyo* |
| 20 | *naṭabhairavī* | 10 / 10 | nothing; it gives 10 |
| 57 | *siṃhendramadhyamam* | 87 / 87 | reading ṃh as m + h and counting the m |
| 62 | *ṛṣabhapriyā* | 60 / 60 | reading ṛ as the syllable *ri* |

[↑ Contents](#contents)

## Kumudendu Muni's Siribhūvalaya {#kumudendu-munis-siribhūvalaya}

The Siribhūvalaya runs the code the other way round: numbers stand for sounds. Every cell holds a numeral from 1 to 64, each standing for one akṣara, and the numerals fill square grids (cakras) of 27 × 27 = 729 cells. A reading path, called a bandha, gives the order in which to visit the cells, and turning the numerals on that path into sounds gives verse, mostly Kannada in sāṅgatya metre. 1,270 cakras survive, of a claimed 16,000.

- **The 64 sounds:** the editors' code table appears only as an image in what I could open. One account counts 27 vowels (9 vowels, each short, long and pluta) and 25 classed consonants. Reaching 64 needs the 8 unclassed consonants and 4 yogavāhas as well; that full breakdown is my reconstruction, not something I read.
- **Reading paths:** the cakrabandha visits all 729 cells in a fixed order, starting at row 1, column 14. Other named paths include haṃsa, mayūra, sārasa, padma and navamāṅka, and the citrabandhas lay a figure over the grid. The editors say many paths are still undiscovered.
- **Languages:** the base text is Kannada. Other paths, or other alphabets assigned to the same numbers, are said to yield Prakrit, Sanskrit, Telugu, Tamil, Apabhraṃśa and Pali, up to the often-repeated 18 scripts and 718 languages.

|  | Kaṭapayādi | Siribhūvalaya |
| --- | --- | --- |
| Direction | sounds stand for digits | numbers stand for sounds |
| Unit | one syllable gives one digit; 2 to 4 letters share each digit | one numeral gives one akṣara, one to one |
| Surface | an ordinary Sanskrit phrase | a grid of numerals with no reading of its own |
| Hidden reading | the number, by public rules | further texts, by paths the reader must know or find |
| Checkable | yes, by anyone | only where a path is published |

**Date and authorship.** The text names its author as Kumudendu, a Digambara monk who calls himself a disciple of Vīrasena and guru to the Rāṣṭrakūṭa king Amoghavarṣa, which would put it in the 9th century. The manuscript surfaced only in the mid-20th century through Pandit Yellappa Shastri, and Karlamangalam Srikantaiah, who edited the first edition, argued for about 800 CE. S. Srikanta Sastri's 1953 review found no sign of forgery or of a later date in the published part, but noted its "seemingly modern form of Kannada". Venkatachala Sastry dates the work to the 15th century or to 1550–1600, perhaps later. The only evidence for the early date is the text's own claim, and the language points later, so I'd treat the 9th century as unproven. Most writing on it comes from its editors and admirers; D. R. Nagaraj's essay "The Cipher of the Siribhoovalaya" (2005) is a critical reading I couldn't open.

**What it means here.** The Siribhūvalaya is the strong form of the idea, one string carrying several texts, but it shows the same thing as kaṭapayādi from the other side. Its numerals mean nothing on the surface, and every reading comes from a key the reader brings: a code table and a path. With 64 symbols, 729 cells and a path chosen after the fact, almost any text can be found in a grid, so the many-languages claim can't be tested until the paths are fixed in advance. Where a path is published, decoding is mechanical, and a script could check a published cakra against its printed verse.

[↑ Contents](#contents)

## Decoding notes {#decoding-notes}

**Mapping.** 1: k ṭ p y. 2: kh ṭh ph r. 3: g ḍ b l. 4: gh ḍh bh v. 5: ṅ ṇ m ś. 6: c t ṣ. 7: ch th s. 8: j d h. 9: jh dh ḷ. 0: ñ n, or a vowel standing alone.

**Rules used.** Each syllable gives one digit. In a conjunct only the last consonant counts. A consonant with no vowel after it counts for nothing, and so do anusvāra and visarga. Digits are read right to left, so the first syllable is the units digit.

**Where the rules are not fixed**

- **Conjuncts:** Kerala texts count the last consonant; six mēḷakarta names need the first.
- **ḷ:** *nāḷo'sau gānasampat* needs ḷ = 9 to give its printed 1703790. Read as l it gives 1703730.
- **ṛ:** as a vowel it gives 0, as the syllable *ri* it gives 2. *ṛṣabhapriyā* needs the second.
- **Direction:** Āryabhaṭa II's Mahāsiddhānta reads left to right, so its two rows are decoded that way.
- **Coarse and fine pairs:** Mādhava's candravākyas give some values twice at two precisions (*kaveḥ śakyam* 15°41′, *śaśī nabhomadhye* 15°40′55″), so such pairs agree on their leading digits.
- **Signs:** in *dhenavaḥ śriyaḥ* the leading 1 is the zodiac sign (1ʳ 24°09′). A minus sign is never encoded and comes from the verse's wording.
- **Variant readings are numeric variants:** *taruṇo* and *dharaṇo* differ by one syllable and so by one digit (26″ against 29″).

**Where my reading disagrees with the printed value**

- **karaṅgā:** decodes to 321; Sarma 2012 prints 3321, so a syllable or a digit has been lost somewhere.
- **ratnaughapuṣṭo:** decodes to 11402; sankara.net prints −12402.
- **jāyamānāndhalokena:** decodes to 1390518; sankara.net prints −1390528.

I couldn't open the printed editions, so I can't say which side holds the error.

**What I couldn't verify**

- **Legend rows:** *bhūmau bhūpo'yaṃ prāpya* and *āyātu śivalokam* appear on Wikipedia's Kali ahargana page without a source. *purudhīḥ samāśrayaḥ* and *yajñasthānaṃ surakṣyam* rest on tradition.
- **OCR-only rows:** *darabhe dhavatsaumyaḥ* and *prajñālokoddhṛtaṃ yatnāt* come from OCR text I couldn't check against a page. One copy reads *yasmāt*, which adds a leading 5.
- **sankara.net:** an unsigned site; its rows say "via sankara.net".
- **Printed editions:** I didn't open Sarma's Yuktidīpikā or the Sphuṭacandrāpti. The sine-table spellings follow Wikipedia, and every one decodes to its value.
- **ācāryavāgabhedyā:** its on-topic rating rests on the tradition that ties that date to Śaṅkara.
- **Left out:** Āryabhaṭa II's Moon phrase, because its transcriptions disagree, and the Jain Gommaṭasāra and Trilokasāra, which I didn't decode.

**Ratings.** One rater (me), from dictionary readings. On-topic means the phrase names the event, the thing counted, or something tied to it.

[↑ Contents](#contents)

## Tool and computational resource disclosure {#tool-and-computational-resource-disclosure}

Claude Opus 5.5 (Anthropic), used through Claude Code, was used extensively to write the Lean decoder and to adapt this page from earlier research notes, at the author's direction; the commits record this. Lean checks the decoding, not the ratings or the prose. The author takes responsibility for the content. This statement follows the [Leiden Declaration](https://arxiv.org/abs/2609.35334) and Tao's [Mathematics in the age of AI](https://arxiv.org/abs/2608.16753): say openly which tools were used and for what, and keep credit and responsibility with humans. The AI system is therefore acknowledged here rather than listed as an author.

[↑ Contents](#contents)

## Sources {#sources}

- [S. R. Sarma 2012, on kaṭapayādi and its spread outside Kerala, Revue d'histoire des mathématiques](https://www.numdam.org/item/10.24033/rhm.167.pdf)
- [Misra 2021, Gresham College lecture transcript](https://www.gresham.ac.uk/sites/default/files/transcript/2021-10-20-1600_MISRA_BSHM-T.pdf)
- [Mahesh 2014, Indian Journal of History of Science 49.2](https://cahc.jainuniversity.ac.in/assets/ijhs/Vol49_2_7_KMahesh.pdf)
- [Pai 2019, Journal of Astronomical History and Heritage 22](https://old.narit.or.th/files/JAHH/2019JAHHvol22/2019JAHH...22..545P.pdf)
- Wikipedia: [Katapayadi system](https://en.wikipedia.org/wiki/Katapayadi_system), [Madhava's sine table](https://en.wikipedia.org/wiki/Madhava%27s_sine_table), [Madhava series](https://en.wikipedia.org/wiki/Madhava_series), [Melakarta](https://en.wikipedia.org/wiki/Melakarta), [Kali ahargana](https://en.wikipedia.org/wiki/Kali_ahargana)
- sankara.net: [works list](https://sankara.net/works/index.html), [Kali-day chronograms](https://sankara.net/source-notes/chronograms/kali-day-chronograms.html), [candravākyas 2016](https://sankara.net/transcriptions/candravakyas-2016.html), [Sphuṭacandrāpti 1973](https://sankara.net/transcriptions/sphutacandrapti-1973.html), [calculus findings](https://sankara.net/findings/calculus-findings.html)

Siribhūvalaya:

- Wikipedia: [Siribhoovalaya](https://en.wikipedia.org/wiki/Siribhoovalaya), [Kumudendu Muni](https://en.wikipedia.org/wiki/Kumudendu_Muni)
- [S. Srikanta Sastri, scholarly opinion on the Siribhūvalaya, 1953](https://srikanta-sastri.org/scholarly-opinion-on-siribhoovalaya)
- [Anil Kumar Jain, Siri Bhoovalaya from a computer science perspective, CIIL Mysuru workshop, 2016](https://www.slideshare.net/slideshow/siri-bhoovalaya-from-computer-science-perspective/66678546)
- [Siri Bhuvalay, Part 1 (ed. Swarna Jyoti, vol. 1 released 2003), on jainqq.org](https://jainqq.org/pagetext/Siri_Bhuvalay_Part_01/023254/36)
- [herenow4u.net overview (unsigned)](https://herenow4u.net/?id=136712)
- [Organiser, "Magnificent Text of Siribhoovalaya", 2018 (popular press)](https://organiser.org/2018/10/01/121537/bharat/magnificent-text-of-siribhoovalaya/)
