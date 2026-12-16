import Ele
import EleMedia.YouTube
import EleMedia.Spotify

/-!
# `ele-media`: streaming HTTP, YouTube and Spotify from the command line

Every request goes through Ele's `Http` effect and its native (libcurl)
handler; nothing runs `curl`. Results are printed as they stream in.

```
ele-media fetch [--trace] URL        the body, chunk by chunk (--trace: each chunk's size and time on stderr)
ele-media sse URL                    Server-Sent Events as they arrive
ele-media ndjson URL                 NDJSON values as they arrive
ele-media youtube uploads HANDLE [N] a channel's latest N uploads (YOUTUBE_API_KEY)
ele-media youtube search QUERY [N]   the first N videos for a search
ele-media spotify episode LINK       an episode and its show (SPOTIFY_CLIENT_ID, SPOTIFY_CLIENT_SECRET)
ele-media spotify show LINK [N]      a show's latest N episodes
```
-/

namespace EleMedia.Main

open Lean (Json)
open Ele Ele.Http

abbrev Row := [Async, Http, Console]

def showError (e : StreamError) : String :=
  match e with
  | .http (.transport m) => s!"request failed: {m}"
  | .http (.status code body _) => s!"HTTP {code}: {(body.take 300).toString}"
  | .decode what m => s!"could not read {what}: {m}"

/-- Run a program over the real `Http` (with any faults `ELE_FAULTS` asks
for) and the console. -/
def run (x : Pending Row UInt32) : IO UInt32 :=
  Http.withStreams fun streams => do
    let http ← Http.ioWithFaults streams
    let r ← Runtime.run (Exec.cons http (Exec.cons Console.io Exec.nil)) x
    pure (r.getD 1)

def finish (r : Except StreamError Unit) : Pending Row UInt32 :=
  match r with
  | .ok () => pure 0
  | .error e => do Console.println (showError e); pure 1

/-! ## Raw streams -/

/-- Print a body as it arrives. With `trace`, each chunk's size and the time
since the request started go to stderr: the proof that it streams. -/
def fetch (trace : Bool) (url : String) : IO UInt32 := do
  let t0 ← IO.monoMsNow
  let out ← IO.getStdout
  let count ← IO.mkRef (0 : Nat)
  let sink : (o : (Emit ByteArray).Op) → IO ((Emit ByteArray).Ret o) := fun
    | .emit b => do
      out.write b; out.flush
      count.modify (· + 1)
      if trace then IO.eprintln s!"[chunk {← count.get}: {b.size} bytes at {(← IO.monoMsNow) - t0} ms]"
  Http.withStreams fun streams => do
    let r ← Runtime.run (Exec.cons (Http.io streams) (Exec.cons sink Exec.nil))
      (Http.emitChunks (es := [Async, Http, Emit ByteArray]) { url })
    match r with
    | some (.ok ()) => pure 0
    | some (.error e) => IO.eprintln (showError (.http e)); pure 1
    | none => pure 1

def sse (url : String) : Pending Row UInt32 := do
  let r ← Http.emitSse (es := Emit Sse.Event :: Row) { url, headers := [("Accept", "text/event-stream")] }
    |> Emit.runForeach fun (ev : Sse.Event) => Console.println s!"{ev.event}: {ev.data}"
  finish (r.mapError .http)

def ndjson (url : String) : Pending Row UInt32 := do
  let r ← Http.emitNdjson (es := Emit Json :: Row) { url }
    |> Emit.runForeach fun (j : Json) => Console.println j.compress
  finish r

/-! ## YouTube -/

def youtubeConfig : IO (Option YouTube.Config) := do
  let key ← match ← IO.getEnv "YOUTUBE_API_KEY" with
    | some k => pure (some k)
    | none => IO.getEnv "GOOGLE_API_KEY"
  let some key := key | return none
  let base := (← IO.getEnv "YOUTUBE_API_BASE").getD "https://www.googleapis.com/youtube/v3"
  return some { key, base }

def printVideo (v : YouTube.Video) : Pending Row Unit :=
  Console.println s!"{(v.publishedAt.take 10).toString}  {v.title}  {YouTube.watchUrl v}"

def youtubeUploads (cfg : YouTube.Config) (handle : String) (n : Nat) : Pending Row UInt32 := do
  let r ← YouTube.uploads (es := Emit YouTube.Video :: Row) cfg handle n |> Emit.runForeach printVideo
  match r with
  | .ok c => Console.println s!"-- {c.title} ({c.id})"; pure 0
  | .error e => finish (.error e)

