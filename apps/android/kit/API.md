# AIOBooksKit on the JVM

Import `me.febsho.aiobooks.kit.*` for the models and client extensions. Times use `java.time.Instant`, calendar arguments use `ZoneId`, report days use `LocalDate`, and intervals use `kotlin.time.Duration`. File and page indices are zero-based. Use `copy(...)` to change data classes such as `Position` and `ReaderOptions`. Confine mutable player, clock, history, reader and club state to the UI owner.

## Session and transport

```kotlin
ServerAddress(input: String)  // url: URI, resource(path: String): HttpUrl
StoredSession(sid: String, username: String, expiresAt: Instant)
interface SessionStore {
    fun load(origin: String): StoredSession?
    fun save(session: StoredSession, origin: String)
    fun remove(origin: String)
}
AIOBooksClient(server: ServerAddress, store: SessionStore = MemorySessionStore(),
               configuration: OkHttpClient = OkHttpClient(), profile: String? = null)
val server: ServerAddress
val username: String?
val storedUsername: String?
val profileKey: String?
val storedProfileKey: String?
val expirations: Flow<Unit>
suspend fun register(username: String, password: String): Registration
suspend fun login(username: String, password: String, expectedProfile: String? = null): UserSession
suspend fun validateSession(): UserSession
suspend fun logout()
fun resourceRequest(path: String, range: String? = null, ifNoneMatch: String? = null, ifModifiedSince: String? = null): Request
suspend fun resource(path: String, range: String? = null, ifNoneMatch: String? = null, ifModifiedSince: String? = null): ResourceResponse
suspend fun downloadResource(path: String, to: File, progress: ((Double) -> Unit)? = null): Response
```

Implement a thread-safe Keystore-backed store in the app. Treat the key as opaque. Login saves under `origin + "\n" + profileKey`. Pass the stable profile key to reopen it. Older servers use the username as the key. Use the same key for the account arguments in progress, bookmarks, and activity. The constructor migrates legacy origin-only records for their owner. `storedUsername` can survive cookie expiry for offline use. Collect expirations from one consumer. Keep synchronous file and store work off the UI thread.

`ResourceResponse(data: ByteArray, response: okhttp3.Response)` contains bytes and closed response metadata. Read `response.code` and `response.header(name)`. Keep redirects disabled when using authenticated requests with a separate transport. Transport exceptions include `IOException`. Check `Throwable.isConnectivityFailure`. Handle `ClientError.unauthorized(message)`, `http(status, message)`, `sessionChanged`, `invalidServerURL`, `invalidResourceURL`, `invalidResponse`, `invalidSessionCookie`, `previewTimedOut`, and `bodyTooLarge`.

## Endpoint extensions

All suspend except `mediaRequest`. Nullable endpoint parameters default to null. See [Endpoints.kt](src/main/kotlin/me/febsho/aiobooks/kit/Endpoints.kt) for enum cases.

