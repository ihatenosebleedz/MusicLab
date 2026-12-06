import XCTest
@testable import MusicLabCore

final class DeepLinkTests: XCTestCase {
    func testParseQueryParamURL() {
        let raw = "musiclab://import?url=https://music.apple.com/us/album/gnx/1781290351"
        guard let url = URL(string: raw), let link = MusicLabDeepLink.parse(url) else {
            XCTFail("Failed to parse deep link")
            return
        }
        XCTAssertEqual(link, .importURL("https://music.apple.com/us/album/gnx/1781290351"))
    }
    
    func testParseURLEncodedQueryParam() {
        let raw = "musiclab://import?url=https%3A%2F%2Fmusic.apple.com%2Fus%2Falbum%2Fgnx%2F1781290351%3Fi%3D1781290352"
        guard let url = URL(string: raw), let link = MusicLabDeepLink.parse(url) else {
            XCTFail("Failed to parse encoded deep link")
            return
        }
        XCTAssertEqual(link, .importURL("https://music.apple.com/us/album/gnx/1781290351?i=1781290352"))
    }
    
    func testParseDirectAppleMusicHost() {
        let raw = "musiclab://music.apple.com/us/album/gnx/1781290351"
        guard let url = URL(string: raw), let link = MusicLabDeepLink.parse(url) else {
            XCTFail("Failed to parse direct host deep link")
            return
        }
        XCTAssertEqual(link, .importURL("https://music.apple.com/us/album/gnx/1781290351"))
    }
    
    func testParseDirectHttpsInScheme() {
        let raw = "musiclab://https://music.apple.com/us/playlist/todays-hits/pl.f4d106fed2bd41149aaacabb233eb5eb"
        guard let url = URL(string: raw), let link = MusicLabDeepLink.parse(url) else {
            XCTFail("Failed to parse direct https scheme deep link")
            return
        }
        XCTAssertEqual(link, .importURL("https://music.apple.com/us/playlist/todays-hits/pl.f4d106fed2bd41149aaacabb233eb5eb"))
    }
    
    func testCleanExtractedURLWithFluffText() {
        let raw = "musiclab://import?url=Listen%20to%20this%20track:%20https://music.apple.com/us/song/luther/1781290352%20on%20Apple%20Music"
        guard let url = URL(string: raw), let link = MusicLabDeepLink.parse(url) else {
            XCTFail("Failed to parse deep link with text")
            return
        }
        XCTAssertEqual(link, .importURL("https://music.apple.com/us/song/luther/1781290352"))
    }
    
    func testRejectsNonMusicLabScheme() {
        let raw = "https://music.apple.com/us/album/gnx/1781290351"
        guard let url = URL(string: raw) else { return }
        XCTAssertNil(MusicLabDeepLink.parse(url))
    }
    
    func testRejectsEmptyQueryParam() {
        let raw = "musiclab://import?url="
        guard let url = URL(string: raw) else { return }
        XCTAssertNil(MusicLabDeepLink.parse(url))
    }

    func testParseSearchQuery() {
        let raw = "musiclab://search?term=bunii"
        guard let url = URL(string: raw), let link = MusicLabDeepLink.parse(url) else {
            XCTFail("Failed to parse search deep link")
            return
        }
        XCTAssertEqual(link, .search(term: "bunii"))
    }

    func testParseSearchPercentEncoded() {
        let raw = "musiclab://search?term=bunii%20band"
        guard let url = URL(string: raw), let link = MusicLabDeepLink.parse(url) else {
            XCTFail("Failed to parse encoded search deep link")
            return
        }
        XCTAssertEqual(link, .search(term: "bunii band"))
    }

    func testParseSearchWithSpacesAndPunctuation() {
        let raw = "musiclab://search?term=The%20Beatles%21"
        guard let url = URL(string: raw), let link = MusicLabDeepLink.parse(url) else {
            XCTFail("Failed to parse search deep link with punctuation")
            return
        }
        XCTAssertEqual(link, .search(term: "The Beatles!"))
    }

    func testParseSearchNonASCII() {
        let raw = "musiclab://search?term=%E5%8C%97%E4%BA%AC"
        guard let url = URL(string: raw), let link = MusicLabDeepLink.parse(url) else {
            XCTFail("Failed to parse search deep link with non-ASCII")
            return
        }
        XCTAssertEqual(link, .search(term: "北京"))
    }

    func testParseSearchMissingTerm() {
        let raw = "musiclab://search"
        guard let url = URL(string: raw) else { return }
        XCTAssertNil(MusicLabDeepLink.parse(url))
    }

    func testParseSearchEmptyTerm() {
        let raw = "musiclab://search?term="
        guard let url = URL(string: raw) else { return }
        XCTAssertNil(MusicLabDeepLink.parse(url))
    }

    func testParseSearchWhitespaceOnlyTerm() {
        let raw = "musiclab://search?term=%20%20"
        guard let url = URL(string: raw) else { return }
        XCTAssertNil(MusicLabDeepLink.parse(url))
    }

    func testSearchNotTreatedAsImport() {
        let raw = "musiclab://search?term=bunii"
        guard let url = URL(string: raw), let link = MusicLabDeepLink.parse(url) else {
            XCTFail("Failed to parse search deep link")
            return
        }
        if case .importURL = link {
            XCTFail("Search URL must not be treated as import")
        }
        XCTAssertEqual(link, .search(term: "bunii"))
    }

    func testSearchHostWithOnlyURLParamIsNotImport() {
        let raw = "musiclab://search?url=https%3A%2F%2Fmusic.apple.com%2Fus%2Falbum%2Fgnx%2F1781290351"
        guard let url = URL(string: raw) else { return }
        XCTAssertNil(MusicLabDeepLink.parse(url))
    }

    func testSearchWinsOverURLParamOnSearchHost() {
        let raw = "musiclab://search?term=bunii&url=https%3A%2F%2Fmusic.apple.com%2Fus%2Falbum%2Fgnx%2F1781290351"
        guard let url = URL(string: raw), let link = MusicLabDeepLink.parse(url) else {
            XCTFail("Failed to parse search deep link")
            return
        }
        XCTAssertEqual(link, .search(term: "bunii"))
    }

    func testImportHostWithOnlyTermIsNotSearch() {
        let raw = "musiclab://import?term=bunii"
        guard let url = URL(string: raw) else { return }
        XCTAssertNil(MusicLabDeepLink.parse(url))
    }

    func testExistingImportLinksStillParse() {
        let cases = [
            "musiclab://import?url=https%3A%2F%2Fmusic.apple.com%2Fus%2Falbum%2Fgnx%2F1781290351",
            "musiclab://open?url=https://music.apple.com/us/album/gnx/1781290351",
            "musiclab://https://music.apple.com/us/album/gnx/1781290351",
            "musiclab://music.apple.com/us/album/gnx/1781290351",
            "musiclab://import/https://music.apple.com/us/album/gnx/1781290351"
        ]
        for raw in cases {
            guard let url = URL(string: raw), let link = MusicLabDeepLink.parse(url) else {
                XCTFail("Failed to parse import link: \(raw)")
                continue
            }
            if case .importURL = link {
                // ok
            } else {
                XCTFail("Expected import for: \(raw)")
            }
        }
    }
}
