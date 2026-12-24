# AIOBooks accounts, library and covers API

JSON requests use `Content-Type: application/json`. Send the server's HTTP-only `sid` cookie with authenticated requests. Preserve HTTPS and same-origin requests. A missing, expired or revoked session yields HTTP 401 with `{"error":"Please sign in","setup":false}` on JSON endpoints. `setup` is true on a server that needs its first account. Other JSON errors use `{"error":"Human-readable message"}`. The two-step download review remains required for every release.

## Sign-in and registration

| Method and path | Request JSON | Success JSON |
| --- | --- | --- |
| `POST /setup` | `{"code":"setup code","username":"Host","password":"a password"}` | `{"username":"Host","profileKey":"Host","host":true,"pendingCount":0}` and a session cookie |
| `POST /register` | `{"username":"Reader","password":"a password"}` | HTTP 202 `{"ok":true,"status":"pending"}` |
| `POST /login` | `{"username":"Reader","password":"a password"}` | `{"username":"Reader","profileKey":"Reader","host":false,"pendingCount":0}` and a session cookie |
| `POST /session` | `{}` | `{"username":"Reader","profileKey":"Reader","host":false,"profiles":[],"pendingCount":0}` |
| `POST /switch` | `{"username":"Reader"}` | `{"username":"Reader","profileKey":"Reader"}` and the target session cookie |
| `POST /logout` | `{}` | `{"ok":true}` |

Use `profileKey` as an opaque, case-sensitive cache namespace. It stays stable through a rename. Display `username`. The host's `profiles` array contains `{"name":"Reader","signedIn":false}` objects. `/switch` requires a host session and a valid target session already established in the browser. It ends the current host session when switching away. On HTTP 409, prompt for the target account's password using `/login`.

Names are unique case-insensitively. New names may be up to 64 characters and use letters, digits, spaces, `.`, `_`, `-` and `@`. They must contain a letter or digit and cannot start or end with a space or dot. Passwords must have 8–200 characters. Registration returns the same accepted response for existing names and duplicate requests. A pending account receives HTTP 403 `{"error":"Your registration is awaiting host approval.","status":"pending"}` only after a correct password. Invalid credentials receive HTTP 401. Registration can return HTTP 400 for invalid input or setup still required and 503 for a full queue (40 pending requests). Setup, registration, login and sensitive account changes can return HTTP 429 with `Retry-After` in seconds.

## Account settings and approvals

All actions use `POST /server`.

| Action | Request JSON | Who can use it |
| --- | --- | --- |
| Load | `{}` or `{"action":"load"}` | Signed-in user |
| Approve request | `{"action":"approve","username":"Reader"}` | Host |
| Reject request | `{"action":"reject","username":"Reader"}` | Host |
| Add account | `{"action":"adduser","username":"Reader","password":"a password","share":false}` | Host |
| Change sharing | `{"action":"share","username":"Reader","share":true}` | Host |
| Remove account | `{"action":"removeuser","username":"Reader"}` | Host |
| Rename own account | `{"action":"rename","username":"New Name","current":"current password"}` | Signed-in user |
| Change own password | `{"action":"password","current":"current password","password":"new password"}` | Signed-in user |
| Save server settings | `{"action":"save","downloader":"builtin","download_dir":"/downloads","sab_url":"http://aiobooks-sab:8080","sab_key":"","abs_url":"","abs_key":"","abs_library":""}` | Host |

Every successful action returns an updated settings snapshot. A host snapshot looks like this.

```json
{
  "me":"Host",
  "host":true,
  "users":["Host","Reader"],
  "profiles":[
    {"name":"Host","host":true,"shared":true},
    {"name":"Reader","host":false,"shared":false}
  ],
  "pendingCount":1,
  "pending":[{"name":"Another Reader","requestedAt":1798128000}],
  "settings":{
    "downloader":"builtin",
    "download_dir":"/downloads",
    "sab_url":"http://aiobooks-sab:8080",
    "sab_key_set":false,
    "abs_url":"",
    "abs_key_set":false,
    "abs_library":""
  }
}
```

