import AIOBooksKit
import SwiftUI

struct OverviewView: View {
    @Environment(AppModel.self) private var model
    @Environment(Theme.self) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.reducedMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var width
    @State private var position = 0.0

    var body: some View {
        MinuteClock { date in
            let report = model.activity.report(range: .week, at: date)
            let recent = Array(model.library.filter { mark($0) != nil && !finished($0) }.sorted {
                let left = mark($0)?.at ?? 0
                let right = mark($1)?.at ?? 0
                return left == right ? $0.id < $1.id : left > right
            }.prefix(5))
            HomePage {
                greeting(at: date)
                HomeLibraryStatus()
                if !recent.isEmpty {
                    hero(recent)
                } else if !model.library.isEmpty || (!model.loadingLibrary && model.libraryError == nil) {
                    emptyHero
                }
                if theme.prefs.homeStats { statistics(report) }
                if theme.prefs.homeGoal, (model.saved.state?.yearGoal ?? 0) > 0 {
                    YearGoalCard(date: date)
                }
                if theme.prefs.homeRecent { recentShelf(at: date) }
                if theme.prefs.homeWishlist {
                    SavedBookShelf(title: "Wishlist", books: model.saved.state?.wishlist ?? [],
                                   source: "overview/wishlist")
                }
            }
            // A new most-recent title turns back to the front.
            .onChange(of: recent.map(\.id)) { position = 0 }
        }
        .navigationBarTitleDisplayMode(.inline)
        .livingCanvas()
        .refreshable { await model.refreshLibrary() }
    }

    private func greeting(at date: Date) -> some View {
        let hour = Calendar.current.component(.hour, from: date)
        let greeting = switch hour {
        case 0..<5: "Good night"
        case 5..<12: "Good morning"
        case 12..<18: "Good afternoon"
        default: "Good evening"
        }
        return Text("\(greeting), \(model.username)").font(.title2.bold()).accessibilityAddTraits(.isHeader)
    }

    private func hero(_ items: [LibraryItem]) -> some View {
        let front = CoverRing.front(position, count: items.count)
        let item = items[front]
        let accent = theme.accent(item.kind)
        let audio = item.kind == .audio
        let percent = "\(HomeText.rounded(fraction(item) * 100))% complete"
        let author = item.author.isEmpty ? "Unknown author" : item.author
        return VStack(spacing: 14) {
            CoverRing(items: items, side: width == .regular ? 300 : 230, position: $position) {
                model.open($0, source: $1)
            }
            if items.count > 1 {
                HStack(spacing: 6) {
                    ForEach(items.indices, id: \.self) { index in
                        Capsule().fill(.primary.opacity(index == front ? 0.95 : 0.25))
                            .frame(width: index == front ? 22 : 7, height: 7)
                    }
                }
                .animation(reduceMotion ? nil : .snappy, value: front)
                .accessibilityHidden(true)
            }
            VStack(spacing: 4) {
                Text(item.title).font(.title2.bold()).lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                Text("\(author)  •  \(percent)").font(.subheadline).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .id(item.id)
            .transition(.opacity)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: item.id)
            Button {
                model.open(item, source: "home/overview/hero/" + item.id)
            } label: {
                Label(audio ? "Continue listening" : "Continue reading",
                      systemImage: audio ? "play.fill" : "book.fill")
                    .font(.headline).frame(maxWidth: 520, minHeight: 54)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.tint(accent.opacity(0.3)).interactive(), in: .capsule)
        }
        .frame(maxWidth: .infinity)
    }

    private var emptyHero: some View {
        Button {
            if model.library.isEmpty {
                model.router.tab = .discovery
            } else {
                openLibrary()
            }
        } label: {
            Text(model.library.isEmpty ? "Find your first title in Discovery →" : "Explore your library →")
                .font(.shelfHeading).frame(maxWidth: .infinity, minHeight: 116)
                .padding()
                .background(theme.accent(.ebook).opacity(0.16), in: .rect(cornerRadius: 24))
        }.buttonStyle(HomePressStyle())
    }

