import Foundation

public struct HTTPRequest: Sendable {
    public var method: String
    public var path: String
    public var query: [String: String]
    public var headers: [String: String]
    public var body: Data

    public enum Parsed: Sendable { case incomplete, invalid, ready(HTTPRequest) }

    public static let limit = 2_000_000

    /// Reads one request from what has arrived so far.
    public static func parse(_ data: Data) -> Parsed {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else { return data.count > 32_768 ? .invalid : .incomplete }
        guard let head = String(data: data[data.startIndex..<end.lowerBound], encoding: .utf8) else { return .invalid }
        var lines = head.components(separatedBy: "\r\n")
        let first = lines.removeFirst().split(separator: " ")
        guard first.count == 3, let url = URLComponents(string: String(first[1])) else { return .invalid }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { return .invalid }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        guard let length = Int(headers["content-length"] ?? "0"), (0...limit).contains(length) else { return .invalid }
        let body = data[end.upperBound...]
        guard body.count >= length else { return .incomplete }
        var query: [String: String] = [:]
        for item in url.queryItems ?? [] { query[item.name] = item.value }
        return .ready(HTTPRequest(method: String(first[0]), path: url.path, query: query, headers: headers, body: Data(body.prefix(length))))
    }
}

/// Answers the page that lets a computer on the same Wi-Fi view and edit records.
public struct WebDesk: Sendable {
    public let code: String
    private let token: String
    private var misses = 0
    public var isLocked: Bool { misses >= 5 }

    public init() {
        var random = SystemRandomNumberGenerator()
        code = String(format: "%06d", Int.random(in: 0..<1_000_000, using: &random))
        token = UUID().uuidString + UUID().uuidString
    }

    struct Item: Codable {
        var id: UUID?
        var kind: TransactionKind
        var amount: String
        var currency: String
        var date: Double
        var ledgerID: UUID
        var accountID: UUID?
        var toAccountID: UUID?
        var categoryID: UUID?
        var payee: String
        var note: String
        var tags: [String]
        var locked: Bool?
    }
    private struct Choice: Codable { var id: UUID; var name: String; var kind: String?; var currency: String?; var balance: String?; var group: String? }
    private struct Everything: Codable {
        var ledgers: [Choice]; var accounts: [Choice]; var categories: [Choice]; var items: [Item]
        var ledgerID: UUID; var accountID: UUID?; var baseCurrency: String
        var stats: [String: Stat]
    }
    private struct Stat: Codable { var income: Bool; var amount: String; var categoryID: UUID? }

    public mutating func respond(to request: HTTPRequest, db: inout Database) -> Data {
        if request.method == "GET", request.path == "/" { return Self.reply(200, Data(WebPage.html.utf8), type: "text/html; charset=utf-8") }
        guard request.path.hasPrefix("/api/") else { return Self.message(404, "Not found") }
        if request.path == "/api/login", request.method == "POST" {
            guard !isLocked else { return Self.message(429, "Too many wrong codes. Close and reopen this screen on your iPhone for a new one.") }
            struct Login: Codable { var code: String }
            guard let login = try? JSONDecoder().decode(Login.self, from: request.body), login.code == code else {
                misses += 1
                return Self.message(403, "That code is wrong.")
            }
            misses = 0
            return Self.json(["token": token])
        }
        // The token travels in a header of our own, which other websites can't add to a request.
        guard request.headers["x-irich-token"] == token else { return Self.message(401, "Enter the code shown on your iPhone.") }

        switch (request.method, request.path) {
        case ("GET", "/api/data"):
            return Self.json(everything(db, request.query))
        case ("POST", "/api/save"):
            guard let item = try? JSONDecoder().decode(Item.self, from: request.body), let amount = Decimal(string: item.amount) else {
                return Self.message(400, "That record could not be read.")
            }
            do {
                try db.save(db.checked(apply(item, amount, db)))
                return Self.json(["ok": "1"])
            } catch { return Self.message(422, (error as? EntryProblem)?.rawValue ?? "That record could not be saved.") }
        case ("POST", "/api/delete"):
            guard let ids = try? JSONDecoder().decode([UUID].self, from: request.body) else { return Self.message(400, "Those records could not be read.") }
            db.delete(Set(ids))
            return Self.json(["ok": "1"])
        default: return Self.message(404, "Not found")
        }
    }

