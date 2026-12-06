import SwiftUI
import MusicLabCore

/// Discover — new music releases, with artist discovery as a secondary section.
///
/// The feed comes from Apple's curated weekly new-releases playlist, resolved
/// to album metadata via the anonymous amp-api client. Browsing talks straight
/// to Apple and works with the download backend offline; only tapping *import*
/// needs the server (the existing `AppState.submitImport` path handles that).
public struct DiscoverView: View {
    @EnvironmentObject private var appState: AppState

    private enum LoadPhase: Equatable {
        case idle
        case loading
        case loaded
        case empty
        case failed(String)
    }

    @State private var phase: LoadPhase = .idle
    @State private var releases: [CatalogItem] = []
    @State private var artistIds: [String] = []
    @State private var artists: [CatalogItem] = []
    @State private var nextOffset: Int? = nil

    @State private var isRefreshing = false
    @State private var isLoadingMore = false
    @State private var loadMoreError: String? = nil
    @State private var queuedItemIds: Set<String> = []

    private let pageSize = 50
    private let cache = DiscoverCache()

    public init() {}

    private var featured: CatalogItem? { releases.first }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    switch phase {
                    case .idle, .loading:
                        LoadingStateView(message: "finding this week's new releases...")
                            .frame(minHeight: 320)
                    case .failed(let message):
                        VStack(spacing: Spacing.md) {
                            EmptyStateView(
                                iconName: "sparkles",
                                title: "couldn't load new releases",
                                message: message,
                                actionTitle: "retry",
                                action: { Task { await load(force: true) } }
                            )
                        }
                        .frame(minHeight: 320)
                    case .empty:
                        EmptyStateView(
                            iconName: "music.note.slash",
                            title: "no new releases right now",
                            message: "apple's new music picks didn't return anything. pull to refresh or try again shortly."
                        )
                        .frame(minHeight: 320)
                    case .loaded:
                        loadedContent
                    }
                }
                .padding(.vertical)
            }
            .background(Theme.background)
            .navigationTitle("discover")
            .refreshable { await load(force: true) }
            .task {
                if phase == .idle { await load(force: false) }
            }
        }
    }

    @ViewBuilder
    private var loadedContent: some View {
        if let errorMessage = loadMoreError {
            ErrorBannerView(title: "notice", message: errorMessage)
                .padding(.horizontal)
        }

        if let featured {
            FeaturedReleaseCard(
                item: featured,
                isQueued: queuedItemIds.contains(featured.id),
                onImport: { queue(featured) }
            )
        }

        if !releases.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Text("new releases")
                    .font(.headline)
                    .foregroundStyle(Theme.textPrimary)
                    .padding(.horizontal)

                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: Spacing.md) {
                        ForEach(releases) { release in
                            NavigationLink(destination: ItemDetailView(item: release)) {
                                ReleaseCard(item: release)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal)
                }

                if nextOffset != nil {
                    loadMoreButton
                        .padding(.horizontal)
                } else {
                    Text("that's the latest from apple's new-music picks.")
                        .font(.caption)
                        .foregroundStyle(Theme.textTertiary)
                        .padding(.horizontal)
                }
            }
        }

        if !artists.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Text("artists this week")
                    .font(.headline)
                    .foregroundStyle(Theme.textPrimary)
                    .padding(.horizontal)

                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: Spacing.md) {
                        ForEach(artists) { artist in
                            NavigationLink(destination: ArtistDetailView(artistId: artist.id, artistName: artist.title)) {
                                ArtistCard(artist: artist)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal)
                }

                Text("artists behind this week's releases")
                    .font(.caption)
                    .foregroundStyle(Theme.textTertiary)
                    .padding(.horizontal)
            }
        }
    }

    private var loadMoreButton: some View {
        Button {
            Task { await loadMore() }
        } label: {
            HStack(spacing: Spacing.xs) {
                if isLoadingMore {
                    ProgressView().controlSize(.small).tint(.white)
                } else {
                    Image(systemName: "arrow.down.circle")
                }
                Text(isLoadingMore ? "loading..." : "load more releases")
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(Theme.accent, in: RoundedRectangle(cornerRadius: CornerRadius.md, style: .continuous))
            .shadow(color: Theme.accent.opacity(0.3), radius: 8, y: 3)
        }
        .disabled(isLoadingMore)
    }

    // MARK: - Actions

    private func queue(_ item: CatalogItem) {
        queuedItemIds.insert(item.id)
        appState.submitImport(item: item)
    }

    // MARK: - Loading

    @MainActor
    private func load(force: Bool) async {
        // Cache-first: a fresh snapshot renders instantly with zero network
        // requests. Pull-to-refresh (force == true) bypasses it.
        if !force, let snapshot = cache.loadFresh() {
            apply(releases: snapshot.releases, artists: snapshot.artists, nextOffset: snapshot.nextOffset)
            phase = releases.isEmpty ? .empty : .loaded
            return
        }

        if phase == .idle || force {
            phase = .loading
        }
        loadMoreError = nil
        do {
            let page = try await appState.musicClient.fetchNewReleasesPlaylistPage(limit: pageSize)
            guard !page.albumIds.isEmpty else {
                releases = []
                artists = []
                artistIds = []
                nextOffset = nil
                phase = .empty
                return
            }

            var collected: [CatalogItem] = []
            var collectedArtistIds: [String] = []
            var seenArtists = Set<String>()

            for chunk in page.albumIds.chunked(into: AppleMusicDiscover.maxLookupBatchSize) {
                let albumPage = try await appState.musicClient.fetchAlbums(ids: chunk)
                collected.append(contentsOf: albumPage.albums)
                for id in albumPage.artistIds where seenArtists.insert(id).inserted {
                    collectedArtistIds.append(id)
                }
            }

            let sorted = AppleMusicDiscover.sortedByRecency(collected)
            releases = sorted
            artistIds = collectedArtistIds
            nextOffset = page.nextOffset

            await loadArtists(for: Array(collectedArtistIds.prefix(AppleMusicDiscover.maxLookupBatchSize)))
            phase = releases.isEmpty ? .empty : .loaded
            cache.save(.init(releases: releases, artists: artists, nextOffset: nextOffset, savedAt: Date()))
        } catch {
            // Prefer stale cached content over an empty error screen when we
            // have something to show.
            if let stale = cache.load(), !stale.releases.isEmpty {
                apply(releases: stale.releases, artists: stale.artists, nextOffset: stale.nextOffset)
                phase = .loaded
                loadMoreError = "couldn't refresh — showing saved releases. \(error.localizedDescription)"
            } else if phase != .loaded {
                releases = []
                artists = []
                phase = .failed(error.localizedDescription)
            } else {
                loadMoreError = error.localizedDescription
            }
        }
    }

    @MainActor
    private func apply(releases: [CatalogItem], artists: [CatalogItem], nextOffset: Int?) {
        self.releases = releases
        self.artists = artists
        self.artistIds = artists.map(\.id)
        self.nextOffset = nextOffset
    }

    @MainActor
    private func loadMore() async {
        guard let offset = nextOffset, !isLoadingMore else { return }
        isLoadingMore = true
        loadMoreError = nil
        defer { isLoadingMore = false }
        do {
            let page = try await appState.musicClient.fetchNewReleasesPlaylistPage(limit: pageSize, offset: offset)
            nextOffset = page.nextOffset

            var collected: [CatalogItem] = []
            var collectedArtistIds: [String] = []
            var seenArtists = Set<String>()
            for chunk in page.albumIds.chunked(into: AppleMusicDiscover.maxLookupBatchSize) {
                let albumPage = try await appState.musicClient.fetchAlbums(ids: chunk)
                collected.append(contentsOf: albumPage.albums)
                for id in albumPage.artistIds where seenArtists.insert(id).inserted {
                    collectedArtistIds.append(id)
                }
            }

            // Append + re-sort, dropping anything already shown (the playlist
            // shouldn't repeat, but a defensive dedupe keeps the UI clean).
            let existing = Set(releases.map(\.id))
            let merged = releases + collected.filter { !existing.contains($0.id) }
            releases = AppleMusicDiscover.sortedByRecency(merged)

            let knownArtists = Set(artistIds)
            let newArtistIds = collectedArtistIds.filter { !knownArtists.contains($0) }
            if !newArtistIds.isEmpty {
                artistIds.append(contentsOf: newArtistIds)
                let newArtists = try await appState.musicClient.fetchArtists(
                    ids: Array(newArtistIds.prefix(AppleMusicDiscover.maxLookupBatchSize))
                )
                let existingArtistIds = Set(artists.map(\.id))
                artists.append(contentsOf: newArtists.filter { !existingArtistIds.contains($0.id) })
            }

            cache.save(.init(releases: releases, artists: artists, nextOffset: nextOffset, savedAt: Date()))
        } catch {
            loadMoreError = error.localizedDescription
        }
    }

    @MainActor
    private func loadArtists(for ids: [String]) async {
        guard !ids.isEmpty else {
            artists = []
            return
        }
        do {
            artists = try await appState.musicClient.fetchArtists(ids: ids)
        } catch {
            // Artist discovery is secondary: a failure here must never blank the
            // new-releases feed, so it degrades silently.
            artists = []
        }
    }
}

