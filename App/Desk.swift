import IRichCore
import Network
import SwiftUI

/// Serves the computer page on the local network while computer mode is on and iRich is on screen.
@MainActor @Observable
final class DeskServer {
    static let shared = DeskServer(store: .shared)
    /// What the user chose. It stays on while they use other screens.
    private(set) var isOn = false
    private(set) var address: String?
    private(set) var problem: String?
    private(set) var code = ""
    @ObservationIgnored private var desk = WebDesk()
    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private let store: Store
    /// Reading full-size requests from many places at once would use up memory.
    @ObservationIgnored private var open = 0

    init(store: Store) { self.store = store }

    func turn(on: Bool) {
        isOn = on
        UIApplication.shared.isIdleTimerDisabled = on
        if on { start() } else { stop() }
    }

    /// iOS closes the connection in the background, so open it again on return with the same code.
    func follow(_ phase: ScenePhase) {
        guard isOn else { return }
        if phase == .background { stop() }
        if phase == .active, listener == nil { start(keepingCode: true) }
    }

    func start(keepingCode: Bool = false) {
        stop()
        if keepingCode { return listen() }
        desk = WebDesk()
        code = desk.code
        listen()
    }

    private func listen() {
        problem = nil
        do {
            let listener = try NWListener(using: .tcp, on: 8080)
            listener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    switch state {
                    case .ready: self?.address = Self.wifiAddress().map { "http://\($0):8080" }
                    case .failed(let error): self?.problem = error.localizedDescription
                    default: break
                    }
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                Task { @MainActor in self?.accept(connection) }
            }
            listener.start(queue: .main)
            self.listener = listener
        } catch { problem = error.localizedDescription }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        address = nil
    }

    private func accept(_ connection: NWConnection) {
        guard listener != nil, open < 12 else { return connection.cancel() }
        open += 1
        connection.start(queue: .main)
        read(connection, Data())
        // Don't let a silent visitor hold a place.
        Task {
            try? await Task.sleep(for: .seconds(20))
            connection.cancel()
        }
    }

    private func finish(_ connection: NWConnection) {
        open -= 1
        connection.cancel()
    }

    private func read(_ connection: NWConnection, _ sofar: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isDone, error in
            Task { @MainActor in
                guard let self else { return connection.cancel() }
                let all = sofar + (data ?? Data())
                switch HTTPRequest.parse(all) {
                case .ready(let request): self.answer(request, connection)
                case .incomplete where !isDone && error == nil: self.read(connection, all)
                default: self.finish(connection)
                }
            }
        }
    }

    private func answer(_ request: HTTPRequest, _ connection: NWConnection) {
        let reply: Data
        if request.method == "GET", request.path == "/icon" {
            reply = desk.knows(request.query["k"]) ? DeskPictures.png(request.query["n"] ?? "").map(WebDesk.picture) ?? WebDesk.message(404, "Not found")
                : WebDesk.message(401, "Enter the code shown on your iPhone.")
        } else {
            var copy = store.db
            if request.path == "/api/data" || request.path == "/api/cards" { desk.look = look() }
            reply = desk.respond(to: request, db: &copy)
            if request.method == "POST", request.path != "/api/login" { store.change { $0 = copy } }
        }
        connection.send(content: reply, completion: .contentProcessed { [weak self] _ in
            Task { @MainActor in if let self { self.finish(connection) } else { connection.cancel() } }
        })
    }

    /// The accent colour and the cards of each page, as they are on this iPhone now.
    private func look() -> WebLook {
        var look = WebLook()
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        let accent = UIColor(Layout.shared.accentColor).resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
        if accent.getRed(&red, green: &green, blue: &blue, alpha: &alpha) {
            func part(_ value: CGFloat) -> Int { Int((min(max(value, 0), 1) * 255).rounded()) }
            look.accent = String(format: "#%02x%02x%02x", part(red), part(green), part(blue))
        }
        func specs(_ board: CardBoard) -> [WebCardSpec] {
            board.shown.compactMap { card in
                CardCatalog.kind(card.kind).map { kind in
                    let sign = CardLook.of(kind)
                    return WebCardSpec(kind: card.kind, size: card.isLine ? CardSize.slim.rawValue : card.size.rawValue,
                                       name: card.name.isEmpty ? kind.usualName?(card, store.db) ?? "" : card.name,
                                       options: card.options, icon: sign.icon, color: sign.color, hero: kind.isHero(card))
                }
            }
        }
        look.records = specs(.records)
        look.statistics = specs(.statistics)
        look.accounts = specs(.accounts)
        return look
    }

    private nonisolated static func wifiAddress() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return nil }
        defer { freeifaddrs(list) }
        var found: String?
        var next = list
        while let item = next {
            next = item.pointee.ifa_next
            let name = String(cString: item.pointee.ifa_name)
            // en0 is Wi-Fi. A bridge is there when this iPhone shares its own hotspot.
            guard let address = item.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET), name == "en0" || (name.hasPrefix("bridge") && found == nil) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 { found = String(cString: host) }
            if name == "en0", found != nil { break }
        }
        return found
    }
}