A guest snapshot is `{"me":"Reader","host":false,"users":[],"profiles":[],"pendingCount":0,"pending":[],"settings":{}}`. The timestamps are Unix seconds. Approval creates an account with sharing disabled. Direct account creation also defaults to disabled. The host can enable sharing separately. Existing accounts keep their sharing preferences. Renaming retains the account's data and active sessions. A password change ends every other session for the account, including sessions stored across server restarts. Previously connected Audiobookshelf administrator identities can still sign in. They have guest permissions once local accounts are configured and can use their Audiobookshelf password to establish local credentials through an account change.

## Connections and profile isolation

`POST /connections` with `{}` returns:

```json
{
  "host":false,
  "shared":true,
  "warnings":[],
  "presets":{"Example":"https://index.example/api"},
  "servers":{"Example":"news.example"},
  "active":[
    {"name":"news.example","host":"news.example","port":563,"priority":0,"username":"reader","connections":4},
    {"name":"Host Usenet server 2","shared":true}
  ],
  "sources":[
    {"id":"own-id","name":"My indexer","type":"indexer","url":"https://index.example/api"},
    {"id":"shared-id","name":"Shared indexer","type":"indexer","shared":true}
  ],
  "custom":false,
  "builtins":[{"id":1,"name":"Prowlarr indexer","shared":true}]
}
```

An own Usenet server accepts `{"action":"save","type":"server","id":"","host":"news.example","port":563,"username":"reader","key":"password","priority":0,"connections":4}`. A guest indexer accepts `{"action":"save","type":"indexer","id":"","name":"My indexer","url":"https://index.example/api","key":"API key"}`. Supported indexer types are `indexer`, `prowlarr` and `hydra`. Use `action:"test"` to validate before saving. Supply an own connection's ID to edit it. A blank key retains a saved key only for the existing address. TorBox credentials use `{"action":"save","type":"torbox","key":"token"}`. Remove an own indexer with `{"action":"remove","id":"own-id"}`, an own Usenet server with `{"action":"remove-server","id":"news.example"}`, or an own TorBox token with `{"action":"reset"}`. Mutation success is `{"ok":true}`. A shared connection exposes a display label and service type where relevant. It is available for search or download without exposing its credentials or configuration. TorBox cloud access uses the profile's own token.

`POST /sources` and the `POST /aidoku` alias use the same schema.

| Action | Request JSON | Success JSON |
| --- | --- | --- |
| List | `{"action":"list"}` | `{"entries":[{"id":"source-id","adapter":"multi.mangadex","name":"MangaDex","shared":true}],"index":"","host":false}` |
| Add a source URL | `{"action":"link","url":"https://mangadex.org/title/…"}` | Same snapshot with an `added` name |
| Sign into an OPDS catalog when adding it | `{"action":"link","url":"https://catalog.example/opds","username":"reader","password":"secret"}` | Same snapshot with an `added` name. A catalog login challenge returns `{"login":true,"message":"This catalog needs a sign-in."}` |
| Load source list | `{"action":"index","index":"https://source.example/index.min.json"}` | `{"sources":{"multi.mangadex":"MangaDex"},"index":"https://source.example/index.min.json"}` |
| Connect a listed source | `{"action":"connect","index":"https://source.example/index.min.json","adapter":"multi.mangadex"}` | Source snapshot. Cubari also takes a `series` URL |
| Remove an own source | `{"action":"remove","id":"source-id"}` | Source snapshot |
| Manage a server extension | `{"action":"login","id":"source-id","username":"reader","password":"secret"}` | Source snapshot. The host can also use `logout`, `reset` and `update` with the source ID |
| Confirm an extension package | `{"action":"link","url":"https://source.example/plugin.aix","confirm":"confirmation token"}` | Source snapshot. The first request returns `{"confirm":{"name":"Plugin","id":"plugin-id","host":"source.example","token":"confirmation token"}}`. Only the host can install packages |

Guest profiles can use public HTTPS addresses for their own sources and remote reading services. The host can configure internal services. Sharing grants use of the particular configured connection. It does not expose host reading services, cloud libraries or private catalogue addresses.

Other routes with tighter scope retain their JSON shapes:

