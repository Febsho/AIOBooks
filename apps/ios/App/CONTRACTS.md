# AIOBooks feature contracts

Run `xcodegen` after adding files. The app is one Swift module. Use unique Swift filenames across all folders. Each worker owns only its folder under `App/Features`. Replace the placeholder bodies and keep these initializers and controller methods callable. The shell supplies the navigation stack and tab titles. Use feature-local sheet state for transient flows.

| Folder | Entry views | Responsibilities |
| --- | --- | --- |
| Home | `OverviewView()`, `StatisticsView()`, `HistoryView()` | Dashboard and reports from shared positions and history. Push `.history` from Statistics. |
| Catalog | `DiscoveryView()`, `SearchView()`, `DetailView(book:)`, `SourcesView(book:)`, `ReviewView(book:release:)`, `ActivityView()` | Use kit Book and Release. Detail owns source and review presentation. CatalogController.run(_:) owns prefetch and job polling. |
| Library | `LibraryView()`, `MetadataEditorView(itemID:)`, `AudioPlayerView(item:)`, `ReaderView(item:)`, `MiniPlayerView()` | Local items, playback, progress writes, activity recording and reader lifecycle. PlaybackController owns the engine. |
| Settings | `SettingsView()`, `SyncView()`, `TrackersView()`, `TrackerListView(service:)`, `BackupView()`, `ConnectionsView()` | Appearance controls already work. Implement general preferences, position sync, backup and tracker services. |

## Session and navigation

Read `@Environment(AppModel.self) private var model` and `@Environment(Theme.self) private var theme`. Both are main-actor observable objects. Use local `@Bindable` for bindings. The model is replaced on each login. Its client, cover cache, navigation and controllers belong to that session. The shell starts library loading, reads local positions and calls each controller's async `run(_ model: AppModel)` stub in a separate cancellable task. Keep long-lived work scoped to these tasks. Avoid retaining the model in a controller.

- Use `model.client` for authenticated operations. In catch blocks call `model.report(error)` for a global alert, or `if !model.expired(error) { … }` for inline errors. Either handles 401 teardown. Forward an external media loader's same-origin 401 as `ClientError.unauthorized(nil)`. Use `model.signOut()` for explicit logout.
- Set `model.router.tab` to overview, library, discovery, statistics or search. Each has a separate path. Call `model.router.push(.settings)` or use `NavigationLink(value: Route.settings)`. Other routes are activity, connections, history, sync, trackers, backup and editor(itemID). Use `model.router.detail(book, source: sourceID)` from any tab, including tracker lists.
- Activity calls `await model.openLibrary(folder: job.title)` with the exact committed folder name. This switches tabs, reloads and opens the match. Run it in a button Task that survives the originating view disappearing. For a known kit LibraryItem, call `model.open(item, source: sourceID)` directly. Source is optional. Dismiss local sheets before routing.
- Audio calls `model.playback.start(item)` and presents the player. Other kinds call `pause()` and present the reader. Dismiss the player sheet or full-screen reader to minimize. The shell shows MiniPlayerView when playback.accessory is set. Expand via `model.router.media = .init(item: item, source: nil)` to preserve the queue. Library implements start, pause and stop, including audio session activation and cleanup. Stop must clear current.

## Data ownership

- The shared LibraryItem alias resolves SwiftUI's name collision. Read `model.library`, `loadingLibrary` and `libraryError`. Call `await model.refreshLibrary()` after mutations. The latest request wins. Invalidate changed artwork with `await model.covers.invalidate(item.cover)`.
- Use the single `model.progress` actor for save, reset, flush and synchronize. Library schedules write flushing. Settings handles foreground and explicit synchronization. Call `await model.refreshPositions()` after changes. Consumers read `model.positions[item.id]` and treat reset records as absent. Library records activity into `model.history`. Home uses it for reports. Settings clears it by assigning ActivityHistory().
- Settings populates `model.tracking.accounts` by service code. Library embeds `TrackerListView(service:)` for connected anilist or hardcover accounts and calls `await model.tracking.sync(item, position: position, model: model)` at tracking checkpoints. The tracking methods are stubs.
- Account ID is derived from server origin and username. History is JSON Data at `history.<accountID>`, goal is an integer at `aio.goal.<accountID>` via model.goal (default 30), and the progress file is Application Support/`<accountID>/progress.json`. Backup must map these to the web format and coordinate imports with the active writer. Exclude serverOrigin and Keychain sessions.

## Device preferences and presentation

Edit `theme.prefs` directly. It persists as the `aio.prefs` JSON string. All fields are strings. Defaults are theme graphite, accent empty (Automatic), motion full, start Overview, skip 15, speed 1, rewind 0, turn flip. Use Theme.backgrounds keys and Theme.accents values or custom #rrggbb, motion full/reduced, start AppTab raw titles except Search, and turn flip/fade/none. Set `theme.language` for sourceLanguage (empty means all). Reserve aio.volume for volume and aio.media.<accountID>.<itemID> for reader overrides.

Set model.category to the active BookKind for automatic tint. Read the canvasColor, reducedMotion and coverNamespace environment keys. Dark backgrounds match F-049 and light surfaces use pale variants. Use bookHeading, shelfHeading and bookCaption fonts. A cover source must be unique per visible occurrence, including shelf and tab.

```swift
let source = "discovery/featured/" + book.id
Button { model.router.detail(book, source: source) } label: {
    CoverView(path: book.cover, title: book.title, author: book.author,
              kind: book.kind, source: source).frame(width: 144)
}.buttonStyle(.plain)
```

CoverView accepts numeric preview keys, server paths and external HTTPS art. Use RatingView(rating:), Shelf(title:items:id:viewAll:tile:), LoadingView(message:), ContentUnavailableView for empty results, ErrorView(message:retry:) and .confirm(_:message:action:show:role:perform:). Set model.toast for a short announcement. Use native glass button styles for floating actions.

## Simulator

Debug builds accept `-serverURL http://localhost:8598 -username USER -password PASS -tab library`. Use disposable credentials because launch arguments are visible to tooling. Both credentials together trigger login. Otherwise the app validates the saved session. Tab accepts a case name or displayed title, ignoring case. Release builds ignore these arguments. Regenerate the icon with `swift scripts/Icon.swift` from the repository root.
