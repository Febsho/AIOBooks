package me.febsho.aiobooks.feature.explore

import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Person
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.withTimeoutOrNull
import me.febsho.aiobooks.core.*
import me.febsho.aiobooks.design.*
import me.febsho.aiobooks.kit.*
import me.febsho.aiobooks.shell.*

private val authorKinds = listOf(BookKind.audio, BookKind.ebook, BookKind.comic, BookKind.manga)

fun authorRoute(model: AppModel, name: String, kind: BookKind) =
    Route.Page(name) { AuthorPage(model, name, kind, it) }

@Composable
private fun AuthorPage(model: AppModel, name: String, initial: BookKind, insets: PaddingValues) {
    var selected by rememberSaveable { mutableIntStateOf(authorKinds.indexOf(initial).coerceAtLeast(0)) }
    val kind = authorKinds[selected]
    var catalog by remember(name, kind) { mutableStateOf<AuthorCatalog?>(null) }
    var error by remember(name, kind) { mutableStateOf<String?>(null) }
    var loading by remember(name, kind) { mutableStateOf(false) }
    var retry by remember { mutableIntStateOf(0) }
    var sort by rememberSaveable { mutableIntStateOf(0) }
    var dates by rememberSaveable { mutableStateOf(false) }
    val context = androidx.compose.ui.platform.LocalContext.current
    LaunchedEffect(name, kind, model.saved.language, retry, model.offline) {
        catalog = null
        error = null
        if (model.offline) {
            loading = false
            return@LaunchedEffect
        }
        loading = true
        try {
            catalog = withTimeoutOrNull(30_000) { model.client.author(name, model.saved.language, kind) }
            if (catalog == null) error = "Author information took too long to load."
        } catch (e: CancellationException) { throw e }
        catch (e: ClientError.http) {
            if (e.status == 404) {
                try {
                    val items = withTimeoutOrNull(30_000) { model.client.catalog(kind, name).groups.flatMap { it.items } }
                    catalog = AuthorCatalog(name, items.orEmpty().filter { book ->
                        book.author.split(',').any { it.trim().equals(name, true) }
                    })
                } catch (cancel: CancellationException) { throw cancel }
                catch (fallback: Exception) { if (!model.expired(fallback)) error = errorMessage(fallback) }
            } else if (!model.expired(e)) error = errorMessage(e)
        } catch (e: Exception) { if (!model.expired(e)) error = errorMessage(e) }
        finally { loading = false }
    }
    val local = model.works.collapse(model.library.filter { item ->
        item.kind == kind && item.author.split(',').any { it.trim().equals(name, true) } &&
            (!model.offline || model.local(item.id) != null)
    }).sortedBy { searchText(it.title) }
    val sorted = catalog?.books.orEmpty().map { if (it.kind.rawValue.isBlank()) it.copy(kind = kind) else it }
        .filter { it.kind == kind }.distinctBy { it.id }.let { books ->
            when (sort) {
                1 -> books.sortedByDescending { it.releaseDate }
                2 -> books.sortedWith(compareBy<Book> { it.authorSeries.isBlank() }.thenBy { it.authorSeries.lowercase() }
                    .thenBy { it.seriesNumber ?: Double.MAX_VALUE }.thenBy { it.title.lowercase() })
                else -> books
            }
        }
    Page(insets) {
        item {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    Heading(catalog?.name ?: name, Modifier.weight(1f))
                    GlassButton({ model.saved.follow(name) { (context as? MainActivity)?.requestAuthorNotifications() } },
                        enabled = !model.offline, prominent = !model.saved.follows(name)) {
                        Text(if (model.saved.follows(name)) "Following" else "Follow")
                    }
                }
                Chips(authorKinds.map { it.filterLabel() }, selected, { selected = it })
                catalog?.about?.let { about ->
                    about.image?.takeIf(String::isNotBlank)?.let {
                        model.Cover(it, name, "", BookKind.audio, Modifier.width(92.dp), pixelLimit = 280)
                    }
                    about.description?.takeIf(String::isNotBlank)?.let { Text(it) }
                    about.url?.takeIf { it.startsWith("https://") }?.let { url ->
                        GlassButton({
                            try { context.startActivity(android.content.Intent(android.content.Intent.ACTION_VIEW, android.net.Uri.parse(url))) }
                            catch (_: android.content.ActivityNotFoundException) { model.toast = "No browser is available." }
                        }) { Text("Author website") }
                    }
                }
                if (sorted.isNotEmpty()) {
                    Chips(listOf("Popular", "Newest", "Series"), sort, { sort = it })
                    FormRow("Release dates", chevron = false) { IOSSwitch(dates, { dates = it }) }
                }
            }
        }
        if (local.isNotEmpty()) item("library") {
            model.BookRail("In My Library", local.map { item ->
                libraryRow(item).copy(label = sorted.find { model.owned(it)?.id == item.id }?.releaseDate?.takeIf { dates })
            }, "author/$name", horizontal = 0, libraryBacked = true)
        }
        if (sorted.isNotEmpty()) item("catalog") {
            model.BookRail(kind.filterLabel(), sorted.map { model.catalogRow(it, it.releaseDate.takeIf { dates }) },
                "author/$name", horizontal = 0)
        } else item("status") {
            when {
                loading -> LoadingView()
                error != null -> ErrorView(error.orEmpty()) { retry++ }
                model.offline && local.isEmpty() -> Secondary("Catalog titles are available online.")
                local.isEmpty() -> EmptyView("No titles found", Icons.Default.Person)
            }
        }
    }
}
