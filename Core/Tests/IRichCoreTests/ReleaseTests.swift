import XCTest
@testable import IRichCore

final class ReleaseTests: XCTestCase {
    private func item(_ build: Int, early: Bool = false, draft: Bool = false, file: String = "iRich.ipa", owner: String = "HKL95/iRich") -> String {
        """
        {"tag_name":"build-\(build)","name":"iRich 0.1.\(build)","body":"- Change \(build)\\n","draft":\(draft),"prerelease":\(early),
         "html_url":"https://github.com/HKL95/iRich/releases/tag/build-\(build)",
         "assets":[{"name":"screenshots.zip","size":1,"browser_download_url":"https://github.com/HKL95/iRich/releases/download/build-\(build)/screenshots.zip"},
                   {"name":"\(file)","size":250,"browser_download_url":"https://github.com/\(owner)/releases/download/build-\(build)/iRich.ipa"}]}
        """
    }
    private func list(_ items: String...) throws -> [Release] { try Release.list(Data("[\(items.joined(separator: ","))]".utf8)) }

    func testReadsOnlyUsableReleases() throws {
        let found = try list(item(9), item(12), item(13, draft: true), item(14, file: "other.ipa"), item(15, owner: "someone/iRich"))
        XCTAssertEqual(found.map(\.build), [12, 9])
        XCTAssertEqual(found[0].title, "iRich 0.1.12")
        XCTAssertEqual(found[0].notes, "- Change 12")
        XCTAssertEqual(found[0].bytes, 250)
        XCTAssertThrowsError(try Release.list(Data(#"{"message":"API rate limit exceeded"}"#.utf8)))
    }

    func testFindsTheCopyWithTheWatchApp() throws {
        let base = "https://github.com/HKL95/iRich/releases/download/build-9/"
        let both = item(9).replacingOccurrences(of: #"{"name":"screenshots.zip""#, with: #"{"name":"iRich-with-watch.ipa","size":400,"browser_download_url":"\#(base)iRich-with-watch.ipa"},{"name":"screenshots.zip""#)
        let release = try list(both)[0]
        XCTAssertEqual(release.watchFile?.lastPathComponent, "iRich-with-watch.ipa")
        XCTAssertEqual(release.watchBytes, 400)
        XCTAssertEqual(release.installLink(.manual, withWatch: true), release.watchFile)
        XCTAssertEqual(release.installLink(.manual), release.file)
        XCTAssertNil(try list(item(9))[0].watchFile)
    }

    func testOffersTheNewestBuildWithEveryChange() throws {
        let all = try list(item(12, early: true), item(9), item(11), item(10, early: true))
        let update = try XCTUnwrap(AppUpdate(from: all, installed: 9, early: false))
        XCTAssertEqual(update.release.build, 11)
        XCTAssertEqual(update.changes.map(\.build), [11, 10])
        XCTAssertEqual(AppUpdate(from: all, installed: 9, early: true)?.release.build, 12)
        XCTAssertNil(AppUpdate(from: all, installed: 11, early: false))
        XCTAssertNil(AppUpdate(from: [], installed: 1, early: true))
    }

    func testSideStoreLinksCarryTheWholeAddress() throws {
        let release = try list(item(9))[0]
        for (link, action, url) in [(release.installLink(.sideStore), "install", release.file), (Installer.sideStore.sourceLink(), "source", Release.source)] {
            let parts = try XCTUnwrap(URLComponents(url: link, resolvingAgainstBaseURL: false))
            XCTAssertEqual(parts.scheme, "sidestore")
            XCTAssertEqual(parts.host, action)
            XCTAssertEqual(parts.queryItems, [URLQueryItem(name: "url", value: url.absoluteString)])
        }
    }

    /// The form BariStore's link maker writes and its links.py reads.
    func testBariStoreLinksRunItsCommandInAShell() throws {
        let release = try list(item(9))[0]
        XCTAssertEqual(release.installLink(.bariStore).absoluteString,
                       "ashell://baristore%20open%20ipa%20https%3A%2F%2Fgithub.com%2FHKL95%2FiRich%2Freleases%2Fdownload%2Fbuild-9%2FiRich.ipa")
        XCTAssertEqual(Installer.bariStore.sourceLink(shell: "ashellmini").absoluteString,
                       "ashellmini://baristore%20open%20sourceapp%20https%3A%2F%2Fgithub.com%2FHKL95%2FiRich%2Freleases%2Flatest%2Fdownload%2Fapps.json%20com.irich.app")
    }

    func testDetectsHowThisCopyWasInstalled() {
        func way(_ schemes: [String], groups: Bool = false, sideStore: Bool = false, aShell: Bool = false) -> Installer {
            Installer.detect(schemes: schemes, hasAppGroupList: groups, hasSideStore: sideStore, hasAShell: aShell).0
        }
        XCTAssertEqual(way(["irich", "sidestore-com.irich.app.TEAM"], groups: true, aShell: true), .sideStore)
        XCTAssertEqual(way(["irich"], groups: true, sideStore: true, aShell: true), .bariStore)
        XCTAssertEqual(way(["irich", "altstore-com.irich.app.TEAM"], groups: true, aShell: true), .manual)
        XCTAssertEqual(way(["irich"], sideStore: true, aShell: true), .sideStore)
        XCTAssertEqual(way(["irich"], aShell: true), .bariStore)
        XCTAssertEqual(way(["irich"]), .manual)
    }

    func testReadsWhenABuildWasPublished() throws {
        let json = item(9).replacingOccurrences(of: #""draft""#, with: #""published_at":"2026-12-29T09:00:00Z","draft""#)
        XCTAssertEqual(try list(json)[0].published, ISO8601DateFormatter().date(from: "2026-12-29T09:00:00Z"))
    }

    func testAManualDownloadIsTheFileItself() throws {
        let release = try list(item(9))[0]
        XCTAssertEqual(release.installLink(.manual), release.file)
    }

    func testRecognisesTheVPN() {
        XCTAssertTrue(Tunnel.matches(interface: "utun4", address: "10.7.0.0"))
        XCTAssertFalse(Tunnel.matches(interface: "en0", address: "10.7.0.5"))
        XCTAssertFalse(Tunnel.matches(interface: "utun2", address: "100.64.0.1"))
    }
}
