public struct UserSession: Codable, Sendable, Equatable {
    public let username: String
    public let profileKey: String
    public let host: Bool

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        username = try values.decodeIfPresent(String.self, forKey: .username) ?? ""
        profileKey = try values.decodeIfPresent(String.self, forKey: .profileKey) ?? username
        host = try values.decodeIfPresent(Bool.self, forKey: .host) ?? false
    }
}

public struct Success: Codable, Sendable, Equatable {
    public let ok: Bool

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        ok = try values.decodeIfPresent(Bool.self, forKey: .ok) ?? false
    }
}

public struct Rating: Codable, Sendable, Equatable {
    public let provider: String
    public let average: Double?
    public let count: Int
    public let url: String
    public let scope: String
    public let title: String?
    public let narrators: String?

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        provider = try values.decodeIfPresent(String.self, forKey: .provider) ?? ""
        average = try values.decodeIfPresent(Double.self, forKey: .average)
        count = try values.decodeIfPresent(Int.self, forKey: .count) ?? 0
        url = try values.decodeIfPresent(String.self, forKey: .url) ?? ""
        scope = try values.decodeIfPresent(String.self, forKey: .scope) ?? ""
        title = try values.decodeIfPresent(String.self, forKey: .title)
        narrators = try values.decodeIfPresent(String.self, forKey: .narrators)
    }
}

public struct Book: Codable, Sendable, Equatable {
    public let id: String
    public let kind: BookKind
    public let title: String
    public let author: String
    public let authorNames: [String]
    public let cover: String
    public let year: JSONValue?
    public let description: String
    public let short: String
    public let lang: String
    public let genres: [String]
    let catalogFields: JSONObject
    public var shortTitle: String { short.isEmpty ? title : short }
    public let catalogLang: String
    public let coverEdition: String?
    public let coverIsbns: [String]
    public let subjects: [String]
    public let rating: Rating?
    public let metadata: JSONObject
    public let metadataSource: String?
    public let seriesUrl: String?
    public let aliases: [String]
    public let localizedTitles: [String:[String]]

    private enum CodingKeys: String, CodingKey {
        case id, kind, title, author, authorNames, cover, year, description, short, lang, genres, catalogLang
        case coverEdition, coverIsbns, subjects, rating, metadata, metadataSource, seriesUrl, aliases, localizedTitles
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decodeIfPresent(String.self, forKey: .id) ?? ""
        kind = try values.decodeIfPresent(BookKind.self, forKey: .kind) ?? .init(rawValue: "")
        title = try values.decodeIfPresent(String.self, forKey: .title) ?? ""
        author = try values.decodeIfPresent(String.self, forKey: .author) ?? ""
        authorNames = try values.decodeIfPresent([String].self, forKey: .authorNames) ?? []
        cover = try values.decodeIfPresent(String.self, forKey: .cover) ?? ""
        year = try values.decodeIfPresent(JSONValue.self, forKey: .year)
        description = try values.decodeIfPresent(String.self, forKey: .description) ?? ""
        short = try values.decodeIfPresent(String.self, forKey: .short) ?? ""
        lang = try values.decodeIfPresent(String.self, forKey: .lang) ?? ""
        genres = try values.decodeIfPresent([String].self, forKey: .genres) ?? []
        catalogFields = try decoder.singleValueContainer().decode(JSONObject.self)
        catalogLang = try values.decodeIfPresent(String.self, forKey: .catalogLang) ?? ""
        coverEdition = try values.decodeIfPresent(String.self, forKey: .coverEdition)
        coverIsbns = try values.decodeIfPresent([String].self, forKey: .coverIsbns) ?? []
        subjects = try values.decodeIfPresent([String].self, forKey: .subjects) ?? []
        rating = try values.decodeIfPresent(Rating.self, forKey: .rating)
        metadata = try values.decodeIfPresent(JSONObject.self, forKey: .metadata) ?? [:]
        metadataSource = try values.decodeIfPresent(String.self, forKey: .metadataSource)
        seriesUrl = try values.decodeIfPresent(String.self, forKey: .seriesUrl)
        aliases = try values.decodeIfPresent([String].self, forKey: .aliases) ?? []
        localizedTitles = try values.decodeIfPresent([String:[String]].self, forKey: .localizedTitles) ?? [:]
    }
    public func encode(to encoder: any Encoder) throws {
        try catalogFields.encode(to: encoder)
    }
}

