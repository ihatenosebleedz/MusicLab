import Foundation

public enum AppleMusicAPIError: Error, LocalizedError, Sendable {
    case httpError(statusCode: Int)

    public var errorDescription: String? {
        switch self {
        case .httpError(let code):
            return "Apple Music request failed (\(code))."
        }
    }
}

#if !os(Linux)
public actor AppleMusicClient {
    private static let maxTrackPages = 500
    private var cachedToken: String?
    private var tokenExpiry: Date?
    private let session: URLSession
    
    public init(session: URLSession = .shared) {
        self.session = session
    }
    
    // MARK: - Web Token Management
    
    /// Retrieves a public anonymous web token directly from Apple Music web assets.
    /// This is the same token mechanism used by amdl and web players, requiring zero developer secrets.
    public func fetchWebToken(forceRefresh: Bool = false) async throws -> String {
        if !forceRefresh, let token = cachedToken, let expiry = tokenExpiry, expiry > Date() {
            return token
        }
        
        guard let mainUrl = URL(string: "https://music.apple.com") else {
            throw AppleMusicURLError.invalidURL
        }
        
        var mainReq = URLRequest(url: mainUrl)
        mainReq.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko)", forHTTPHeaderField: "User-Agent")
        
        let (htmlData, _) = try await session.data(for: mainReq)
        guard let html = String(data: htmlData, encoding: .utf8) else {
            throw URLError(.cannotDecodeRawData)
        }
        
        // Find the main index JS script reference. Apple has used several
        // asset-naming conventions over time (e.g. index~<hash>.js,
        // index-<hash>.js), so try progressively looser patterns.
        let patterns = [
            #"/assets/index~[^/"]+\.js"#,
            #"/assets/index-[^/"]+\.js"#,
            #"/assets/index[^/"]*\.js"#,
            #"/assets/[^/"]+\.js"#
        ]
        var jsPath: String?
        for pattern in patterns {
            if let match = html.range(of: pattern, options: .regularExpression) {
                jsPath = String(html[match])
                break
            }
        }
        guard let jsPath, let jsUrl = URL(string: "https://music.apple.com\(jsPath)") else {
            throw URLError(.resourceUnavailable)
        }
        
        let (jsData, _) = try await session.data(from: jsUrl)
        guard let jsContent = String(data: jsData, encoding: .utf8) else {
            throw URLError(.cannotDecodeRawData)
        }
        
        // Extract JWT token: eyJ...
        guard let jwtMatch = jsContent.range(of: #"eyJ[A-Za-z0-9-_=]+\.[A-Za-z0-9-_=]+\.[A-Za-z0-9-_=]+"#, options: .regularExpression) else {
            throw URLError(.userAuthenticationRequired)
        }
        let token = String(jsContent[jwtMatch])
        
        self.cachedToken = token
        // Cache token for 24 hours
        self.tokenExpiry = Date().addingTimeInterval(24 * 3600)
        return token
    }
    
    // MARK: - Catalog Search
    
    public func search(
        query: String,
        types: [AppleMusicResourceType] = [.album, .song],
        storefront: String = "us",
        limit: Int = 20
    ) async throws -> [CatalogItem] {
        let token = try await fetchWebToken()
        
        var components = URLComponents(string: "https://amp-api.music.apple.com/v1/catalog/\(storefront)/search")!
        let typesParam = types.map(\.apiCatalogType).joined(separator: ",")
        components.queryItems = [
            URLQueryItem(name: "term", value: query),
            URLQueryItem(name: "types", value: typesParam),
            URLQueryItem(name: "limit", value: "\(limit)"),
            URLQueryItem(name: "l", value: "en-US")
        ]
        
        guard let url = components.url else {
            throw AppleMusicURLError.invalidURL
        }
        
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("https://music.apple.com", forHTTPHeaderField: "Origin")
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko)", forHTTPHeaderField: "User-Agent")
        
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode == 401 {
            // Token expired; force refresh and retry once
            let newToken = try await fetchWebToken(forceRefresh: true)
            request.setValue("Bearer \(newToken)", forHTTPHeaderField: "Authorization")
            let (retryData, _) = try await session.data(for: request)
            return try parseSearchResponse(retryData)
        }
        
        return try parseSearchResponse(data)
    }
    
    // MARK: - Artist Albums Lookup
    
    public func fetchArtistAlbums(
        artistId: String,
        storefront: String = "us",
        limit: Int = 50
    ) async throws -> [CatalogItem] {
        let token = try await fetchWebToken()
        guard let url = URL(string: "https://amp-api.music.apple.com/v1/catalog/\(storefront)/artists/\(artistId)/albums?limit=\(limit)&l=en-US") else {
            throw AppleMusicURLError.invalidURL
        }
        
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("https://music.apple.com", forHTTPHeaderField: "Origin")
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko)", forHTTPHeaderField: "User-Agent")
        
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode == 401 {
            let newToken = try await fetchWebToken(forceRefresh: true)
            request.setValue("Bearer \(newToken)", forHTTPHeaderField: "Authorization")
            let (retryData, _) = try await session.data(for: request)
            return try parseLookupAlbums(retryData)
        }
        
        return try parseLookupAlbums(data)
    }
    
    // MARK: - Discover Feed
    
    /// Fetches one page of the curated new-releases playlist's tracks,
    /// resolved to distinct album ids in editorial order.
    public func fetchNewReleasesPlaylistPage(
        storefront: String = "us",
        limit: Int = 50,
        offset: Int? = nil
    ) async throws -> AppleMusicDiscover.PlaylistTracksPage {
        var components = URLComponents(string: "https://amp-api.music.apple.com/v1/catalog/\(storefront)/playlists/\(AppleMusicDiscover.newReleasesPlaylistId)/tracks")!
        var items = [
            URLQueryItem(name: "limit", value: "\(min(max(limit, 1), 100))"),
            URLQueryItem(name: "l", value: "en-US")
        ]
        if let offset {
            items.append(URLQueryItem(name: "offset", value: "\(max(offset, 0))"))
        }
        components.queryItems = items
        guard let url = components.url else {
            throw AppleMusicURLError.invalidURL
        }
        let data = try await ampGet(url)
        return try AppleMusicDiscover.parsePlaylistTracksPage(data)
    }
    
    /// Batch album lookup (max 25 ids). Response albums are returned in the
    /// requested id order; pre-releases are dropped by the parser.
    public func fetchAlbums(
        ids: [String],
        storefront: String = "us"
    ) async throws -> AppleMusicDiscover.AlbumsPage {
        guard !ids.isEmpty else {
            return AppleMusicDiscover.AlbumsPage(albums: [], artistIds: [])
        }
        let batch = Array(ids.prefix(AppleMusicDiscover.maxLookupBatchSize))
        var components = URLComponents(string: "https://amp-api.music.apple.com/v1/catalog/\(storefront)/albums")!
        components.queryItems = [
            URLQueryItem(name: "ids", value: batch.joined(separator: ",")),
            URLQueryItem(name: "l", value: "en-US")
        ]
        guard let url = components.url else {
            throw AppleMusicURLError.invalidURL
        }
        let data = try await ampGet(url)
        let page = try AppleMusicDiscover.parseDiscoverAlbums(data)
        return AppleMusicDiscover.AlbumsPage(
            albums: AppleMusicDiscover.orderAlbums(page.albums, toMatch: batch),
            artistIds: page.artistIds
        )
    }
    
    /// Batch artist lookup (max 25 ids) for the Discover artists carousel.
    public func fetchArtists(
        ids: [String],
        storefront: String = "us"
    ) async throws -> [CatalogItem] {
        guard !ids.isEmpty else { return [] }
        let batch = Array(ids.prefix(AppleMusicDiscover.maxLookupBatchSize))
        var components = URLComponents(string: "https://amp-api.music.apple.com/v1/catalog/\(storefront)/artists")!
        components.queryItems = [
            URLQueryItem(name: "ids", value: batch.joined(separator: ",")),
            URLQueryItem(name: "l", value: "en-US")
        ]
        guard let url = components.url else {
            throw AppleMusicURLError.invalidURL
        }
        let data = try await ampGet(url)
        return try AppleMusicDiscover.parseDiscoverArtists(data)
    }

    // MARK: - Item Details (Album / Playlist Tracks)

    /// Fetches full album metadata including its track list (`?include=tracks`),
    /// following any pagination links for large multi-disc/box-set releases.
    public func fetchAlbumDetails(
        albumId: String,
        storefront: String = "us",
        onProgress: (@Sendable (CatalogItem) async -> Void)? = nil
    ) async throws -> CatalogItem? {
        var components = URLComponents(string: "https://amp-api.music.apple.com/v1/catalog/\(storefront)/albums/\(albumId)")!
        components.queryItems = [
            URLQueryItem(name: "include", value: "tracks"),
            URLQueryItem(name: "l", value: "en-US")
        ]
        guard let url = components.url else {
            throw AppleMusicURLError.invalidURL
        }
        let data = try await ampGet(url)
        let response = try JSONDecoder().decode(AMLookupResponse.self, from: data)
        guard let resource = response.data.first,
              let currentItem = AppleMusicParsing.convertResourceToCatalogItem(resource, type: .album, storefront: storefront) else {
            return nil
        }
        return try await paginateTracksIfNeeded(
            initialItem: currentItem,
            initialNextPath: resource.relationships?.tracks?.next,
            storefront: storefront,
            onProgress: onProgress
        )
    }

    /// Fetches full playlist metadata including all tracks across paginated pages (>100 tracks).
    public func fetchPlaylistDetails(
        playlistId: String,
        storefront: String = "us",
        onProgress: (@Sendable (CatalogItem) async -> Void)? = nil
    ) async throws -> CatalogItem? {
        var components = URLComponents(string: "https://amp-api.music.apple.com/v1/catalog/\(storefront)/playlists/\(playlistId)")!
        components.queryItems = [
            URLQueryItem(name: "include", value: "tracks"),
            URLQueryItem(name: "l", value: "en-US")
        ]
        guard let url = components.url else {
            throw AppleMusicURLError.invalidURL
        }
        let data = try await ampGet(url)
        let response = try JSONDecoder().decode(AMLookupResponse.self, from: data)
        guard let resource = response.data.first,
              let baseItem = AppleMusicParsing.convertResourceToCatalogItem(resource, type: .playlist, storefront: storefront) else {
            return nil
        }

        let initialNext: String?
        if let tracksRel = resource.relationships?.tracks {
            initialNext = tracksRel.next
        } else {
            initialNext = "/v1/catalog/\(storefront)/playlists/\(playlistId)/tracks?limit=100&l=en-US"
        }

        return try await paginateTracksIfNeeded(
            initialItem: baseItem,
            initialNextPath: initialNext,
            storefront: storefront,
            onProgress: onProgress
        )
    }

    private func paginateTracksIfNeeded(
        initialItem: CatalogItem,
        initialNextPath: String?,
        storefront: String,
        onProgress: (@Sendable (CatalogItem) async -> Void)?
    ) async throws -> CatalogItem {
        var allTracks = initialItem.tracks
        var currentItem = initialItem
        var nextPath = initialNextPath
        var seenNextPaths = Set<String>()

        if nextPath != nil, !allTracks.isEmpty {
            await onProgress?(currentItem)
        }

        for _ in 0..<Self.maxTrackPages {
            try Task.checkCancellation()
            guard let path = nextPath,
                  seenNextPaths.insert(path).inserted,
                  let nextUrl = AppleMusicParsing.resolveAmpNextURL(path) else {
                break
            }

            let pageData = try await ampGet(nextUrl)
            let page = try AppleMusicParsing.parseTrackCollection(
                pageData,
                parentType: initialItem.type,
                parentId: initialItem.id,
                storefront: storefront,
                startIndex: allTracks.count + 1
            )

            guard !page.tracks.isEmpty else {
                break
            }

            allTracks.append(contentsOf: page.tracks)
            currentItem = CatalogItem(
                id: initialItem.id,
                type: initialItem.type,
                title: initialItem.title,
                artistName: initialItem.artistName,
                albumName: initialItem.albumName,
                releaseDate: initialItem.releaseDate,
                artworkUrl: initialItem.artworkUrl,
                trackCount: max(initialItem.trackCount, allTracks.count),
                appleMusicUrl: initialItem.appleMusicUrl,
                genre: initialItem.genre,
                tracks: allTracks,
                isSingle: initialItem.isSingle
            )
            await onProgress?(currentItem)
            nextPath = page.next
        }

        return currentItem
    }
    
    /// Authorized GET against amp-api with the anonymous web token; retries
    /// once on 401 with a forced token refresh (same behavior as search).
    private func ampGet(_ url: URL) async throws -> Data {
        let token = try await fetchWebToken()
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("https://music.apple.com", forHTTPHeaderField: "Origin")
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko)", forHTTPHeaderField: "User-Agent")
        
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode == 401 {
            let newToken = try await fetchWebToken(forceRefresh: true)
            request.setValue("Bearer \(newToken)", forHTTPHeaderField: "Authorization")
            let (retryData, retryResponse) = try await session.data(for: request)
            if let http2 = retryResponse as? HTTPURLResponse, !(200..<300).contains(http2.statusCode) {
                throw AppleMusicAPIError.httpError(statusCode: http2.statusCode)
            }
            return retryData
        }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw AppleMusicAPIError.httpError(statusCode: http.statusCode)
        }
        return data
    }
    
    // MARK: - Single URL Catalog Metadata Lookup

    /// Fetches lightweight catalog metadata (title, artist/curator name, 600x600 artwork URL)
    /// for any public Apple Music song, album, playlist, or artist URL.
    public func fetchCatalogMetadata(forAppleMusicUrl urlString: String) async throws -> CatalogItem? {
        let parsed = try AppleMusicURL.parse(urlString)
        let resourceType = parsed.effectiveResourceType
        let catalogType: CatalogType
        switch resourceType {
        case .song:
            catalogType = .song
        case .album:
            catalogType = .album
        case .playlist:
            // Personal MusicKit library playlists (p.*) are not served by amp-api's public catalog.
            guard !parsed.effectiveIdentifier.hasPrefix("p.") else { return nil }
            catalogType = .playlist
        case .artist:
            catalogType = .artist
        case .musicVideo:
            return nil
        }

        var components = URLComponents(
            string: "https://amp-api.music.apple.com/v1/catalog/\(parsed.storefront)/\(resourceType.apiCatalogType)/\(parsed.effectiveIdentifier)"
        )
        components?.queryItems = [URLQueryItem(name: "l", value: "en-US")]
        guard let url = components?.url else {
            throw AppleMusicURLError.invalidURL
        }

        let data = try await ampGet(url)
        let response = try JSONDecoder().decode(AMLookupResponse.self, from: data)
        guard let resource = response.data.first else { return nil }
        return AppleMusicParsing.convertResourceToCatalogItem(
            resource,
            type: catalogType,
            storefront: parsed.storefront
        )
    }

    // MARK: - Parsing Helpers
    
    nonisolated public func parseSearchResponse(_ data: Data) throws -> [CatalogItem] {
        return try AppleMusicParsing.parseSearchResponse(data)
    }
    
    nonisolated public func parseLookupAlbums(_ data: Data) throws -> [CatalogItem] {
        return try AppleMusicParsing.parseLookupAlbums(data)
    }
    
    nonisolated public func convertResourceToCatalogItem(_ resource: AMResource, type: CatalogType) -> CatalogItem? {
        return AppleMusicParsing.convertResourceToCatalogItem(resource, type: type)
    }
}
#else
// Linux environment (no FoundationNetworking dependency to avoid Void Linux curl symbol mismatch)
public struct AppleMusicClient: Sendable {
    public init() {}
    
