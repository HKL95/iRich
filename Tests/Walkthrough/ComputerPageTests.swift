import XCTest

/// Turns computer mode on and asks the server what a browser would, so the signs only an iPhone can draw are checked too.
@MainActor
final class ComputerPageTests: XCTestCase {
    private let server = "http://127.0.0.1:8080"

    func testBrowserGetsCardsAndIcons() async throws {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-AppleLanguages", "(en)", "-screen", "more"]
        app.launch()
        let row = app.buttons["Edit on a computer"].firstMatch
        for _ in 0..<4 where !row.exists || row.frame.maxY > app.frame.height - 110 { app.swipeUp(velocity: .slow) }
        row.tap()
        let shown = app.staticTexts.matching(NSPredicate(format: "label MATCHES '[0-9]{6}'")).firstMatch
        XCTAssertTrue(shown.waitForExistence(timeout: 15), "No code to sign in with")

        var login = URLRequest(url: URL(string: "\(server)/api/login")!)
        login.httpMethod = "POST"
        login.httpBody = Data("{\"code\":\"\(shown.label)\"}".utf8)
        let (loginReply, _) = try await URLSession.shared.data(for: login)
        let token = try XCTUnwrap(try JSONDecoder().decode([String: String].self, from: loginReply)["token"])
        func get(_ path: String) async throws -> (Data, Int) {
            var request = URLRequest(url: URL(string: server + path)!)
            request.setValue(token, forHTTPHeaderField: "X-iRich-Token")
            let (data, response) = try await URLSession.shared.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        }
        func keep(_ data: Data, _ name: String) {
            guard let folder = ProcessInfo.processInfo.environment["SHOTS"] else { return }
            try? data.write(to: URL(fileURLWithPath: folder).appending(path: name))
        }
        var icons = Set<String>()
        for page in ["records", "statistics", "accounts"] {
            let (data, status) = try await get("/api/cards?page=\(page)&unit=month")
            XCTAssertEqual(status, 200)
            let cards = try XCTUnwrap((try JSONSerialization.jsonObject(with: data) as? [String: Any])?["cards"] as? [[String: Any]])
            XCTAssertFalse(cards.isEmpty, "No cards on \(page)")
            icons.formUnion(cards.compactMap { $0["icon"] as? String })
            keep(data, "computer-\(page).json")
        }
        for icon in icons.sorted() {
            let (data, status) = try await get("/icon?k=\(token)&n=\(icon)")
            XCTAssertEqual(status, 200, icon)
            XCTAssertEqual(data.prefix(4), Data([0x89, 0x50, 0x4E, 0x47]), icon)
            keep(data, "computer-icon-\(icon).png")
        }
        let (_, refused) = try await get("/icon?k=wrong&n=star")
        XCTAssertEqual(refused, 401)
    }
}
