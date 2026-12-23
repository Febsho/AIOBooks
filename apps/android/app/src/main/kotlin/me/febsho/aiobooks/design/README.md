# AIOBooks Compose design system

Import `me.febsho.aiobooks.design.*`. These components accept plain values, callbacks and decoded images. The caller owns navigation, preferences, image loading and playback.

```kotlin
AIOBooksTheme(theme = "graphite", kind = "ebook") {
    CoverTransitions {
        BookScaffold(title = "My Library", selected = tab, onSelect = { tab = it },
            accessory = { inline -> MiniPlayer(inline) }) { insets ->
            LivingCanvas {
                LazyColumn(contentPadding = insets) {
                    items(books, key = { it.id }) { book ->
                        Text(book.title, Modifier.rise(lazyCell = true))
                    }
                }
            }
        }
    }
}
```

In a navigation app put the NavHost inside CoverTransitions and wrap each destination in `CoverDestination(this)`. Use the same non-null source id once on each side of a transition. Keep background content and floating chrome in different GlassHost slots to avoid a recursive graphics layer. LivingCanvas supplies an inner backdrop for buttons, and BookScaffold records the page for the bars. Pass null for a missing accessory.

The default `BookTabs` are Overview, My Library, Discovery, Statistics and Search in that order. The last entry always uses the search circle. BookScaffold connects vertical nested scrolling automatically. For custom layouts attach `Modifier.nestedScroll(state)` or call `state.update(offsetDp)`. Read `state.offset` in dp and set `state.minimized = false` to expand.

Read `LocalCanvasColor`, `LocalAccent`, `LocalReducedMotion`, `LocalReducedTransparency` and `LocalEffectsPaused` via `.current`. The theme honors disabled Android animators and `motion = "reduced"`. Pass reducedTransparency explicitly. Theme exposes `backgrounds`, `accents`, `bookHeading`, `shelfHeading`, `bookCaption`, `caption`, `secondary` and `destructive`. Motion also provides `easeInOut` and `easeOut`.

Signatures below omit the enclosing @Composable annotation. Durations use seconds unless an API states otherwise.

## Theme and motion

- `Theme.rgb(hex: String) : Color` — Parse the preference hex format with peach fallback.
- `Theme.background(theme: String) : Color` — Resolve a theme key to a dark canvas color.
- `Theme.accent(kind: String, accent: String = "") : Color` — Resolve an accent name or hex, or pass an empty choice for the per-kind automatic tint.
- `AIOBooksTheme(theme: String = "graphite", accent: String = "", kind: String = "audio", motion: String = "full", reducedTransparency: Boolean = false, content: @Composable () -> Unit)` — Wrap the root once and pass current preferences and the active kind string.
- `PauseEffects(paused: Boolean, content: @Composable () -> Unit)` — Suspend retained tabs, covered routes and content behind a player or alert without disposing their state.
- `Motion.spring<T>(duration: Float = .5f, bounce: Float = 0f): SpringSpec<T>` — Use a duration in seconds and SwiftUI bounce with Compose animation specs.
- `Motion.smooth<T>(duration: Float = .5f)` — Use the critically damped spring for arrivals and navigation.
- `Motion.snappy<T>(duration: Float = .5f)` — Use a small bounce for selection changes.
- `rememberHaptic(): (Haptic) -> Unit` — Call the returned function on a user event with Haptic.Selection, Impact, Success or Error.

## Glass

- `GlassHost(modifier: Modifier = Modifier, content: @Composable BoxScope.() -> Unit, overlay: @Composable BoxScope.() -> Unit)` — Draw the sampled content first and put floating controls in overlay.
- `GlassSurface(modifier: Modifier = Modifier, shape: CornerBasedShape = CircleShape, tint: Color = Color.Transparent, glow: Float = 0f, content: @Composable BoxScope.() -> Unit)` — Place a capsule or rounded glass panel over the current backdrop.
- `GlassButton(onClick: () -> Unit, modifier: Modifier = Modifier, prominent: Boolean = false, enabled: Boolean = true, tint: Color = LocalAccent.current, padding: PaddingValues = PaddingValues(horizontal = 16.dp, vertical = 9.dp), content: @Composable RowScope.() -> Unit)` — Supply row content and set prominent for an accent-filled action.
- `GlassIconButton(icon: ImageVector, label: String, onClick: () -> Unit, modifier: Modifier = Modifier, enabled: Boolean = true, prominent: Boolean = false)` — Supply a Material vector and an accessible toolbar label.

