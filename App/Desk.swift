import IRichCore
import Network
import SwiftUI

/// Serves the computer page on the local network, only while its screen is open.
@MainActor @Observable
final class DeskServer {
    private(set) var address: String?
    private(set) var problem: String?
    private(set) var code = ""
    @ObservationIgnored private var desk = WebDesk()
    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private let store: Store
    /// Reading full-size requests from many places at once would use up memory.
    @ObservationIgnored private var open = 0

    init(store: Store) { self.store = store }

    func start() {
        stop()
        desk = WebDesk()
        code = desk.code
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
        var copy = store.db
        let reply = desk.respond(to: request, db: &copy)
        if request.method == "POST", copy.transactions != store.db.transactions { store.change { $0 = copy } }
        connection.send(content: reply, completion: .contentProcessed { [weak self] _ in
            Task { @MainActor in if let self { self.finish(connection) } else { connection.cancel() } }
        })
    }

    private nonisolated static func wifiAddress() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return nil }
        defer { freeifaddrs(list) }
        var next = list
        while let item = next {
            next = item.pointee.ifa_next
            guard let address = item.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET), String(cString: item.pointee.ifa_name) == "en0" else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 { return String(cString: host) }
        }
        return nil
    }
}

struct DeskView: View {
    @Environment(Store.self) private var store
    @Environment(\.scenePhase) private var phase
    @State private var server: DeskServer?

    var body: some View {
        List {
            Section {
                if let problem = server?.problem {
                    Text(problem)
                    Button("Try again") { server?.start() }
                } else if let address = server?.address {
                    VStack(alignment: .leading, spacing: 4) { Text("Open this address on your computer").font(.subheadline).foregroundStyle(.secondary); Text(address).font(.title3.monospaced()).textSelection(.enabled) }
                    VStack(alignment: .leading, spacing: 4) { Text("Then enter this code").font(.subheadline).foregroundStyle(.secondary); Text(server?.code ?? "").font(.largeTitle.monospacedDigit().weight(.semibold)) }
                } else { Text("Connect this iPhone to Wi-Fi to begin.") }
            } footer: { Text("Your computer has to be on the same Wi-Fi. Keep this screen open while you work. The connection isn't encrypted, so use a network you trust.") }
        }
        .navigationTitle("Edit on a computer")
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            if server == nil { server = DeskServer(store: store) }
            server?.start()
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false; server?.stop() }
        .onChange(of: phase) { old, new in
            // iOS closes the connection in the background, so open it again on return.
            if new == .background { server?.stop() }
            if new == .active, server?.address == nil { server?.start() }
        }
    }
}