    private func apply(_ item: Item, _ amount: Decimal, _ db: Database) -> Transaction {
        let date = Date(timeIntervalSince1970: item.date)
        // Start from the saved record, so details the page doesn't show are kept.
        var t = db.transaction(item.id) ?? Transaction(ledgerID: item.ledgerID, kind: item.kind, amount: amount, currency: item.currency, date: date)
        let isNew = db.transaction(item.id) == nil
        t.ledgerID = item.ledgerID
        t.kind = item.kind
        t.amount = amount + (item.kind == .transfer ? 0 : t.discount)
        t.date = date
        t.accountID = db.account(item.accountID)?.id
        t.toAccountID = db.account(item.toAccountID)?.id
        t.categoryID = db.category(item.categoryID)?.id
        t.payee = item.payee
        t.note = item.note
        t.tags = item.tags
        if isNew { t.currency = db.account(t.accountID)?.currency ?? db.settings.baseCurrency }
        return t
    }

    private func everything(_ db: Database, _ query: [String: String]) -> Everything {
        let from = query["from"].flatMap(Double.init) ?? 0, to = query["to"].flatMap(Double.init) ?? .greatestFiniteMagnitude
        let list = db.transactions.filter { $0.date.timeIntervalSince1970 >= from && $0.date.timeIntervalSince1970 < to }.sorted { $0.date > $1.date }
        let ids = Set(list.map(\.id)), balances = db.balances()
        var stats: [String: Stat] = [:]
        for e in db.entries(ledgerID: nil) where ids.contains(e.transactionID) { stats[e.transactionID.uuidString] = Stat(income: e.isIncome, amount: "\(e.amount)", categoryID: e.categoryID) }
        return Everything(
            ledgers: db.ledgers.filter { !$0.archived }.map { Choice(id: $0.id, name: $0.name) },
            accounts: db.accounts.filter { !$0.archived }.sorted { $0.order < $1.order }.map {
                Choice(id: $0.id, name: $0.name, currency: $0.currency, balance: "\(balances[$0.id] ?? 0)", group: $0.group.isEmpty ? $0.type.title : $0.group)
            },
            categories: CategoryKind.allCases.flatMap { kind in
                db.topCategories(kind).flatMap { [$0] + db.children(of: $0.id) }.map { Choice(id: $0.id, name: db.categoryPath($0.id), kind: kind.rawValue) }
            },
            items: list.map { t in
                Item(id: t.id, kind: t.kind, amount: "\(t.net)", currency: t.currency, date: t.date.timeIntervalSince1970, ledgerID: t.ledgerID, accountID: t.accountID,
                     toAccountID: t.toAccountID, categoryID: t.categoryID, payee: t.payee, note: t.note, tags: t.tags, locked: t.claim == .settled || t.claimOf != nil)
            },
            ledgerID: db.settings.defaultLedgerID, accountID: db.settings.defaultAccountID, baseCurrency: db.settings.baseCurrency, stats: stats)
    }

    private static func json(_ value: some Encodable) -> Data { reply(200, (try? JSONEncoder().encode(value)) ?? Data("{}".utf8), type: "application/json") }
    public static func message(_ status: Int, _ text: String) -> Data {
        reply(status, (try? JSONEncoder().encode(["error": text])) ?? Data(), type: "application/json")
    }

    private static func reply(_ status: Int, _ body: Data, type: String) -> Data {
        let head = "HTTP/1.1 \(status) \(status == 200 ? "OK" : "Error")\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\n"
            + "X-Content-Type-Options: nosniff\r\nX-Frame-Options: DENY\r\nContent-Security-Policy: default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src 'self'; form-action 'none'\r\nConnection: close\r\n\r\n"
        return Data(head.utf8) + body
    }
}