- `POST /search` takes `{"q":"Title","kind":"comic","lang":"en","catalogId":"AniList:1","chapters":"2"}` with the catalog ID, language and chapter filter optional. It returns `{"results":[],"books":[],"warnings":[],"searched":0}`. BookOrbit's server-key library is host-only.
- `POST /recommendations` takes `{"kind":"ebook","prompt":"escape","id":"catalog-id"}` to set the current user's recommendation or `{"kind":"ebook"}` to list it. It returns `{"picks":[{"prompt":"escape","id":"catalog-id","count":1,"mine":true}]}` scoped to that user. A null ID clears the specified prompt.
- `POST /jobs` takes `{}` and returns `{"jobs":[{"id":"job-id","active":false,"committed":true,"itemId":"local-item-id","title":"Folder","kind":"comic","status":"Saved","progress":100,"detail":"Available in My Library"}]}`. Older jobs can omit `itemId`. `POST /job` takes `{"id":"job-id","action":"cancel"}` and returns `{"ok":true}`. Finished jobs also accept `dismiss` or `delete`. IDs for other accounts return 404.
- `POST /progress` accepts `{"action":"save","item":"local-item-id","record":{"at":1798128000000,"file":0,"value":20,"count":21,"done":1,"fileDone":true}}`. The result is `{"ok":true,"newer":null}`, or `newer` contains a newer stored record. File and page numbers are zero-based. `{"action":"reset","item":"local-item-id","at":1798128000000}` clears progress. Saving and resetting require an owned item. `{"action":"pull","item":"local-item-id"}` returns `{"items":{},"now":1798128000000}` with only the account's progress. The `item` filter is optional and prioritizes syncing the item. Existing remote actions are `status`, `syncnow`, `connect` and `disconnect`. A connection request uses `{"action":"connect","service":"bookorbit","url":"https://orbit.example","token":"token"}` or service `audiobookshelf` with a token or `username` and `password`. Status shape is `{"services":{"bookorbit":{"connected":true,"url":"https://orbit.example","name":"","signin":false,"status":null},"audiobookshelf":{"connected":false,"url":"http://audiobookshelf","name":"","signin":false,"status":null}},"syncing":false,"serverKey":false}`. The server-mounted BookOrbit key is host-only.
- `GET /media/<itemId>/<file>`, `GET /timeline/<itemId>` and the existing `/reader/<itemId>/<file>/…` routes resolve only owned items. Media returns bytes with range support. Timeline returns `{"tracks":[{"duration":10,"chapters":[{"start":0,"title":"Start"}]}]}`. Reader page JSON remains `{"count":21,"image":"/reader/…/image","text":""}`. Other reader variants retain their current formats. `POST /library/<itemId>/delete` takes `{}` and returns `{"ok":true}` for the caller's own copy or reference.

## Manga series and chapter downloads

`POST /library` takes `{"kind":"manga","q":""}`. Both fields are optional. The existing `items` array contains physical, playable releases, including chapters. The new `series` array provides the folder tiles. Render one tile per series, using its chapter IDs to remove those releases from the main grid. Keeping the playable IDs stable preserves reader URLs, bookmarks, downloads and existing progress. Newly imported chapters join the same folder automatically. A visible group can also be formed from existing downloads with a chapter number in their title.

```json
{
  "items":[
    {
      "id":"a1b2c3d4a1b2c3d4a1b2c3d4a1b2c3d4",
      "folder":"Mira - Trail · Chapter 1 [Manga]",
      "title":"Trail · Chapter 1",
      "author":"Mira",
      "kind":"manga",
      "added":1798128000,
      "stream":false,
      "facets":{"series":"Trail"},
      "cover":"/media/a1b2c3d4a1b2c3d4a1b2c3d4a1b2c3d4/cover",
      "chapter":{
        "id":"series-11223344112233441122334411223344",
        "title":"Trail","author":"Mira","number":"1","volume":null,"label":""
      },
      "files":[{"name":"01.cbz","ext":"cbz","url":"/media/a1b2c3d4a1b2c3d4a1b2c3d4a1b2c3d4/0"}],
      "version":"CBZ · 1 MB"
    }
  ],
  "series":[
    {
      "id":"series-11223344112233441122334411223344",
      "title":"Trail",
      "author":"Mira",
      "cover":"/library/series/series-11223344112233441122334411223344/cover",
      "chapters":["a1b2c3d4a1b2c3d4a1b2c3d4a1b2c3d4"]
    }
  ]
}
```

