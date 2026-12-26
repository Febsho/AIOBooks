import AIOBooksKit
import SwiftUI

struct ReviewView: View {
  @Environment(\.accent) private var accent
  let book: Book
  let release: Release
  var request: CatalogReviewRequest? = nil

  private struct Verdict {
    let title: String
    let note: String
    let icon: String
    let risky: Bool
  }

  @Environment(AppModel.self) private var model
  @Environment(Theme.self) private var theme
  @Environment(\.canvasColor) private var canvas
  @Environment(\.dismiss) private var dismiss
  @Environment(\.reducedMotion) private var reduce
  @Environment(\.dynamicTypeSize) private var textSize
  @State private var response: CatalogLoad<DownloadReview> = .loading
  @State private var binding: ReleaseSelection?
  @State private var fallback = false
  @State private var submitted = false
  /// The title is in the library already: this release is kept next to it.
  @State private var another = false
  @State private var retry = 0
  @State private var position = ScrollPosition()
  @AccessibilityFocusState private var backFocused: Bool

  private var chapter: Bool { request?.isChapter ?? (release.pages != nil) }
  private var row: CatalogReleaseRow {
    chapter ? CatalogReleaseRow(chapter: release) : CatalogReleaseRow(.release(release))
  }
  private var allowsFallback: Bool { book.kind != .manga && release.source.hasPrefix("Usenet") }

