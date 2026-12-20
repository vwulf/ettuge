/-!
# Audio: Base64 and WAV

Gemini returns audio as Base64 text; other speech providers send raw bytes.
Either way the audio is raw 16-bit mono PCM at 24 kHz (`Speech.Audio`).
EleTts joins the chunks of a script, with a short silence between them, and
gives them one WAV header.

Proved: the header is exactly 44 bytes (`header_length`), a WAV file is the
header plus the audio (`wav_size`), and joining chunks adds exactly the gaps
between them (`join_size`).
-/

namespace EleAi

/-! ## Base64 -/

namespace Base64

/-- The value of a Base64 character; padding and whitespace have none. -/
def value (c : Char) : Option Nat :=
  if 'A' ≤ c ∧ c ≤ 'Z' then some (c.toNat - 'A'.toNat)
  else if 'a' ≤ c ∧ c ≤ 'z' then some (c.toNat - 'a'.toNat + 26)
  else if '0' ≤ c ∧ c ≤ '9' then some (c.toNat - '0'.toNat + 52)
  else if c = '+' then some 62
  else if c = '/' then some 63
  else none

/-- Decode Base64, skipping padding and whitespace. Each character adds six
bits; a byte is written whenever eight are available. -/
def decode (s : String) : ByteArray :=
  let step (st : ByteArray × Nat × Nat) (c : Char) : ByteArray × Nat × Nat :=
    let (out, acc, bits) := st
    match value c with
    | none => st
    | some v =>
      let acc := acc * 64 + v
      let bits := bits + 6
      if bits ≥ 8 then
        let shift := 2 ^ (bits - 8)
        (out.push (acc / shift).toUInt8, acc % shift, bits - 8)
      else (out, acc, bits)
  (s.foldl step (ByteArray.empty, 0, 0)).1

#guard (decode "aGVsbG8=").toList == "hello".toUTF8.toList
#guard (decode "aGVsbG8gd29ybGQ=").toList == "hello world".toUTF8.toList
#guard (decode "AAEC/w==").toList == [0, 1, 2, 255]
#guard (decode "aGVs\nbG8=").toList == "hello".toUTF8.toList

end Base64

/-! ## WAV -/

namespace Wav

def sampleRate    : Nat := 24000
def channels      : Nat := 1
def bitsPerSample : Nat := 16
def bytesPerFrame : Nat := channels * bitsPerSample / 8

def le16 (n : Nat) : List UInt8 := [n.toUInt8, (n / 256).toUInt8]
def le32 (n : Nat) : List UInt8 :=
  [n.toUInt8, (n / 256).toUInt8, (n / 65536).toUInt8, (n / 16777216).toUInt8]

theorem le16_length (n : Nat) : (le16 n).length = 2 := rfl
theorem le32_length (n : Nat) : (le32 n).length = 4 := rfl

/-- The 44-byte header of a PCM WAV file holding `dataLen` bytes of audio. -/
def header (dataLen : Nat) : List UInt8 :=
  [0x52, 0x49, 0x46, 0x46] ++ le32 (36 + dataLen) ++     -- "RIFF", size of the rest
  [0x57, 0x41, 0x56, 0x45] ++                             -- "WAVE"
  [0x66, 0x6D, 0x74, 0x20] ++ le32 16 ++                  -- "fmt ", its size
  le16 1 ++ le16 channels ++ le32 sampleRate ++           -- PCM, mono, 24 kHz
  le32 (sampleRate * bytesPerFrame) ++ le16 bytesPerFrame ++ le16 bitsPerSample ++
  [0x64, 0x61, 0x74, 0x61] ++ le32 dataLen               -- "data", its size

theorem header_length (n : Nat) : (header n).length = 44 := rfl

/-- A WAV file: the header, then the audio. -/
def wav (pcm : ByteArray) : ByteArray := ⟨(header pcm.size).toArray⟩ ++ pcm

theorem wav_size (pcm : ByteArray) : (wav pcm).size = 44 + pcm.size := by
  rw [wav, ByteArray.size_append]
  show (header pcm.size).toArray.size + pcm.size = _
  rw [List.size_toArray, header_length]

/-- `n` bytes of silence. -/
def silence (n : Nat) : ByteArray := ⟨Array.replicate n 0⟩

theorem silence_size (n : Nat) : (silence n).size = n := by
  show (Array.replicate n (0 : UInt8)).size = n
  exact Array.size_replicate

/-- Join chunks' audio with `gap` bytes of silence between consecutive ones. -/
def join (gap : Nat) : List ByteArray → ByteArray
  | []      => .empty
  | [x]     => x
  | x :: xs => x ++ silence gap ++ join gap xs

/-- Joining adds exactly the gaps between chunks. -/
theorem join_size (gap : Nat) (xs : List ByteArray) :
    (join gap xs).size = (xs.map ByteArray.size).sum + gap * (xs.length - 1) := by
  induction xs with
  | nil => simp [join]
  | cons x xs ih =>
    cases xs with
    | nil => simp [join]
    | cons y ys =>
      simp only [join, ByteArray.size_append, silence_size] at ih ⊢
      simp only [List.map_cons, List.sum_cons, List.length_cons] at ih ⊢
      rw [ih]
      simp only [Nat.add_sub_cancel, Nat.mul_succ]
      omega

/-- The audio inside a WAV file, or the bytes unchanged if they are not one:
everything after the `data` chunk's header. -/
def pcmOf (bytes : ByteArray) : ByteArray := Id.run do
  let b := bytes.toList
  if b.take 4 != [0x52, 0x49, 0x46, 0x46] then return bytes
  let rec find : Nat → List UInt8 → Option Nat
    | i, 0x64 :: 0x61 :: 0x74 :: 0x61 :: _ => some i
    | i, _ :: rest => find (i + 1) rest
    | _, [] => none
  match find 0 b with
  | some i => return bytes.extract (i + 8) bytes.size
  | none => return bytes

#guard (pcmOf (wav ⟨#[1, 2, 3, 4]⟩)).toList == [1, 2, 3, 4]
#guard (pcmOf ⟨#[1, 2, 3, 4]⟩).toList == [1, 2, 3, 4]

end Wav
end EleAi