```text
ReaderOptions(inline: Boolean = true, width: Int?, layout: String?, ocr: Boolean = false, language: String?)
ReleaseSelection(id: String, catalogID: String?, language: String?, book: JSONObject?)
ServerAccounts(users: List<String>, me: String, host: Boolean, profiles: List<ServerProfile>, pending: List<PendingRegistration>)
coverPreview(key: Int, attempts: Int = 18): ResourceResponse
pollJobs(every: Duration = 2.seconds, receive: suspend (JobsResponse) -> Unit): Unit
homePage(): ResourceResponse
webAsset(asset: WebAsset): ResourceResponse
catalog(kind: BookKind?, query: String?): CatalogResponse
detail(id: String): BookDetail
ratings(ids: List<String> = []): RatingsResponse
recommendations(kind: BookKind, prompt: RecommendationPrompt?, id: String?): RecommendationsResponse
artwork(url: String): ResourceResponse
search(query: String, kind: BookKind?, language: String?, catalogID: String?, chapters: String?): SearchResponse
chapterList(id: String): ChapterNumbers
chapters(id: String, language: String?, offset: Int?, sourceID: String?, selection: String?, menu: Boolean?): ChaptersResponse
aidokuSources(): AidokuState
aidokuIndex(index: String): AidokuIndex
connectAidoku(adapter: String, index: String, series: String?): AidokuState
aidoku(action: AidokuAction, id: String, username: String?, password: String?): AidokuState
reviewDownload(selection: ReleaseSelection): DownloadReview
startDownload(selection: ReleaseSelection, reviewID: String, allowFallback: Boolean = false): DownloadJob
jobs(): JobsResponse
job(id: String, action: JobAction): Success
library(kind: BookKind?, query: String?): LibraryResponse
libraryCover(itemID: String): ResourceResponse
mediaRequest(itemID: String, file: Int, range: String?): Request
media(itemID: String, file: Int, range: String?, ifNoneMatch: String?, ifModifiedSince: String?): ResourceResponse
timeline(itemID: String): TimelineResponse
readerPage(itemID: String, file: Int, page: Int, options: ReaderOptions = ReaderOptions()): ReaderPage
readerImage(itemID: String, file: Int, page: Int, options: ReaderOptions = ReaderOptions()): ResourceResponse
readMetadata(itemID: String): MetadataResponse
lookupMetadata(itemID: String, provider: String, query: String, kind: BookKind?): MetadataLookup
saveMetadata(itemID: String, changes: Metadata, cover: String?): Success
deleteLibraryItem(id: String): Success
saveProgress(itemID: String, position: Position): ProgressWrite
resetProgress(itemID: String, at: Long?): ProgressWrite
syncStatus(): SyncOverview
connectSync(service: SyncService, url: String, token: String?, username: String?, password: String?): SyncOverview
disconnectSync(service: SyncService): SyncOverview
syncNow(): SyncOverview
trackingStatus(): TrackingOverview
connectTracker(service: TrackerService, token: String): TrackingOverview
disconnectTracker(service: TrackerService): TrackingOverview
trackerList(service: TrackerService): TrackerEntries
trackerSearch(service: TrackerService, query: String): TrackerMatches
linkTracker(service: TrackerService, itemID: String, id: Int, title: String): TrackingOverview
syncTracking(itemID: String, title: String, author: String?, kind: BookKind?, file: String?, files: Int?, done: Double?, fileDone: Boolean?): TrackingOverview
connections(): ConnectionsOverview
resetConnections(): Success
removeConnection(id: String): Success
configureConnection(action: ConnectionAction, type: ConnectionType, id: String?, key: String?, name: String?, url: String?, host: String?, username: String?, port: Int?, priority: Int?, connections: Int?): Success
pullProgress(itemID: String?, account: String?): ProgressPull
accounts(): ServerAccounts
renameAccount(username: String, current: String): ServerAccounts
changePassword(current: String, password: String): ServerAccounts
reviewRegistration(username: String, approve: Boolean): ServerAccounts
shareConnections(username: String, shared: Boolean): ServerAccounts
addAccount(username: String, password: String): ServerAccounts
```

## Wire models

Use `kitJson` for serialization, sparse fields and unknown keys. `JSONValue = JsonElement`, `JSONObject = Map<String, JsonElement>`, `Metadata = Map<String, String>`. `BookKind(rawValue: String)` supports audio, ebook, comic, manga and unknown kinds. Match `SearchResult.Library(item: Orbit)` or `SearchResult.Release(item: Release)`, and `ChapterRow.Chapter(item: Release)` or `ChapterRow.Menu(item: ChapterMenu)`.

