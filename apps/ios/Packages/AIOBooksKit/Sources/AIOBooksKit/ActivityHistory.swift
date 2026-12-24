import Foundation

public struct ActivityHistory: Codable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public var seconds: Double
        public var pages: Int
        public let kind: BookKind
        public let title: String
        public var at: Int64
        public var hours: [String: Double]?
    }

    /// Day keys and entries use the web client's on-device history format.
    public private(set) var days: [String: [String: Entry]]

    public init(days: [String: [String: Entry]] = [:]) { self.days = days }

    public init(from decoder: any Decoder) throws {
        days = try decoder.singleValueContainer().decode([String: [String: Entry]].self)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(days)
    }

    /// The newest entry, or 0. Everything recorded later has a higher value.
    public var latest: Int64 { days.values.flatMap(\.values).map(\.at).max() ?? 0 }

    /// What was recorded after `moment`, split so that each part fits in one request.
    public func changes(since moment: Int64, limit: Int = 100) -> [ActivityHistory] {
        var parts: [ActivityHistory] = []
        for day in days.keys.sorted() {
            let rows = (days[day] ?? [:]).filter { $0.value.at > moment }.sorted { $0.key < $1.key }
            for start in stride(from: 0, to: rows.count, by: limit) {
                let part = rows[start..<min(rows.count, start + limit)]
                parts.append(.init(days: [day: Dictionary(uniqueKeysWithValues: part.map { ($0.key, $0.value) })]))
            }
        }
        return parts
    }

    public mutating func remove(through moment: Int64) {
        guard moment > 0 else { return }
        days = days.compactMapValues { rows in
            let kept = rows.filter { $0.value.at > moment }
            return kept.isEmpty ? nil : kept
        }
    }

    /// Only what was read or heard in these formats; no format means all of them.
    public func only(_ kinds: Set<BookKind>) -> ActivityHistory {
        guard !kinds.isEmpty else { return self }
        return ActivityHistory(days: days.compactMapValues { rows in
            let kept = rows.filter { kinds.contains($0.value.kind) }
            return kept.isEmpty ? nil : kept
        })
    }

    public mutating func remove(title id: String, through moment: Int64) {
        days = days.compactMapValues { rows in
            var kept = rows
            if let row = kept[id], row.at <= moment { kept[id] = nil }
            return kept.isEmpty ? nil : kept
        }
    }

    /// Adds what other devices recorded.
    public func adding(_ other: ActivityHistory) -> ActivityHistory {
        var result = self
        for (day, rows) in other.days {
            for (id, row) in rows {
                guard var sum = result.days[day]?[id] else {
                    result.days[day, default: [:]][id] = row
                    continue
                }
                sum.seconds += row.seconds
                sum.pages += row.pages
                sum.at = max(sum.at, row.at)
                sum.hours = (sum.hours ?? [:]).merging(row.hours ?? [:], uniquingKeysWith: +)
                result.days[day]?[id] = sum
            }
        }
        return result
    }

    public mutating func record(_ item: LibraryItem, seconds: Double = 0, pages: Int = 0,
                                at date: Date = Date(), calendar: Calendar = .current) {
        let day = Self.dayKey(date, calendar: calendar)
        let at = Int64(date.timeIntervalSince1970 * 1000)
        var entry = days[day]?[item.id] ?? Entry(seconds: 0, pages: 0, kind: item.kind, title: item.title, at: at)
        let elapsed = seconds.isFinite ? max(0, seconds) : 0
        entry.seconds += elapsed
        entry.pages += max(0, pages)
        entry.at = at
        if elapsed > 0 {
            let hour = String(calendar.component(.hour, from: date))
            var hours = entry.hours ?? [:]
            hours[hour, default: 0] += elapsed
            entry.hours = hours
        }
        days[day, default: [:]][item.id] = entry
    }

    public struct Row: Sendable {
        public let id: String
        public let entry: Entry
    }

    public struct Day: Sendable {
        public let date: Date
        public let rows: [Row]
        public var totals: Totals {
            var total = Totals()
            total.activeDays = rows.isEmpty ? 0 : 1
            for row in rows {
                if row.entry.kind == .audio { total.listening += row.entry.seconds }
                else { total.reading += row.entry.seconds }
                total.pages += row.entry.pages
            }
            return total
        }
    }

    public struct Totals: Sendable {
        public fileprivate(set) var reading = 0.0
        public fileprivate(set) var listening = 0.0
        public fileprivate(set) var pages = 0
        public fileprivate(set) var activeDays = 0
        public var seconds: Double { reading + listening }
        public var dailyAverage: Double { activeDays > 0 ? seconds / Double(activeDays) : 0 }

        fileprivate mutating func add(_ totals: Self) {
            reading += totals.reading
            listening += totals.listening
            pages += totals.pages
            activeDays += totals.activeDays
        }
    }

    public struct Streak: Equatable, Sendable {
        public let current: Int
        public let best: Int
    }

    public struct TitleTotal: Sendable {
        public let id: String
        public let title: String
        public let kind: BookKind
        public fileprivate(set) var seconds = 0.0
        public fileprivate(set) var pages = 0
    }

    public struct Period: Sendable {
        public let start: Date
        public fileprivate(set) var totals = Totals()
    }

    public struct HeatDay: Sendable {
        public let day: Day
        public let level: Int
    }

    public struct Report: Sendable {
        public let days: [Day]
        public let totals: Totals
        public let previous: Totals?
        public let streak: Streak
        public let longestDay: Day?
        public let periods: [Period]
        public let secondsByKind: [BookKind: Double]
        public let libraryCountByKind: [BookKind: Int]
        /// Monday first.
        public let secondsByWeekday: [Double]
        public let secondsByHour: [Double]
        public let titlesOpened: Int
        public let topTitles: [TitleTotal]
        public let topAuthors: [(author: String, seconds: Double)]
        public let finishedTitles: Int
        public let heatmap: [HeatDay]
    }

    public enum Range: Int, Sendable { case week = 7, month = 30, year = 365, all = 0 }

    public static let finishedThreshold = 0.95
    public static let goalMinutes = [15, 30, 45, 60, 90, 120]
    public static let defaultGoalMinutes = 30

    public func history(calendar: Calendar = .current) -> [Day] {
        days.values.compactMap { entries in
            let rows = Self.sortedRows(entries)
            guard let newest = rows.first else { return nil }
            let date = Date(timeIntervalSince1970: Double(newest.entry.at) / 1000)
            return Day(date: calendar.startOfDay(for: date), rows: rows)
        }.sorted { $0.date > $1.date }
    }

    public func report(range: Range = .month, library: [LibraryItem] = [],
                       positions: [String: Position] = [:], at now: Date = Date(),
                       calendar: Calendar = .current, knownAuthors: [String: String] = [:]) -> Report {
        let oldest = days.values.flatMap { $0.values }.map(\.at).min()
        let age = oldest.map { now.timeIntervalSince1970 - Double($0) / 1000 } ?? 0
        let length = range == .all ? Int(max(7, min(3650, ceil(age / 86_400) + 1))) : range.rawValue
        let window = lastDays(length, now: now, calendar: calendar)
        let prior = range == .all ? nil : Self.sum(lastDays(length, skip: length, now: now, calendar: calendar))
        let longest = window.reduce(window.last) { best, day in
            day.totals.seconds > (best?.totals.seconds ?? 0) ? day : best
        }
        let byID = Dictionary(library.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var perTitle: [String: TitleTotal] = [:]
        var byKind: [BookKind: Double] = [:]
        var weekdays = Array(repeating: 0.0, count: 7)
        var hours = Array(repeating: 0.0, count: 24)
        for day in window {
            weekdays[Self.weekday(day.date, calendar)] += day.totals.seconds
            for row in day.rows {
                let entry = row.entry
                byKind[entry.kind, default: 0] += entry.seconds
                for (key, seconds) in entry.hours ?? [:] {
                    if let hour = Int(key), hours.indices.contains(hour) { hours[hour] += seconds }
                }
                var title = perTitle[row.id] ?? TitleTotal(id: row.id, title: entry.title, kind: entry.kind)
                title.seconds += entry.seconds
                title.pages += entry.pages
                perTitle[row.id] = title
            }
        }
        var authors: [String: Double] = [:]
        for (id, title) in perTitle {
            if let author = byID[id]?.author ?? knownAuthors[id], !author.isEmpty { authors[author, default: 0] += title.seconds }
        }
        let ranked = perTitle.values.sorted { $0.seconds == $1.seconds ? $0.id < $1.id : $0.seconds > $1.seconds }
        let people = authors.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
        let heatDays = lastDays(358 + Self.weekday(now, calendar), now: now, calendar: calendar)
        let peak = max(1, heatDays.map { $0.totals.seconds }.max() ?? 0)
        let heatmap = heatDays.map { day in
            let seconds = day.totals.seconds
            return HeatDay(day: day, level: seconds > 0 ? min(4, 1 + Int(seconds / peak * 3.99)) : 0)
        }
        return Report(days: window, totals: Self.sum(window), previous: prior,
                      streak: streak(at: now, calendar: calendar), longestDay: longest,
                      periods: periods(window, calendar: calendar), secondsByKind: byKind,
                      libraryCountByKind: Dictionary(grouping: library, by: \.kind).mapValues(\.count),
                      secondsByWeekday: weekdays, secondsByHour: hours, titlesOpened: perTitle.count,
                      topTitles: Array(ranked.prefix(6)), topAuthors: people.prefix(6).map { ($0.key, $0.value) },
                      finishedTitles: library.filter {
                          guard let mark = positions[$0.id], mark.reset != true else { return false }
                          return mark.done >= Self.finishedThreshold
                      }.count, heatmap: heatmap)
    }

    public func streak(at now: Date = Date(), calendar: Calendar = .current) -> Streak {
        let active = lastDays(730, now: now, calendar: calendar).map { !$0.rows.isEmpty }
        var run = 0
        var best = 0
        for day in active {
            run = day ? run + 1 : 0
            best = max(best, run)
        }
        let recent = active.last == true ? active[...] : active.dropLast()
        return Streak(current: recent.reversed().prefix(while: { $0 }).count, best: best)
    }

    public static func periodChangePercent(current: Double, previous: Double) -> Double? {
        guard previous > 0 else { return nil }
        return floor((current - previous) / previous * 100 + 0.5)
    }

    public static func goalFraction(seconds: Double, minutes: Int = defaultGoalMinutes) -> Double {
        min(1, max(0, seconds) / (Double(max(1, minutes)) * 60))
    }

    private static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return "\(parts.year ?? 0)-\(parts.month ?? 0)-\(parts.day ?? 0)"
    }

    private static func weekday(_ date: Date, _ calendar: Calendar) -> Int {
        (calendar.component(.weekday, from: date) + 5) % 7
    }

    private static func sortedRows(_ entries: [String: Entry]) -> [Row] {
        entries.map { Row(id: $0.key, entry: $0.value) }
            .sorted { $0.entry.at == $1.entry.at ? $0.id < $1.id : $0.entry.at > $1.entry.at }
    }

    private static func sum(_ days: [Day]) -> Totals {
        days.reduce(into: Totals()) { $0.add($1.totals) }
    }

    private func lastDays(_ length: Int, skip: Int = 0, now: Date, calendar: Calendar) -> [Day] {
        let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: now) ?? now
        return (0..<length).reversed().compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: -offset - skip, to: noon) else { return nil }
            return Day(date: date, rows: Self.sortedRows(days[Self.dayKey(date, calendar: calendar)] ?? [:]))
        }
    }

    private func periods(_ days: [Day], calendar: Calendar) -> [Period] {
        var groups: [Period] = []
        var previousKey: String?
        for day in days {
            var start = day.date
            if (32...92).contains(days.count) {
                start = calendar.date(byAdding: .day, value: -Self.weekday(day.date, calendar), to: day.date) ?? day.date
            }
            var key = Self.dayKey(start, calendar: calendar)
            if days.count > 92 {
                let parts = calendar.dateComponents([.year, .month], from: start)
                key = "\(parts.year ?? 0)-\(parts.month ?? 0)"
            }
            if key != previousKey {
                groups.append(Period(start: start))
                previousKey = key
            }
            groups[groups.count - 1].totals.add(day.totals)
        }
        return Array(groups.suffix(36))
    }
}

