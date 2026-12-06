import XCTest
import Foundation
@testable import MusicLabCore

final class AppleMusicDiscoverTests: XCTestCase {
    
    // MARK: - Playlist tracks parsing
    
    private let samplePlaylistTracksJson = """
    {
      "next": "/v1/catalog/us/playlists/pl.abc/tracks?l=en-US&offset=3",
      "data": [
        {
          "id": "6785585772",
          "type": "songs",
          "attributes": {
            "name": "RED 99",
            "artistName": "Ciarán",
            "albumName": "Róisín",
            "url": "https://music.apple.com/us/album/red-99/6785585761?i=6785585772",
            "trackNumber": 11
          }
        },
        {
          "id": "6822390426",
          "type": "songs",
          "attributes": {
            "name": "expectations",
            "artistName": "Olivia Rodrigo & Chappell Roan",
            "albumName": "expectations - Single",
            "url": "https://music.apple.com/us/album/expectations/6822390423?i=6822390426"
          }
        },
        {
          "id": "6823385920",
          "type": "songs",
          "attributes": {
            "name": "Shroom Clouds",
            "artistName": "A$AP Rocky",
            "url": "https://music.apple.com/us/album/other-slug/6822390423?i=6823385914"
          }
        },
        {
          "id": "no-url",
          "type": "songs",
          "attributes": { "name": "orphan" }
        }
      ]
    }
    """
    
    func testPlaylistTracksPageExtractsDistinctAlbumIdsInOrder() throws {
        let page = try AppleMusicDiscover.parsePlaylistTracksPage(Data(samplePlaylistTracksJson.utf8))
        XCTAssertEqual(page.albumIds, ["6785585761", "6822390423"], "second slug of the same album dedupes")
        XCTAssertEqual(page.nextOffset, 3)
    }
    
    func testPlaylistTracksPageWithoutNextHasNilOffset() throws {
        let json = """
        { "next": null, "data": [
            {"id": "1", "type": "songs", "attributes": {"name": "a", "url": "https://music.apple.com/us/album/x/111?i=112"}}
        ]}
        """
        let page = try AppleMusicDiscover.parsePlaylistTracksPage(Data(json.utf8))
        XCTAssertEqual(page.albumIds, ["111"])
        XCTAssertNil(page.nextOffset)
    }
    
    func testPlaylistTracksPageMalformedDataThrows() {
        XCTAssertThrowsError(try AppleMusicDiscover.parsePlaylistTracksPage(Data("not json".utf8)))
    }
    
    // MARK: - Album id extraction
    
    func testAlbumIdFromTrackUrls() {
        XCTAssertEqual(
            AppleMusicDiscover.albumId(fromTrackUrl: "https://music.apple.com/us/album/expectations/6822390423?i=6822390426"),
            "6822390423",
            "song link inside an album resolves to the album id"
        )
        XCTAssertEqual(
            AppleMusicDiscover.albumId(fromTrackUrl: "https://music.apple.com/us/album/6822390423"),
            "6822390423",
            "slugless album url resolves"
        )
        XCTAssertEqual(
            AppleMusicDiscover.albumId(fromTrackUrl: "https://music.apple.com/gb/album/gnx/1781290351?i=1781290352"),
            "1781290351",
            "non-us storefront resolves"
        )
        XCTAssertNil(AppleMusicDiscover.albumId(fromTrackUrl: "https://music.apple.com/us/artist/olivia-rodrigo/979458609"))
        XCTAssertNil(AppleMusicDiscover.albumId(fromTrackUrl: "https://example.com/us/album/slug/123"))
        XCTAssertNil(AppleMusicDiscover.albumId(fromTrackUrl: "garbage"))
    }
    
    // MARK: - Batch album parsing
    
