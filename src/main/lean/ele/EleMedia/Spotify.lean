import Ele.HttpStream

/-!
# Spotify, over Ele's `Http`

The Spotify Web API with the client-credentials flow: an app's client id and
secret buy a bearer token (one form POST, with HTTP Basic credentials), which
reads the public catalogue. Here: an episode, the show it belongs to, and the
show's episodes, which are paged (up to 50 a page, then a `next` URL) and read
with `Http.foldPaged`, so they stream as pages arrive.

Spotify's February 2026 changes kept `GET /episodes/{id}`, `GET /shows/{id}`
and `GET /shows/{id}/episodes`; a Personal-tier (formerly development mode)
app's owner needs Premium. Shows and episodes need a `market`.
-/

namespace EleMedia.Spotify

open Lean (Json)
open Ele Ele.Http

structure Config where
  clientId     : String
  clientSecret : String
  market       : String := "US"
  accounts     : String := "https://accounts.spotify.com"
  api          : String := "https://api.spotify.com/v1"

structure Show where
  id    : String
  name  : String
  total : Nat := 0
  deriving Repr, BEq

structure Episode where
  id          : String
  name        : String
  releaseDate : String
  durationMs  : Nat
  /-- Present on a full episode; a show's list of episodes leaves it out. -/
  show_       : Option Show := none
  deriving Repr, BEq

/-- The token request: `grant_type=client_credentials`, credentials in Basic. -/
def tokenReq (cfg : Config) : Request :=
  { method := "POST", url := cfg.accounts ++ "/api/token",
    headers := [basicAuth cfg.clientId cfg.clientSecret, ("Content-Type", "application/x-www-form-urlencoded")],
    body := form [("grant_type", "client_credentials")] }

def parseToken (resp : Response) : Except String String := do
  (← Json.parse resp.body).getObjValAs? String "access_token"

def get (token url : String) : Request :=
  { url, headers := [("Authorization", s!"Bearer {token}"), ("Accept", "application/json")] }

/-- An id from an id, a `spotify:episode:ID` URI or an `open.spotify.com` link. -/
def idOf (s : String) : String :=
  let s := (s.splitOn "?").headD s
  ((s.splitOn "/").getLast?.getD s |>.splitOn ":").getLast?.getD s

#guard idOf "https://open.spotify.com/episode/2RK6ealjXxwpuaVa4Mf4gd?si=abc" == "2RK6ealjXxwpuaVa4Mf4gd"
#guard idOf "spotify:show:5abc" == "5abc"
#guard idOf "5abc" == "5abc"

def parseShow (j : Json) : Except String Show := do
  pure { id := ← j.getObjValAs? String "id", name := ← j.getObjValAs? String "name",
         total := (j.getObjValAs? Nat "total_episodes").toOption.getD 0 }

def parseEpisode (j : Json) : Except String Episode := do
  pure { id := ← j.getObjValAs? String "id", name := ← j.getObjValAs? String "name",
         releaseDate := (j.getObjValAs? String "release_date").toOption.getD "",
         durationMs := (j.getObjValAs? Nat "duration_ms").toOption.getD 0,
         show_ := (j.getObjVal? "show").toOption.bind (parseShow · |>.toOption) }

/-- A show's episodes, newest first, page by page: Spotify's paging object
gives `items` and the `next` page's full URL (`null` on the last). -/
def showEpisodes (cfg : Config) (token showId : String) (limit : Nat := 50) : Paged Episode where
  first := get token (cfg.api ++ s!"/shows/{showId}/episodes" ++
    query [("market", cfg.market), ("limit", toString (max 1 (min limit 50)))])
  page resp := do
    let j ← Json.parse resp.body
    let items ← (j.getObjValAs? (Array Json) "items").toOption.getD #[] |>.toList.mapM parseEpisode
    pure (items, (j.getObjValAs? String "next").toOption.map (get token))

variable {es : List Sig}

private def getJson [Member Http es] {α : Type} (req : Request) (parse : Json → Except String α) :
    Pending es (Except StreamError α) := do
  match ← attempt req with
  | .error e => pure (.error (.http e))
  | .ok resp => pure ((Json.parse resp.body >>= parse).mapError (.decode req.url))

/-- A token for the client-credentials flow. -/
def token [Member Http es] (cfg : Config) : Pending es (Except StreamError String) := do
  let req := tokenReq cfg
  match ← attempt req with
  | .error e => pure (.error (.http e))
  | .ok resp => pure (parseToken resp |>.mapError (.decode req.url))

def episode [Member Http es] (cfg : Config) (token id : String) : Pending es (Except StreamError Episode) :=
  getJson (get token (cfg.api ++ s!"/episodes/{idOf id}" ++ query [("market", cfg.market)])) parseEpisode

def «show» [Member Http es] (cfg : Config) (token id : String) : Pending es (Except StreamError Show) :=
  getJson (get token (cfg.api ++ s!"/shows/{idOf id}" ++ query [("market", cfg.market)])) parseShow

def episodeUrl (e : Episode) : String := s!"https://open.spotify.com/episode/{e.id}"

/-- `1:02:03` or `12:34`. -/
def duration (ms : Nat) : String :=
  let s := ms / 1000
  let two (n : Nat) := if n < 10 then s!"0{n}" else toString n
  if s ≥ 3600 then s!"{s / 3600}:{two (s / 60 % 60)}:{two (s % 60)}" else s!"{s / 60}:{two (s % 60)}"

#guard duration 754000 == "12:34"
#guard duration 3723000 == "1:02:03"

end EleMedia.Spotify