`POST /library/series/<seriesId>` supports:

| Action | Request JSON | Success JSON |
| --- | --- | --- |
| Open folder | `{}` or `{"action":"load"}` | `{"series":{"id":"series-…","title":"Trail","author":"Mira","cover":"/library/series/series-…/cover","chapters":[…],"readCount":0,"continueId":"local-item-id"},"gaps":["2","4"]}` |
| Extend gap list from the catalog | `{"action":"gaps"}` | `{"gaps":["2","4","4.5"]}` |
| Prepare a gap download | `{"action":"find-chapter","number":"2"}` | `{"number":"2","book":{"id":"AniList:1","kind":"manga","title":"Trail","author":"Mira"}}` |
| Delete read chapters | `{"action":"delete-read"}` | `{"deleted":["local-item-id"],"failed":{}}` |

On open, `chapters` contains complete library item objects in numeric order, with `read` and `progress` added to each. `progress` is the same shape as `/progress` records. A finished chapter has `done:1`. `continueId` selects the latest in-progress chapter or the first unread chapter. It is null when all are read. A missing chapter's number is a string and may include a decimal. When available, remote chapter numbers supplement observed gaps. Deletion uses server-side read status and reports per-item errors in `failed`. Deleting the last owned chapter removes the folder from the library view.

After `find-chapter`, use the returned book's ID for:

1. `POST /chapters` with `{"id":"AniList:1","chapters":"2","lang":"en","offset":0}` to return `{"rows":[{"id":"release-id","kind":"comic","title":"Chapter 2","source":"MangaDex","size":0,"label":"","group":"","pages":21,"lang":"en","chapterNumber":"2"}],"more":false,"warnings":[],"configured":true}`. `sourceId` is optional. The existing `POST /chapterlist` with `{"id":"AniList:1"}` also returns `{"numbers":["1","2","3"]}`.
2. `POST /download/review` with `{"id":"release-id","catalogId":"AniList:1","lang":"en"}` to return a short-lived `reviewId` alongside `fields`, `saveAs`, `files`, `fileCount` and `source`.
3. `POST /download` with the same fields and `"reviewId":"review token"`. Success is `{"ok":true,"jobId":"job-id"}`. All chapter downloads require explicit confirmation.

`GET /library/series/<seriesId>/cover` returns an image, or HTTP 202 with `Retry-After` for pending automatic artwork and 404 when no cover is available. The chapter's normal `GET /media/<itemId>/cover` returns its first readable page when a manual cover has not been chosen, with the series artwork as fallback. Pick a different page with `POST /library/<itemId>/chapter-cover` and `{"action":"save","file":0,"page":3}`. Reset the custom page with `{"action":"reset"}`. Both respond with `{"ok":true,"cover":"/media/<itemId>/cover"}`. Unknown, inaccessible or unreadable pages return 404 or 415.

## Cover search and manual choices

Use `POST /library/<itemId>/covers` for a release or `POST /library/series/<seriesId>/covers` for the folder. Both use the same actions. A series response uses the series cover URL and the candidate previews are under `/library/series/<seriesId>/covers/<candidateId>`. All cover selection routes require an owned item. Automatic cover searches require a title and author match, verify ISBN metadata when available and rank validated images by pixel area. Eligible providers include Open Library, Google Books, Apple Books, AniList and MangaDex. `GET /media/<itemId>/cover` returns HTTP 202 while artwork is being fetched and 404 when unavailable. Clients can render a placeholder. Automatic searches preserve existing and manually selected covers.

| Action | Request JSON | Success JSON |
| --- | --- | --- |
| Search matches | `{"action":"search"}` | `{"candidates":[{"id":"candidate-id","provider":"Open Library","width":900,"height":1350,"cover":"/library/<itemId>/covers/candidate-id"}]}` |
| Set manual override | `{"action":"choose","candidate":"candidate-id"}` | `{"ok":true,"cover":"/media/<itemId>/cover"}` |
| Reset the override | `{"action":"reset"}` | `{"ok":true,"cover":"/media/<itemId>/cover"}` |

