import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import IRichCore

/// Asks the real sites, so it only runs when told to.
final class LiveLogosTests: XCTestCase {
    func testSites() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LIVE_LOGOS"] != nil)
        await withTaskGroup(of: String.self) { group in
            for brand in Brand.all where !brand.site.isEmpty { group.addTask { await Self.look(brand) } }
            for await line in group { print(line) }
        }
    }

    private static func look(_ brand: Brand) async -> String {
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 12
        let session = URLSession(configuration: settings), page = URL(string: "https://\(brand.site)/")!
        var html = "", from = page, status = "no answer"
        if let (data, response) = try? await session.data(from: page) {
            html = String(decoding: data, as: UTF8.self); from = response.url ?? page
            status = "\((response as? HTTPURLResponse)?.statusCode ?? 0)"
        }
        for link in SiteIcon.links(in: html, page: from).prefix(5) {
            guard let (data, response) = try? await session.data(from: link), (response as? HTTPURLResponse)?.statusCode == 200 else { continue }
            let head = [UInt8](data.prefix(24)), isPNG = head.starts(with: [0x89, 0x50, 0x4E, 0x47]) && head.count == 24
            if isPNG { let side = Int(head[18]) << 8 | Int(head[19]); if side >= 48 { return "LOGO ok \(brand.id) \(side) \(link.absoluteString.prefix(90))" } }
            else if head.starts(with: [0xFF, 0xD8]) || head.starts(with: [0, 0, 1, 0]) { return "LOGO maybe \(brand.id) \(link.absoluteString.prefix(90))" }
        }
        if let search = SiteIcon.appSearch(brand), let (answer, _) = try? await session.data(from: search) {
            if let link = SiteIcon.appIcon(in: answer, for: brand) { return "LOGO app \(brand.id) \(link.absoluteString.suffix(70))" }
            return "LOGO noapp \(brand.id) \(status) \(answer.count)"
        }
        return "LOGO none \(brand.id) page \(status)"
    }
}