    private let sampleAlbumsJson = """
    {
      "data": [
        {
          "id": "6822390423",
          "type": "albums",
          "attributes": {
            "name": "expectations - Single",
            "artistName": "Olivia Rodrigo & Chappell Roan",
            "releaseDate": "2026-10-16",
            "trackCount": 2,
            "genreNames": ["Pop"],
            "isSingle": true,
            "url": "https://music.apple.com/us/album/expectations-single/6822390423",
            "artwork": {
              "width": 3000,
              "height": 3000,
              "url": "https://is1-ssl.mzstatic.com/image/thumb/Music221/x/y/z/art.jpg/{w}x{h}bb.jpg"
            }
          },
          "relationships": {
            "artists": {
              "href": "/v1/catalog/us/albums/6822390423/artists?l=en-US",
              "data": [
                { "id": "979458609", "type": "artists" },
                { "id": "1264818718", "type": "artists" }
              ]
            }
          }
        },
        {
          "id": "999000111",
          "type": "albums",
          "attributes": {
            "name": "Upcoming",
            "artistName": "Someone",
            "releaseDate": "2026-12-01",
            "isPrerelease": true,
            "url": "https://music.apple.com/us/album/upcoming/999000111"
          }
        },
        {
          "id": "555666777",
          "type": "albums",
          "attributes": {
            "name": "Old Record",
            "artistName": "Someone Else",
            "releaseDate": "2025",
            "url": "https://music.apple.com/us/album/old-record/555666777"
          },
          "relationships": {
            "artists": {
              "data": [{ "id": "979458609", "type": "artists" }]
            }
          }
        },
        {
          "id": "stub-only",
          "type": "albums"
        }
      ]
    }
    """
    
    func testParseDiscoverAlbumsMapsItemsAndDropsPrereleasesAndStubs() throws {
        let page = try AppleMusicDiscover.parseDiscoverAlbums(Data(sampleAlbumsJson.utf8))
        XCTAssertEqual(page.albums.map(\.id), ["6822390423", "555666777"], "pre-add and attribute-less stubs are dropped")
        
        let single = page.albums[0]
        XCTAssertEqual(single.title, "expectations - Single")
        XCTAssertEqual(single.artistName, "Olivia Rodrigo & Chappell Roan")
        XCTAssertEqual(single.releaseDate, "2026-10-16")
        XCTAssertEqual(single.trackCount, 2)
        XCTAssertEqual(single.genre, "Pop")
        XCTAssertEqual(single.isSingle, true)
        XCTAssertEqual(single.appleMusicUrl, "https://music.apple.com/us/album/expectations-single/6822390423")
        XCTAssertEqual(single.artworkUrl, "https://is1-ssl.mzstatic.com/image/thumb/Music221/x/y/z/art.jpg/600x600bb.jpg")
        
        let old = page.albums[1]
        XCTAssertEqual(old.releaseDate, "2025")
        XCTAssertNil(old.artworkUrl, "missing artwork degrades to nil, not a crash")
        XCTAssertNil(old.isSingle)
        XCTAssertEqual(old.trackCount, 0, "no trackCount and no inline tracks converts to 0 (existing converter behavior)")
    }
    
    func testParseDiscoverAlbumsCollectsDistinctArtistIdsInOrder() throws {
        let page = try AppleMusicDiscover.parseDiscoverAlbums(Data(sampleAlbumsJson.utf8))
        XCTAssertEqual(page.artistIds, ["979458609", "1264818718"], "deduped across albums, appearance order kept")
    }
    
    func testOrderAlbumsMatchesRequestOrderAndAppendsExtras() {
        let a = CatalogItem(id: "a", type: .album, title: "A", artistName: "x", appleMusicUrl: "u")
        let b = CatalogItem(id: "b", type: .album, title: "B", artistName: "x", appleMusicUrl: "u")
        let c = CatalogItem(id: "c", type: .album, title: "C", artistName: "x", appleMusicUrl: "u")
        let shuffled = [c, a, b]
        XCTAssertEqual(
            AppleMusicDiscover.orderAlbums(shuffled, toMatch: ["b", "a"]).map(\.id),
            ["b", "a", "c"]
        )
        XCTAssertEqual(AppleMusicDiscover.orderAlbums([b], toMatch: []).map(\.id), ["b"])
    }
    
    // MARK: - Batch artist parsing
    
    func testParseDiscoverArtists() throws {
        let json = """
        {
          "data": [
            {
              "id": "979458609",
              "type": "artists",
              "attributes": {
                "name": "Olivia Rodrigo",
                "genreNames": ["Pop"],
                "url": "https://music.apple.com/us/artist/olivia-rodrigo/979458609",
                "artwork": {
                  "url": "https://is1-ssl.mzstatic.com/image/thumb/AMC/x/{w}x{h}bb.jpg"
                }
              }
            },
            { "id": "stub", "type": "artists" }
          ]
        }
        """
        let artists = try AppleMusicDiscover.parseDiscoverArtists(Data(json.utf8))
        XCTAssertEqual(artists.count, 1, "stub resources without attributes are skipped")
        let olivia = artists[0]
        XCTAssertEqual(olivia.type, .artist)
        XCTAssertEqual(olivia.title, "Olivia Rodrigo")
        XCTAssertEqual(olivia.artistName, "Olivia Rodrigo")
        XCTAssertEqual(olivia.genre, "Pop")
        XCTAssertEqual(olivia.artworkUrl, "https://is1-ssl.mzstatic.com/image/thumb/AMC/x/400x400bb.jpg")
        XCTAssertEqual(olivia.appleMusicUrl, "https://music.apple.com/us/artist/olivia-rodrigo/979458609")
    }
    