    public func parseSearchResponse(_ data: Data) throws -> [CatalogItem] {
        return try AppleMusicParsing.parseSearchResponse(data)
    }
    
    public func parseLookupAlbums(_ data: Data) throws -> [CatalogItem] {
        return try AppleMusicParsing.parseLookupAlbums(data)
    }
    
    public func convertResourceToCatalogItem(_ resource: AMResource, type: CatalogType) -> CatalogItem? {
        return AppleMusicParsing.convertResourceToCatalogItem(resource, type: type)
    }
    
    public func fetchArtistAlbums(artistId: String, storefront: String = "us", limit: Int = 50) async throws -> [CatalogItem] {
        throw URLError(.resourceUnavailable)
    }
    
    public func search(query: String, types: [AppleMusicResourceType] = [.album, .song], storefront: String = "us", limit: Int = 20) async throws -> [CatalogItem] {
        throw URLError(.resourceUnavailable)
    }
    
    public func fetchNewReleasesPlaylistPage(storefront: String = "us", limit: Int = 50, offset: Int? = nil) async throws -> AppleMusicDiscover.PlaylistTracksPage {
        throw URLError(.resourceUnavailable)
    }
    
    public func fetchAlbums(ids: [String], storefront: String = "us") async throws -> AppleMusicDiscover.AlbumsPage {
        throw URLError(.resourceUnavailable)
    }
    
