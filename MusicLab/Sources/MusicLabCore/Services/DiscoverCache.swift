import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A small TTL disk cache for the Discover feed.
///
/// Discover hits Apple's undocumented catalog endpoints directly, so we keep
/// request frequency low by caching the resolved feed (releases + artists) and
/// serving it while fresh. On a failed refresh the caller can keep showing the
/// stale copy. Mirrors the general shape of `ServerConfigStore` (JSON + the
/// app's caches directory) without pulling in anything heavier.
public struct DiscoverCache: Sendable {
    public struct Snapshot: Codable, Sendable, Equatable {
        public let releases: [CatalogItem]
        public let artists: [CatalogItem]
        public let nextOffset: Int?
        public let savedAt: Date

        public init(releases: [CatalogItem], artists: [CatalogItem], nextOffset: Int?, savedAt: Date) {
            self.releases = releases
            self.artists = artists
            self.nextOffset = nextOffset
            self.savedAt = savedAt
        }
    }

    public let ttl: TimeInterval
    private let directory: URL
    private let fileName: String

    /// - Parameters:
    ///   - ttl: how long a snapshot stays fresh (default 12h).
    ///   - directory: override for tests; defaults to the app caches directory.
    public init(
        ttl: TimeInterval = 12 * 60 * 60,
        directory: URL? = nil,
        fileName: String = "discover-feed.json"
    ) {
        self.ttl = ttl
        self.fileName = fileName
        if let directory {
            self.directory = directory
        } else {
            let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.directory = base.appendingPathComponent("MusicLab", isDirectory: true)
        }
    }

    private var fileURL: URL { directory.appendingPathComponent(fileName) }

    /// The cached snapshot regardless of age, or `nil` if none exists.
    public func load() -> Snapshot? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return try? JSONDecoder().decode(Snapshot.self, from: data)
    }

    /// The cached snapshot only if it is still within the TTL.
    public func loadFresh(now: Date = Date()) -> Snapshot? {
        guard let snapshot = load(), now.timeIntervalSince(snapshot.savedAt) < ttl else { return nil }
        return snapshot
    }

    public func save(_ snapshot: Snapshot) {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(snapshot)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            // Caching is best-effort: a failure must never break the feed.
        }
    }

    public func clear() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}