/// Pass playback and reader visibility state on each tick to follow the web activity rules.
public struct ActivityClock: Sendable {
    public static let tickInterval: Duration = .seconds(5)
    private var lastTick: Date
    private var lastRead: Date?

    public init(at now: Date = Date()) { lastTick = now }

    public mutating func audioStarted(at now: Date = Date()) { lastTick = now }
    public mutating func readerInteracted(at now: Date = Date()) { lastRead = now }

    public mutating func viewedPages(_ pages: Int, of item: LibraryItem, into history: inout ActivityHistory,
                                     at now: Date = Date(), calendar: Calendar = .current) {
        readerInteracted(at: now)
        history.record(item, pages: pages, at: now, calendar: calendar)
    }

    public mutating func audioPaused(_ item: LibraryItem?, ready: Bool, into history: inout ActivityHistory,
                                     at now: Date = Date(), calendar: Calendar = .current) {
        if let item, ready {
            history.record(item, seconds: min(5, max(0, now.timeIntervalSince(lastTick))), at: now, calendar: calendar)
        }
        lastTick = now
    }

    public mutating func tick(playing: LibraryItem? = nil, seeking: Bool = false, audioReady: Bool = true,
                              reading: LibraryItem? = nil, pageReady: Bool = true, readerVisible: Bool = true,
                              into history: inout ActivityHistory, at now: Date = Date(),
                              calendar: Calendar = .current) {
        let seconds = min(60, max(0, now.timeIntervalSince(lastTick)))
        lastTick = now
        if let playing, !seeking, audioReady { history.record(playing, seconds: seconds, at: now, calendar: calendar) }
        if let reading, pageReady, readerVisible, let lastRead, now.timeIntervalSince(lastRead) < 300 {
            history.record(reading, seconds: seconds, at: now, calendar: calendar)
        }
    }
}
