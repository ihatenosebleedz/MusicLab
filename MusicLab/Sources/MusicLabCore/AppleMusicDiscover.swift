import Foundation

/// Pure, platform-independent pieces of the Discover feed pipeline.
///
/// The feed source is Apple's curated "New Music Daily" playlist: its tracks
/// point at album URLs, which are batch-resolved to album resources carrying
/// authoritative `releaseDate` metadata. Everything here is decoding and
/// ordering only — no networking (see `AppleMusicClient` for the fetch side),
/// so it compiles and tests on Linux.
public enum AppleMusicDiscover {
    /// Apple's flagship weekly new-releases playlist. The id is global across
    /// storefronts (verified: same id resolves on `us` and `gb`).
    public static let newReleasesPlaylistId = "pl.2b0e6e332fdf4b7a91164da3162127b5"

    /// Maximum ids Apple accepts per batch album/artist lookup.
    public static let maxLookupBatchSize = 25

    /// One page of the playlist-tracks feed: distinct album ids in playlist
    /// (editorial) order, plus the offset for the next page when present.
    public struct PlaylistTracksPage: Equatable, Sendable {
        public let albumIds: [String]
        public let nextOffset: Int?

        public init(albumIds: [String], nextOffset: Int?) {
            self.albumIds = albumIds
            self.nextOffset = nextOffset
        }
    }

    /// One batch album lookup: converted releases (response order preserved)
    /// and the distinct artist ids behind them, in order of appearance.
    public struct AlbumsPage: Equatable, Sendable {
        public let albums: [CatalogItem]
        public let artistIds: [String]

        public init(albums: [CatalogItem], artistIds: [String]) {
            self.albums = albums
            self.artistIds = artistIds
        }
    }

    // MARK: - Playlist tracks

    /// Decodes `{ "next": ..., "data": [ songs ] }` into distinct album ids.
    /// Tracks whose url can't yield an album id are skipped, never fatal.
    public static func parsePlaylistTracksPage(_ data: Data) throws -> PlaylistTracksPage {
        let collection = try JSONDecoder().decode(AMResourceCollection.self, from: data)
        var albumIds: [String] = []
        var seen = Set<String>()
        for resource in collection.data {
            guard let urlString = resource.attributes?.url,
                  let albumId = albumId(fromTrackUrl: urlString),
                  seen.insert(albumId).inserted else { continue }
            albumIds.append(albumId)
        }
        return PlaylistTracksPage(albumIds: albumIds, nextOffset: offset(fromNext: collection.next))
    }

    /// Extracts the album id from a track url like
    /// `https://music.apple.com/us/album/some-title/12345?i=678` (the url shape
    /// Apple returns inside playlists) or a plain album url. `nil` when the url
    /// isn't a music.apple.com album link.
    public static func albumId(fromTrackUrl urlString: String) -> String? {
        guard let parsed = try? AppleMusicURL.parse(urlString),
              parsed.resourceType == .album else { return nil }
        return parsed.identifier
    }

    /// Reads `offset` out of a relative `next` path such as
    /// `/v1/catalog/us/playlists/pl.x/tracks?l=en-US&offset=50`.
    private static func offset(fromNext next: String?) -> Int? {
        guard let next,
              let components = URLComponents(string: next),
              let raw = components.queryItems?.first(where: { $0.name == "offset" })?.value,
              let offset = Int(raw), offset >= 0 else { return nil }
        return offset
    }

    // MARK: - Albums

    /// Decodes a batch album lookup (`?ids=a,b,c`), dropping pre-releases
    /// (unaddable "pre-add" albums) and collecting the distinct artist ids of
    /// the kept releases in order of appearance.
    public static func parseDiscoverAlbums(_ data: Data) throws -> AlbumsPage {
        let response = try JSONDecoder().decode(AMLookupResponse.self, from: data)
        var albums: [CatalogItem] = []
        var artistIds: [String] = []
        var seenArtists = Set<String>()
        for resource in response.data {
            guard let attrs = resource.attributes, attrs.isPrerelease != true else { continue }
            guard let item = AppleMusicParsing.convertResourceToCatalogItem(resource, type: .album) else { continue }
            albums.append(item)
            for artist in resource.relationships?.artists?.data ?? [] where seenArtists.insert(artist.id).inserted {
                artistIds.append(artist.id)
            }
        }
        return AlbumsPage(albums: albums, artistIds: artistIds)
    }