public struct CatalogGroup: Codable, Sendable, Equatable {
    public init(title: String, items: [Book]) {
        self.title = title
        self.items = items
    }

    public let title: String
    public let items: [Book]

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        title = try values.decodeIfPresent(String.self, forKey: .title) ?? ""
        items = try values.decodeIfPresent([Book].self, forKey: .items) ?? []
    }
}

public struct CatalogResponse: Codable, Sendable, Equatable {
    public let groups: [CatalogGroup]

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        groups = try values.decodeIfPresent([CatalogGroup].self, forKey: .groups) ?? []
    }
}

public struct BookDetail: Codable, Sendable, Equatable {
    public let book: Book?

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        book = try values.decodeIfPresent(Book.self, forKey: .book)
    }
}

public struct RatingsResponse: Codable, Sendable, Equatable {
    public let ratings: [String:Rating?]

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        ratings = try values.decodeIfPresent([String:Rating?].self, forKey: .ratings) ?? [:]
    }
}

public struct Recommendation: Codable, Sendable, Equatable {
    public let prompt: String
    public let id: String
    public let count: Int
    public let mine: Bool

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        prompt = try values.decodeIfPresent(String.self, forKey: .prompt) ?? ""
        id = try values.decodeIfPresent(String.self, forKey: .id) ?? ""
        count = try values.decodeIfPresent(Int.self, forKey: .count) ?? 0
        mine = try values.decodeIfPresent(Bool.self, forKey: .mine) ?? false
    }
}

public struct RecommendationsResponse: Codable, Sendable, Equatable {
    public let picks: [Recommendation]

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        picks = try values.decodeIfPresent([Recommendation].self, forKey: .picks) ?? []
    }
}

public struct Match: Codable, Sendable, Equatable {
    public let status: String
    public let issues: [String]
    public let score: Double?
    public let sourceYears: [String]

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        status = try values.decodeIfPresent(String.self, forKey: .status) ?? ""
        issues = try values.decodeIfPresent([String].self, forKey: .issues) ?? []
        score = try values.decodeIfPresent(Double.self, forKey: .score)
        sourceYears = try values.decodeIfPresent([String].self, forKey: .sourceYears) ?? []
    }
}

public struct Release: Codable, Sendable, Equatable {
    public let id: String
    public let kind: BookKind
    public let title: String
    public let size: Int64
    public let source: String
    public let lang: String?
    public let assumed: Bool?
    public let author: String?
    public let cover: String?
    public let previewFiles: [String]?
    public let fileCount: Int?
    public let declared: String?
    public let sourceAuthor: String?
    public let sourceYear: String?
    public let edition: Metadata?
    public let chapterNumber: String?
    public let match: Match?
    public let label: String?
    public let group: String?
    public let pages: Int?
    /// The release in plain words, written by the server.
    public let display: Display?

    public struct Display: Codable, Sendable, Equatable {
        public let name: String
        public let description: String
        public let source: String?
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decodeIfPresent(String.self, forKey: .id) ?? ""
        kind = try values.decodeIfPresent(BookKind.self, forKey: .kind) ?? .init(rawValue: "")
        title = try values.decodeIfPresent(String.self, forKey: .title) ?? ""
        size = try values.decodeIfPresent(Int64.self, forKey: .size) ?? 0
        source = try values.decodeIfPresent(String.self, forKey: .source) ?? ""
        lang = try values.decodeIfPresent(String.self, forKey: .lang)
        assumed = try values.decodeIfPresent(Bool.self, forKey: .assumed)
        author = try values.decodeIfPresent(String.self, forKey: .author)
        cover = try values.decodeIfPresent(String.self, forKey: .cover)
        previewFiles = try values.decodeIfPresent([String].self, forKey: .previewFiles)
        fileCount = try values.decodeIfPresent(Int.self, forKey: .fileCount)
        declared = try values.decodeIfPresent(String.self, forKey: .declared)
        sourceAuthor = try values.decodeIfPresent(String.self, forKey: .sourceAuthor)
        sourceYear = try values.decodeIfPresent(String.self, forKey: .sourceYear)
        edition = try values.decodeIfPresent(Metadata.self, forKey: .edition)
        chapterNumber = try values.decodeIfPresent(String.self, forKey: .chapterNumber)
        match = try values.decodeIfPresent(Match.self, forKey: .match)
        label = try values.decodeIfPresent(String.self, forKey: .label)
        group = try values.decodeIfPresent(String.self, forKey: .group)
        pages = try values.decodeIfPresent(Int.self, forKey: .pages)
        display = try values.decodeIfPresent(Display.self, forKey: .display)
    }
}