## Navigation

- `BarState.update(offsetDp: Float)` — Supply an absolute scroll offset in dp for externally driven bars.
- `rememberBarState(): BarState` — Remember a separate scroll connection for each stack.
- `TopFade(offset: Float, modifier: Modifier = Modifier, barHeight: Dp = 52.dp)` — Overlay a fade that ramps between 24 and 56 dp scrolled.
- `LargeTitleBar(title: String, state: BarState, modifier: Modifier = Modifier, leading: @Composable RowScope.() -> Unit = {}, actions: @Composable RowScope.() -> Unit = {})` — Use GlassIconButton in the leading and actions slots.
- `data class GlassTab(val title: String, val icon: ImageVector)` — Describe a tab with its English title and icon.
- `GlassTabBar(selected: Int, onSelect: (Int) -> Unit, state: BarState, modifier: Modifier = Modifier, tabs: List<GlassTab> = BookTabs, accessory: (@Composable (inline: Boolean) -> Unit)? = null)` — Align at bottom center and pass a single accessory that renders compactly when inline is true.
- `BookScaffold(title: String, selected: Int, onSelect: (Int) -> Unit, modifier: Modifier = Modifier, state: BarState = rememberBarState(), accessory: (@Composable (Boolean) -> Unit)? = null, leading: @Composable RowScope.() -> Unit = {}, actions: @Composable RowScope.() -> Unit = {}, content: @Composable (PaddingValues) -> Unit)` — Apply the supplied padding to the scroll container as contentPadding so content passes under both bars.

## Presentation and actions

- `data class BookAction(val title: String, val icon: ImageVector? = null, val destructive: Boolean = false, val enabled: Boolean = true, val checked: Boolean = false, val section: String? = null, val perform: () -> Unit)` — Describe a menu, alert, confirmation or swipe action and its callback.
- `GlassMenuButton(icon: ImageVector, label: String, actions: List<BookAction>, modifier: Modifier = Modifier)` — Open an anchored glass menu from a toolbar icon.
- `GlassContextMenu(actions: List<BookAction>, modifier: Modifier = Modifier, onClick: (() -> Unit)? = null, content: @Composable () -> Unit)` — Wrap a tile or player and pass the normal tap handler through onClick.
- `GlassMenu(expanded: Boolean, onDismiss: () -> Unit, actions: List<BookAction>, modifier: Modifier = Modifier, anchor: @Composable () -> Unit)` — Control visibility yourself and supply the button in anchor.
- `BookSheet(onDismiss: () -> Unit, modifier: Modifier = Modifier, medium: Boolean = false, clear: Boolean = false, content: @Composable ColumnScope.() -> Unit)` — Compose conditionally and set medium for half and full detents or clear for the player.
- `BookAlert(title: String, message: String?, onDismiss: () -> Unit, actions: List<BookAction> = listOf(BookAction("OK") {}), content: @Composable ColumnScope.() -> Unit = {})` — Compose conditionally with optional input fields and a list of buttons, defaulting to OK.
- `ConfirmationDialog(title: String, message: String?, actions: List<BookAction>, onDismiss: () -> Unit)` — Pass the primary choices only, since Cancel is built in.
- `BookToast(message: String?, onDismiss: () -> Unit, modifier: Modifier = Modifier)` — Overlay the current message and clear it in onDismiss after three seconds.
- `SwipeActions(actions: List<BookAction>, modifier: Modifier = Modifier, fullSwipe: Boolean = true, content: @Composable () -> Unit)` — Wrap a row with trailing actions, with the first action triggered by a full swipe.

## Forms

