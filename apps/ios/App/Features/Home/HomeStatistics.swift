import AIOBooksKit
import SwiftUI

struct StatisticsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.adaptiveLayout) private var viewport
    @Environment(\.reducedMotion) private var reduceMotion
    @State private var range: ActivityHistory.Range = .month
    @State private var showTable = false
    @State private var yearReview = false
    /// The formats the numbers count, empty for all.
    @AppStorage("aio.statsKinds") private var statsKinds = ""
    @State private var removing: ActivityHistory.TitleTotal?
    @State private var ratingsShown = 10
    private let ranges: [ActivityHistory.Range] = [.week, .month, .year, .all]

    var body: some View {
        MinuteClock { date in
            let kinds = selectedKinds
            let titlesKept = model.account.statTitles
            let report = model.activity.only(kinds).report(
                range: range, library: model.library.filter { kinds.isEmpty || kinds.contains($0.kind) },
                positions: model.positions, at: date, knownAuthors: titlesKept.mapValues(\.author))
            let library = Dictionary(model.library.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            HomePage(resetTooltipOn: range.rawValue) {
                rangePicker
                kindPicker
                YearGoalCard(date: date)
                Button("Year in review", systemImage: "sparkles.rectangle.stack") { yearReview = true }.buttonStyle(.glass)
                HomeLibraryStatus()
                summary(report)
                AchievementsCard(streak: report.streak.current)
                timeChart(report)
                paired {
                    formats(report)
                    weekdays(report)
                }
                hours(report)
                if !report.topTitles.isEmpty {
                    paired {
                        titles(report, library: library)
                        authors(report)
                    }
                }
                HomeHeatmap(days: report.heatmap)
                ratings
                Text("Activity on all devices of this profile. Reading pauses after five idle minutes. Pages include repeat views.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .livingCanvas()
        .sheet(isPresented: $yearReview) { YearReviewView() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink(value: Route.history) { Label("History", systemImage: "clock") }
            }
        }
        .refreshable { await model.refreshLibrary() }
        .alert("Remove from statistics?", isPresented: Binding(get: { removing != nil },
                                                              set: { if !$0 { removing = nil } }),
               presenting: removing) { title in
            Button("Remove", role: .destructive) {
                Task { await model.account.removeActivity(title.id, model) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { title in
            Text("“\(title.title)” disappears from statistics and history on all your devices.")
        }
    }

    private var selectedKinds: Set<BookKind> {
        Set(statsKinds.split(separator: ",").map { BookKind(rawValue: String($0)) })
    }

    private var kindPicker: some View {
        let selected = selectedKinds
        return ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ChipButton(title: "All", selected: selected.isEmpty) { statsKinds = "" }
                ForEach(HomeFormat.all) { format in
                    ChipButton(title: format.plural, selected: selected.contains(format.kind)) {
                        var next = selected
                        if next.remove(format.kind) == nil { next.insert(format.kind) }
                        statsKinds = next.count == HomeFormat.all.count ? "" : next.map(\.rawValue).sorted().joined(separator: ",")
                    }
                }
            }.padding(.vertical, 4)
        }.scrollIndicators(.hidden).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var ratings: some View {
        let kinds = selectedKinds
        let entries = (model.saved.state?.ratings ?? []).filter { kinds.isEmpty || kinds.contains($0.kind) }
            .sorted { $0.at > $1.at }
        if !entries.isEmpty {
            let average = Double(entries.map(\.stars).reduce(0, +)) / Double(entries.count)
            HomeCard("Your ratings") {
                Text("\(entries.count) rated · \(average.formatted(.number.precision(.fractionLength(1)))) stars on average")
                    .font(.subheadline).foregroundStyle(.secondary)
                ForEach(entries.prefix(ratingsShown)) { entry in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.title).font(.subheadline.bold()).lineLimit(2)
                            if !entry.author.isEmpty { Text(entry.author).font(.caption).foregroundStyle(.secondary) }
                        }
                        Spacer(minLength: 8)
                        Text(String(repeating: "★", count: entry.stars) + String(repeating: "☆", count: 5 - entry.stars))
                            .foregroundStyle(.yellow).accessibilityLabel("\(entry.stars) of 5")
                    }
                }
                if entries.count > ratingsShown {
                    Button("Show more") { ratingsShown += 20 }.buttonStyle(.glass)
                }
            }
        }
    }

    @ViewBuilder private var rangePicker: some View {
        let picker = Picker("Period", selection: Binding(get: { range }, set: { value in
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.35)) { range = value }
        })) {
            ForEach(ranges, id: \.self) { value in Text(rangeName(value)).tag(value) }
        }
        if typeSize >= .xxxLarge {
            picker.pickerStyle(.menu)
        } else {
            picker.pickerStyle(.segmented)
        }
    }

    private func rangeName(_ value: ActivityHistory.Range) -> String {
        switch value {
        case .week: "7 days"
        case .month: "30 days"
        case .year: "12 months"
        case .all: "All time"
        }
    }

    private func paired<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        let layout = viewport.isWide && !typeSize.isAccessibilitySize
            ? AnyLayout(HStackLayout(alignment: .top, spacing: 16))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
        return layout(content)
    }

    private func summary(_ report: ActivityHistory.Report) -> some View {
        let total = report.totals
        let longest = report.longestDay
        let longestTime = longest?.totals.seconds ?? 0
        let previous = report.previous.map { HomeText.change(total.seconds, $0.seconds) }
        let pagesPerDay = total.activeDays > 0
            ? HomeText.rounded(Double(total.pages) / Double(total.activeDays)) + " per active day" : nil
        return LazyVGrid(columns: HomePage<EmptyView>.tileColumns(typeSize), spacing: 10) {
            HomeTile(name: "Total time", value: HomeText.duration(total.seconds), note: previous ?? "Since the beginning")
            HomeTile(name: "Reading", value: HomeText.duration(total.reading), note: share(total.reading, total.seconds))
            HomeTile(name: "Listening", value: HomeText.duration(total.listening), note: share(total.listening, total.seconds))
            HomeTile(name: "Pages viewed", value: String(total.pages), note: pagesPerDay)
            HomeTile(name: "Titles opened", value: String(report.titlesOpened), note: "\(model.saved.finished.count) finished overall")
            HomeTile(name: "Active days", value: String(total.activeDays), note: "of \(report.days.count)")
            HomeTile(name: "Daily average", value: HomeText.duration(total.dailyAverage), note: "on active days")
            HomeTile(name: "Longest day", value: HomeText.duration(longestTime),
                     note: longestTime > 0 ? longest.map { HomeText.date($0.date, "MMM d") } : nil)
            HomeTile(name: "Current streak", value: String(report.streak.current), note: HomeText.days(report.streak.current) + " in a row")
            HomeTile(name: "Best streak", value: String(report.streak.best), note: HomeText.days(report.streak.best))
        }
    }

    private func share(_ value: Double, _ total: Double) -> String? {
        total > 0 ? "\(HomeText.rounded(value / total * 100))% of total" : nil
    }

    private func timeChart(_ report: ActivityHistory.Report) -> some View {
        let unit = report.days.count <= 31 ? "day" : report.days.count <= 92 ? "week" : "month"
        let axisPattern = unit == "month" ? "MMM" : "MMM d"
        let detailPattern = unit == "month" ? "MMM yyyy" : "MMM d"
        let periods = report.periods
        let labelCount = typeSize.isAccessibilitySize ? 3 : viewport.isWide ? 8 : 4
        let step = max(1, (periods.count + labelCount - 1) / labelCount)
        return HomeCard("Time per " + unit) {
            HomeChartLegend()
            HomeBarChart(id: "statistics-period", columns: periods.enumerated().map { index, period in
                .init(label: (periods.count - 1 - index) % step == 0 ? HomeText.date(period.start, axisPattern) : "",
                      reading: period.totals.reading, listening: period.totals.listening,
                      detail: HomeText.breakdown(HomeText.date(period.start, detailPattern), period.totals))
            }, stacked: true)
            DisclosureGroup("Show as table", isExpanded: $showTable) {
                VStack(spacing: 0) {
                    tableRow("Period", "Reading", "Listening").font(.caption.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    ForEach(periods.reversed(), id: \.start) { period in
                        Divider()
                        tableRow(HomeText.date(period.start, detailPattern), HomeText.duration(period.totals.reading),
                                 HomeText.duration(period.totals.listening))
                            .font(.subheadline)
                            .accessibilityLabel(HomeText.breakdown(HomeText.date(period.start, detailPattern), period.totals))
                    }
                }.padding(.top, 6)
            }.font(.bookCaption)
        }
    }

    private func tableRow(_ label: String, _ reading: String, _ listening: String) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        return layout {
            Text(label).frame(maxWidth: .infinity, alignment: .leading)
            Text(reading).frame(maxWidth: .infinity, alignment: .leading)
            Text(listening).frame(maxWidth: .infinity, alignment: .leading)
        }.padding(.vertical, 7).accessibilityElement(children: .combine)
    }

    private func formats(_ report: ActivityHistory.Report) -> some View {
        HomeCard("By format") {
            ForEach(HomeFormat.all) { format in
                let seconds = report.secondsByKind[format.kind, default: 0]
                let count = report.libraryCountByKind[format.kind, default: 0]
                HomeMeter(title: format.singular, value: seconds,
                          maximum: report.secondsByKind.values.max() ?? 0,
                          note: HomeText.duration(seconds) + " · \(count) in library")
            }
        }
    }

    private func weekdays(_ report: ActivityHistory.Report) -> some View {
        let names = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]
        return HomeCard("By weekday") {
            HomeBarChart(id: "statistics-weekday", columns: zip(names, report.secondsByWeekday).map { name, seconds in
                .init(label: String(name.prefix(1)), reading: seconds,
                      detail: name + " · " + HomeText.duration(seconds))
            }, stacked: false)
        }
    }

    private func hours(_ report: ActivityHistory.Report) -> some View {
        HomeCard("Time of day") {
            if report.secondsByHour.contains(where: { $0 > 0 }) {
                HomeBarChart(id: "statistics-hour", columns: report.secondsByHour.enumerated().map { hour, seconds in
                    let label = String(format: "%02d", hour)
                    return .init(label: hour % 6 == 0 ? label : "", reading: seconds,
                                 detail: label + ":00 · " + HomeText.duration(seconds))
                }, stacked: false)
            } else {
                Text("Collected from now on. Read or listen and the pattern appears here.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private func titles(_ report: ActivityHistory.Report, library: [String: LibraryItem]) -> some View {
        HomeCard("Top titles") {
            let maximum = report.topTitles.first?.seconds ?? 0
            ForEach(report.topTitles, id: \.id) { title in
                let note = HomeText.duration(title.seconds) + (title.pages == 0 ? "" : " · \(title.pages) pages")
                let meter = HomeMeter(title: title.title, value: title.seconds, maximum: maximum, note: note)
                HStack(spacing: 10) {
                    if let item = library[title.id] {
                        let source = "home/statistics/top/" + item.id
                        Button { model.open(item, source: source) } label: {
                            HStack(spacing: 10) {
                                HomeCover(item: item, source: source).frame(width: 38)
                                meter
                            }.contentShape(Rectangle())
                        }.buttonStyle(HomePressStyle())
                    } else {
                        // The title left the library: the server keeps its cover for the statistics.
                        let kept = model.account.statTitles[title.id]
                        CoverView(path: "/stats/cover/" + title.id, title: title.title, author: kept?.author ?? "",
                                  kind: title.kind, pixelLimit: 120, fixedRatio: 2 / 3)
                            .frame(width: 38, height: 57).clipShape(.rect(cornerRadius: 6))
                            .accessibilityHidden(true)
                        meter
                    }
                    Button("Remove from statistics", systemImage: "xmark") { removing = title }
                        .labelStyle(.iconOnly).font(.caption).foregroundStyle(.secondary)
                        .frame(width: 32, height: 44).contentShape(Rectangle())
                        .buttonStyle(.plain).disabled(model.offline)
                }
            }
        }
    }

    private func authors(_ report: ActivityHistory.Report) -> some View {
        HomeCard("Top authors") {
            if report.topAuthors.isEmpty {
                Text("No author information yet.").font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(report.topAuthors, id: \.author) { author in
                HomeMeter(title: author.author, value: author.seconds, maximum: report.topAuthors.first?.seconds ?? 0,
                          note: HomeText.duration(author.seconds))
            }
        }
    }
}

private struct HomeMeter: View {
    let title: String
    let value: Double
    let maximum: Double
    let note: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack { Text(title).bold(); Spacer(); Text(note).foregroundStyle(.secondary) }
                    .fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).bold()
                    Text(note).foregroundStyle(.secondary)
                }
            }.font(.subheadline)
            ProgressView(value: maximum > 0 ? min(1, max(0, value / maximum)) : 0)
                .tint(HomeBarChart.readColor).accessibilityHidden(true)
        }.accessibilityElement(children: .combine)
    }
}