// MARK: - Cards

private struct FeaturedReleaseCard: View {
    let item: CatalogItem
    let isQueued: Bool
    let onImport: () -> Void

    var body: some View {
        NavigationLink(destination: ItemDetailView(item: item)) {
            VStack(alignment: .leading, spacing: Spacing.md) {
                ZStack(alignment: .bottomLeading) {
                    ReleaseArtwork(item: item, size: nil)
                        .frame(maxWidth: .infinity)
                        .frame(height: 220)
                        .clipped()

                    LinearGradient(
                        colors: [.clear, .black.opacity(0.65)],
                        startPoint: .center, endPoint: .bottom
                    )
                    .frame(height: 220)
                    .allowsHitTesting(false)

                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text("featured release")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white.opacity(0.9))
                            .padding(.horizontal, Spacing.sm)
                            .padding(.vertical, 3)
                            .background(.ultraThinMaterial, in: Capsule())

                        Text(item.title)
                            .font(.title3.weight(.bold))
                            .foregroundStyle(.white)
                            .lineLimit(2)

                        Text(item.artistName)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.white.opacity(0.9))
                            .lineLimit(1)
                    }
                    .padding(Spacing.md)
                }
                .clipShape(RoundedRectangle(cornerRadius: CornerRadius.lg, style: .continuous))