    /// Reorders a batch response to match the requested id order (Apple
    /// normally echoes it, but editorial ordering is ours to keep). Albums the
    /// response added beyond the request are appended at the end; requested ids
    /// Apple didn't return (bad ids) are simply absent.
    public static func orderAlbums(_ albums: [CatalogItem], toMatch requestedIds: [String]) -> [CatalogItem] {
        let byId = Dictionary(uniqueKeysWithValues: albums.map { ($0.id, $0) })
        var ordered = requestedIds.compactMap { byId[$0] }
        let kept = Set(ordered.map(\.id))
        ordered.append(contentsOf: albums.filter { !kept.contains($0.id) })
        return ordered
    }

    // MARK: - Artists

    /// Decodes a batch artist lookup into artist `CatalogItem`s. Relationship
    /// stubs without `attributes` are skipped.
    public static func parseDiscoverArtists(_ data: Data) throws -> [CatalogItem] {
        let response = try JSONDecoder().decode(AMLookupResponse.self, from: data)
        return response.data.compactMap { resource in
            guard let attrs = resource.attributes else { return nil }
            return CatalogItem(
                id: resource.id,
                type: .artist,
                title: attrs.name,
                artistName: attrs.artistName ?? attrs.name,
                artworkUrl: attrs.artwork?.formattedUrl(width: 400, height: 400),
                appleMusicUrl: attrs.url ?? "https://music.apple.com/us/artist/\(resource.id)",
                genre: attrs.genreNames?.first
            )
        }
    }

    // MARK: - Release dates

    /// A parsed `releaseDate` with its precision (`3` day, `2` month, `1` year).
    /// Missing components default to their minimum so chronological comparison
    /// across precisions stays sane (`2026-10` sorts after `2026`, and before
    /// `2026-10-16`).
    public struct ReleaseDateComponents: Equatable, Comparable, Sendable {
        public let year: Int
        public let month: Int
        public let day: Int
        public let precision: Int

        public init(year: Int, month: Int, day: Int, precision: Int) {
            self.year = year
            self.month = month
            self.day = day
            self.precision = precision
        }

        public static func < (lhs: ReleaseDateComponents, rhs: ReleaseDateComponents) -> Bool {
            (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
        }
    }

    /// Parses Apple's `YYYY-MM-DD` / `YYYY-MM` / `YYYY` release dates.
    /// Returns `nil` for missing, malformed, or out-of-range values.
    public static func parseReleaseDate(_ raw: String?) -> ReleaseDateComponents? {
        guard let raw else { return nil }
        let parts = raw.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 1, parts.count <= 3,
              let year = Int(parts[0]), parts[0].count == 4, year > 0 else { return nil }

        if parts.count == 1 {
            return ReleaseDateComponents(year: year, month: 1, day: 1, precision: 1)
        }
        guard parts[1].count == 2, let month = Int(parts[1]), (1...12).contains(month) else { return nil }
        if parts.count == 2 {
            return ReleaseDateComponents(year: year, month: month, day: 1, precision: 2)
        }
        guard parts[2].count == 2, let day = Int(parts[2]), (1...31).contains(day) else { return nil }
        return ReleaseDateComponents(year: year, month: month, day: day, precision: 3)
    }

    /// Newest first. Dated releases always sort ahead of undated ones; ties and
    /// undated items keep their input order (index-stable, since Swift's sort
    /// is not).
    public static func sortedByRecency(_ albums: [CatalogItem]) -> [CatalogItem] {
        albums.enumerated().sorted { lhs, rhs in
            let ld = parseReleaseDate(lhs.element.releaseDate)
            let rd = parseReleaseDate(rhs.element.releaseDate)
            if let ld, let rd, ld != rd { return ld > rd }
            if ld != nil, rd == nil { return true }
            if ld == nil, rd != nil { return false }
            return lhs.offset < rhs.offset
        }
        .map(\.element)
    }
}

public extension Array {
    /// Splits the array into consecutive chunks of at most `size` elements.
    /// `size <= 0` returns a single chunk of the whole array.
    func chunked(into size: Int) -> [[Element]] {
        guard size > 0, !isEmpty else { return isEmpty ? [] : [self] }
        return stride(from: 0, to: count, by: size).map {
            Array(self[$0..<Swift.min($0 + size, count)])
        }
    }
}