public struct Orbit: Codable, Sendable, Equatable {
    public let orbit: Int
    public let title: String
    public let source: String
    public let kind: BookKind
    public let lang: String
    public let author: String
    public let size: Int64
    public let chapterNumber: String?
    public let match: Match?

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        orbit = try values.decodeIfPresent(Int.self, forKey: .orbit) ?? 0
        title = try values.decodeIfPresent(String.self, forKey: .title) ?? ""
        source = try values.decodeIfPresent(String.self, forKey: .source) ?? ""
        kind = try values.decodeIfPresent(BookKind.self, forKey: .kind) ?? .init(rawValue: "")
        lang = try values.decodeIfPresent(String.self, forKey: .lang) ?? ""
        author = try values.decodeIfPresent(String.self, forKey: .author) ?? ""
        size = try values.decodeIfPresent(Int64.self, forKey: .size) ?? 0
        chapterNumber = try values.decodeIfPresent(String.self, forKey: .chapterNumber)
        match = try values.decodeIfPresent(Match.self, forKey: .match)
    }
}

public struct SearchResponse: Codable, Sendable, Equatable {
    public let results: [SearchResult]
    public let books: [Book]
    public let warnings: [String]
    public let searched: Int

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        results = try values.decodeIfPresent([SearchResult].self, forKey: .results) ?? []
        books = try values.decodeIfPresent([Book].self, forKey: .books) ?? []
        warnings = try values.decodeIfPresent([String].self, forKey: .warnings) ?? []
        searched = try values.decodeIfPresent(Int.self, forKey: .searched) ?? 0
    }
}

public struct ChapterNumbers: Codable, Sendable, Equatable {
    public let numbers: [String]

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        numbers = try values.decodeIfPresent([String].self, forKey: .numbers) ?? []
    }
}

public struct ChapterMenu: Codable, Sendable, Equatable {
    public let chapterNumber: String
    public let label: String
    public let group: String
    public let source: String

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        chapterNumber = try values.decodeIfPresent(String.self, forKey: .chapterNumber) ?? ""
        label = try values.decodeIfPresent(String.self, forKey: .label) ?? ""
        group = try values.decodeIfPresent(String.self, forKey: .group) ?? ""
        source = try values.decodeIfPresent(String.self, forKey: .source) ?? ""
    }
}

public struct ChaptersResponse: Codable, Sendable, Equatable {
    public let rows: [ChapterRow]
    public let more: Bool
    public let warnings: [String]
    public let configured: Bool

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        rows = try values.decodeIfPresent([ChapterRow].self, forKey: .rows) ?? []
        more = try values.decodeIfPresent(Bool.self, forKey: .more) ?? false
        warnings = try values.decodeIfPresent([String].self, forKey: .warnings) ?? []
        configured = try values.decodeIfPresent(Bool.self, forKey: .configured) ?? false
    }
}

public struct AidokuEntry: Codable, Sendable, Equatable {
    public let id: String
    public let adapter: String
    public let index: String
    public let name: String
    public let series: String?
    public let languages: [String]?

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decodeIfPresent(String.self, forKey: .id) ?? ""
        adapter = try values.decodeIfPresent(String.self, forKey: .adapter) ?? ""
        index = try values.decodeIfPresent(String.self, forKey: .index) ?? ""
        name = try values.decodeIfPresent(String.self, forKey: .name) ?? ""
        series = try values.decodeIfPresent(String.self, forKey: .series)
        languages = try values.decodeIfPresent([String].self, forKey: .languages)
    }
}