    func testParseDiscoverArtistsFallsBackToGeneratedUrl() throws {
        let json = """
        { "data": [ { "id": "123", "type": "artists", "attributes": { "name": "No URL" } } ] }
        """
        let artists = try AppleMusicDiscover.parseDiscoverArtists(Data(json.utf8))
        XCTAssertEqual(artists.first?.appleMusicUrl, "https://music.apple.com/us/artist/123")
        XCTAssertNil(artists.first?.artworkUrl)
    }
    
    // MARK: - Release dates
    
    func testParseReleaseDateAcceptsApplePrecisions() {
        XCTAssertEqual(
            AppleMusicDiscover.parseReleaseDate("2026-10-16"),
            AppleMusicDiscover.ReleaseDateComponents(year: 2026, month: 10, day: 16, precision: 3)
        )
        XCTAssertEqual(
            AppleMusicDiscover.parseReleaseDate("2026-10"),
            AppleMusicDiscover.ReleaseDateComponents(year: 2026, month: 10, day: 1, precision: 2)
        )
        XCTAssertEqual(
            AppleMusicDiscover.parseReleaseDate("2026"),
            AppleMusicDiscover.ReleaseDateComponents(year: 2026, month: 1, day: 1, precision: 1)
        )
    }
    
    func testParseReleaseDateRejectsInvalidValues() {
        XCTAssertNil(AppleMusicDiscover.parseReleaseDate(nil))
        XCTAssertNil(AppleMusicDiscover.parseReleaseDate(""))
        XCTAssertNil(AppleMusicDiscover.parseReleaseDate("garbage"))
        XCTAssertNil(AppleMusicDiscover.parseReleaseDate("2026-13-01"), "month out of range")
        XCTAssertNil(AppleMusicDiscover.parseReleaseDate("2026-10-32"), "day out of range")
        XCTAssertNil(AppleMusicDiscover.parseReleaseDate("26-10-16"), "two-digit year rejected")
        XCTAssertNil(AppleMusicDiscover.parseReleaseDate("2026-1-5"), "non-padded parts rejected")
    }
    
    // MARK: - Recency sorting
    
    private func item(_ id: String, date: String?) -> CatalogItem {
        CatalogItem(id: id, type: .album, title: id, artistName: "x", releaseDate: date, appleMusicUrl: "u")
    }
    
    func testSortedByRecencyPutsNewestFirstAndUndatedLast() {
        let input = [
            item("dated-oct16", date: "2026-10-16"),
            item("dated-year", date: "2026"),
            item("undated", date: nil),
            item("dated-oct", date: "2026-10"),
            item("dated-oct16-again", date: "2026-10-16"),
            item("invalid-date", date: "not-a-date")
        ]
        let sorted = AppleMusicDiscover.sortedByRecency(input).map(\.id)
        XCTAssertEqual(
            sorted,
            ["dated-oct16", "dated-oct16-again", "dated-oct", "dated-year", "undated", "invalid-date"],
            "equal dates keep input order; undated/invalid sink to the end"
        )
    }
    
    func testSortedByRecencyOnEmptyList() {
        XCTAssertTrue(AppleMusicDiscover.sortedByRecency([]).isEmpty)
    }
    
    // MARK: - Backward-compatible decoding
    
    func testCatalogItemDecodesWithoutIsSingleKey() throws {
        let json = """
        {
          "id": "1781290351",
          "type": "album",
          "title": "GNX",
          "artistName": "Kendrick Lamar",
          "trackCount": 12,
          "appleMusicUrl": "https://music.apple.com/us/album/gnx/1781290351",
          "tracks": []
        }
        """
        let item = try JSONDecoder().decode(CatalogItem.self, from: Data(json.utf8))
        XCTAssertEqual(item.title, "GNX")
        XCTAssertNil(item.isSingle, "payloads without the new key decode to nil")
    }
}
