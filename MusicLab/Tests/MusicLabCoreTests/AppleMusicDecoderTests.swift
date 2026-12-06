import XCTest
import Foundation
@testable import MusicLabCore

final class AppleMusicDecoderTests: XCTestCase {
    let sampleSearchJson = """
    {
      "results": {
        "albums": {
          "href": "/v1/catalog/us/search?term=gnx&types=albums",
          "data": [
            {
              "id": "1781290351",
              "type": "albums",
              "href": "/v1/catalog/us/albums/1781290351",
              "attributes": {
                "name": "GNX",
                "artistName": "Kendrick Lamar",
                "albumName": "GNX",
                "releaseDate": "2024-11-22",
                "trackCount": 12,
                "genreNames": ["Hip-Hop/Rap"],
                "url": "https://music.apple.com/us/album/gnx/1781290351",
                "artwork": {
                  "width": 3000,
                  "height": 3000,
                  "url": "https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/31/5a/8f/315a8fb4-e503-455c-b172-e56c5e88e89f/24UM1IM41846.rgb.jpg/{w}x{h}bb.jpg"
                }
              },
              "relationships": {
                "tracks": {
                  "data": [
                    {
                      "id": "1781290352",
                      "type": "songs",
                      "attributes": {
                        "name": "wacced out murals",
                        "artistName": "Kendrick Lamar",
                        "trackNumber": 1,
                        "durationInMillis": 331000,
                        "contentRating": "explicit",
                        "previews": [
                          {
                            "url": "https://audio-ssl.itunes.apple.com/itunes-assets/AudioPreview126/v4/aa/bb/cc/track.m4a"
                          }
                        ]
                      }
                    }
                  ]
                }
              }
            }
          ]
        },
        "songs": {
          "data": [
            {
              "id": "1732646280",
              "type": "songs",
              "attributes": {
                "name": "360",
                "artistName": "Charli xcx",
                "albumName": "BRAT",
                "durationInMillis": 133000,
                "contentRating": "explicit",
                "url": "https://music.apple.com/us/album/360/1732646278?i=1732646280",
                "artwork": {
                  "url": "https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/21/d9/6a/21d96ad8-12c8-8988-cb9d-d6ee65bebb4a/5054197949313.jpg/{w}x{h}bb.jpg"
                },
                "previews": [
                  {
                    "url": "https://audio-ssl.itunes.apple.com/itunes-assets/AudioPreview211/v4/12/34/56/example.m4a"
                  }
                ]
              }
            }
          ]
        }
      }
    }
    """
    
    func testDecodeSearchResponse() throws {
        let data = sampleSearchJson.data(using: .utf8)!
        let client = AppleMusicClient()
        let items = try client.parseSearchResponse(data)
        
        XCTAssertEqual(items.count, 2)
        
        // Album verification
        let album = items.first { $0.type == .album }
        XCTAssertNotNil(album)
        XCTAssertEqual(album?.title, "GNX")
        XCTAssertEqual(album?.artistName, "Kendrick Lamar")
        XCTAssertEqual(album?.trackCount, 12)
        XCTAssertEqual(album?.tracks.count, 1)
        XCTAssertEqual(album?.tracks.first?.title, "wacced out murals")
        XCTAssertEqual(album?.tracks.first?.trackNumber, 1)
        XCTAssertEqual(album?.tracks.first?.isExplicit, true)
        XCTAssertEqual(album?.tracks.first?.formattedDuration, "5:31")
        XCTAssertEqual(
            album?.tracks.first?.previewUrl,
            "https://audio-ssl.itunes.apple.com/itunes-assets/AudioPreview126/v4/aa/bb/cc/track.m4a"
        )
        XCTAssertTrue(album?.artworkUrl?.contains("600x600bb.jpg") == true)
        
        // Song verification
        let song = items.first { $0.type == .song }
        XCTAssertNotNil(song)
        XCTAssertEqual(song?.title, "360")
        XCTAssertEqual(song?.artistName, "Charli xcx")
        XCTAssertEqual(song?.albumName, "BRAT")
        XCTAssertEqual(
            song?.previewUrl,
            "https://audio-ssl.itunes.apple.com/itunes-assets/AudioPreview211/v4/12/34/56/example.m4a"
        )
    }
    
    func testArtworkFormatting() {
        let artwork = AMArtwork(url: "https://example.com/art/{w}x{h}bb.{f}")
        let formatted = artwork.formattedUrl(width: 800, height: 800)
        XCTAssertEqual(formatted, "https://example.com/art/800x800bb.jpg")
    }