    public func fetchArtists(ids: [String], storefront: String = "us") async throws -> [CatalogItem] {
        throw URLError(.resourceUnavailable)
    }

    public func fetchAlbumDetails(
        albumId: String,
        storefront: String = "us",
        onProgress: (@Sendable (CatalogItem) async -> Void)? = nil
    ) async throws -> CatalogItem? {
        throw URLError(.resourceUnavailable)
    }

    public func fetchPlaylistDetails(
        playlistId: String,
        storefront: String = "us",
        onProgress: (@Sendable (CatalogItem) async -> Void)? = nil
    ) async throws -> CatalogItem? {
        throw URLError(.resourceUnavailable)
    }

    public func fetchCatalogMetadata(forAppleMusicUrl urlString: String) async throws -> CatalogItem? {
        throw URLError(.resourceUnavailable)
    }
}
#endif

public enum AppleMusicParsing {
    public static func parseSearchResponse(_ data: Data) throws -> [CatalogItem] {
        let response = try JSONDecoder().decode(AMSearchResponse.self, from: data)
        var results: [CatalogItem] = []
        
        if let artists = response.results.artists?.data {
            for item in artists {
                if let catalogItem = convertResourceToCatalogItem(item, type: .artist) {
                    results.append(catalogItem)
                }
            }
        }
        
        if let albums = response.results.albums?.data {
            for item in albums {
                if let catalogItem = convertResourceToCatalogItem(item, type: .album) {
                    results.append(catalogItem)
                }
            }
        }
        
        if let songs = response.results.songs?.data {
            for item in songs {
                if let catalogItem = convertResourceToCatalogItem(item, type: .song) {
                    results.append(catalogItem)
                }
            }
        }
        
        if let playlists = response.results.playlists?.data {
            for item in playlists {
                if let catalogItem = convertResourceToCatalogItem(item, type: .playlist) {
                    results.append(catalogItem)
                }
            }
        }
        
        return results
    }
    
