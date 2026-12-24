import Foundation

public struct Achievement: Decodable, Identifiable, Equatable, Sendable {
    public let id, name, about: String
    public let value, goal: Int
    public let earned: Bool
}

public struct Achievements: Decodable, Equatable, Sendable {
    public let achievements: [Achievement]
    /// Finished titles of this profile.
    public let finished: Int
}

public struct Companion: Decodable, Identifiable, Equatable, Sendable {
    public let name: String
    public let done: Double
    public var id: String { name }
}

public struct Together: Decodable, Equatable, Sendable {
    public let share: Bool
    public let readers: [Companion]
}

extension AIOBooksClient {
    public func achievements(account: String) async throws -> Achievements {
        try await post("/achievements", [:], account: account)
    }

    /// Who else is how far in a title. `share` turns showing places on or off.
    public func together(item: String? = nil, share: Bool? = nil, account: String) async throws -> Together {
        var body: JSONObject = [:]
        if let item { body["item"] = .string(item) }
        if let share { body["share"] = .bool(share) }
        return try await post("/together", body, account: account)
    }
}