    func testDecodeSearchResponseWithAttributeLessRelationshipStubs() throws {
        // Apple's search payloads embed artist->albums relationship stubs that
        // omit `attributes`. Decoding must tolerate these instead of failing the
        // entire response (regression: previously threw a DecodingError).
        let json = """
        {
          "results": {
            "artists": {
              "data": [
                {
                  "id": "482586",
                  "type": "artists",
                  "attributes": { "name": "The Weeknd", "genreNames": ["Pop"] },
                  "relationships": {
                    "albums": {
                      "data": [
                        { "id": "1440871397", "type": "albums", "href": "/v1/catalog/us/albums/1440871397" }
                      ]
                    }
                  }
                }
              ]
            },
            "albums": {
              "data": [
                {
                  "id": "1440871397",
                  "type": "albums",
                  "attributes": { "name": "Starboy", "artistName": "The Weeknd", "trackCount": 18 }
                }
              ]
            }
          }
        }
        """
        let data = json.data(using: .utf8)!
        let client = AppleMusicClient()
        let items = try client.parseSearchResponse(data)

        XCTAssertEqual(items.count, 2)
        XCTAssertTrue(items.contains { $0.type == .artist && $0.title == "The Weeknd" })
        XCTAssertTrue(items.contains { $0.type == .album && $0.title == "Starboy" })
    }

    func testResolveAmpNextURLDefaults() {
        let relative = AppleMusicParsing.resolveAmpNextURL("/v1/catalog/us/playlists/pl.u-123/tracks?offset=100")
        XCTAssertEqual(relative?.host, "amp-api.music.apple.com")
        XCTAssertEqual(relative?.path, "/v1/catalog/us/playlists/pl.u-123/tracks")
        let query = URLComponents(url: relative!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(query.first(where: { $0.name == "offset" })?.value, "100")
        XCTAssertEqual(query.first(where: { $0.name == "limit" })?.value, "100")
        XCTAssertEqual(query.first(where: { $0.name == "l" })?.value, "en-US")

        let explicitLimit = AppleMusicParsing.resolveAmpNextURL("/v1/catalog/gb/playlists/pl.u-123/tracks?offset=50&limit=50&l=en-GB")
        let query2 = URLComponents(url: explicitLimit!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(query2.first(where: { $0.name == "limit" })?.value, "50")
        XCTAssertEqual(query2.first(where: { $0.name == "l" })?.value, "en-GB")
    }

    func testParsePaginatedPlaylistTrackCollection() throws {
        let json = """
        {
          "next": "/v1/catalog/us/playlists/pl.u-123/tracks?offset=200",
          "data": [
            {
              "id": "9001",
              "type": "songs",
              "attributes": {
                "name": "Track One Hundred One",
                "artistName": "Artist A",
                "trackNumber": 9,
                "durationInMillis": 195000,
                "url": "https://music.apple.com/us/album/a/1?i=9001",
                "previews": [
                  {
                    "url": "https://audio-ssl.itunes.apple.com/itunes-assets/AudioPreview115/v4/00/11/22/9001.m4a"
                  }
                ]
              }
            },
            {
              "id": "9002",
              "type": "songs",
              "attributes": {
                "name": "Track One Hundred Two",
                "artistName": "Artist B",
                "trackNumber": 2,
                "durationInMillis": 210000
              }
            }
          ]
        }
        """
        let page = try AppleMusicParsing.parseTrackCollection(
            json.data(using: .utf8)!,
            parentType: .playlist,
            parentId: "pl.u-123",
            storefront: "us",
            startIndex: 101
        )
        XCTAssertEqual(page.next, "/v1/catalog/us/playlists/pl.u-123/tracks?offset=200")
        XCTAssertEqual(page.tracks.count, 2)
        // Playlists use sequential playlist index rather than source album trackNumber.
        XCTAssertEqual(page.tracks[0].trackNumber, 101)
        XCTAssertEqual(page.tracks[0].appleMusicUrl, "https://music.apple.com/us/album/a/1?i=9001")
        XCTAssertEqual(
            page.tracks[0].previewUrl,
            "https://audio-ssl.itunes.apple.com/itunes-assets/AudioPreview115/v4/00/11/22/9001.m4a"
        )
        XCTAssertEqual(page.tracks[1].trackNumber, 102)
        XCTAssertEqual(page.tracks[1].appleMusicUrl, "https://music.apple.com/us/song/9002")
        XCTAssertNil(page.tracks[1].previewUrl)
    }
}