[Models.kt](src/main/kotlin/me/febsho/aiobooks/kit/Models.kt) has the constructor fields and defaults for `UserSession`, `Success`, `Rating`, `Book`, `CatalogGroup`, `CatalogResponse`, `BookDetail`, `RatingsResponse`, `Recommendation`, `RecommendationsResponse`, `Match`, `Release`, `Orbit`, `SearchResponse`, `ChapterNumbers`, `ChapterMenu`, `ChaptersResponse`, `AidokuEntry`, `AidokuState`, `AidokuIndex`, `ReviewField`, `DownloadReview`, `DownloadJob`, `Job`, `JobsResponse`, `LibraryFile`, `LibraryItem`, `LibraryResponse`, `AudioChapter`, `AudioTrack`, `TimelineResponse`, `ReaderPage`, `MetadataResponse`, `MetadataMatch`, `MetadataLookup`, `Position`, `ProgressWrite`, `ProgressPull`, `SyncStatus`, `ServiceState`, `SyncOverview`, `TrackerResult`, `TrackerLog`, `TrackingOverview`, `TrackerEntry`, `TrackerEntries`, `TrackerMatch`, `TrackerMatches`, `UsenetServer`, `ConnectionSource`, `BuiltinSource`, `ConnectionsOverview`. Qualify the kit's `Job` when importing coroutines.

## Progress and downloads

```text
Position(at: Long = 0, done: Double = 0.0, file: Int = 0, fileDone: Boolean?, value: Double?,
         left: Double?, count: Int?, reset: Boolean?, source: String?)
ProgressSnapshot(positions: Map<String, Position>, pending: Map<String, Position>, awaitingEcho: Set<String>)
ProgressStore.load(): ProgressSnapshot / save(snapshot: ProgressSnapshot)
FileProgressStore(url: File) implements ProgressStore
ProgressSync(client: AIOBooksClient, account: String, store: ProgressStore? = null)
  snapshot: ProgressSnapshot / position(id: String): Position?
  suspend save(itemID: String, kind: BookKind, position: Position, at: Instant = now): Boolean
  suspend reset(itemID: String, at: Instant = now) / flush() / synchronize(itemID: String? = null): Set<String> / close()
ProgressError.invalidPosition / syncInProgress

OfflineLibrary(account: File)
  items: List<LibraryItem> / titles: Map<String, OfflineTitle>
  update(library: List<LibraryItem>) / prepare(item: LibraryItem, options: ReaderOptions = ReaderOptions()): OfflineTitle
  publish(title: OfflineTitle) / remove(id: String)
OfflineTitle.identity / item / options / complete / hasRenderedPages
  audio(file: Int): File? / original(file: Int): File? / timeline(): TimelineResponse
  suspend page(file: Int, page: Int): ReaderPage
  suspend transfer(client: AIOBooksClient, downloader: OfflineFileDownloader? = null, progress: suspend (Double) -> Unit): OfflineTitle
suspend OfflineFileDownloader.download(files: Map<File, Request>, progress: (Double) -> Unit)
OfflineFile(destination: File, root: File) or OfflineFile(path: String, root: File)
  path / url: File / titleID / install(temporary: File, original: HttpUrl?, response: Response?)
```

Close the old progress writer before reopening an account. Use app-private storage excluded from backups. Publish the completed title returned by transfer. Partial downloads resume with the original options.

## Player and reader