public struct AidokuState: Codable, Sendable, Equatable {
    public let entries: [AidokuEntry]
    public let index: String

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        entries = try values.decodeIfPresent([AidokuEntry].self, forKey: .entries) ?? []
        index = try values.decodeIfPresent(String.self, forKey: .index) ?? ""
    }
}

public struct AidokuIndex: Codable, Sendable, Equatable {
    public let sources: [String:String]

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        sources = try values.decodeIfPresent([String:String].self, forKey: .sources) ?? [:]
    }
}

public struct ReviewField: Codable, Sendable, Equatable {
    public let field: String
    public let requested: JSONValue?
    public let release: JSONValue?
    public let verdict: String

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        field = try values.decodeIfPresent(String.self, forKey: .field) ?? ""
        requested = try values.decodeIfPresent(JSONValue.self, forKey: .requested)
        release = try values.decodeIfPresent(JSONValue.self, forKey: .release)
        verdict = try values.decodeIfPresent(String.self, forKey: .verdict) ?? ""
    }
}

public struct DownloadReview: Codable, Sendable, Equatable {
    public let reviewId: String
    public let fields: [ReviewField]
    public let saveAs: String
    public let files: [String]
    public let fileCount: Int?
    public let source: String

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        reviewId = try values.decodeIfPresent(String.self, forKey: .reviewId) ?? ""
        fields = try values.decodeIfPresent([ReviewField].self, forKey: .fields) ?? []
        saveAs = try values.decodeIfPresent(String.self, forKey: .saveAs) ?? ""
        files = try values.decodeIfPresent([String].self, forKey: .files) ?? []
        fileCount = try values.decodeIfPresent(Int.self, forKey: .fileCount)
        source = try values.decodeIfPresent(String.self, forKey: .source) ?? ""
    }
}

public struct DownloadJob: Codable, Sendable, Equatable {
    public let ok: Bool
    public let jobId: String
    public let itemId: String

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        ok = try values.decodeIfPresent(Bool.self, forKey: .ok) ?? false
        jobId = try values.decodeIfPresent(String.self, forKey: .jobId) ?? ""
        itemId = try values.decodeIfPresent(String.self, forKey: .itemId) ?? ""
    }
}

public struct Job: Codable, Sendable, Equatable {
    public let id: String
    public let itemId: String?
    public let active: Bool
    public let title: String
    public let kind: BookKind
    public let progress: Double?
    public let detail: String
    public let status: String
    public let committed: Bool?
    public let stream: Bool?
    public let ino: Int64?
    public let cancel: Bool?

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decodeIfPresent(String.self, forKey: .id) ?? ""
        itemId = try values.decodeIfPresent(String.self, forKey: .itemId)
        active = try values.decodeIfPresent(Bool.self, forKey: .active) ?? false
        title = try values.decodeIfPresent(String.self, forKey: .title) ?? ""
        kind = try values.decodeIfPresent(BookKind.self, forKey: .kind) ?? .init(rawValue: "")
        progress = try values.decodeIfPresent(Double.self, forKey: .progress)
        detail = try values.decodeIfPresent(String.self, forKey: .detail) ?? ""
        status = try values.decodeIfPresent(String.self, forKey: .status) ?? ""
        committed = try values.decodeIfPresent(Bool.self, forKey: .committed)
        stream = try values.decodeIfPresent(Bool.self, forKey: .stream)
        ino = try values.decodeIfPresent(Int64.self, forKey: .ino)
        cancel = try values.decodeIfPresent(Bool.self, forKey: .cancel)
    }
}

public struct JobsResponse: Codable, Sendable, Equatable {
    public let jobs: [Job]

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        jobs = try values.decodeIfPresent([Job].self, forKey: .jobs) ?? []
    }
}

public struct LibraryFile: Codable, Sendable, Equatable {
    public let name: String
    public let url: String
    public let ext: String

