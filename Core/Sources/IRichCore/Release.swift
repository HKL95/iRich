import Foundation

/// A build of iRich published on GitHub.
public struct Release: Hashable, Sendable, Identifiable {
    /// The number after "build-" in its tag, which is also the build number inside the IPA.
    public var build: Int
    public var title: String
    public var notes: String
    /// False when a build is published although an automatic test of the app failed.
    public var isStable: Bool
    public var page: URL
    public var file: URL
    public var bytes: Int64
    public var id: Int { build }

    public static let repository = URL(string: "https://github.com/HKL95/iRich")!
    public static let feed = URL(string: "https://api.github.com/repos/HKL95/iRich/releases?per_page=50")!
    /// Lists the newest stable build in the form SideStore reads, so that SideStore can show updates by itself.
    public static let source = URL(string: "https://github.com/HKL95/iRich/releases/latest/download/apps.json")!

    /// Reads GitHub's list of releases, newest build first. Only files in iRich's own repository are accepted.
    public static func list(_ data: Data) throws -> [Release] {
        try JSONDecoder().decode([Found].self, from: data).compactMap(Release.init).sorted { $0.build > $1.build }
    }

    private init?(_ found: Found) {
        func isOwn(_ url: URL) -> Bool {
            url.scheme == "https" && url.host == "github.com" && url.path.lowercased().hasPrefix("/hkl95/irich/releases/")
        }
        guard !found.draft, found.tag_name.hasPrefix("build-"), let build = Int(found.tag_name.dropFirst(6)),
              let ipa = found.assets.first(where: { $0.name == "iRich.ipa" }),
              isOwn(found.html_url), isOwn(ipa.browser_download_url) else { return nil }
        self.build = build
        title = found.name ?? found.tag_name
        notes = (found.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        isStable = !found.prerelease
        page = found.html_url
        file = ipa.browser_download_url
        bytes = ipa.size
    }

    private struct Found: Decodable {
        struct Asset: Decodable { let name: String; let size: Int64; let browser_download_url: URL }
        let tag_name: String
        let name: String?
        let body: String?
        let html_url: URL
        let draft: Bool
        let prerelease: Bool
        let assets: [Asset]
    }

    /// SideStore downloads the IPA behind this link and asks before it installs it.
    public var installLink: URL { Self.sideStore("install", file) }
    public static var sourceLink: URL { sideStore("source", source) }

    private static func sideStore(_ action: String, _ url: URL) -> URL {
        URL(string: "sidestore://\(action)?url=\(url.absoluteString.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!)")!
    }
}

/// The newest build to offer, with every build since the installed one so that no change goes unmentioned.
public struct AppUpdate: Hashable, Sendable {
    public var release: Release
    public var changes: [Release]

    public init?(from releases: [Release], installed: Int, early: Bool) {
        guard let next = releases.filter({ $0.isStable || early }).max(by: { $0.build < $1.build }), next.build > installed else { return nil }
        release = next
        changes = releases.filter { $0.build > installed && $0.build <= next.build }.sorted { $0.build > $1.build }
    }
}

public enum Tunnel {
    /// SideStore reaches the iPhone through a VPN on the iPhone itself, such as LocalDevVPN, whose addresses start with 10.7.
    public static func matches(interface: String, address: String) -> Bool {
        interface.lowercased().hasPrefix("utun") && address.hasPrefix("10.7.")
    }
}