  private var verdict: Verdict {
    if case .failed(let error) = response {
      return Verdict(title: "Unable to check this release", note: error, icon: "exclamationmark.triangle", risky: true)
    }
    if case .value(let result) = response {
      let mismatches = result.fields.filter { $0.verdict == "mismatch" }.map(\.field)
      if !mismatches.isEmpty {
        return Verdict(title: "Check the differences",
                       note: mismatches.joined(separator: ", ") + " · Review before opening.",
                       icon: "exclamationmark.triangle", risky: true)
      }
    }
    let baseline: Verdict
    switch row.status {
    case "confirmed":
      baseline = .init(title: "Title, author and year match", note: "The source details match the catalog.",
                       icon: "checkmark.circle", risky: false)
    case "plausible":
      baseline = .init(title: "Title and author match", note: "Publication year unverified.",
                       icon: "equal.circle", risky: false)
    case "title":
      baseline = .init(title: "Title matches", note: "Author or edition unverified.", icon: "equal.circle", risky: false)
    case "edition":
      baseline = .init(title: "Check the edition", note: "Compare the volume and publication year.",
                       icon: "exclamationmark.triangle", risky: true)
    case "chapter":
      baseline = .init(title: "Check the chapter", note: "Check the chapter number and language for this series.",
                       icon: "arrow.turn.down.right", risky: false)
    default:
      baseline = .init(title: "Uncertain match", note: "This may be a different work.",
                       icon: "exclamationmark.triangle", risky: true)
    }
    guard let issues = release.match?.issues, !issues.isEmpty else { return baseline }
    return Verdict(title: baseline.title, note: issues.joined(separator: " · "),
                   icon: baseline.icon, risky: baseline.risky)
  }

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 20) {
          Text("Is this the right edition?").font(.shelfHeading).accessibilityAddTraits(.isHeader)
          ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 12) {
              catalogSummary.frame(minWidth: 250)
              sourceSummary.frame(minWidth: 250)
            }
            VStack(alignment: .leading, spacing: 12) { catalogSummary; sourceSummary }
          }
          verdictView
          facts
          switch response {
          case .loading: ProgressView("Comparing release details …")
          case .failed: EmptyView()
          case .value(let result): comparison(result)
          }
        }
        .padding(20).frame(maxWidth: 950).frame(maxWidth: .infinity)
      }
      .scrollPosition($position)
      .background { canvas }
      .navigationTitle("Review source")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Back", systemImage: "chevron.backward") { close() }
            .accessibilityFocused($backFocused)
        }
        ToolbarItem(placement: .topBarTrailing) {
          Button("Close", systemImage: "xmark") { close() }.labelStyle(.iconOnly)
        }
      }
      .safeAreaInset(edge: .bottom, spacing: 8) { controls }
    }
    .onAppear { backFocused = true }
    .task(id: retry) { await check() }
  }

  private var catalogSummary: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("Catalog").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
      HStack(alignment: .center, spacing: 12) {
        CatalogCover(book: book, pixelLimit: 320).frame(width: 64)
        VStack(alignment: .leading, spacing: 3) {
          Text(book.title).font(.headline)
          Text(book.author.isEmpty ? "Unknown author" : book.author).foregroundStyle(.secondary)
          Text(CatalogKinds.singular(book.kind) + (catalogText(book.year).map { " · " + $0 } ?? ""))
            .foregroundStyle(.secondary)
        }.font(.subheadline)
      }
    }.reviewCard()
  }

  private var sourceSummary: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("Source").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
      Text(row.displayTitle).font(.headline)
      Text(release.source).font(.subheadline).foregroundStyle(.secondary)
      let evidence = [release.sourceAuthor ?? "", release.match?.sourceYears.joined(separator: ", ") ?? ""]
        .filter { !$0.isEmpty }
      if !evidence.isEmpty { Text(evidence.joined(separator: " · ")).font(.subheadline) }
    }.reviewCard()
  }

  private var verdictView: some View {
    VStack(alignment: .leading, spacing: 5) {
      Label(verdict.title, systemImage: verdict.icon).font(.headline).accessibilityAddTraits(.isHeader)
      Text(verdict.note).font(.subheadline)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(14).background((verdict.risky ? Color.orange : accent).opacity(0.17), in: .rect(cornerRadius: 14))
    .accessibilityElement(children: .combine)
  }

  private var facts: some View {
    Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 7) {
      fact("Language", CatalogLanguages.name(release.lang) ?? "Not specified")
      fact("Format", [row.format, row.quality == "Unknown" ? "" : row.quality]
        .filter { !$0.isEmpty }.joined(separator: " · "))
      if chapter {
        if let pages = release.pages, pages > 0 { fact("Pages", String(pages)) }
        if (release.lang ?? "").isEmpty, let group = release.group, !group.isEmpty { fact("Group", group) }
      } else if release.size > 0 {
        let gib = release.size >= 1_073_741_824
        let amount = Double(release.size) / (gib ? 1_073_741_824 : 1_048_576)
        fact("Size", amount.formatted(.number.precision(.fractionLength(0...2)).locale(Locale(identifier: "en_US")))
             + (gib ? " GiB" : " MiB"))
      }
    }.font(.subheadline)
  }

  private func fact(_ key: String, _ value: String) -> some View {
    GridRow {
      Text(key).foregroundStyle(.secondary)
      Text(value)
    }.accessibilityElement(children: .combine)
  }

  private func comparison(_ result: DownloadReview) -> some View {
    VStack(alignment: .leading, spacing: 15) {
      if textSize.isAccessibilitySize {
        VStack(alignment: .leading, spacing: 13) {
          ForEach(Array(result.fields.enumerated()), id: \.offset) { _, field in
            VStack(alignment: .leading, spacing: 6) {
              Text("Field").font(.caption).foregroundStyle(.secondary)
              Text(field.field).font(.headline)
              Text("Requested").font(.caption).foregroundStyle(.secondary)
              Text(fieldValue(field.requested, field: field, fallback: "Not set"))
              Text("Release").font(.caption).foregroundStyle(.secondary)
              fieldRelease(field)
            }
            Divider()
          }
        }
      } else {
        Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 10) {
          GridRow {
            Text("Field"); Text("Requested"); Text("Release")
          }
          .font(.subheadline.bold()).accessibilityAddTraits(.isHeader)
          Divider()
          ForEach(Array(result.fields.enumerated()), id: \.offset) { _, field in
            GridRow {
              Text(field.field).fontWeight(.semibold)
              Text(fieldValue(field.requested, field: field, fallback: "Not set"))
                .accessibilityLabel("Requested: " + fieldValue(field.requested, field: field, fallback: "Not set"))
              fieldRelease(field)
            }.font(.subheadline).accessibilityElement(children: .combine)
            Divider()
          }
        }
      }
      DisclosureGroup((result.fileCount ?? 0) > 0 ? "Files · \(result.fileCount ?? 0)" : "File list unavailable") {
        VStack(alignment: .leading, spacing: 8) {
          if result.files.isEmpty {
            Text("This source does not list files before download. Only the release details can be checked now.")
          } else {
            ForEach(Array(result.files.enumerated()), id: \.offset) { _, file in Text(file) }
            if result.files.count < (result.fileCount ?? 0) {
              Text("Showing the first \(result.files.count) files.").foregroundStyle(.secondary)
            }
          }
        }.frame(maxWidth: .infinity, alignment: .leading).font(.subheadline).padding(.top, 8)
      }
      VStack(alignment: .leading, spacing: 5) {
        Text("Save as").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
        Text(result.saveAs).font(.body.monospaced())
      }.accessibilityElement(children: .combine)
    }
  }

  private func fieldRelease(_ field: ReviewField) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(fieldValue(field.release, field: field, fallback: "Not provided"))
      switch field.verdict {
      case "match": Text("✓ Match").foregroundStyle(.secondary)
      case "mismatch": Text("! Different").foregroundStyle(.primary).fontWeight(.semibold)
      default: Text("– Unverified").foregroundStyle(.secondary)
      }
    }
  }

  private func fieldValue(_ value: JSONValue?, field: ReviewField, fallback: String) -> String {
    guard let text = catalogText(value) else { return fallback }
    return field.field == "Language" ? CatalogLanguages.name(text) ?? text : text
  }

  private var controls: some View {
    VStack(alignment: .leading, spacing: 10) {
      if allowsFallback {
        Toggle("If this fails, try up to two other matching Usenet releases", isOn: $fallback)
          .font(.subheadline).disabled(submitted)
      }
      if another {
        Text("This title is in your library. The new source is added next to it.")
          .font(.subheadline).foregroundStyle(.secondary)
      }
      switch response {
      case .loading:
        Button("Checking release …") {}.buttonStyle(.glassProminent).disabled(true)
      case .failed:
        Button("Retry check") { retry += 1 }.buttonStyle(.glassProminent)
      case .value(let result):
        Button(book.kind == .audio ? (verdict.risky ? "Listen anyway" : "Listen") : (verdict.risky ? "Read anyway" : "Read")) { confirm(result) }
          .buttonStyle(.glassProminent)
          .disabled(submitted || binding == nil || result.reviewId.isEmpty || model.catalog.transferBusy(release))
      }
    }
    .padding(12)
    .glassEffect(.regular, in: .rect(cornerRadius: 20))
    .padding(.horizontal, 16).padding(.bottom, 5)
    .frame(maxWidth: 650).frame(maxWidth: .infinity)
  }

  private func check() async {
    let owned = !chapter && model.ownedBook(book)?.kind == book.kind
    if request?.another == true || LastCatalogSource.switching(account: model.accountID, catalogID: book.id, release: release, owned: owned) {
      another = true
    }
    fallback = false
    response = .loading
    position.scrollTo(edge: .top)
    let selection = ReleaseSelection(id: release.id, catalogID: book.id,
                                     language: request?.language ?? (chapter ? release.lang ?? "" : theme.language), another: another)
    binding = selection
    do {
      let result = try await model.client.reviewDownload(selection)
      try Task.checkCancellation()
      guard !result.reviewId.isEmpty else {
        response = .failed("Invalid server response")
        return
      }
      if !another, ["confirmed", "plausible", "title", "chapter"].contains(row.status),
         !result.fields.contains(where: { $0.verdict == "mismatch" }) {
        confirm(result)
        return
      }
      withAnimation(reduce ? nil : .easeInOut(duration: 0.2)) { response = .value(result) }
    } catch ClientError.exists where !another {
      another = true
      await check()
    } catch {
      if !Task.isCancelled {
        model.expired(error)
        response = .failed(errorMessage(error))
        position.scrollTo(edge: .top)
      }
    }
  }

  private func confirm(_ result: DownloadReview) {
    guard let binding, !submitted, !result.reviewId.isEmpty, !model.catalog.transferBusy(release) else { return }
    submitted = true
    model.catalog.submit(release, selection: binding, reviewID: result.reviewId,
                         fallback: allowsFallback && fallback, model: model)
    close()
  }

  private func close() {
    var transaction = Transaction()
    transaction.disablesAnimations = reduce
    withTransaction(transaction) { dismiss() }
  }
}

private extension View {
  func reviewCard() -> some View {
    padding(14).frame(maxWidth: .infinity, alignment: .topLeading)
      .background(.primary.opacity(0.06), in: .rect(cornerRadius: 14))
  }
}
