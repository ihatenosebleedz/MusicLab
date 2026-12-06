import XCTest
import Foundation
@testable import MusicLabCore

final class DiscoverCacheTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiscoverCacheTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func snapshot(date: Date) -> DiscoverCache.Snapshot {
        let item = CatalogItem(
            id: "1",
            type: .album,
            title: "expectations",
            artistName: "Olivia Rodrigo",
            releaseDate: "2026-10-16",
            appleMusicUrl: "https://music.apple.com/us/album/expectations/6822390423"
        )
        let artist = CatalogItem(id: "9", type: .artist, title: "Olivia Rodrigo", artistName: "Olivia Rodrigo", appleMusicUrl: "u")
        return DiscoverCache.Snapshot(releases: [item], artists: [artist], nextOffset: 50, savedAt: date)
    }

    func testSaveThenLoadRoundTrips() {
        let cache = DiscoverCache(ttl: 3600, directory: directory)
        let saved = snapshot(date: Date())
        cache.save(saved)

        let loaded = cache.load()
        XCTAssertEqual(loaded, saved)
    }

    func testLoadReturnsNilWhenEmpty() {
        let cache = DiscoverCache(ttl: 3600, directory: directory)
        XCTAssertNil(cache.load())
        XCTAssertNil(cache.loadFresh())
    }

    func testLoadFreshHonorsTTL() {
        let now = Date()
        let cache = DiscoverCache(ttl: 60, directory: directory)
        cache.save(snapshot(date: now.addingTimeInterval(-30)))
        XCTAssertNotNil(cache.loadFresh(now: now), "30s old snapshot is fresh within a 60s TTL")

        cache.save(snapshot(date: now.addingTimeInterval(-120)))
        XCTAssertNil(cache.loadFresh(now: now), "120s old snapshot is stale within a 60s TTL")
        XCTAssertNotNil(cache.load(), "stale snapshot is still loadable for the fallback path")
    }

    func testClearRemovesSnapshot() {
        let cache = DiscoverCache(ttl: 3600, directory: directory)
        cache.save(snapshot(date: Date()))
        cache.clear()
        XCTAssertNil(cache.load())
    }
}
