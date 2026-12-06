import Foundation
import SwiftUI
import MusicLabCore

#if canImport(MusicKit)
import MusicKit

@MainActor
public final class AppleMusicAuthService: ObservableObject {
    public static let shared = AppleMusicAuthService()
    
    @Published public var authStatus: MusicAuthorization.Status = MusicAuthorization.currentStatus
    
    public init() {}
    
    public func requestAccess() async -> MusicAuthorization.Status {
        let status = await MusicAuthorization.request()
        self.authStatus = status
        return status
    }
    
    public var isAuthorized: Bool {
        authStatus == .authorized
    }
    
    public func searchLibraryPlaylists(term: String) async -> [CatalogItem] {
        guard isAuthorized else { return [] }
        do {
            var request = MusicLibrarySearchRequest(term: term, types: [Playlist.self])
            request.limit = 25
            let response = try await request.response()
            return response.playlists.map { p in
                let artUrl = p.artwork?.url(width: 600, height: 600)?.absoluteString
                let appleUrl = p.url?.absoluteString ?? "https://music.apple.com/us/playlist/\(p.id.rawValue)"
                return CatalogItem(
                    id: p.id.rawValue,
                    type: .playlist,
                    title: p.name,
                    artistName: p.curatorName ?? "My Library Playlist",
                    artworkUrl: artUrl,
                    appleMusicUrl: appleUrl
                )
            }
        } catch {
            print("[MusicKit] Error searching library playlists: \(error)")
            return []
        }
    }

    public func fetchLibraryPlaylistDetails(
        playlistId: String,
        fallbackItem: CatalogItem? = nil,
        onProgress: (@MainActor @Sendable (CatalogItem) -> Void)? = nil
    ) async throws -> CatalogItem? {
        if !isAuthorized {
            _ = await requestAccess()
        }
        guard isAuthorized else { return fallbackItem }

        var request = MusicLibraryRequest<Playlist>()
        request.filter(matching: \.id, equalTo: MusicItemID(playlistId))
        let response = try await request.response()
        guard let playlist = response.items.first else {
            return fallbackItem
        }

        let detailed = try await playlist.with([.tracks])
        var allTracks: [TrackItem] = []

        func appendTracks(_ collection: MusicItemCollection<Track>) {
            for track in collection {
                try? Task.checkCancellation()
                let pos = allTracks.count + 1
                allTracks.append(TrackItem(
                    id: track.id.rawValue,
                    trackNumber: pos,
                    title: track.title,
                    artistName: track.artistName,
                    durationSeconds: Int(track.duration ?? 0),
                    isExplicit: track.contentRating == .explicit,
                    appleMusicUrl: track.url?.absoluteString ?? "https://music.apple.com/us/song/\(track.id.rawValue)",
                    previewUrl: track.previewAssets?.first?.url?.absoluteString
                ))
            }
        }

        let artUrl = detailed.artwork?.url(width: 600, height: 600)?.absoluteString ?? fallbackItem?.artworkUrl
        let appleUrl = detailed.url?.absoluteString ?? fallbackItem?.appleMusicUrl ?? "https://music.apple.com/us/playlist/\(playlistId)"

        func snapshotItem() -> CatalogItem {
            CatalogItem(
                id: playlistId,
                type: .playlist,
                title: detailed.name,
                artistName: detailed.curatorName ?? fallbackItem?.artistName ?? "My Library Playlist",
                artworkUrl: artUrl,
                trackCount: max(fallbackItem?.trackCount ?? 0, allTracks.count),
                appleMusicUrl: appleUrl,
                tracks: allTracks
            )
        }

        if var batch = detailed.tracks {
            appendTracks(batch)
            if batch.hasNextBatch {
                onProgress?(snapshotItem())
            }
            var pageCount = 0
            while batch.hasNextBatch && pageCount < 500 {
                try Task.checkCancellation()
                guard let nextBatch = try await batch.nextBatch() else { break }
                appendTracks(nextBatch)
                onProgress?(snapshotItem())
                batch = nextBatch
                pageCount += 1
            }
        }

        return snapshotItem()
    }
}
#else
@MainActor
public final class AppleMusicAuthService: ObservableObject {
    public static let shared = AppleMusicAuthService()
    public init() {}
    public var isAuthorized: Bool { false }
    public func requestAccess() async -> Bool { false }
    public func searchLibraryPlaylists(term: String) async -> [CatalogItem] { [] }
    public func fetchLibraryPlaylistDetails(
        playlistId: String,
        fallbackItem: CatalogItem? = nil,
        onProgress: (@MainActor @Sendable (CatalogItem) -> Void)? = nil
    ) async throws -> CatalogItem? { fallbackItem }
}
#endif
