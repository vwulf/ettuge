import LMProof.Safetensors

/-!
`lake exe lmproof-st [out]`: check safetensors reading and writing.

1. Read `test/fixture.safetensors`, written by the Python `safetensors` package,
   and compare every value with `test/fixture.json`.
2. Round-trip seeded tensors of every writable dtype: F64 back bit for bit, F32
   and BF16 back as the rounded value.
3. Refuse broken files: truncated, a gap in the data, a wrong byte count.
4. Write `out/lean.safetensors` and `out/lean.json` (values as Float64 bit
   patterns, since Lean prints floats to six places), which
   `python3 scripts/make-fixture.py out/lean.safetensors out/lean.json` checks
   with the Python reader.
-/

open LMProof.Safetensors
open Lean (Json)

def rng (s : UInt64) : UInt64 := s * 6364136223846793005 + 1442695040888963407

/-- Seeded values with a spread of magnitudes, signs and a few specials. -/
def values (seed n : Nat) : FloatArray := Id.run do
  let mut s : UInt64 := seed.toUInt64 * 7919 + 17
  let mut out := FloatArray.emptyWithCapacity n
  for i in [0:n] do
    s := rng s
    let u := (s >>> 11).toFloat / 9007199254740992.0
    let e := ((s >>> 3) % 40).toFloat - 20
    let x := (2 * u - 1) * Float.pow 2 e
    out := out.push (if i % 97 == 5 then 0 else if i % 89 == 7 then -0.0 else x)
  return out

def bitsEq (a b : FloatArray) : Bool :=
  a.size == b.size && (List.range a.size).all fun i => (a.get! i).toBits == (b.get! i).toBits

def main (args : List String) : IO UInt32 := do
  let outDir := args.getD 0 "out"
  let mut failures := 0
  -- 1. The Python-written fixture.
  let f ← load "test/fixture.safetensors"
  let .ok want := Json.parse (← IO.FS.readFile "test/fixture.json") | throw (IO.userError "fixture.json")
  let .ok wantObj := want.getObj? | throw (IO.userError "fixture.json")
  for ⟨name, w⟩ in wantObj.toArray do
    let shape := ((w.getObjValAs? (List Nat) "shape").toOption).getD []
    let vals := ((w.getObjValAs? (Array Float) "values").toOption).getD #[]
    match f.get? name with
    | none => IO.println s!"FAIL: fixture tensor {name} missing"; failures := failures + 1
    | some t =>
      if t.shape != shape || !bitsEq t.data ⟨vals⟩ then
        IO.println s!"FAIL: fixture tensor {name}: {t.shape} {t.data.toList.take 4}"
        failures := failures + 1
  if f.tensors.size != wantObj.size then
    IO.println "FAIL: fixture tensor count"; failures := failures + 1
  if f.meta? "made_by" != some "safetensors-python" then
    IO.println "FAIL: fixture metadata"; failures := failures + 1
  IO.println s!"read the Python fixture: {f.tensors.size} tensors (F64, F32, BF16, F16, a scalar, an empty one)"
  -- 2. Seeded round trips.
  let mut count := 0
  for seed in [0:300] do
    let shape := [seed % 5 + 1, seed % 7, (seed / 3) % 4 + 1].take (seed % 4)
    let dts := #[DType.f64, .f32, .bf16]
    let ts := dts.toList.map fun dt =>
      (s!"t.{dt.name}", ({ dtype := dt, shape, data := values (seed * 3 + dt.bytes) (numel shape) } : Tensor))
    match serialize ts [("seed", toString seed)] >>= parse with
    | .error e => IO.println s!"FAIL: seed {seed}: {e}"; failures := failures + 1
    | .ok g =>
      for (name, t) in ts do
        let back := (g.get? name).map (·.data) |>.getD .empty
        let expect := if t.dtype == .f64 then t.data else ⟨t.data.toList.toArray.map (roundTo t.dtype)⟩
        if !bitsEq back expect || (g.get? name).map (·.shape) != some t.shape then
          IO.println s!"FAIL: seed {seed} {name}"; failures := failures + 1
        count := count + 1
      if g.meta? "seed" != some (toString seed) then
        IO.println s!"FAIL: seed {seed} metadata"; failures := failures + 1
  IO.println s!"round-tripped {count} seeded tensors (F64 bit for bit, F32 and BF16 as rounded)"
  -- 3. Broken files are refused.
  let good ← IO.FS.readBinFile "test/fixture.safetensors"
  let n := (readLE good 0 8).toNat
  let broken : List (String × ByteArray) := [
    ("truncated data", good.extract 0 (good.size - 1)),
    ("truncated header", good.extract 0 20),
    ("extra data", good.push 0),
    ("header length past the end", pushLE .empty (good.size.toUInt64) 8 ++ good.extract 8 good.size),
    ("too short", good.extract 0 5)]
  for (what, bs) in broken do
    if (parse bs).toOption.isSome then
      IO.println s!"FAIL: accepted a file with {what}"; failures := failures + 1
  let gap := "{\"x\":{\"dtype\":\"F32\",\"shape\":[1],\"data_offsets\":[4,8]}}    ".toUTF8
  let gapFile := pushLE .empty gap.size.toUInt64 8 ++ gap ++ ByteArray.mk (Array.replicate 8 0)
  if (parse gapFile).toOption.isSome then
    IO.println "FAIL: accepted a gap in the data"; failures := failures + 1
  let wrong := "{\"x\":{\"dtype\":\"F32\",\"shape\":[3],\"data_offsets\":[0,8]}}    ".toUTF8
  let wrongFile := pushLE .empty wrong.size.toUInt64 8 ++ wrong ++ ByteArray.mk (Array.replicate 8 0)
  if (parse wrongFile).toOption.isSome then
    IO.println "FAIL: accepted a wrong byte count"; failures := failures + 1
  IO.println s!"refused {broken.length + 2} broken files (header length {n} in the fixture)"
  -- 4. A file for the Python reader.
  IO.FS.createDirAll outDir
  let src := values 4242 24
  let ts : List (String × Tensor) := [
    ("w64", ⟨.f64, [2, 3, 4], src⟩), ("w32", ⟨.f32, [4, 6], src⟩), ("wbf", ⟨.bf16, [24], src⟩),
    ("s", ⟨.f32, [], ⟨#[0.1]⟩⟩), ("e", ⟨.f64, [3, 0], .empty⟩)]
  save (outDir ++ "/lean.safetensors") ts [("made_by", "lmproof")]
  let j := Json.mkObj <| ts.map fun (name, t) =>
    (name, Json.mkObj [("dtype", Json.str t.dtype.name), ("shape", Lean.toJson t.shape),
      ("values", Lean.toJson (t.data.toList.map fun x => (roundTo t.dtype x).toBits.toNat)),
      ("source", Lean.toJson (t.data.toList.map (·.toBits.toNat)))])
  IO.FS.writeFile (outDir ++ "/lean.json") j.pretty
  IO.println s!"wrote {outDir}/lean.safetensors and {outDir}/lean.json for the Python check"
  if failures == 0 then
    IO.println "all safetensors checks pass"; return 0
  else
    IO.println s!"{failures} failures"; return 1
