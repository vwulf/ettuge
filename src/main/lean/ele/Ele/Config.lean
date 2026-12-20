import Ele.Abort
import Ele.Env

/-!
# Config: settings from the environment, files and defaults

ZIO's `Config` and Kyo's `System` properties: a program asks for settings by
name, and the handler decides where they come from. Asking is an effect, so
the same program reads the process environment in production and a fixed
list in a test, and a missing or malformed setting is a typed error
(`ConfigError`) instead of an exception from deep inside.

| Ele | does | ZIO |
|---|---|---|
| `Config.get k` | the setting, if any | `Config.string(k).optional` |
| `Config.getD k d` | the setting, else `d` | `.withDefault(d)` |
| `Config.require k` | the setting, else `ConfigError.missing` | `Config.string(k)` |
| `Config.parse k f` | parsed with `f`, else `ConfigError.invalid` | `Config.int(k)` etc. |
| `Config.runWith kvs` | answer from a list (tests) | `ConfigProvider.fromMap` |
| `Config.io sources` | process environment, then `sources` (files, defaults) | `ConfigProvider.envProvider.orElse(…)` |

An empty value counts as unset, as with shell variables set to nothing.

`Layer` builds a service from effects (often from `Config`) and provides it to
a program as `Env ρ`. Building can fail with a typed error, and then the
program never runs (`Layer.provide_fail`), as with ZIO's `ZLayer`.
-/

namespace Ele

inductive ConfigError where
  | missing (key : String)
  | invalid (key value reason : String)
  deriving Repr, BEq

def ConfigError.message : ConfigError → String
  | .missing k => s!"{k} is not set"
  | .invalid k v r => s!"{k}={v}: {r}"

inductive ConfigOp where
  | get (key : String)

abbrev Config : Sig := { Op := ConfigOp, Ret := fun _ => Option String }

