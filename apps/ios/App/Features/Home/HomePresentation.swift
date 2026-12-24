import AIOBooksKit
import SwiftUI

struct HomeFormat: Identifiable {
    let kind: BookKind
    var id: BookKind { kind }
    init(_ kind: BookKind) { self.kind = kind }

    static let all = CatalogKinds.all.map(Self.init)
    var singular: String { CatalogKinds.singular(kind) }
    var plural: String { CatalogKinds.plural(kind) }

    var symbol: String {
        switch kind {
        case .audio: "headphones"
        case .ebook: "book"
        case .comic: "book.pages"
        case .manga: "books.vertical"
        default: "book.closed"
        }
    }
}

enum HomeText {
    static func date(_ date: Date, _ pattern: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.calendar = .current
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }

    static func rounded(_ number: Double) -> String {
        floor(number + 0.5).formatted(.number.grouping(.never).precision(.fractionLength(0)))
    }

    static func duration(_ seconds: Double) -> String {
        let value = seconds.isFinite ? max(0, seconds) : 0
        let minutes = floor(value / 60)
        if minutes >= 60 {
            return "\(rounded(floor(minutes / 60)))h \(rounded(minutes.truncatingRemainder(dividingBy: 60)))m"
        }
        return minutes >= 1 ? "\(rounded(minutes)) min" : "\(rounded(floor(value))) sec"
    }

    static func clock(_ seconds: Double) -> String {
        let value = seconds.isFinite ? max(0, floor(seconds)) : 0
        let hours = floor(value / 3600)
        let minutes = Int(floor(value / 60).truncatingRemainder(dividingBy: 60))
        let remainder = Int(value.truncatingRemainder(dividingBy: 60))
        let minute = hours > 0 ? "\(rounded(hours)):" + String(format: "%02d", minutes) : String(minutes)
        return minute + String(format: ":%02d", remainder)
    }

    static func days(_ count: Int) -> String {
        "\(count) " + (count == 1 ? "day" : "days")
    }

    static func change(_ current: Double, _ previous: Double) -> String {
        guard let percent = ActivityHistory.periodChangePercent(current: current, previous: previous) else {
            return current > 0 ? "New this period" : "No activity yet"
        }
        let direction = percent > 0 ? "▲ \(rounded(percent))%" : percent < 0 ? "▼ \(rounded(-percent))%" : "Same"
        return direction + " vs previous period"
    }

    static func breakdown(_ label: String, _ totals: ActivityHistory.Totals) -> String {
        "\(label) · Reading \(duration(totals.reading)) · Listening \(duration(totals.listening))"
    }
}

struct HomePage<Content: View>: View {
    @Environment(\.reducedMotion) private var reduceMotion
    @State private var tooltip: HomeTooltip?
    var resetTooltipOn: Int? = nil
    var maxWidth: CGFloat = 1120
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24, content: content)
                .padding(16)
                .frame(maxWidth: maxWidth)
                .frame(maxWidth: .infinity)
        }
        .onScrollGeometryChange(for: CGPoint.self, of: { $0.contentOffset }) { _, _ in if tooltip != nil { tooltip = nil } }
        .onChange(of: resetTooltipOn) { _, _ in tooltip = nil }
        .onDisappear { tooltip = nil }
        .overlay(alignment: .top) {
            if let tooltip {
                Text(tooltip.label)
                    .font(.footnote.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .glassEffect(in: .rect(cornerRadius: 16))
                    .padding(.horizontal, 16).padding(.top, 4)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .transition(.opacity.combined(with: .offset(y: -5)))
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: tooltip)
        .environment(\.homeTooltip, $tooltip)
    }

    static func tileColumns(_ size: DynamicTypeSize) -> [GridItem] {
        [GridItem(.adaptive(minimum: size.isAccessibilitySize ? 290 : 148), spacing: 12, alignment: .top)]
    }
}

struct HomeTooltip: Equatable {
    let id: String
    let label: String
}

extension EnvironmentValues {
    @Entry var homeTooltip: Binding<HomeTooltip?> = .constant(nil)
}

struct HomeTipTarget<Content: View>: View {
    @Environment(\.homeTooltip) private var tooltip
    @FocusState private var focused: Bool
    @AccessibilityFocusState private var accessibilityFocused: Bool
    let id: String
    let label: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        Button(action: show) {
            content().contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable()
        .focused($focused)
        .accessibilityLabel(label)
        .accessibilityFocused($accessibilityFocused)
        .onHover { inside in update(inside) }
        .onChange(of: focused) { _, value in update(value) }
        .onChange(of: accessibilityFocused) { _, value in update(value) }
        .onDisappear { update(false) }
    }

    private func show() {
        tooltip.wrappedValue = HomeTooltip(id: id, label: label)
    }

    private func update(_ visible: Bool) {
        if visible {
            show()
        } else if tooltip.wrappedValue?.id == id {
            tooltip.wrappedValue = nil
        }
    }
}

struct HomeCard<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    init(_ title: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .quietCard()
    }
}

struct HomeTile: View {
    let name: String
    let value: String
    var note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(name).font(.subheadline).foregroundStyle(.secondary)
            Text(value).font(.title2.weight(.semibold)).monospacedDigit().contentTransition(.numericText())
            if let note {
                Text(note).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .padding(12)
        .quietCard()
        .accessibilityElement(children: .combine)
    }
}

struct HomePressStyle: ButtonStyle {
    @Environment(\.reducedMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.8 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .animation(reduceMotion ? nil : .spring(duration: 0.28), value: configuration.isPressed)
    }
}

struct HomeCover: View {
    let item: LibraryItem
    let source: String?
    var fixedRatio: CGFloat?

    var body: some View {
        CoverView(path: item.cover, title: item.title, author: item.author, kind: item.kind, source: source,
                  fixedRatio: fixedRatio)
            .accessibilityHidden(true)
    }
}

struct HomeLibraryStatus: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let message = model.libraryError {
            ErrorView(message: message) { Task { await model.refreshLibrary() } }
        } else if model.loadingLibrary && model.library.isEmpty {
            CatalogShelfPlaceholder()
        }
    }
}

struct HomeTitleRow: View {
    let item: LibraryItem
    let detail: String?
    let source: String?

    var body: some View {
        HStack(spacing: 12) {
            HomeCover(item: item, source: source, fixedRatio: 2 / 3).frame(width: 48)
            VStack(alignment: .leading, spacing: 4) {
                if let detail { Text(detail).font(.footnote).foregroundStyle(.secondary) }
                Text(item.title).font(.bookCaption)
                if !item.author.isEmpty { Text(item.author).font(.subheadline).foregroundStyle(.secondary) }
            }.frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: item.kind == .audio ? "play.fill" : "arrow.up.right")
                .font(.subheadline.weight(.semibold)).accessibilityHidden(true)
        }
        .padding(10)
        .background(.primary.opacity(0.045), in: .rect(cornerRadius: 14))
        .accessibilityElement(children: .combine)
        .accessibilityHint(item.kind == .audio ? "Play audiobook" : "Open title")
    }
}