/// The signs the computer page shows, drawn here because only the iPhone has them.
@MainActor
enum DeskPictures {
    private static var known: [String: Data] = [:]

    /// A symbol comes back as a shape for the page to colour. Banks and photos come in their own colours.
    static func png(_ name: String) -> Data? {
        if let data = known[name] { return data }
        guard name.count <= 100 else { return nil }
        let data: Data?
        if let brand = name.iconBrand {
            let renderer = ImageRenderer(content: BrandTile(brand: brand, size: 36))
            renderer.scale = 3
            data = renderer.uiImage?.pngData()
        } else if let photo = name.iconPhoto {
            data = Thumbnails.image(photo)?.pngData()
        } else {
            let style = UIImage.SymbolConfiguration(pointSize: 64, weight: .semibold)
            data = (UIImage(systemName: name + ".fill", withConfiguration: style) ?? UIImage(systemName: name, withConfiguration: style)).map { symbol in
                let side: CGFloat = 96, scale = min(1, side / max(symbol.size.width, symbol.size.height))
                let size = CGSize(width: symbol.size.width * scale, height: symbol.size.height * scale)
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).pngData { _ in
                    symbol.withTintColor(.black, renderingMode: .alwaysOriginal).draw(in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
                }
            }
        }
        // A bank's logo can still arrive, so its drawing is made again next time.
        if name.iconBrand == nil, known.count < 500 { known[name] = data }
        return data
    }
}

struct DeskView: View {
    private var server: DeskServer { .shared }

    var body: some View {
        List { Group {
            Section {
                Toggle("Computer mode", isOn: Binding(get: { server.isOn }, set: { server.turn(on: $0) }))
            } footer: { Text("Your pages, cards and records in a browser on your computer, where you can edit them too.") }
            if server.isOn {
                Section {
                    if let problem = server.problem {
                        Text(problem)
                        Button("Try again") { server.start() }
                    } else if let address = server.address {
                        VStack(alignment: .leading, spacing: 4) { Text("Open this address on your computer").font(.subheadline).foregroundStyle(.secondary); Text(address).font(.title3.monospaced()).textSelection(.enabled) }
                        VStack(alignment: .leading, spacing: 4) { Text("Then enter this code").font(.subheadline).foregroundStyle(.secondary); Text(server.code).font(.largeTitle.monospacedDigit().weight(.semibold)) }
                        ShareLink("Send the address to your computer", item: address)
                    } else {
                        Text("Connect this iPhone to Wi-Fi to begin.")
                        Button("Try again") { server.start() }
                    }
                } footer: { Text("Your computer has to be on the same Wi-Fi, or on this iPhone's hotspot. Keep iRich open on the screen while you work. The connection isn't encrypted, so use a network you trust.") }
            }
        }.listRowBackground(Color.cardRow) }
        .listLook()
        .navigationTitle("Edit on a computer")
        .onAppear { if !server.isOn { server.turn(on: true) } }
    }
}