Search can return HTTP 202 `{"status":"searching","candidates":[]}` with `Retry-After`. Retry after that interval. Candidate IDs are bound to the session, item and current search. `GET /library/<itemId>/covers/<candidateId>` returns preview image bytes. The browser does not need to fetch an external URL. The existing `GET /cover/<OpenLibraryCoverId>` and `GET /artwork?url=<encoded provider image URL>` still return image bytes and require a session. The former accepts session-selected Open Library cover IDs, and the latter accepts recognized catalog CDNs. Provider image fetches validate every redirect and use pinned public addresses.

`POST /library/<itemId>/metadata` keeps its existing editor API. Read with `{"action":"read"}` for `{"values":{"title":"Trail","authors":"Mira"}}`. Lookup uses `{"action":"lookup","query":"Trail","kind":"manga","provider":"Auto"}` and returns `{"rows":[{"values":{"title":"Trail","authors":"Mira"},"cover":"https://…","provider":"AniList"}]}`. Save with `{"action":"save","changes":{"title":"Trail"},"cover":"data:image/jpeg;base64,…"}` or a cover URL returned by that item's lookup in the same session. `cover` is optional. Save succeeds with `{"ok":true}`. Metadata edits to a legacy item shared by several profiles apply to the caller's copy.

## AniList matching and completion

Use `POST /tracking` with the caller's tracker credentials configured. A series uses its `series-…` ID as the match key. Adjusting the match applies to every chapter in the folder.

| Action | Request JSON | Success JSON |
| --- | --- | --- |
| View match | `{"action":"match","service":"anilist","item":"series-…"}` | `{"match":{"id":100,"title":"Trail"},"connected":true}`. Unmatched series have `match:null` |
| Search | `{"action":"search","service":"anilist","item":"series-…","query":"Trail"}` | `{"found":[{"id":100,"title":"Trail","detail":"MANGA · 2022"}]}` |
| Confirm or correct | `{"action":"link","service":"anilist","item":"series-…","id":100}` | `{"accounts":{"anilist":"Reader"},"log":[]}` |
| Retry a finished chapter | `{"action":"sync","item":{"id":"local-item-id","title":"Trail · Chapter 2","kind":"manga"}}` | `{"results":{},"queued":true,"accounts":{"anilist":"Reader"},"log":[]}` when queued |

A local `/progress` save queues AniList once a chapter reaches `done:1` with `fileDone:true`. A partial position, an unread reset or a manual mark with `fileDone:false` does not queue sync. The optional retry action also checks stored completion. Save the finished position first. AniList tracks integral chapters, so decimal chapters advance only to their whole chapter number. Existing progress on AniList never decreases. Tracker status and setup continue via `{"action":"status"}`, `{"action":"connect","service":"anilist","token":"token"}`, and `{"action":"disconnect","service":"anilist"}`, each returning the account and recent log snapshot. `{"action":"list","service":"anilist"}` returns the signed-in user's tracker `entries`.

## Other account-scoped state

The following routes take their account from the session's stable profile identity, including after a rename. They retain the existing request and response schemas.

| Path | Example request JSON | Example response JSON |
| --- | --- | --- |
| `POST /preferences` | `{"since":0,"changes":{}}` | `{"rev":0,"values":{}}` |
| `POST /bookmarks` | `{"changes":[]}` | `{"bookmarks":[]}` |
| `POST /saved` | `{"action":"get"}` | `{"wishlist":[],"authors":[],"hidden":[],"yearGoal":0,"finished":[]}` |
| `POST /stats` | `{"device":"local-device"}` | `{"cleared":0,"others":{}}` |
| `POST /rules` | `{"action":"load"}` | `{"rules":{…}}` |

Registration and authentication limits use the direct peer address and a server-wide budget. Login also has a case-insensitive name budget. Behind a reverse proxy, clients that share the same peer address share that part of the limit.
