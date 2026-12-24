import AIOBooksKit
import SwiftUI

struct HistoryView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let library = Dictionary(model.library.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let groups = model.activity.days.sorted { left, right in
            let l = date(left.key, entries: left.value)
            let r = date(right.key, entries: right.value)
            return l == r ? left.key > right.key : l > r
        }.filter { !$0.value.isEmpty }
        HomePage(maxWidth: AdaptiveLayout.readableWidth) {
            Text("All devices").font(.bookCaption).foregroundStyle(.secondary)
            HomeLibraryStatus()
            if groups.isEmpty {
                ContentUnavailableView {
                    Label("Your reading and listening history will appear here.", systemImage: "clock")
                } actions: {
                    Button("Open My Library") { model.router.showLibrary() }.buttonStyle(.glass)
                }
            }
            ForEach(groups, id: \.key) { group in
                VStack(alignment: .leading, spacing: 9) {
                    Text(HomeText.date(date(group.key, entries: group.value), "MMMM d, yyyy"))
                        .font(.shelfHeading).accessibilityAddTraits(.isHeader)
                    ForEach(group.value.sorted {
                        $0.value.at == $1.value.at ? $0.key < $1.key : $0.value.at > $1.value.at
                    }, id: \.key) { row in
                        historyRow(row.value, id: row.key, item: library[row.key], day: group.key)
                    }
                }
            }
        }
        .navigationTitle("History")
        .livingCanvas()
        .refreshable { await model.refreshLibrary() }
    }

    @ViewBuilder private func historyRow(_ entry: ActivityHistory.Entry, id: String, item: LibraryItem?, day: String) -> some View {
        let timestamp = Date(timeIntervalSince1970: Double(entry.at) / 1000)
        let detail = HomeText.date(timestamp, "h:mm a") + " · " + HomeText.duration(entry.seconds)
            + (entry.pages == 0 ? "" : " · \(entry.pages) " + (entry.pages == 1 ? "page" : "pages"))
        if let item {
            let source = "home/history/\(day)/" + item.id
            Button { model.open(item, source: source) } label: {
                HomeTitleRow(item: item, detail: detail, source: source)
            }.buttonStyle(HomePressStyle())
        } else {
            // The title left the library: the server keeps its cover.
            HStack(spacing: 10) {
                CoverView(path: "/stats/cover/" + id, title: entry.title, author: model.account.statTitles[id]?.author ?? "",
                          kind: entry.kind, pixelLimit: 120, fixedRatio: 2 / 3)
                    .frame(width: 38, height: 57).clipShape(.rect(cornerRadius: 6)).accessibilityHidden(true)
                Text(entry.title + " · " + detail).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
            }.padding(10)
        }
    }

    private func date(_ key: String, entries: [String: ActivityHistory.Entry]) -> Date {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        if parts.count == 3,
           let localDay = Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) {
            return localDay
        }
        return Date(timeIntervalSince1970: Double(entries.values.map(\.at).max() ?? 0) / 1000)
    }
}