    public static func parseLookupAlbums(_ data: Data) throws -> [CatalogItem] {
        let response = try JSONDecoder().decode(AMLookupResponse.self, from: data)
        return response.data.compactMap { convertResourceToCatalogItem($0, type: .album) }
    }
    
    public struct TrackPage: Sendable {
        public let tracks: [TrackItem]
        public let next: String?

        public init(tracks: [TrackItem], next: String?) {
            self.tracks = tracks
            self.next = next
        }
    }

    /// Resolves a relative or absolute Apple Music pagination `next` URL onto
    /// `https://amp-api.music.apple.com`, ensuring `limit=100` and `l=en-US`
    /// defaults are present when unspecified.
    public static func resolveAmpNextURL(_ nextPath: String) -> URL? {
        guard !nextPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let base = URL(string: "https://amp-api.music.apple.com"),
              let resolved = URL(string: nextPath, relativeTo: base)?.absoluteURL,
              var components = URLComponents(url: resolved, resolvingAgainstBaseURL: false) else {
            return nil
        }
        var items = components.queryItems ?? []
        if !items.contains(where: { $0.name == "limit" }) {
            items.append(URLQueryItem(name: "limit", value: "100"))
        }
        if !items.contains(where: { $0.name == "l" }) {
            items.append(URLQueryItem(name: "l", value: "en-US"))
        }
        components.queryItems = items
        return components.url
    }

