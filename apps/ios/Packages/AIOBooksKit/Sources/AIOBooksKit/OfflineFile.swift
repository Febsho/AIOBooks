import Foundation

/// A destination that survives relocation of the application container.
public struct OfflineFile: Sendable {
    public let path: String
    public let url: URL
    public let titleID: String

    public init(destination: URL, root: URL) throws {
        let prefix = root.standardizedFileURL.pathComponents
        let parts = destination.standardizedFileURL.pathComponents
        guard parts.starts(with: prefix) else { throw ClientError.invalidResourceURL }
        try self.init(path: parts.dropFirst(prefix.count).joined(separator: "/"), root: root)
    }

    public init(path: String, root: URL) throws {
        let parts = path.components(separatedBy: "/")
        guard parts.count == 4, !parts[0].isEmpty, parts[0] != ".", parts[0] != "..",
              parts[1] == "offline", UUID(uuidString: parts[2]) != nil,
              parts[3].hasPrefix("file-"), !path.contains("\0") else {
            throw ClientError.invalidResourceURL
        }
        titleID = parts[2]
        self.path = path
        url = root.appending(path: path, directoryHint: .notDirectory)
    }

    /// URLSession owns the temporary file until the download callback returns.
    public func install(_ temporary: URL, original: URL?, response: URLResponse?) throws {
        let manager = FileManager.default
        guard manager.fileExists(atPath: url.deletingLastPathComponent().path) else { return }
        guard let original, let http = response as? HTTPURLResponse, let final = http.url,
              var origin = URLComponents(url: original, resolvingAgainstBaseURL: false) else {
            throw ClientError.invalidResponse
        }
        origin.path = ""
        origin.query = nil
        _ = try ServerAddress(origin.string ?? "").resource(final.absoluteString)
        if http.statusCode == 401 { throw ClientError.unauthorized(nil) }
        guard http.statusCode == 200 else { throw ClientError.http(status: http.statusCode, message: nil) }
        guard let size = try manager.attributesOfItem(atPath: temporary.path)[.size] as? NSNumber, size.int64Value > 0 else {
            throw ClientError.invalidResponse
        }
        try manager.moveItem(at: temporary, to: url)
    }
}

public protocol OfflineFileDownloader: Sendable {
    func download(_ files: [URL: URLRequest], progress: @escaping @Sendable (Double) -> Void) async throws
}
