import XCTest
@testable import PlaycastCore

final class ModelsAndMatcherTests: XCTestCase {
    func testRomMPaginatedDecodingAndMetadata() throws {
        let json = """
        {
          "items": [
            {
              "id": 42,
              "platform_id": 7,
              "platform_slug": "psx",
              "platform_name": "PlayStation",
              "name": "Final Fantasy VII",
              "fs_name": "Final Fantasy VII (USA) (Disc 1).chd",
              "fs_name_no_ext": "Final Fantasy VII (USA) (Disc 1)",
              "fs_size_bytes": 512000000,
              "summary": "A classic RPG.",
              "regions": ["USA"],
              "path_cover_small": "/assets/romm/resources/roms/7/42/cover/small.png",
              "metadatum": {
                "genres": ["Role-playing (RPG)"],
                "companies": ["Square"],
                "first_release_date": 854668800000,
                "average_rating": 91.5
              }
            }
          ],
          "total": 1,
          "limit": 60,
          "offset": 0
        }
        """.data(using: .utf8)!

        let page = try JSONDecoder().decode(RomMPage.self, from: json)
        XCTAssertEqual(page.total, 1)
        let rom = try XCTUnwrap(page.items.first)
        XCTAssertEqual(rom.playcastSystem, .psx)
        XCTAssertTrue(rom.supportsEmulatorJS)
        XCTAssertEqual(rom.metadatum?.releaseYear, 1997)
        let base = URL(string: "https://romm.gunaratne.com")!
        XCTAssertEqual(
            rom.coverURL(baseURL: base)?.absoluteString,
            "https://romm.gunaratne.com/assets/romm/resources/roms/7/42/cover/small.png"
        )
        XCTAssertEqual(rom.emulatorJSURL(baseURL: base).absoluteString, "https://romm.gunaratne.com/rom/42/ejs")
    }

    func testGameMatcherMatchesAcrossTagsAndRomanNumerals() {
        let games = [
            PlaycastGame(id: "a1", title: "Final Fantasy 7", system: .psx, discs: 3, file: "Final Fantasy VII"),
            PlaycastGame(id: "b2", title: "The Legend of Zelda: Twilight Princess", code: "RZDE01", system: .wii),
        ]
        let ff7 = RomMRom(
            id: 42, platformID: 7, platformSlug: "ps",
            name: "Final Fantasy VII", fsName: "Final Fantasy VII (USA) (Disc 1).chd"
        )
        XCTAssertEqual(GameMatcher.findPlaycastGame(for: ff7, in: games)?.id, "a1")

        let zelda = RomMRom(
            id: 99, platformID: 2, platformSlug: "wii",
            name: "Legend of Zelda: Twilight Princess, The"
        )
        XCTAssertEqual(GameMatcher.findPlaycastGame(for: zelda, in: games)?.id, "b2")

        let snes = RomMRom(id: 100, platformID: 3, platformSlug: "snes", name: "Chrono Trigger")
        XCTAssertNil(GameMatcher.findPlaycastGame(for: snes, in: games))
        XCTAssertTrue(snes.supportsEmulatorJS)
    }

    func testSectionGroupingIgnoresLeadingTheAndPutsHashLast() {
        let titles = ["007 Nightfire", "The Legend of Zelda", "Mario Kart Wii", "Ape Escape"]
        let grouped = GameMatcher.groupByLetter(titles) { $0 }
        XCTAssertEqual(grouped.map(\.letter), ["A", "L", "M", "#"])
    }

    func testSDPAndURLHelpers() {
        let sdp = "v=0\r\na=fmtp:111 minptime=10;useinbandfec=1\r\n"
        let stereo = SDPHelper.enableOpusStereo(in: sdp)
        XCTAssertTrue(stereo.contains("useinbandfec=1;stereo=1"))
        // Idempotent: does not duplicate stereo=1.
        XCTAssertEqual(SDPHelper.enableOpusStereo(in: stereo), stereo)

        let base = SDPHelper.normalizeBaseURL("playcast.gunaratne.com/")
        XCTAssertEqual(base?.absoluteString, "https://playcast.gunaratne.com")
        let ws = SDPHelper.webSocketURL(baseURL: base!, sessionID: "0123456789abcdef")
        XCTAssertEqual(ws?.absoluteString, "wss://playcast.gunaratne.com/ws?id=0123456789abcdef")

        let id = SDPHelper.makeSessionID()
        XCTAssertEqual(id.count, 32)

        XCTAssertTrue(SDPHelper.isCloudflareAccessRedirect(
            url: URL(string: "https://romm.gunaratne.com/api/platforms"),
            statusCode: 302,
            headers: ["Location": "https://twilight-haze-ee6a.cloudflareaccess.com/cdn-cgi/access/login/romm.gunaratne.com"]
        ))
    }
}