- `FormSection(modifier: Modifier = Modifier, header: String? = null, footer: String? = null, content: @Composable ColumnScope.() -> Unit)` — Group related rows with optional explanatory text above and below.
- `FormRow(title: String, modifier: Modifier = Modifier, icon: ImageVector? = null, subtitle: String? = null, onClick: (() -> Unit)? = null, chevron: Boolean = onClick != null, destructive: Boolean = false, divider: Boolean = true, trailing: @Composable RowScope.() -> Unit = {})` — Add a trailing control or supply onClick for a disclosure row and set divider false on the last row.
- `IOSSwitch(checked: Boolean, onCheckedChange: (Boolean) -> Unit, modifier: Modifier = Modifier, enabled: Boolean = true, tint: Color = Color(0xff30d158))` — Bind a Boolean to a tappable and draggable switch.
- `SegmentedControl(labels: List<String>, selected: Int, onSelect: (Int) -> Unit, modifier: Modifier = Modifier)` — Supply ordered titles and a zero-based selected index.
- `IOSSlider(value: Float, onValueChange: (Float) -> Unit, modifier: Modifier = Modifier, range: ClosedFloatingPointRange<Float> = 0f..1f, steps: Int = 0, enabled: Boolean = true, tint: Color = LocalAccent.current, onFinished: () -> Unit = {})` — Bind a float, with steps counting interior stops and onFinished called at commit.
- `SearchField(value: String, onChange: (String) -> Unit, prompt: String, modifier: Modifier = Modifier)` — Bind the query and pass the exact English prompt for the screen.

## Canvas and effects

- `ArtworkLight(colors: List<Color>)` — Publish a palette from a child to the nearest LivingCanvas.
- `LivingCanvas(colors: List<Color> = emptyList(), modifier: Modifier = Modifier, paused: Boolean = false, content: @Composable BoxScope.() -> Unit)` — Wrap a screen in the clipped AGSL mesh and supply colors directly or through illuminated covers.
- `Modifier.rise(index: Int = 0, lazyCell: Boolean = false): Modifier` — Apply staggered arrival by index and set lazyCell for a lazy grid.
- `Modifier.driftingCover(): Modifier` — Tilt on horizontal drag while leaving the gesture available to the parent pager.
- `MinuteClock(content: @Composable (Instant) -> Unit)` — Render the current instant and refresh on minute boundaries while visible.
- `Oscillate(running: Boolean, seconds: Float, modifier: Modifier = Modifier, content: @Composable (Float) -> Unit)` — Render a visible repeating effect with seconds per leg and a neutral value of zero at rest.

## Artwork

- `suspend fun artworkColors(image: ImageBitmap): List<Color>` — Extract the cached three-color palette of a decoded Android bitmap off the main thread.
- `rememberArtworkColors(image: ImageBitmap?): List<Color>` — Get the palette in composition as soon as the bitmap is available.

## Books and zoom

- `CoverTransitions(modifier: Modifier = Modifier, content: @Composable () -> Unit)` — Wrap the navigation host once to create a shared transition scope.
- `CoverDestination(scope: AnimatedVisibilityScope, content: @Composable () -> Unit)` — Pass the AnimatedVisibilityScope from each source and target navigation entry.
- `Modifier.bookZoom(source: String?, scope: AnimatedVisibilityScope? = LocalDestination.current): Modifier` — Apply the same unique source key to the source jacket and destination container.
- `CoverView(title: String, author: String, kind: String, image: ImageBitmap?, modifier: Modifier = Modifier, source: String? = null, natural: Boolean = false, illuminate: Boolean = false, colors: List<Color> = emptyList())` — Pass a decoded image or null for the title jacket and set illuminate on the active hero.
- `<T> BookDeck(items: List<T>, key: (T) -> String, modifier: Modifier = Modifier, card: @Composable (T, Boolean) -> Unit)` — Provide stable unique keys and use the card Boolean to identify the current hero.
- `<T> Shelf(title: String, items: List<T>, id: (T) -> Any, modifier: Modifier = Modifier, viewAll: (() -> Unit)? = null, tile: @Composable (T) -> Unit)` — Provide stable ids and a width-constrained tile for each item.

## Content states

- `RatingView(average: Double?, count: Int = 0, provider: String = "", modifier: Modifier = Modifier)` — Pass null for a missing average and supply count and provider for a known score.
- `LoadingView(message: String = "Loading …", modifier: Modifier = Modifier)` — Show a labeled indeterminate spinner in the available space.
- `EmptyView(title: String, icon: ImageVector, modifier: Modifier = Modifier, message: String? = null, actions: @Composable ColumnScope.() -> Unit = {})` — Show an unavailable state with an icon, optional explanation and actions.
- `ErrorView(message: String, modifier: Modifier = Modifier, retry: () -> Unit)` — Show the error and wire Retry to the failed operation.