    public init(name: String = "", url: String = "", ext: String = "") {
        self.name = name
        self.url = url
        self.ext = ext
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        name = try values.decodeIfPresent(String.self, forKey: .name) ?? ""
        url = try values.decodeIfPresent(String.self, forKey: .url) ?? ""
        ext = try values.decodeIfPresent(String.self, forKey: .ext) ?? ""
    }
}

public struct LibraryItem: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let folder: String
    public let title: String
    public let author: String
    public let kind: BookKind
    public let added: Int64
    public let facets: Metadata
    public let cover: String
    public let files: [LibraryFile]
    public let language: String?
    public let chapter: MangaChapter?
    /// What tells this copy from others of the same work, for example "M4B · Ray Porter · 512 MB".
    public let version: String?
    public let catalogId: String?
    public let stream: Bool?

    public init(id: String = "", folder: String = "", title: String = "", author: String = "", kind: BookKind = .init(rawValue: ""), added: Int64 = 0, facets: Metadata = [:], cover: String = "", files: [LibraryFile] = [], language: String? = nil, version: String? = nil, chapter: MangaChapter? = nil, catalogId: String? = nil, stream: Bool? = nil) {
        self.id = id
        self.folder = folder
        self.title = title
        self.author = author
        self.kind = kind
        self.added = added
        self.facets = facets
        self.cover = cover
        self.files = files
        self.language = language
        self.version = version
        self.chapter = chapter
        self.catalogId = catalogId
        self.stream = stream
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decodeIfPresent(String.self, forKey: .id) ?? ""
        folder = try values.decodeIfPresent(String.self, forKey: .folder) ?? ""
        title = try values.decodeIfPresent(String.self, forKey: .title) ?? ""
        author = try values.decodeIfPresent(String.self, forKey: .author) ?? ""
        kind = try values.decodeIfPresent(BookKind.self, forKey: .kind) ?? .init(rawValue: "")
        added = try values.decodeIfPresent(Int64.self, forKey: .added) ?? 0
        facets = try values.decodeIfPresent(Metadata.self, forKey: .facets) ?? [:]
        cover = try values.decodeIfPresent(String.self, forKey: .cover) ?? ""
        files = try values.decodeIfPresent([LibraryFile].self, forKey: .files) ?? []
        language = try values.decodeIfPresent(String.self, forKey: .language)
        version = try? values.decode(String.self, forKey: .version)
        chapter = try values.decodeIfPresent(MangaChapter.self, forKey: .chapter)
        catalogId = try values.decodeIfPresent(String.self, forKey: .catalogId)
        stream = try values.decodeIfPresent(Bool.self, forKey: .stream)
    }
}

public struct LibraryResponse: Codable, Sendable, Equatable {
    public let items: [LibraryItem]
    public let series: [MangaSeries]

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        items = try values.decodeIfPresent([LibraryItem].self, forKey: .items) ?? []
        series = try values.decodeIfPresent([MangaSeries].self, forKey: .series) ?? []
    }
}

public struct AudioChapter: Codable, Sendable, Equatable {
    public let start: Double
    public let title: String

    public init(start: Double = 0, title: String = "") {
        self.start = start
        self.title = title
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        start = try values.decodeIfPresent(Double.self, forKey: .start) ?? 0
        title = try values.decodeIfPresent(String.self, forKey: .title) ?? ""
    }
}

public struct AudioTrack: Codable, Sendable, Equatable {
    public let duration: Double
    public let chapters: [AudioChapter]

    public init(duration: Double = 0, chapters: [AudioChapter] = []) {
        self.duration = duration
        self.chapters = chapters
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        duration = try values.decodeIfPresent(Double.self, forKey: .duration) ?? 0
        chapters = try values.decodeIfPresent([AudioChapter].self, forKey: .chapters) ?? []
    }
}

public struct TimelineResponse: Codable, Sendable, Equatable {
    public let tracks: [AudioTrack?]

    public init(tracks: [AudioTrack?] = []) {
        self.tracks = tracks
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        tracks = try values.decodeIfPresent([AudioTrack?].self, forKey: .tracks) ?? []
    }
}