private struct HomeHeatmap: View {
    let days: [ActivityHistory.HeatDay]
    @Environment(\.homeTooltip) private var tooltip
    @ScaledMetric(relativeTo: .caption) private var side = 18.0

    var body: some View {
        HomeCard("Last 52 weeks") {
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 3) {
                    ForEach(Array(stride(from: 0, to: days.count, by: 7)), id: \.self) { start in
                        VStack(spacing: 3) {
                            month(at: start)
                            ForEach(days[start..<min(start + 7, days.count)], id: \.day.date) { cell in
                                HomeTipTarget(id: "heat/\(cell.day.date.timeIntervalSince1970)", label: detail(cell)) {
                                    RoundedRectangle(cornerRadius: 4).fill(color(cell.level))
                                        .frame(width: side, height: side)
                                }
                            }
                        }
                    }
                }.padding(.bottom, 8)
            }
            .defaultScrollAnchor(.trailing, for: .initialOffset)
            .onScrollGeometryChange(for: CGPoint.self, of: { $0.contentOffset }) { _, _ in if tooltip.wrappedValue != nil { tooltip.wrappedValue = nil } }
            HStack(spacing: 5) {
                Text("Less")
                ForEach(0..<5) { level in
                    RoundedRectangle(cornerRadius: 3).fill(color(level)).frame(width: 12, height: 12)
                        .accessibilityHidden(true)
                }
                Text("More")
            }.font(.caption).foregroundStyle(.secondary)
                .accessibilityElement(children: .ignore).accessibilityLabel("Less to more activity")
        }
    }

    private func month(at index: Int) -> some View {
        let date = days[index].day.date
        let first = index == 0 || Calendar.current.component(.day, from: date) <= 7
        return Color.clear.frame(width: side, height: side)
            .overlay(alignment: .leading) {
                if first {
                    Text(HomeText.date(date, "MMM")).font(.caption2).foregroundStyle(.secondary).fixedSize()
                }
            }.accessibilityHidden(true)
    }

    private func color(_ level: Int) -> Color {
        level == 0 ? Color.primary.opacity(0.08) : HomeBarChart.readColor.opacity(Double(level) * 0.22 + 0.10)
    }

    private func detail(_ cell: ActivityHistory.HeatDay) -> String {
        "\(HomeText.date(cell.day.date, "MMM d")) · \(HomeText.duration(cell.day.totals.seconds)) · \(cell.day.rows.count) titles"
    }
}