    private func statistics(_ report: ActivityHistory.Report) -> some View {
        let layout = typeSize >= .xLarge ? AnyLayout(VStackLayout(spacing: 10))
                                         : AnyLayout(HStackLayout(spacing: 10))
        let most = max(report.days.map(\.totals.seconds).max() ?? 0, 1)
        let goal = model.goal > 0 ? model.goal : ActivityHistory.defaultGoalMinutes
        let today = report.days.last?.totals.seconds ?? 0
        let done = ActivityHistory.goalFraction(seconds: today, minutes: goal)
        let accent = theme.accent(.audio)
        return layout {
            statTile("\(report.streak.current)", "day streak",
                     hint: "Opens Statistics") {
                model.router.tab = .statistics
            } graphic: {
                HStack(spacing: 4) {
                    ForEach(report.days.indices, id: \.self) { index in
                        Circle().fill(report.days[index].totals.seconds > 0 ? accent : .primary.opacity(0.16))
                            .frame(width: 8, height: 8)
                    }
                }
            }
            statTile(HomeText.duration(report.totals.seconds), "this week", hint: "Opens Statistics") {
                model.router.tab = .statistics
            } graphic: {
                HStack(alignment: .bottom, spacing: 4) {
                    ForEach(report.days.indices, id: \.self) { index in
                        Capsule().fill(.primary.opacity(0.35))
                            .frame(width: 8, height: 5 + 25 * report.days[index].totals.seconds / most)
                    }
                }
            }
            statTile(HomeText.duration(today), "of \(goal) min today", hint: "Cycles the daily goal") {
                let steps = ActivityHistory.goalMinutes
                model.goal = steps[((steps.firstIndex(of: goal) ?? -1) + 1) % steps.count]
            } graphic: {
                Circle().stroke(.primary.opacity(0.16), lineWidth: 5)
                    .overlay {
                        Circle().trim(from: 0, to: done)
                            .stroke(accent, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    .frame(width: 27, height: 27)
                    .animation(reduceMotion ? nil : .smooth, value: done)
            }
        }
        .sensoryFeedback(.selection, trigger: goal) { _, _ in theme.prefs.haptics }
    }

    private func statTile<Graphic: View>(_ value: String, _ label: String, hint: String,
                                         action: @escaping () -> Void,
                                         @ViewBuilder graphic: () -> Graphic) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                graphic().frame(height: 32).accessibilityHidden(true)
                Text(value).font(.title2.bold()).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                Text(label).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 20))
        .accessibilityHint(hint)
    }

    @ViewBuilder private func recentShelf(at date: Date) -> some View {
        let items = Array(model.library.sorted {
            $0.added == $1.added ? $0.id < $1.id : $0.added > $1.added
        }.prefix(12))
        if !items.isEmpty {
            let side: CGFloat = typeSize.isAccessibilitySize ? 210 : (width == .regular ? 160 : 118)
            let added = model.library.filter {
                // Tolerates seconds as well as milliseconds.
                let stamp = Double($0.added)
                let time = Date(timeIntervalSince1970: stamp > 1e11 ? stamp / 1000 : stamp)
                return Calendar.current.isDate(time, equalTo: date, toGranularity: .month)
            }.count
            VStack(alignment: .leading, spacing: 12) {
                Button(action: openLibrary) {
                    HStack {
                        Text("Recently added").font(.shelfHeading).accessibilityAddTraits(.isHeader)
                        Spacer()
                        Text(added > 0 ? "\(added) this month" : "All \(model.library.count)")
                            .font(.bookCaption).foregroundStyle(theme.accent(.audio))
                        Image(systemName: "chevron.right").font(.caption.bold())
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .bottom, spacing: 14) {
                        ForEach(items, id: \.id) { item in
                            let source = "home/overview/recent/" + item.id
                            Button { model.open(item, source: source) } label: {
                                HomeCover(item: item, source: source)
                                    .frame(width: item.kind == .audio ? side : side * 0.68, height: side)
                            }
                            .buttonStyle(HomePressStyle())
                            .accessibilityLabel("\(item.title), \(item.author)")
                        }
                    }.scrollTargetLayout()
                }
                .contentMargins(.horizontal, 16).padding(.horizontal, -16)
                .scrollIndicators(.hidden).scrollTargetBehavior(.viewAligned)
            }
        }
    }

    private func openLibrary() {
        model.router.showLibrary()
        Task { await model.refreshLibrary() }
    }

    private func mark(_ item: LibraryItem) -> Position? {
        guard let value = model.positions[item.id], value.reset != true, value.at != 0 else { return nil }
        return value
    }

    private func fraction(_ item: LibraryItem) -> Double {
        min(1, max(0, mark(item)?.done ?? 0))
    }

    private func finished(_ item: LibraryItem) -> Bool {
        fraction(item) >= ActivityHistory.finishedThreshold
    }

}