```text
PlaybackLocation(file: Int, seconds: Double)
PlaybackTimeline(tracks: List<AudioTrack?>): PlaybackTimeline?
  offsets / duration / chapters: List<Chapter(title, location, start, duration)>
  replacingChapters(cuts: List<AudioChapter>): PlaybackTimeline?
  location(seconds: Double): PlaybackLocation / elapsed(location: PlaybackLocation): Double
  chapterIndex(location: PlaybackLocation): Int / chapterTitle(index: Int, bookTitle: String): String?
PlayerState(fileCount: Int, tracks: List<AudioTrack?> = []) — speeds / timeline / speed / sleepTimer
  setChapters(cuts: List<AudioChapter>) / setSpeed(speed: Double) / setSleepTimer(timer: SleepTimer)
  timerExpired(at: Instant = now): Boolean / trackEnded(file: Int, at: Instant = now): TrackEnd
  SleepTimer.off | deadline(date: Instant) | endOfTrack / TrackEnd.pause | advance(location) | finished
  seek(from: PlaybackLocation, by: Double, trackDuration: Double): PlaybackLocation
  section(index: Int, trackDuration: Double = 0): PlaybackTimeline.Chapter?
  scrub(section: Int, seconds: Double, trackDuration: Double = 0): PlaybackLocation?
  progress(at: PlaybackLocation, trackDuration: Double): Position / resume(mark: Position?): PlaybackLocation
SleepRecovery(start: PlaybackLocation, stop: PlaybackLocation, automatic: Boolean = false)
  target(player: PlayerState, minutesBack: Int? = null): PlaybackLocation
BookChapters — byteLimit / limit / Store.de, com / Edition / Parsed(cuts, difference)
  valid(cuts, duration) / mediaTrack(track) / embedded(tracks): List<AudioChapter>?
  searchable(title, author) / languageCode(value) / mainTitle(title) / tolerance(duration)
  editions(data: ByteArray, store: Store): List<Edition> / matches(editions, title, author, duration, language?): List<Edition>
  candidates(data, title, author, duration, language?): List<String> / parse(data, duration, edition?, manual = false): Parsed?
ReaderPage.inlineImage: ByteArray?
ReaderProgress.resumeFile(mark, files): Int / resumePage(mark, file, files, count): Int
  position(file, files, page, count, viewed = 1): Position
ReaderContents() — starts: Map<Int, String> / titles: Set<String> / heading(text): String? / comic(paths, count)
  fileChapter(name): String? / suspend archive(client, path, comic, count): ReaderContents
  suspend archive(comic, count, read: suspend (String) -> ByteArray): ReaderContents
RecapSource.byteLimit / pages(through: Int): List<Int> / chunks(newestFirst: List<String>): List<String>
PanelDetector.panels(pixels: ByteArray or IntArray, width: Int, height: Int, rtl: Boolean): List<ComicPanel>
ComicPanel(x, y, width, height).crop(width, height): CGRect
PanelEditing.empty(rgba: ByteArray, width: Int, boxes: List<CGRect>) / ordered(boxes, rtl): List<Int>
FormatHandoff.uniqueItem(title, author, kind, library): LibraryItem? / counterpart(item, library): LibraryItem?
  suspend locate(speech: List<Pair<String, Double>>, at: Double, pages: Map<Int, String>): Hit?
  Hit(page, seconds, pageFraction).correction(to: Int, secondsPerPage: Double): Double
suspend ReadingOrder.shared.groups(name, kind): List<ReadingGroup> / editionLanguages(name): Map<String, List<String>>
ReadingGroup(name, works: List<Work(title, number?)>) / ReadingOrder.request(name, manga) / wiki(data, comic) / manga(data, name)
```

Detector inputs are row-major unsigned grayscale bytes or packed ARGB integers, 64–1024 pixels per dimension. Panel coordinates are normalized. Editing mutates RGBA bytes in pixel coordinates.

## History and book club

```text
ActivityHistory(days: Map<String, Map<String, Entry>> = emptyMap())
  record(item, seconds = 0, pages = 0, at = now, calendar = local) / history(calendar = local): List<Day>
  streak(at = now, calendar = local): Streak / report(range = Range.month, library = [], positions = {}, at = now, calendar = local): Report
  Range.week, month, year, all / Entry, Row, Day, Totals, Streak, TitleTotal, AuthorTotal, Period, HeatDay, Report
  finishedThreshold / goalMinutes / defaultGoalMinutes / periodChangePercent(current, previous) / goalFraction(seconds, minutes)
ActivityClock(at = now) — tickInterval / audioStarted(at) / readerInteracted(at)
  viewedPages(pages, of, into, at, calendar) / audioPaused(item, ready, into, at, calendar)
  tick(playing?, seeking = false, audioReady = true, reading?, pageReady = true, readerVisible = true, into, at, calendar)
ClubTitle(title, author, kind) — key / id
ClubProgress().furthest(book): Double / advance(marks: List<Pair<ClubTitle, Double>>): Boolean
ClubNotes.byteLimit / validName(name): Boolean / title(data: ByteArray): ClubTitle
ClubNotes().entries: List<Entry> / Entry(note: Note, sender: String?).visible(at: Double): Boolean
  Note(id: UUID, progress: Double, label: String, text: String)
  add(text, progress, label) / delete(id: UUID) / export(book, name): ByteArray / merge(data, book)
ClubError.invalid | mismatch | full | large — message contains English display text
```