public struct ReaderPage: Codable, Sendable, Equatable {
    public let count: Int
    public let image: String
    public let text: String

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        count = try values.decodeIfPresent(Int.self, forKey: .count) ?? 0
        image = try values.decodeIfPresent(String.self, forKey: .image) ?? ""
        text = try values.decodeIfPresent(String.self, forKey: .text) ?? ""
    }
}

public struct MetadataResponse: Codable, Sendable, Equatable {
    public let values: Metadata

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.values = try values.decodeIfPresent(Metadata.self, forKey: .values) ?? [:]
    }
}

public struct MetadataMatch: Codable, Sendable, Equatable {
    public let values: Metadata
    public let cover: String
    public let provider: String

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.values = try values.decodeIfPresent(Metadata.self, forKey: .values) ?? [:]
        cover = try values.decodeIfPresent(String.self, forKey: .cover) ?? ""
        provider = try values.decodeIfPresent(String.self, forKey: .provider) ?? ""
    }
}

public struct MetadataLookup: Codable, Sendable, Equatable {
    public let rows: [MetadataMatch]

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        rows = try values.decodeIfPresent([MetadataMatch].self, forKey: .rows) ?? []
    }
}

public struct Position: Codable, Sendable, Equatable {
    public var at: Int64
    public var done: Double
    public var file: Int
    public var fileDone: Bool?
    public var value: Double?
    public var left: Double?
    public var count: Int?
    public var reset: Bool?
    public var source: String?

    public init(at: Int64 = 0, done: Double = 0, file: Int = 0, fileDone: Bool? = nil, value: Double? = nil, left: Double? = nil, count: Int? = nil, reset: Bool? = nil, source: String? = nil) {
        self.at = at
        self.done = done
        self.file = file
        self.fileDone = fileDone
        self.value = value
        self.left = left
        self.count = count
        self.reset = reset
        self.source = source
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        at = try values.decodeIfPresent(Int64.self, forKey: .at) ?? 0
        done = try values.decodeIfPresent(Double.self, forKey: .done) ?? 0
        file = try values.decodeIfPresent(Int.self, forKey: .file) ?? 0
        fileDone = try values.decodeIfPresent(Bool.self, forKey: .fileDone)
        value = try values.decodeIfPresent(Double.self, forKey: .value)
        left = try values.decodeIfPresent(Double.self, forKey: .left)
        count = try values.decodeIfPresent(Int.self, forKey: .count)
        reset = try values.decodeIfPresent(Bool.self, forKey: .reset)
        source = try values.decodeIfPresent(String.self, forKey: .source)
    }
}

public struct ProgressWrite: Codable, Sendable, Equatable {
    public let ok: Bool
    public let newer: Position?

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        ok = try values.decodeIfPresent(Bool.self, forKey: .ok) ?? false
        newer = try values.decodeIfPresent(Position.self, forKey: .newer)
    }
}

public struct ProgressPull: Codable, Sendable, Equatable {
    public let items: [String:Position]
    public let now: Int64

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        items = try values.decodeIfPresent([String:Position].self, forKey: .items) ?? [:]
        now = try values.decodeIfPresent(Int64.self, forKey: .now) ?? 0
    }
}

public struct SyncStatus: Codable, Sendable, Equatable {
    public let ok: Bool
    public let at: Int64
    public let matched: Int?
    public let error: String?

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        ok = try values.decodeIfPresent(Bool.self, forKey: .ok) ?? false
        at = try values.decodeIfPresent(Int64.self, forKey: .at) ?? 0
        matched = try values.decodeIfPresent(Int.self, forKey: .matched)
        error = try values.decodeIfPresent(String.self, forKey: .error)
    }
}

public struct ServiceState: Codable, Sendable, Equatable {
    public let connected: Bool
    public let url: String
    public let name: String
    public let signin: Bool
    public let status: SyncStatus?

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        connected = try values.decodeIfPresent(Bool.self, forKey: .connected) ?? false
        url = try values.decodeIfPresent(String.self, forKey: .url) ?? ""
        name = try values.decodeIfPresent(String.self, forKey: .name) ?? ""
        signin = try values.decodeIfPresent(Bool.self, forKey: .signin) ?? false
        status = try values.decodeIfPresent(SyncStatus.self, forKey: .status)
    }
}