    /// Parses track resources into `TrackItem`s, using sequential 1-based playlist
    /// positions for playlists and album track numbers for albums.
    public static func parseTrackResources(
        _ resources: [AMResource],
        parentType: CatalogType,
        parentId: String,
        parentArtistName: String? = nil,
        storefront: String = "us",
        startIndex: Int = 1
    ) -> [TrackItem] {
        var trackItems: [TrackItem] = []
        var position = startIndex
        for track in resources {
            guard let trackAttrs = track.attributes else { continue }
            let durationSec = (trackAttrs.durationInMillis ?? 0) / 1000
            let isExplicit = trackAttrs.contentRating == "explicit"
            let trackUrl = trackAttrs.url ?? (
                parentType == .album
                    ? "https://music.apple.com/\(storefront)/album/\(parentId)?i=\(track.id)"
                    : "https://music.apple.com/\(storefront)/song/\(track.id)"
            )
            let number = (parentType == .playlist) ? position : (trackAttrs.trackNumber ?? position)
            position += 1
            trackItems.append(TrackItem(
                id: track.id,
                trackNumber: number,
                title: trackAttrs.name,
                artistName: trackAttrs.artistName ?? parentArtistName ?? "Unknown Artist",
                durationSeconds: durationSec,
                isExplicit: isExplicit,
                appleMusicUrl: trackUrl,
                previewUrl: trackAttrs.previews?.first?.url
            ))
        }
        return trackItems
    }

