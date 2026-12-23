import Foundation

public struct ProgressSnapshot: Codable, Sendable {
    public var positions: [String: Position]
    public var pending: [String: Position]
    public var awaitingEcho: Set<String>

    public init(positions: [String: Position] = [:], pending: [String: Position] = [:],
                awaitingEcho: Set<String> = []) {
        self.positions = positions
        self.pending = pending
        self.awaitingEcho = awaitingEcho
    }
}

public protocol ProgressStore: Sendable {
    func load() throws -> ProgressSnapshot
    func save(_ snapshot: ProgressSnapshot) throws
}

/// Use one file per server origin and account, and one writer per file.
public struct FileProgressStore: ProgressStore {
    public let url: URL
    public init(url: URL) { self.url = url }

    public func load() throws -> ProgressSnapshot {
        do { return try JSONDecoder().decode(ProgressSnapshot.self, from: Data(contentsOf: url)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return .init() }
    }

    public func save(_ snapshot: ProgressSnapshot) throws {
        try JSONEncoder().encode(snapshot).write(to: url, options: .atomic)
    }
}

public enum ProgressError: Error, Equatable, Sendable {
    case invalidPosition
    case syncInProgress
}

public actor ProgressSync {
    private let client: AIOBooksClient
    private let account: String
    private let store: (any ProgressStore)?
    private var state: ProgressSnapshot
    private var busy = false
    private var closed = false

    /// Prevent a previous login's outstanding responses from touching a reopened file.
    public func close() { closed = true }

    public init(client: AIOBooksClient, account: String, store: (any ProgressStore)? = nil) throws {
        self.client = client
        self.account = account
        self.store = store
        state = try store?.load() ?? .init()
    }

    public var snapshot: ProgressSnapshot { state }
    public func position(for id: String) -> Position? {
        guard let position = state.positions[id], position.reset != true else { return nil }
        return position
    }

    @discardableResult
    public func save(itemID: String, kind: BookKind, position: Position, at now: Date = Date()) throws -> Bool {
        guard itemID.utf8.count == 32, itemID.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              position.done.isFinite, position.value?.isFinite ?? true, position.left?.isFinite ?? true else {
            throw ProgressError.invalidPosition
        }
        var record = position
        if let old = self.position(for: itemID), record.reset != true {
            let close = abs(old.done - record.done) < 0.001
            let sameValue: Bool
            if kind == .audio, let oldValue = old.value, let newValue = record.value {
                sameValue = abs(oldValue - newValue) < 1
            } else {
                sameValue = old.value == record.value
            }
            let sameCompletion = [ActivityHistory.finishedThreshold, SavedState.finishedThreshold].allSatisfy {
                (old.done >= $0) == (record.done >= $0)
            }
            if old.file == record.file, sameCompletion, (old.fileDone ?? false) == (record.fileDone ?? false) {
                if close, sameValue { return false }
                if let count = record.count, count > 0, let previous = old.count, previous > 0,
                   count != previous, abs(old.done - record.done) < 1 / Double(count) + 0.001 {
                    return false
                }
            }
        }
        if record.at == 0 { record.at = Int64(now.timeIntervalSince1970 * 1000) }
        if let previous = state.positions[itemID], previous.at >= record.at {
            record.at = previous.at == Int64.max ? previous.at : previous.at + 1
        }
        var next = state
        next.positions[itemID] = record
        next.pending[itemID] = record
        next.awaitingEcho.remove(itemID)
        try commit(next)
        return true
    }

    public func reset(itemID: String, at now: Date = Date()) throws {
        try save(itemID: itemID, kind: .audio, position: Position(value: 0, reset: true), at: now)
    }

    /// Sends the queued snapshot once. Failed writes and edits made while sending remain queued.
    public func flush() async throws {
        guard !closed else { throw ClientError.sessionChanged }
        guard !busy else { throw ProgressError.syncInProgress }
        busy = true
        defer { busy = false }
        try await flushPending()
    }

    /// Flushes local changes and merges the complete server snapshot, including reset tombstones.
    @discardableResult
    public func synchronize(itemID: String? = nil) async throws -> Set<String> {
        guard !closed else { throw ClientError.sessionChanged }
        guard !busy else { throw ProgressError.syncInProgress }
        busy = true
        defer { busy = false }
        let before = state.positions
        try await flushPending()
        try Task.checkCancellation()
        let pulled = try await client.pullProgress(itemID: itemID, account: account)
        try Task.checkCancellation()
        var next = state
        for (id, remote) in pulled.items {
            if let pending = next.pending[id] {
                guard remote.at > pending.at else { continue }
                next.pending.removeValue(forKey: id)
            } else if let local = next.positions[id], local.at >= remote.at {
                if next.awaitingEcho.contains(id), local.file == remote.file, local.value == remote.value,
                   local.done == remote.done, local.reset == remote.reset, local.count == remote.count,
                   local.left == remote.left, (local.fileDone ?? false) == (remote.fileDone ?? false) {
                    next.positions[id] = remote
                }
                next.awaitingEcho.remove(id)
                continue
            }
            next.positions[id] = remote
            next.awaitingEcho.remove(id)
        }
        if itemID == nil {
            for (id, local) in next.positions where next.pending[id] == nil &&
                local.at > (pulled.items[id]?.at ?? 0) {
                next.pending[id] = local
            }
        }
        try commit(next)
        return Set(next.positions.keys.filter { next.positions[$0] != before[$0] })
    }

    private func flushPending() async throws {
        for (id, sent) in state.pending.sorted(by: { $0.key < $1.key }) {
            try Task.checkCancellation()
            guard state.pending[id] == sent else { continue }
            let result = try await client.writeProgress(itemID: id, position: sent, reset: sent.reset == true, account: account)
            guard result.ok else { throw ClientError.invalidResponse }
            guard state.pending[id] == sent else { continue }
            var next = state
            next.pending.removeValue(forKey: id)
            if let newer = result.newer {
                next.positions[id] = newer
                next.awaitingEcho.remove(id)
            } else {
                // A server may clamp the accepted timestamp to its own clock.
                next.awaitingEcho.insert(id)
            }
            try commit(next)
        }
    }


    private func commit(_ next: ProgressSnapshot) throws {
        guard !closed else { throw ClientError.sessionChanged }
        try store?.save(next)
        state = next
    }
}