public struct SyncOverview: Codable, Sendable, Equatable {
    public let serverKey: Bool
    public let services: [String:ServiceState]

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        serverKey = try values.decodeIfPresent(Bool.self, forKey: .serverKey) ?? false
        services = try values.decodeIfPresent([String:ServiceState].self, forKey: .services) ?? [:]
    }
}

public struct TrackerResult: Codable, Sendable, Equatable {
    public let ok: Bool
    public let state: String
    public let match: String

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        ok = try values.decodeIfPresent(Bool.self, forKey: .ok) ?? false
        state = try values.decodeIfPresent(String.self, forKey: .state) ?? ""
        match = try values.decodeIfPresent(String.self, forKey: .match) ?? ""
    }
}

public struct TrackerLog: Codable, Sendable, Equatable {
    public let id: String
    public let title: String
    public let author: String
    public let kind: BookKind
    public let at: Double
    public let services: [String:TrackerResult]

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decodeIfPresent(String.self, forKey: .id) ?? ""
        title = try values.decodeIfPresent(String.self, forKey: .title) ?? ""
        author = try values.decodeIfPresent(String.self, forKey: .author) ?? ""
        kind = try values.decodeIfPresent(BookKind.self, forKey: .kind) ?? .init(rawValue: "")
        at = try values.decodeIfPresent(Double.self, forKey: .at) ?? 0
        services = try values.decodeIfPresent([String:TrackerResult].self, forKey: .services) ?? [:]
    }
}

public struct TrackingOverview: Codable, Sendable, Equatable {
    public let accounts: [String:String]
    public let log: [TrackerLog]
    public let results: [String:TrackerResult]?

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        accounts = try values.decodeIfPresent([String:String].self, forKey: .accounts) ?? [:]
        log = try values.decodeIfPresent([TrackerLog].self, forKey: .log) ?? []
        results = try values.decodeIfPresent([String:TrackerResult].self, forKey: .results)
    }
}

public struct TrackerEntry: Codable, Sendable, Equatable {
    public let id: Int
    public let title: String
    public let names: [String]
    public let authors: [String]
    public let cover: String
    public let url: String
    public let status: String
    public let progress: String
    public let percent: Double?
    public let next: Int?
    public let kinds: [BookKind]
    public let service: String
    public let local: [String]

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decodeIfPresent(Int.self, forKey: .id) ?? 0
        title = try values.decodeIfPresent(String.self, forKey: .title) ?? ""
        names = try values.decodeIfPresent([String?].self, forKey: .names)?.compactMap { $0 } ?? []
        authors = try values.decodeIfPresent([String?].self, forKey: .authors)?.compactMap { $0 } ?? []
        cover = try values.decodeIfPresent(String.self, forKey: .cover) ?? ""
        url = try values.decodeIfPresent(String.self, forKey: .url) ?? ""
        status = try values.decodeIfPresent(String.self, forKey: .status) ?? ""
        progress = try values.decodeIfPresent(String.self, forKey: .progress) ?? ""
        percent = try values.decodeIfPresent(Double.self, forKey: .percent)
        next = try values.decodeIfPresent(Int.self, forKey: .next)
        kinds = try values.decodeIfPresent([BookKind].self, forKey: .kinds) ?? []
        service = try values.decodeIfPresent(String.self, forKey: .service) ?? ""
        local = try values.decodeIfPresent([String].self, forKey: .local) ?? []
    }
}

public struct TrackerEntries: Codable, Sendable, Equatable {
    public let entries: [TrackerEntry]

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        entries = try values.decodeIfPresent([TrackerEntry].self, forKey: .entries) ?? []
    }
}

public struct TrackerMatch: Codable, Sendable, Equatable {
    public let id: Int
    public let title: String
    public let detail: String

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decodeIfPresent(Int.self, forKey: .id) ?? 0
        title = try values.decodeIfPresent(String.self, forKey: .title) ?? ""
        detail = try values.decodeIfPresent(String.self, forKey: .detail) ?? ""
    }
}

public struct TrackerMatches: Codable, Sendable, Equatable {
    public let found: [TrackerMatch]

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        found = try values.decodeIfPresent([TrackerMatch].self, forKey: .found) ?? []
    }
}