    /// Decodes a paginated track collection response (e.g. `/playlists/{id}/tracks?offset=100`).
    public static func parseTrackCollection(
        _ data: Data,
        parentType: CatalogType,
        parentId: String,
        parentArtistName: String? = nil,
        storefront: String = "us",
        startIndex: Int = 1
    ) throws -> TrackPage {
        let collection = try JSONDecoder().decode(AMResourceCollection.self, from: data)
        let tracks = parseTrackResources(
            collection.data,
            parentType: parentType,
            parentId: parentId,
            parentArtistName: parentArtistName,
            storefront: storefront,
            startIndex: startIndex
        )
        return TrackPage(tracks: tracks, next: collection.next)
    }

    /// Returns `nil` for relationship stubs (resources with no `attributes`),
    /// which Apple includes inline in search payloads.
    public static func convertResourceToCatalogItem(
        _ resource: AMResource,
        type: CatalogType,
        storefront: String = "us"
    ) -> CatalogItem? {
        guard let attrs = resource.attributes else { return nil }
        let artworkUrl = attrs.artwork?.formattedUrl(width: 600, height: 600)
        let trackItems = parseTrackResources(
            resource.relationships?.tracks?.data ?? [],
            parentType: type,
            parentId: resource.id,
            parentArtistName: attrs.artistName,
            storefront: storefront,
            startIndex: 1
        )
        
        let resolvedArtistName: String
        switch type {
        case .artist:
            resolvedArtistName = attrs.artistName ?? attrs.name
        case .playlist:
            resolvedArtistName = attrs.curatorName ?? attrs.artistName ?? "Apple Music"
        case .album, .song:
            resolvedArtistName = attrs.artistName ?? "Unknown Artist"
        }

        return CatalogItem(
            id: resource.id,
            type: type,
            title: attrs.name,
            artistName: resolvedArtistName,
            albumName: attrs.albumName,
            releaseDate: attrs.releaseDate,
            artworkUrl: artworkUrl,
            trackCount: attrs.trackCount ?? trackItems.count,
            appleMusicUrl: attrs.url ?? "https://music.apple.com/\(storefront)/\(type.rawValue)/\(resource.id)",
            genre: attrs.genreNames?.first,
            tracks: trackItems,
            isSingle: attrs.isSingle,
            previewUrl: attrs.previews?.first?.url
        )
    }
}