def youtubeSearch (cfg : YouTube.Config) (q : String) (n : Nat) : Pending Row UInt32 := do
  let r ← Http.emitPaged (es := Emit YouTube.Video :: Row) (YouTube.search cfg q n) n |> Emit.runForeach printVideo
  finish r

/-! ## Spotify -/

def spotifyConfig : IO (Option Spotify.Config) := do
  let some clientId ← IO.getEnv "SPOTIFY_CLIENT_ID" | return none
  let some clientSecret ← IO.getEnv "SPOTIFY_CLIENT_SECRET" | return none
  let d : Spotify.Config := { clientId, clientSecret }
  return some { d with
    market := (← IO.getEnv "SPOTIFY_MARKET").getD d.market
    accounts := (← IO.getEnv "SPOTIFY_ACCOUNTS_BASE").getD d.accounts
    api := (← IO.getEnv "SPOTIFY_API_BASE").getD d.api }

def printEpisode (e : Spotify.Episode) : Pending Row Unit :=
  Console.println s!"{e.releaseDate}  {Spotify.duration e.durationMs}  {e.name}  {Spotify.episodeUrl e}"

def withToken (cfg : Spotify.Config) (k : String → Pending Row UInt32) : Pending Row UInt32 := do
  match ← Spotify.token cfg with
  | .error e => finish (.error e)
  | .ok tok => k tok

def spotifyEpisode (cfg : Spotify.Config) (link : String) : Pending Row UInt32 :=
  withToken cfg fun tok => do
    match ← Spotify.episode cfg tok link with
    | .error e => finish (.error e)
    | .ok e =>
      printEpisode e
      if let some s := e.show_ then Console.println s!"-- from {s.name} ({s.id}), {s.total} episodes"
      pure 0

def spotifyShow (cfg : Spotify.Config) (link : String) (n : Nat) : Pending Row UInt32 :=
  withToken cfg fun tok => do
    match ← Spotify.show cfg tok link with
    | .error e => finish (.error e)
    | .ok s =>
      Console.println s!"-- {s.name} ({s.id}), {s.total} episodes"
      let r ← Http.emitPaged (es := Emit Spotify.Episode :: Row) (Spotify.showEpisodes cfg tok s.id n) n
        |> Emit.runForeach printEpisode
      finish r

def usage : String := "usage:
  ele-media fetch [--trace] URL
  ele-media sse URL
  ele-media ndjson URL
  ele-media youtube uploads HANDLE [N]     (YOUTUBE_API_KEY)
  ele-media youtube search QUERY [N]
  ele-media spotify episode LINK           (SPOTIFY_CLIENT_ID, SPOTIFY_CLIENT_SECRET)
  ele-media spotify show LINK [N]"

def count (n : Option String) (d : Nat := 10) : Nat := (n.bind String.toNat?).getD d

def needs {α : Type} (cfg : IO (Option α)) (what : String) (k : α → IO UInt32) : IO UInt32 := do
  match ← cfg with
  | some c => k c
  | none => IO.eprintln s!"set {what}"; pure 2

end EleMedia.Main

open EleMedia.Main in
def main (args : List String) : IO UInt32 := do
  match args with
  | ["fetch", url] => fetch false url
  | ["fetch", "--trace", url] => fetch true url
  | ["sse", url] => run (sse url)
  | ["ndjson", url] => run (ndjson url)
  | "youtube" :: "uploads" :: h :: n =>
    needs youtubeConfig "YOUTUBE_API_KEY" fun cfg => run (youtubeUploads cfg h (count n.head?))
  | "youtube" :: "search" :: q :: n =>
    needs youtubeConfig "YOUTUBE_API_KEY" fun cfg => run (youtubeSearch cfg q (count n.head?))
  | ["spotify", "episode", link] =>
    needs spotifyConfig "SPOTIFY_CLIENT_ID and SPOTIFY_CLIENT_SECRET" fun cfg => run (spotifyEpisode cfg link)
  | "spotify" :: "show" :: link :: n =>
    needs spotifyConfig "SPOTIFY_CLIENT_ID and SPOTIFY_CLIENT_SECRET" fun cfg => run (spotifyShow cfg link (count n.head?))
  | _ => IO.eprintln usage; pure 2
