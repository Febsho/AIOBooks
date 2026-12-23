# AIOBooksKit

Swift 6 client core for iOS 26, macOS 26, and tvOS 26. Requires Swift 6.2 or newer and has no third-party dependencies.

```swift
import AIOBooksKit

let server = try ServerAddress(userEnteredAddress)
let client = try AIOBooksClient(server: server, store: KeychainSessionStore())
let session = try await client.login(username: username, password: password)
let library = try await client.library()
```

- **Server and session** — `ServerAddress` defaults to HTTPS and accepts explicit HTTP for localhost and loopback IPs. `SessionStore` has memory and Keychain implementations. Use one client per origin. Call `validateSession()` when restoring a session. A protected request that receives 401 clears the session and throws `ClientError.unauthorized`. Prompt for credentials and call `login` again. Decide which interrupted actions to retry after sign-in.
- **Endpoints** — `AIOBooksClient` covers catalog, detail, ratings, recommendations, search, chapters, manga sources, download review and submission, jobs, library, metadata, progress, tracking, and connections. Response models are Codable and accept missing or additional keys. `JSONValue` represents provider-dependent wire types. `pollJobs` refreshes every two seconds by default. Cancel the enclosing task to stop it.
- **Media and reader** — Use `coverPreview` for bounded HTTP 202 retries, `artwork` and `libraryCover` for images, and `media` for byte ranges or conditional requests. `resource` accepts same-origin server URLs such as `LibraryFile.url`. Use `downloadResource` for file downloads and `resourceRequest` or `mediaRequest` to build authenticated requests for another loader. Preserve the same-origin restriction and handle 401 when using a separate transport. `readerPage`, `readerImage`, `ReaderOptions`, `ReaderPage.inlineImage`, and `ReaderProgress` cover reader results and resume positions.
- **Progress and playback** — Create `ProgressSync` with the signed-in username and an optional `ProgressStore`. Give each account and origin its own `FileProgressStore` file for a durable outbox. Call `save` or `reset` locally, `flush` to send pending changes, and `synchronize` to flush and pull. Retry on reconnect or foreground entry. `PlayerState` and `PlaybackTimeline` map tracks, chapters, seeks, speed, and sleep timers to decisions the playback engine can apply.
- **Activity** — `ActivityClock` records playback ticks, reader activity, and page views into a Codable `ActivityHistory`. Save history per account on device. `history()` and `report()` expose daily entries, streaks, period comparisons, format and time distributions, rankings, and heatmap data.

Run `swift build` and `swift test` from this directory. With the fixture server running via `devserver/run.sh` from the repository root, run `AIOBOOKS_TEST_URL=http://127.0.0.1:8598 swift test --filter devServerIntegration`. It uses the devserver credentials by default and accepts `AIOBOOKS_TEST_USERNAME` and `AIOBOOKS_TEST_PASSWORD` overrides.
