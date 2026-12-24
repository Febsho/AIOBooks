import Foundation

public struct OwnFolders: Decodable, Sendable {
    public let folders: [String]
    public let items: [String: String]
}

public extension AIOBooksClient {
    func ownFolders() async throws -> OwnFolders {
        try await post("/folders", ["action": .string("load")])
    }

    /// An empty name takes the titles out of their folder.
    func place(_ items: [String], inFolder name: String) async throws -> OwnFolders {
        try await post("/folders", ["action": .string("place"), "items": .array(items.map { .string($0) }),
                                    "name": .string(name)])
    }

    func seriesDetails(id: String) async throws -> Book {
        struct Reply: Decodable { let book: Book }
        let reply: Reply = try await post(endpoint(["library", "series", id]), ["action": .string("details")])
        return reply.book
    }
}