namespace Config
variable {α β : Type} {es es' : List Sig}

/-- The setting `key`, if it is set and not empty. -/
def get [Member Config es] (key : String) : Pending es (Option String) := send Config (.get key)

/-- The setting `key`, else `d`. -/
def getD [Member Config es] (key d : String) : Pending es String := do
  pure ((← get key).getD d)

/-- The setting `key`, else the typed error `missing key`. -/
def require [Member Config es] [Member (Abort ConfigError) es] (key : String) : Pending es String := do
  match ← get key with
  | some v => pure v
  | none => Abort.fail (ConfigError.missing key)

/-- The setting `key` parsed with `f`; unset is `none`, and a value `f`
refuses is the typed error `invalid`. -/
def parse [Member Config es] [Member (Abort ConfigError) es] (key : String)
    (f : String → Except String α) : Pending es (Option α) := do
  match ← get key with
  | none => pure none
  | some v => match f v with
    | .ok a => pure (some a)
    | .error r => Abort.fail (ConfigError.invalid key v r)

/-- A natural number. -/
def nat (s : String) : Except String Nat :=
  match s.trimAscii.toString.toNat? with
  | some n => .ok n
  | none => .error "not a natural number"

/-- The first non-empty value of `key` among `sources`, earliest first. -/
def lookup (sources : List (List (String × String))) (key : String) : Option String :=
  sources.findSome? fun kvs => (kvs.lookup key).filter (!·.isEmpty)

/-- What `Config`'s handler does: answer from `kvs`. -/
def handler (kvs : List (String × String)) {δ : Type} :
    (o : Config.Op) → (Config.Ret o → Pending es δ) → Pending es δ
  | .get k, f => f (lookup [kvs] k)

/-- Answer every `get` from the list `kvs`, wherever `Config` is in the row. -/
def runWith [Remove Config es es'] (kvs : List (String × String)) (x : Pending es α) : Pending es' α :=
  x.handle (e := Config) .pure (handler kvs)

/-- Law: a `get` under `runWith` is answered by the list. -/
theorem runWith_get_bind [Remove Config es es'] (kvs : List (String × String)) (k : String)
    (f : Option String → Pending es α) :
    runWith kvs ((get k).bind f) = runWith kvs (f (lookup [kvs] k)) :=
  Pending.handle_send_bind (e := Config) (.get k) f _ _

/-- Read `KEY=VALUE` lines (as in a `.env` file); blank lines and lines
starting with `#` are skipped, and one pair of surrounding quotes is
dropped. -/
def parseEnvFile (text : String) : List (String × String) :=
  text.splitOn "\n" |>.filterMap fun line =>
    let line := line.trimAscii.toString
    if line.isEmpty || line.startsWith "#" then none
    else
      let line := if line.startsWith "export " then (line.drop 7).toString.trimAscii.toString else line
      match line.splitOn "=" with
      | k :: rest =>
        let v := ("=".intercalate rest).trimAscii.toString
        let v := if v.length ≥ 2 && ((v.startsWith "\"" && v.endsWith "\"") ||
            (v.startsWith "'" && v.endsWith "'")) then ((v.drop 1).toString.dropEnd 1).toString else v
        some (k.trimAscii.toString, v)
      | [] => none

/-- Settings from a `.env`-style file; a missing file gives none. -/
def fromFile (path : System.FilePath) : IO (List (String × String)) := do
  if ← path.pathExists then pure (parseEnvFile (← IO.FS.readFile path)) else pure []

/-- Where each API key may be kept on disk, one key per file: `NAME`'s key in
`<dir>/<file>` under `ELE_KEYS_DIR`, else `~/.config` (as kyo-lambda-rlm's
scripts read `~/.config/typesafe/key`). The process environment still wins
over these files. -/
def keyFileNames : List (String × String) :=
  [("ANTHROPIC_API_KEY", "anthropic/key"), ("OPENAI_API_KEY", "openai/key"),
   ("GEMINI_API_KEY", "gemini/key"), ("ELEVENLABS_API_KEY", "elevenlabs/key"),
   ("TYPESAFE_API_KEY", "typesafe/key"),
   ("YOUTUBE_API_KEY", "youtube/key"),
   ("SPOTIFY_CLIENT_ID", "spotify/client_id"), ("SPOTIFY_CLIENT_SECRET", "spotify/client_secret")]

/-- The keys found in their files (`keyFileNames`), each trimmed of
whitespace; a missing or unreadable file gives nothing. A key is read only
to be sent where it belongs, never logged. -/
def keyFiles : IO (List (String × String)) := do
  let dir? ← match ← IO.getEnv "ELE_KEYS_DIR" with
    | some d => if d.isEmpty then pure none else pure (some (System.FilePath.mk d))
    | none => pure none
  let dir? ← match dir? with
    | some d => pure (some d)
    | none => match ← IO.getEnv "HOME" with
      | some h => pure (some (System.FilePath.mk h / ".config"))
      | none => pure none
  let some dir := dir? | return []
  keyFileNames.filterMapM fun (k, file) => do
    try
      let path := dir / file
      if ← path.pathExists then
        let v := (← IO.FS.readFile path).trimAscii.toString
        pure (if v.isEmpty then none else some (k, v))
      else pure none
    catch _ => pure none

/-- A setting from the process environment, else from its key file. -/
def getEnvOrKeyFile (k : String) : IO (Option String) := do
  match ← IO.getEnv k with
  | some v => if v.isEmpty then pure (lookup [← keyFiles] k) else pure (some v)
  | none => pure (lookup [← keyFiles] k)

/-- Perform `Config` for real: the process environment first, then each of
`sources` in order (for example `← Config.fromFile ".env"`, then defaults). -/
def io (sources : List (List (String × String)) := []) : (o : Config.Op) → IO (Config.Ret o)
  | .get k => do
    match ← IO.getEnv k with
    | some v => if v.isEmpty then pure (lookup sources k) else pure (some v)
    | none => pure (lookup sources k)

end Config

/-! ## Layers -/

/-- A recipe for a service `ρ`, built with the effects `es`; building may
fail. -/
structure Layer (es : List Sig) (ρ : Type) where
  build : Pending es ρ

namespace Layer
variable {α ρ σ : Type} {es es' : List Sig}

/-- A layer from a value. -/
def succeed (r : ρ) : Layer es ρ := ⟨pure r⟩

/-- Transform what a layer builds. -/
def map (f : ρ → σ) (l : Layer es ρ) : Layer es σ := ⟨l.build.bind fun r => pure (f r)⟩

/-- Build both, left first. -/
def zip (l : Layer es ρ) (m : Layer es σ) : Layer es (ρ × σ) :=
  ⟨l.build.bind fun r => m.build.bind fun s => pure (r, s)⟩

/-- A layer built from another's result (`ZLayer.flatMap`). -/
def andThen (l : Layer es ρ) (f : ρ → Layer es σ) : Layer es σ := ⟨l.build.bind fun r => (f r).build⟩

/-- Build the service, then run `x` with it as its `Env ρ`. -/
def provide [Remove (Env ρ) es' es] (l : Layer es ρ) (x : Pending es' α) : Pending es α :=
  l.build.bind fun r => Env.run r x

/-- Law: providing a layer runs the program with what the layer built. -/
theorem provide_succeed [Remove (Env ρ) es' es] (r : ρ) (x : Pending es' α) :
    provide (succeed r) x = Env.run r x := rfl

/-- Law: if building fails, the program never runs; the failure is the
result. -/
theorem provide_fail {ε : Type} [Member (Abort ε) es] [Remove (Env ρ) es' es] (e : ε)
    (x : Pending es' α) :
    provide (⟨Abort.fail e⟩ : Layer es ρ) x = Abort.fail e := by
  simp only [provide, Abort.fail, Pending.bind_assoc]
  congr 1; funext x; exact Empty.elim x

end Layer
end Ele
