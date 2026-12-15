import EleMedia.YouTube
import EleMedia.Spotify

/-!
# Checks for the YouTube and Spotify clients, with no network

A fake `Http` answers from canned pages shaped like the real APIs' and
records every request, so the checks see what was sent (headers, query,
form body) and how many pages were fetched.
-/

namespace EleMedia.Tests

open Lean (Json)
open Ele Ele.Http

/-- Answer requests with `f`, recording each one sent. -/
def recording {α : Type} {ω : Type} (f : Request → Response) (x : Pending [Http, Emit ω] α) :
    List Request × List ω × α :=
  let r := x
    |> Pending.handleS (e := Http) (es' := [Emit ω]) (fun reqs a => .pure (reqs.reverse, a))
      (fun reqs o k => match o with
        | .send req => k (req :: reqs) (check (.ok (f req)))
        | .openStream _ => k reqs (.error (.transport "not used"))
        | .next _ => k reqs (.ok none)
        | .read _ => k reqs (.ok none)
        | .close _ => k reqs ()) []
    |> Emit.run |> Pending.run
  (r.2.1, r.1, r.2.2)

/-! ## YouTube -/

def yt : YouTube.Config := { key := "KEY", base := "https://yt" }

def video (n : Nat) : String :=
  s!"\{\"snippet\": \{\"title\": \"Lecture {n}\", \"publishedAt\": \"2024-01-0{n}\", \"resourceId\": \{\"videoId\": \"v{n}\"}}}"

def youtube (req : Request) : Response :=
  if req.url.startsWith "https://yt/channels" then
    { status := 200, body := "{\"items\": [{\"id\": \"UC1\", \"snippet\": {\"title\": \"ಎಲೆ\"}, \"contentDetails\": {\"relatedPlaylists\": {\"uploads\": \"UU1\"}}}]}" }
  else if req.url.startsWith "https://yt/playlistItems" then
    if (req.url.splitOn "pageToken=T2").length > 1 then
      { status := 200, body := s!"\{\"items\": [{video 3}]}" }
    else
      { status := 200, body := s!"\{\"items\": [{video 1}, {video 2}], \"nextPageToken\": \"T2\"}" }
  else { status := 404, body := "{\"error\": {\"code\": 404}}" }

-- Every upload, over two pages, after the channel lookup.
#guard
  let (reqs, vids, r) := recording youtube (YouTube.uploads (es := [Http, Emit YouTube.Video]) yt "dnsbhat" 10)
  vids.map (·.id) == ["v1", "v2", "v3"] && reqs.length == 3 &&
    (r matches .ok { id := "UC1", uploads := "UU1", .. })

-- The handle gets its `@` (encoded), and the key goes in a header, never the URL.
#guard
  let (reqs, _, _) := recording youtube (YouTube.uploads (es := [Http, Emit YouTube.Video]) yt "dnsbhat" 10)
  reqs.all (fun r => r.headers.lookup "X-Goog-Api-Key" == some "KEY" && (r.url.splitOn "KEY").length == 1) &&
    (reqs.head?.map (·.url)) == some "https://yt/channels?part=snippet%2CcontentDetails&forHandle=%40dnsbhat" &&
    (reqs.getLast?.map (·.url)) == some "https://yt/playlistItems?part=snippet&playlistId=UU1&maxResults=10&pageToken=T2"

-- Two videos fit on the first page: the second is never requested.
#guard
  let (reqs, vids, _) := recording youtube (YouTube.uploads (es := [Http, Emit YouTube.Video]) yt "@dnsbhat" 2)
  vids.length == 2 && reqs.length == 2

-- An unknown channel is a decode error naming the request.
#guard
  let (_, _, r) := recording (fun _ => { status := 200, body := "{\"items\": []}" })
    (YouTube.uploads (es := [Http, Emit YouTube.Video]) yt "nobody" 10)
  r matches .error (.decode _ "no such channel")

-- A refused key is the API's 403, typed.
#guard
  let (_, _, r) := recording (fun _ => { status := 403, body := "quota" })
    (YouTube.uploads (es := [Http, Emit YouTube.Video]) yt "dnsbhat" 10)
  r matches .error (.http (.status 403 "quota" _))

/-! ## Spotify -/

def sp : Spotify.Config := { clientId := "id", clientSecret := "secret", accounts := "https://acc", api := "https://api" }

def ep (n : Nat) : String :=
  s!"\{\"id\": \"e{n}\", \"name\": \"Episode {n}\", \"release_date\": \"2026-12-1{n}\", \"duration_ms\": {n * 60000}}"

def spotify (req : Request) : Response :=
  if req.url == "https://acc/api/token" then
    if req.headers.lookup "Authorization" == some "Basic aWQ6c2VjcmV0" && req.body == "grant_type=client_credentials"
    then { status := 200, body := "{\"access_token\": \"TOK\", \"token_type\": \"Bearer\", \"expires_in\": 3600}" }
    else { status := 400, body := "{\"error\": \"invalid_client\"}" }
  else if req.headers.lookup "Authorization" != some "Bearer TOK" then { status := 401, body := "{}" }
  else if req.url == "https://api/episodes/e1?market=US" then
    { status := 200, body := "{\"id\": \"e1\", \"name\": \"No Magic\", \"release_date\": \"2026-12-13\", \"duration_ms\": 1500000, \"show\": {\"id\": \"S\", \"name\": \"ettuge\", \"total_episodes\": 3}}" }
  else if req.url == "https://api/shows/S/episodes?market=US&limit=50" then
    { status := 200, body := s!"\{\"items\": [{ep 3}, {ep 2}], \"next\": \"https://api/shows/S/episodes?offset=2\"}" }
  else if req.url == "https://api/shows/S/episodes?offset=2" then
    { status := 200, body := s!"\{\"items\": [{ep 1}], \"next\": null}" }
  else { status := 404, body := "{}" }

/-- The whole exercise: a token, an episode, then its show's episodes. -/
def episodeAndShow (link : String) (limit : Nat) :
    Pending [Http, Emit Spotify.Episode] (Except StreamError (Spotify.Episode × Unit)) := do
  match ← Spotify.token sp with
  | .error e => pure (.error e)
  | .ok tok =>
    match ← Spotify.episode sp tok link with
    | .error e => pure (.error e)
    | .ok e =>
      let showId := (e.show_.map (·.id)).getD ""
      pure ((← emitPaged (Spotify.showEpisodes sp tok showId) limit).map (e, ·))

#guard
  let (reqs, eps, r) := recording spotify (episodeAndShow "https://open.spotify.com/episode/e1?si=x" 10)
  eps.map (·.id) == ["e3", "e2", "e1"] && reqs.length == 4 &&
    (r matches .ok ({ name := "No Magic", show_ := some { id := "S", total := 3, .. }, .. }, ()))

-- The token request: a form POST with Basic credentials.
#guard
  let (reqs, _, _) := recording spotify (episodeAndShow "e1" 10)
  (reqs.head?.map fun r => (r.method, r.headers.lookup "Content-Type")) ==
    some ("POST", some "application/x-www-form-urlencoded")

-- Stopping on the first page never follows `next`.
#guard
  let (reqs, eps, _) := recording spotify (episodeAndShow "e1" 2)
  eps.length == 2 && reqs.length == 3

-- Bad credentials stop at the token, typed.
#guard
  let (reqs, _, r) := recording (ω := Unit) spotify (Spotify.token { sp with clientSecret := "wrong" })
  reqs.length == 1 && (r matches .error (.http (.status 400 _ _)))

end EleMedia.Tests
