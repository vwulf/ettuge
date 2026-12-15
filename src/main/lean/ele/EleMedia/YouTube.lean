import Ele.HttpStream

/-!
# YouTube, over Ele's `Http`

The YouTube Data API v3 with an API key: find a channel by its handle, then
stream its uploads, or stream search results. Both are paged APIs (up to 50
items a page, then `nextPageToken`), read with `Http.foldPaged`, so items
come out as each page arrives and a consumer that stops early makes no
further request.

The key travels in the `X-Goog-Api-Key` header, not the URL, so it stays out
of logs that record URLs.
-/

namespace EleMedia.YouTube

open Lean (Json)
open Ele Ele.Http

structure Config where
  key  : String
  /-- The API's base URL; a fake server's in tests. -/
  base : String := "https://www.googleapis.com/youtube/v3"

structure Channel where
  id      : String
  title   : String
  /-- The playlist that holds every upload. -/
  uploads : String
  deriving Repr, BEq

structure Video where
  id          : String
  title       : String
  publishedAt : String
  deriving Repr, BEq

def get (cfg : Config) (path : String) (params : List (String × String)) : Request :=
  { url := cfg.base ++ path ++ query params, headers := [("X-Goog-Api-Key", cfg.key), ("Accept", "application/json")] }

/-- The request for a channel, by handle (`@name`, with or without the `@`). -/
def channelReq (cfg : Config) (handle : String) : Request :=
  let h := if handle.startsWith "@" then handle else "@" ++ handle
  get cfg "/channels" [("part", "snippet,contentDetails"), ("forHandle", h)]

def parseChannel (resp : Response) : Except String Channel := do
  let j ← Json.parse resp.body
  let items ← j.getObjValAs? (Array Json) "items" |>.mapError (fun _ => "no such channel")
  let some c := items[0]? | throw "no such channel"
  pure {
    id := ← c.getObjValAs? String "id"
    title := ← (c.getObjValD "snippet").getObjValAs? String "title"
    uploads := ← ((c.getObjValD "contentDetails").getObjValD "relatedPlaylists").getObjValAs? String "uploads" }

/-- Read one page: its items, and the next page's token. -/
def readPage (item : Json → Except String Video) (resp : Response) :
    Except String (List Video × Option String) := do
  let j ← Json.parse resp.body
  let items ← (j.getObjValAs? (Array Json) "items").toOption.getD #[] |>.toList.mapM item
  pure (items, (j.getObjValAs? String "nextPageToken").toOption)

/-- A paged API whose pages differ only in `pageToken`. -/
def paged (cfg : Config) (path : String) (params : List (String × String))
    (item : Json → Except String Video) : Paged Video where
  first := get cfg path params
  page resp := do
    let (items, token) ← readPage item resp
    pure (items, token.map fun t => get cfg path (params ++ [("pageToken", t)]))

private def pageSize (limit : Nat) : String := toString (max 1 (min limit 50))

/-- A playlist's videos, newest first for an uploads playlist. -/
def playlist (cfg : Config) (playlistId : String) (limit : Nat := 50) : Paged Video :=
  paged cfg "/playlistItems" [("part", "snippet"), ("playlistId", playlistId), ("maxResults", pageSize limit)]
    fun it => do
      let s := it.getObjValD "snippet"
      pure { id := ← (s.getObjValD "resourceId").getObjValAs? String "videoId",
             title := ← s.getObjValAs? String "title",
             publishedAt := (s.getObjValAs? String "publishedAt").toOption.getD "" }

/-- Videos matching a search. -/
def search (cfg : Config) (q : String) (limit : Nat := 50) : Paged Video :=
  paged cfg "/search" [("part", "snippet"), ("type", "video"), ("q", q), ("maxResults", pageSize limit)]
    fun it => do
      let s := it.getObjValD "snippet"
      pure { id := ← (it.getObjValD "id").getObjValAs? String "videoId",
             title := ← s.getObjValAs? String "title",
             publishedAt := (s.getObjValAs? String "publishedAt").toOption.getD "" }

variable {es : List Sig}

/-- Find a channel by handle. -/
def channel [Member Http es] (cfg : Config) (handle : String) : Pending es (Except StreamError Channel) := do
  let req := channelReq cfg handle
  match ← attempt req with
  | .error e => pure (.error (.http e))
  | .ok resp => pure (parseChannel resp |>.mapError (.decode req.url))

/-- Emit up to `limit` of a channel's uploads, newest first, as the pages
arrive; gives the channel. -/
def uploads [Member Http es] [Member (Emit Video) es] (cfg : Config) (handle : String) (limit : Nat) :
    Pending es (Except StreamError Channel) := do
  match ← channel cfg handle with
  | .error e => pure (.error e)
  | .ok c => pure ((← emitPaged (playlist cfg c.uploads limit) limit).map fun _ => c)

def watchUrl (v : Video) : String := s!"https://www.youtube.com/watch?v={v.id}"

end EleMedia.YouTube
