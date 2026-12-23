import Foundation

public struct ReadingGroup: Sendable {
    public struct Work: Sendable {
        public let title: String
        public let number: Int?
    }
    public let name: String
    public let works: [Work]
}

/// Deliberately separate from authenticated catalog traffic.
public actor ReadingOrder {
    public static let shared = ReadingOrder()
    private var cache: [String: (Date, Data)] = [:]
    private let session: URLSession

    private init() {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 30
        session = URLSession(configuration: config)
    }

    public func groups(for name: String, kind: BookKind) async throws -> [ReadingGroup] {
        let data = try await fetch(Self.request(name, manga: kind == .manga), name: name)
        return try kind == .manga ? Self.manga(data, name: name) : Self.wiki(data, comic: kind == .comic)
    }

    /// Match by work ID locally. No catalog IDs go to Open Library.
    public func editionLanguages(for name: String) async throws -> [String: [String]] {
        struct Work: Decodable { let key: String; let language: [String]? }
        struct Response: Decodable { let docs: [Work] }
        var parts = URLComponents(string: "https://openlibrary.org/search.json")!
        parts.queryItems = [.init(name: "q", value: name), .init(name: "fields", value: "key,language"),
                            .init(name: "limit", value: "100")]
        guard let url = parts.url else { throw ClientError.invalidResourceURL }
        let data = try await fetch(URLRequest(url: url), name: name)
        let docs = try JSONDecoder().decode(Response.self, from: data).docs
        return Dictionary(docs.map { ($0.key, $0.language ?? []) }, uniquingKeysWith: +)
    }

    private func fetch(_ request: URLRequest, name: String) async throws -> Data {
        guard !name.isEmpty, name.utf8.count <= 400 else { throw ClientError.invalidResourceURL }
        let key = (request.url?.host ?? "") + "/" + name
        if let (expiry, data) = cache[key], expiry > Date() { return data }
        let (bytes, response) = try await session.bytes(for: request)
        defer { bytes.task.cancel() }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw ClientError.invalidResponse }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 512 * 1024 else { throw ClientError.bodyTooLarge }
            data.append(byte)
        }
        if cache.count >= 48 { cache.removeAll() }
        cache[key] = (Date().addingTimeInterval(3600), data)
        return data
    }

    static func request(_ name: String, manga: Bool) throws -> URLRequest {
        if manga {
            var request = URLRequest(url: URL(string: "https://graphql.anilist.co")!)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let query = """
            query($name:String!){Media(search:$name,type:MANGA){
              title{english romaji native} relations{edges{relationType node{title{english romaji native} type format}}}
            }}
            """
            request.httpBody = try JSONSerialization.data(withJSONObject: ["query": query, "variables": ["name": name]])
            return request
        }
        let literal = String(decoding: try JSONEncoder().encode(name), as: UTF8.self)
            .replacingOccurrences(of: "\\/", with: "/")
        let query = """
        SELECT DISTINCT ?series ?seriesLabel ?workLabel ?number ?type WHERE {
        { ?series rdfs:label \(literal)@en } UNION { ?seed rdfs:label \(literal)@en ; wdt:P179 ?series }
        ?work p:P179 ?statement ; wdt:P31 ?type .
        ?statement ps:P179 ?series .
        OPTIONAL { ?statement pq:P1545 ?number }
        ?series rdfs:label ?seriesLabel . FILTER(lang(?seriesLabel)="en")
        ?work rdfs:label ?workLabel . FILTER(lang(?workLabel)="en")
        } LIMIT 300
        """
        var parts = URLComponents(string: "https://query.wikidata.org/sparql")!
        parts.queryItems = [.init(name: "query", value: query), .init(name: "format", value: "json")]
        guard let url = parts.url else { throw ClientError.invalidResourceURL }
        var request = URLRequest(url: url)
        request.setValue("AIOBooks/1.0 (iOS book reader)", forHTTPHeaderField: "User-Agent")
        return request
    }

    static func wiki(_ data: Data, comic: Bool) throws -> [ReadingGroup] {
        struct Field: Decodable { let value: String }
        struct Results: Decodable { let bindings: [[String: Field]] }
        struct Response: Decodable { let results: Results }
        let rows = try JSONDecoder().decode(Response.self, from: data).results.bindings
        // Comic book issue vs literary work, written work or novel. Exclude films, games and TV.
        let types = comic ? ["Q140727568"] : ["Q7725634", "Q47461344", "Q8261"]
        return Dictionary(grouping: rows) { $0["series"]?.value }.values.compactMap { rows in
            guard let name = rows.first?["seriesLabel"]?.value else { return nil }
            var titles: [String: Int] = [:]
            for row in rows {
                guard let type = row["type"]?.value.split(separator: "/").last,
                      types.contains(String(type)), let title = row["workLabel"]?.value,
                      title.wholeMatch(of: /Q[0-9]+/) == nil else { continue }
                let issue = comic ? title.firstMatch(of: /#([0-9]+)$/).flatMap { Int($0.1) } : nil
                if let number = row["number"].flatMap({ Int($0.value) }) ?? issue { titles[title] = number }
            }
            guard !titles.isEmpty else { return nil }
            let works = titles.sorted { ($0.value, $0.key) < ($1.value, $1.key) }
            return ReadingGroup(name: name, works: works.map { .init(title: $0.key, number: $0.value) })
        }.sorted { $0.name < $1.name }
    }

    static func manga(_ data: Data, name: String) throws -> [ReadingGroup] {
        struct Node: Decodable {
            let title: [String: String?]
            let format: String?
            var titles: [String] { ["english", "romaji", "native"].compactMap { title[$0] ?? nil } }
        }
        struct Edge: Decodable { let relationType: String; let node: Node }
        struct Media: Decodable { let title: [String: String?]; let relations: [String: [Edge]] }
        struct Response: Decodable { let data: [String: Media] }
        guard let media = try JSONDecoder().decode(Response.self, from: data).data["Media"],
              media.title.values.contains(where: { $0?.localizedCaseInsensitiveCompare(name) == .orderedSame })
        else { return [] }
        let edges = media.relations["edges"] ?? []
        let labels = [("PREQUEL", "Prequels"), ("MAIN", "Selected manga"), ("SEQUEL", "Sequels"),
                      ("PARENT", "Parent series"), ("SIDE_STORY", "Side stories"), ("SPIN_OFF", "Spin-offs")]
        return labels.compactMap { key, label in
            let titles = key == "MAIN" ? [name] : edges.filter {
                $0.relationType == key && ["MANGA", "ONE_SHOT"].contains($0.node.format)
            }.compactMap { $0.node.titles.first }.sorted()
            return titles.isEmpty ? nil : ReadingGroup(name: label, works: titles.map { .init(title: $0, number: nil) })
        }
    }
}