                HStack(spacing: Spacing.sm) {
                    ReleaseChips(item: item)

                    Spacer()
                }

                Button(action: onImport) {
                    HStack(spacing: Spacing.xs) {
                        Image(systemName: isQueued ? "checkmark.circle.fill" : "arrow.down.circle.fill")
                        Text(isQueued ? "queued" : "import to Navidrome")
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(
                        isQueued ? Theme.success : Theme.accent,
                        in: RoundedRectangle(cornerRadius: CornerRadius.md, style: .continuous)
                    )
                    .shadow(color: (isQueued ? Theme.success : Theme.accent).opacity(0.3), radius: 8, y: 3)
                }
                .buttonStyle(.plain)
                .disabled(isQueued)
            }
            .padding(Spacing.md)
            .cardSurface(cornerRadius: CornerRadius.lg)
        }
        .buttonStyle(.plain)
        .padding(.horizontal)
    }
}

private struct ReleaseCard: View {
    let item: CatalogItem

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            ReleaseArtwork(item: item, size: 150)
                .frame(width: 150, height: 150)
                .clipShape(RoundedRectangle(cornerRadius: CornerRadius.md, style: .continuous))
                .shadow(color: Color.black.opacity(0.12), radius: 6, y: 3)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                Text(item.artistName)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)

                if let label = ReleaseBadges.shortLabel(for: item) {
                    Text(label)
                        .font(.caption2)
                        .foregroundStyle(Theme.textTertiary)
                }
            }
            .frame(width: 150, alignment: .leading)
        }
    }
}

private struct ArtistCard: View {
    let artist: CatalogItem

    var body: some View {
        VStack(spacing: Spacing.xs) {
            Group {
                if let artworkUrl = artist.artworkUrl, let url = URL(string: artworkUrl) {
                    AsyncImage(url: url) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        artistPlaceholder
                    }
                } else {
                    artistPlaceholder
                }
            }
            .frame(width: 110, height: 110)
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(Theme.cardBorder, lineWidth: 0.5))

            Text(artist.title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .frame(width: 110)
        }
    }

    private var artistPlaceholder: some View {
        Circle()
            .fill(Theme.accentGradient)
            .overlay(Image(systemName: "person.crop.circle").font(.system(size: 34)).foregroundStyle(.white))
    }
}

// MARK: - Shared artwork & badges

private struct ReleaseArtwork: View {
    let item: CatalogItem
    let size: CGFloat?

    var body: some View {
        Group {
            if let artworkUrl = item.artworkUrl, let url = URL(string: artworkUrl) {
                AsyncImage(url: url) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    placeholder
                }
            } else {
                placeholder
            }
        }
    }

    private var placeholder: some View {
        Rectangle()
            .fill(Theme.accentGradient)
            .overlay(
                Image(systemName: item.type.iconName)
                    .font(.system(size: 34))
                    .foregroundStyle(.white)
            )
    }
}

private enum ReleaseBadges {
    static func kind(_ item: CatalogItem) -> String {
        if item.isSingle == true { return "single" }
        return "album"
    }

    static func shortLabel(for item: CatalogItem) -> String? {
        var parts: [String] = [kind(item)]
        if let year = item.releaseDate?.prefix(4) {
            parts.append(String(year))
        }
        return parts.joined(separator: " • ")
    }
}

/// The kind ("album"/"single") + full release date as small chips.
private struct ReleaseChips: View {
    let item: CatalogItem

    var body: some View {
        HStack(spacing: Spacing.xs) {
            Text(ReleaseBadges.kind(item))
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(Theme.accent)
                .padding(.horizontal, Spacing.sm)
                .padding(.vertical, 3)
                .tintedGlass(Theme.accent.opacity(0.15), in: Capsule())

            if let date = item.releaseDate {
                Text(date)
                    .font(.caption2)
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.horizontal, Spacing.sm)
                    .padding(.vertical, 3)
                    .tintedGlass(Theme.textTertiary.opacity(0.12), in: Capsule())
            }

            if let genre = item.genre {
                Text(genre)
                    .font(.caption2)
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
            }
        }
    }
}