public struct UsenetServer: Codable, Sendable, Equatable {
    public let host: String
    public let port: JSONValue?
    public let name: String
    public let priority: Int
    public let username: String
    public let connections: JSONValue?

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        host = try values.decodeIfPresent(String.self, forKey: .host) ?? ""
        port = try values.decodeIfPresent(JSONValue.self, forKey: .port)
        name = try values.decodeIfPresent(String.self, forKey: .name) ?? ""
        priority = try values.decodeIfPresent(Int.self, forKey: .priority) ?? 0
        username = try values.decodeIfPresent(String.self, forKey: .username) ?? ""
        connections = try values.decodeIfPresent(JSONValue.self, forKey: .connections)
    }
}

public struct ConnectionSource: Codable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let url: String
    public let type: String

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decodeIfPresent(String.self, forKey: .id) ?? ""
        name = try values.decodeIfPresent(String.self, forKey: .name) ?? ""
        url = try values.decodeIfPresent(String.self, forKey: .url) ?? ""
        type = try values.decodeIfPresent(String.self, forKey: .type) ?? ""
    }
}

public struct BuiltinSource: Codable, Sendable, Equatable {
    public let id: Int
    public let name: String
    public let url: String
    public let host: String

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decodeIfPresent(Int.self, forKey: .id) ?? 0
        name = try values.decodeIfPresent(String.self, forKey: .name) ?? ""
        url = try values.decodeIfPresent(String.self, forKey: .url) ?? ""
        host = try values.decodeIfPresent(String.self, forKey: .host) ?? ""
    }
}

public struct ConnectionsOverview: Codable, Sendable, Equatable {
    public let warnings: [String]
    public let presets: [String:String]
    public let servers: [String:String]
    public let active: [UsenetServer]
    public let sources: [ConnectionSource]
    public let custom: Bool
    public let builtins: [BuiltinSource]

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        warnings = try values.decodeIfPresent([String].self, forKey: .warnings) ?? []
        presets = try values.decodeIfPresent([String:String].self, forKey: .presets) ?? [:]
        servers = try values.decodeIfPresent([String:String].self, forKey: .servers) ?? [:]
        active = try values.decodeIfPresent([UsenetServer].self, forKey: .active) ?? []
        sources = try values.decodeIfPresent([ConnectionSource].self, forKey: .sources) ?? []
        custom = try values.decodeIfPresent(Bool.self, forKey: .custom) ?? false
        builtins = try values.decodeIfPresent([BuiltinSource].self, forKey: .builtins) ?? []
    }
}

public enum SearchResult: Codable, Sendable, Equatable {
    case library(Orbit)
    case release(Release)

    public init(from decoder: any Decoder) throws {
        let keys = try decoder.container(keyedBy: Keys.self)
        if keys.contains(.orbit) { self = .library(try Orbit(from: decoder)) }
        else { self = .release(try Release(from: decoder)) }
    }

    public func encode(to encoder: any Encoder) throws {
        switch self {
        case .library(let item): try item.encode(to: encoder)
        case .release(let item): try item.encode(to: encoder)
        }
    }

    private enum Keys: String, CodingKey { case orbit }
}

public enum ChapterRow: Codable, Sendable, Equatable {
    case chapter(Release)
    case menu(ChapterMenu)

    public init(from decoder: any Decoder) throws {
        let keys = try decoder.container(keyedBy: Keys.self)
        if keys.contains(.id) { self = .chapter(try Release(from: decoder)) }
        else { self = .menu(try ChapterMenu(from: decoder)) }
    }

    public func encode(to encoder: any Encoder) throws {
        switch self {
        case .chapter(let item): try item.encode(to: encoder)
        case .menu(let item): try item.encode(to: encoder)
        }
    }

    private enum Keys: String, CodingKey { case id }
}

public struct AvatarResponse: Codable, Sendable {
    public let image: String
}

public struct CatalogPlayResponse: Decodable, Sendable {
    public let itemId: String?
    public let jobId: String?
    public let pick: Bool?
    public let message: String?
}
