import IRichCore
import SwiftUI

extension Brand {
    var tint: Color { Color(red: Double(color >> 16 & 255) / 255, green: Double(color >> 8 & 255) / 255, blue: Double(color & 255) / 255) }
}

/// A bank's logo, or its short name on its colour until there is one.
struct BrandTile: View {
    var brand: Brand
    var size: CGFloat
    var isRound = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * (isRound ? 0.5 : 0.3))
        if let logo = Logos.shared.image(brand) {
            Image(uiImage: logo).resizable().scaledToFill()
                .frame(width: size, height: size)
                .clipShape(shape)
                .overlay { shape.strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5) }
        } else {
            let length = brand.short.count
            Text(verbatim: brand.short)
                .font(.system(size: size * (length == 1 ? 0.56 : length == 2 ? 0.46 : length == 3 ? 0.36 : 0.3), weight: .heavy, design: .rounded))
                .lineLimit(1).minimumScaleFactor(0.4)
                .padding(.horizontal, size * 0.08)
                .foregroundStyle(brand.isLight ? Color.black : Color.white)
                .frame(width: size, height: size)
                .background(brand.tint, in: shape)
        }
    }
}

/// The logos of the banks and wallets in use. They are fetched by themselves, and kept on this device only.
@MainActor @Observable
final class Logos {
    static let shared = Logos()
    private static let offKey = "logosOff", missingKey = "logosMissing"

    private var images: [String: UIImage] = [:]
    /// Brands without a logo, and when that was last found out.
    private var missing: [String: Date] { didSet { UserDefaults.standard.set(missing, forKey: Self.missingKey) } }
    private var loading: Set<String> = []
    var isOn: Bool { didSet { UserDefaults.standard.set(!isOn, forKey: Self.offKey) } }

    var isLoading: Bool { !loading.isEmpty }

    @ObservationIgnored private let folder: URL = {
        let url = Store.folder.appendingPathComponent("Logos", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    private init() {
        isOn = !UserDefaults.standard.bool(forKey: Self.offKey)
        missing = UserDefaults.standard.dictionary(forKey: Self.missingKey) as? [String: Date] ?? [:]
        for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
            if let image = UIImage(contentsOfFile: file.path) { images[file.deletingPathExtension().lastPathComponent] = image }
        }
    }

    func image(_ brand: Brand) -> UIImage? { isOn ? images[brand.id] : nil }
    func hasNone(_ brand: Brand) -> Bool { images[brand.id] == nil && missing[brand.id] != nil }

    /// Fetches the logos that aren't here yet, a few at a time. One that wasn't found is tried again after a week.
    func want(_ brands: [Brand]) async {
        guard isOn else { return }
        var waiting = Array(Set(brands)).filter { images[$0.id] == nil && !loading.contains($0.id) && (missing[$0.id].map { $0.timeIntervalSinceNow < -7 * 86400 } ?? true) }
        guard !waiting.isEmpty else { return }
        let ids = Set(waiting.map(\.id))
        loading.formUnion(ids)
        defer { loading.subtract(ids) }
        await withTaskGroup(of: (Brand, BankLogos.Answer).self) { group in
            for brand in waiting.prefix(4) { group.addTask { (brand, await BankLogos.fetch(brand)) } }
            waiting.removeFirst(min(4, waiting.count))
            for await (brand, answer) in group {
                if let data = answer.logo, let jpeg = IconPhotos.square(data), let image = UIImage(data: jpeg) {
                    try? jpeg.write(to: folder.appendingPathComponent("\(brand.id).jpg"), options: .atomic)
                    images[brand.id] = image
                    missing[brand.id] = nil
                } else if answer.isOnline { missing[brand.id] = Date() }
                if let next = waiting.popLast() { group.addTask { (next, await BankLogos.fetch(next)) } }
            }
        }
    }

    /// Forgets every logo, so they are all fetched again.
    func clear() {
        for id in images.keys { try? FileManager.default.removeItem(at: folder.appendingPathComponent("\(id).jpg")) }
        images = [:]
        missing = [:]
    }
}

/// Reads a bank's logo from its own website, or else its icon in the App Store. Only the bank's name is sent.
enum BankLogos {
    struct Answer: Sendable { var logo: Data?; var isOnline = false }

    static func fetch(_ brand: Brand) async -> Answer {
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 12
        let session = URLSession(configuration: settings)
        defer { session.finishTasksAndInvalidate() }
        var answer = Answer(), small: Data?
        if !brand.site.isEmpty, let page = URL(string: "https://\(brand.site)/") {
            var html = "", from = page
            if let (data, response) = try? await session.data(from: page) {
                answer.isOnline = true
                if data.count < 8_000_000 { html = String(decoding: data, as: UTF8.self) }
                from = response.url ?? page
            }
            for link in SiteIcon.links(in: html, page: from).prefix(5) {
                guard let data = await picture(link, session), let image = UIImage(data: data), image.size.width * image.scale >= 48 else { continue }
                // Anything smaller looks blurred, so it is only used when the App Store has nothing.
                if image.size.width * image.scale >= 120 { return Answer(logo: data, isOnline: true) }
                small = small ?? data
            }
        }
        if let search = SiteIcon.appSearch(brand), let (found, _) = try? await session.data(from: search) {
            answer.isOnline = true
            if let link = SiteIcon.appIcon(in: found, for: brand), let data = await picture(link, session) { small = data }
        }
        answer.logo = small
        return answer
    }

    private static func picture(_ link: URL, _ session: URLSession) async -> Data? {
        guard let (data, response) = try? await session.data(from: link), (response as? HTTPURLResponse)?.statusCode == 200, data.count < 4_000_000, UIImage(data: data) != nil else { return nil }
        return data
    }

    struct App: Identifiable, Sendable { var name: String; var icon: URL; var id: URL { icon } }

    /// Apps whose name fits what the user typed, from the App Store of their country.
    static func search(_ words: String) async -> [App] {
        let store = Locale.current.region?.identifier.lowercased() ?? "us"
        guard let url = SiteIcon.appSearch(words, in: store), let (data, _) = try? await URLSession.shared.data(from: url) else { return [] }
        return SiteIcon.apps(in: data).map { App(name: $0.name, icon: $0.icon) }
    }

    /// Keeps an app's icon as a picture of the user's own. Returns the icon to use.
    static func keep(_ app: App) async -> String? {
        guard let data = await picture(app.icon, URLSession.shared) else { return nil }
        return await IconPhotos.add(data)
    }
}
