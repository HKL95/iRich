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
    /// Set by the app before each answer, so the page follows the iPhone.
    public var look = WebLook()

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
        /// Waiting to be paid back.
        var claim: Bool?
        var settled: Bool?
        var excludeStats: Bool?
        var excludeBudget: Bool?
    }
    private struct Choice: Codable {
        var id: UUID; var name: String; var kind: String?; var currency: String?; var balance: String?; var group: String?
        var type: String?; var parentID: UUID?; var shortName: String?; var icon: String?; var color: String?
        var counted: Bool?
    }
    private struct Saved: Codable { var id: UUID; var name: String; var item: Item }
    private struct Limit: Codable { var id: UUID; var ledgerID: UUID; var categoryID: UUID?; var period: PeriodUnit; var amount: String; var spent: String; var limit: String }
    private struct TypeName: Codable { var id: String; var name: String }
    private struct Everything: Codable {
        var ledgers: [Choice]; var accounts: [Choice]; var categories: [Choice]; var items: [Item]
        var ledgerID: UUID; var accountID: UUID?; var baseCurrency: String
        var stats: [String: Stat]
        var budgets: [Limit]; var accountTypes: [TypeName]; var stamp: String
        var templates: [Saved]; var tags: [String]; var payees: [String]; var accent: String
        /// The first and last moment of the period asked for.
        var from: Double?; var to: Double?
        var weekStart: Int
    }
    private struct Page: Codable { var cards: [WebCard] }
    private struct Claims: Codable { var pending: [Item]; var paid: [Item] }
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
        case ("GET", "/api/cards"):
            return Self.json(page(db, request.query))
        case ("GET", "/api/claims"):
            return Self.json(claims(db, request.query))
        case ("GET", "/api/stamp"):
            return Self.json(["stamp": Self.stamp(db)])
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
        case ("POST", "/api/batch"): return change(request.body, &db, Batch.self) { try $0.apply(to: &$1) }
        case ("POST", "/api/budget"): return change(request.body, &db, BudgetEdit.self) { try $0.apply(to: &$1) }
        case ("POST", "/api/account"): return change(request.body, &db, AccountEdit.self) { try $0.apply(to: &$1) }
        case ("POST", "/api/category"): return change(request.body, &db, CategoryEdit.self) { try $0.apply(to: &$1) }
        case ("POST", "/api/claim"): return change(request.body, &db, Settlement.self) { try $0.apply(to: &$1) }
        case ("POST", "/api/refund"): return change(request.body, &db, Refund.self) { try $0.apply(to: &$1) }
        case ("POST", "/api/remove"): return change(request.body, &db, Removal.self) { try $0.apply(to: &$1) }
        case ("POST", "/api/order"): return change(request.body, &db, Order.self) { try $0.apply(to: &$1) }
        case ("POST", "/api/ledger"): return change(request.body, &db, LedgerEdit.self) { try $0.apply(to: &$1) }
        default: return Self.message(404, "Not found")
        }
    }

    private struct Refused: Error { var text: String }

    /// Applies an edit in full, or not at all.
    private func change<Edit: Decodable>(_ body: Data, _ db: inout Database, _: Edit.Type, _ apply: (Edit, inout Database) throws -> Void) -> Data {
        guard let edit = try? JSONDecoder().decode(Edit.self, from: body) else { return Self.message(400, "That change could not be read.") }
        var copy = db
        do { try apply(edit, &copy) } catch {
            return Self.message(422, (error as? Refused)?.text ?? (error as? EntryProblem)?.rawValue ?? "That change could not be saved.")
        }
        db = copy
        return Self.json(["ok": "1"])
    }

    private static func name(_ text: String) throws -> String {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 100 else { throw Refused(text: "Enter a name.") }
        return name
    }

    private struct Batch: Codable {
        var ids: [UUID]
        var accountID: UUID?
        var categoryID: UUID?
        var ledgerID: UUID?
        var tag: String?

        func apply(to db: inout Database) throws {
            let category = db.category(categoryID)
            for id in ids {
                guard var t = db.transaction(id) else { continue }
                if let account = db.account(accountID)?.id { t.accountID = account }
                if let ledger = db.ledger(ledgerID)?.id { t.ledgerID = ledger }
                if let category {
                    guard category.kind.rawValue == t.kind.rawValue else { throw Refused(text: "Choose a category of the same type.") }
                    t.categoryID = category.id
                }
                if let tag = tag?.trimmingCharacters(in: CharacterSet(charactersIn: "# ")), !tag.isEmpty, !t.tags.contains(tag) { t.tags.append(tag) }
                try db.save(db.checked(t))
            }
        }
    }

    private struct BudgetEdit: Codable {
        var id: UUID?
        var delete: Bool?
        var ledgerID: UUID
        var categoryID: UUID?
        var period: PeriodUnit
        var amount: String

        func apply(to db: inout Database) throws {
            if delete == true { return db.budgets.removeAll { $0.id == id } }
            guard let limit = Decimal(string: amount), limit > 0 else { throw EntryProblem.amount }
            guard db.ledger(ledgerID) != nil else { throw EntryProblem.ledger }
            if let i = db.budgets.firstIndex(where: { $0.id == id }) { db.budgets[i].amount = limit; return }
            guard categoryID == nil || db.category(categoryID)?.kind == .expense else { throw Refused(text: "Choose an expense category.") }
            guard !db.budgets.contains(where: { $0.ledgerID == ledgerID && $0.categoryID == categoryID && $0.period == period }) else {
                throw Refused(text: "You already have that budget.")
            }
            db.budgets.append(Budget(ledgerID: ledgerID, categoryID: categoryID, period: period, amount: limit, startDate: Date()))
        }
    }

    private struct AccountEdit: Codable {
        var id: UUID?
        var name: String
        var type: AccountType
        var currency: String
        /// The balance the account should show now.
        var balance: String
        var icon: String?
        var color: String?
        var counted: Bool?

        /// Only what the page sends changes.
        private func dress(_ account: inout Account) {
            if let icon, !icon.isEmpty, icon.count <= 100 { account.icon = icon }
            if let color, WebDesk.colors.contains(color) { account.color = color }
            if let counted { account.excludeFromNetWorth = !counted }
        }

        func apply(to db: inout Database) throws {
            let name = try WebDesk.name(name)
            guard let balance = Decimal(string: balance) else { throw EntryProblem.amount }
            if let i = db.accounts.firstIndex(where: { $0.id == id }) {
                db.accounts[i].name = name
                if db.accounts[i].type != type { db.accounts[i].type = type; db.accounts[i].icon = type.icon }
                dress(&db.accounts[i])
                if balance != db.balance(db.accounts[i].id) { db.reconcile(db.accounts[i].id, actual: balance, countInStats: false) }
                return
            }
            guard currency.count == 3, currency.allSatisfy({ $0.isASCII && $0.isUppercase }) else { throw Refused(text: "Use a currency code such as USD.") }
            var account = Account(name: name, type: type, currency: currency)
            account.openingBalance = balance
            account.order = (db.accounts.map(\.order).max() ?? -1) + 1
            dress(&account)
            db.accounts.append(account)
        }
    }

    private struct CategoryEdit: Codable {
        var id: UUID?
        var name: String
        var kind: CategoryKind
        var parentID: UUID?
        var icon: String?
        var color: String?

        func apply(to db: inout Database) throws {
            let name = try WebDesk.name(name)
            let icon = icon.flatMap { $0.isEmpty || $0.count > 100 ? nil : $0 }, color = color.flatMap { WebDesk.colors.contains($0) ? $0 : nil }
            if let i = db.categories.firstIndex(where: { $0.id == id }) {
                db.categories[i].name = name
                if let icon { db.categories[i].icon = icon }
                if let color { db.categories[i].color = color }
                return
            }
            let parent = db.category(parentID)
            guard parentID == nil || (parent?.kind == kind && parent?.parentID == nil) else { throw Refused(text: "Choose a category of the same type.") }
            let order = (db.categories.filter { $0.kind == kind && $0.parentID == parentID }.map(\.order).max() ?? -1) + 1
            db.categories.append(Category(kind: kind, name: name, icon: icon ?? CategoryIcon.match(name) ?? parent?.icon ?? "tag", color: color ?? parent?.color ?? "gray", parentID: parentID, order: order))
        }
    }

    static let colors = ["blue", "cyan", "teal", "mint", "green", "yellow", "orange", "red", "pink", "purple", "indigo", "brown", "gray"]

    private struct Settlement: Codable {
        var id: UUID
        var received: String
        var accountID: UUID?
        /// Whether what is not paid back keeps waiting.
        var keep: Bool

        func apply(to db: inout Database) throws {
            guard let amount = Decimal(string: received), amount > 0 else { throw EntryProblem.amount }
            guard db.settleClaim(id, received: amount, to: db.account(accountID)?.id, shortfall: keep ? .keepPending : .recordExpense) else {
                throw Refused(text: "That claim could not be marked as paid back.")
            }
        }
    }

    private struct Refund: Codable {
        var id: UUID
        var amount: String
        var accountID: UUID?

        func apply(to db: inout Database) throws {
            guard let amount = Decimal(string: amount), db.refund(id, amount: amount, to: db.account(accountID)?.id) else {
                throw Refused(text: "A refund can't be more than what is left of the expense.")
            }
        }
    }

    private struct Removal: Codable {
        /// category, account or ledger.
        var what: String
        var id: UUID
        /// Where the records of a deleted category go.
        var into: UUID?

        func apply(to db: inout Database) throws {
            switch what {
            case "category":
                guard let category = db.category(id) else { return }
                let target = db.category(into)
                guard into == nil || (target?.kind == category.kind && target?.parentID != id && into != id) else { throw Refused(text: "Choose a category of the same type.") }
                db.mergeCategory(id, into: into)
            case "account": db.deleteAccount(id)
            default: throw Refused(text: "That change could not be read.")
            }
        }
    }

    private struct Order: Codable {
        /// category or account.
        var what: String
        var ids: [UUID]

        /// The listed things swap places among themselves, so the others stay where they are.
        func apply(to db: inout Database) throws {
            let places = Dictionary(ids.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
            func arranged(_ current: [(UUID, Int)]) -> [UUID: Int] {
                let found = current.filter { places[$0.0] != nil }
                var slots = found.map(\.1).sorted()
                // Equal places would leave the new order to chance.
                for i in slots.indices.dropFirst() where slots[i] <= slots[i - 1] { slots[i] = slots[i - 1] + 1 }
                let ordered = found.map(\.0).sorted { places[$0]! < places[$1]! }
                return Dictionary(uniqueKeysWithValues: zip(ordered, slots))
            }
            if what == "account" {
                let new = arranged(db.accounts.map { ($0.id, $0.order) })
                for i in db.accounts.indices { db.accounts[i].order = new[db.accounts[i].id] ?? db.accounts[i].order }
            } else {
                let new = arranged(db.categories.map { ($0.id, $0.order) })
                for i in db.categories.indices { db.categories[i].order = new[db.categories[i].id] ?? db.categories[i].order }
            }
        }
    }

    private struct LedgerEdit: Codable {
        var id: UUID?
        var name: String

        func apply(to db: inout Database) throws {
            let name = try WebDesk.name(name)
            if let i = db.ledgers.firstIndex(where: { $0.id == id }) { db.ledgers[i].name = name } else { db.ledgers.append(Ledger(name: name)) }
        }
    }

    /// Changes whenever anything the page shows changes.
    private static func stamp(_ db: Database) -> String {
        var hasher = Hasher()
        hasher.combine(db.transactions); hasher.combine(db.accounts); hasher.combine(db.categories); hasher.combine(db.ledgers); hasher.combine(db.budgets); hasher.combine(db.templates)
        return "\(hasher.finalize())"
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
        if let claim = item.claim, t.claim != .settled { t.claim = claim && item.kind == .expense ? .pending : .none }
        if let excluded = item.excludeStats { t.excludeFromStats = excluded }
        if let excluded = item.excludeBudget { t.excludeFromBudget = excluded }
        if isNew { t.currency = db.account(t.accountID)?.currency ?? db.settings.baseCurrency }
        return t
    }

    private func item(_ t: Transaction) -> Item {
        Item(id: t.id, kind: t.kind, amount: "\(t.net)", currency: t.currency, date: t.date.timeIntervalSince1970, ledgerID: t.ledgerID, accountID: t.accountID,
             toAccountID: t.toAccountID, categoryID: t.categoryID, payee: t.payee, note: t.note, tags: t.tags, locked: t.isLocked,
             claim: t.claim == .pending, settled: t.claim == .settled, excludeStats: t.excludeFromStats, excludeBudget: t.excludeFromBudget)
    }

    private func page(_ db: Database, _ query: [String: String]) -> Page {
        let ledger = db.ledger(query["ledger"].flatMap { UUID(uuidString: $0) })?.id ?? db.settings.defaultLedgerID
        let unit = query["unit"].flatMap(PeriodUnit.init) ?? .month
        let interval = period(db, query) ?? db.periods.interval(unit, containing: Date())
        return Page(cards: look.cards(query["page"] ?? "records").compactMap { db.webCard($0, ledgerID: ledger, page: interval, unit: unit) })
    }

    /// The week, month or year the page asks for, counted from the current one, or all time. nil when it names none.
    private func period(_ db: Database, _ query: [String: String]) -> DateInterval? {
        if query["unit"] == "all" { return db.allTime() }
        guard let unit = query["unit"].flatMap(PeriodUnit.init) else { return nil }
        let offset = min(max(query["offset"].flatMap { Int($0) } ?? 0, -1200), 1200)
        return db.periods.neighbour(unit, of: db.periods.interval(unit, containing: Date()), offset: offset)
    }

    private func claims(_ db: Database, _ query: [String: String]) -> Claims {
        let ledger = db.ledger(query["ledger"].flatMap { UUID(uuidString: $0) })?.id
        let paid = db.transactions.filter { $0.claim == .settled && (ledger == nil || $0.ledgerID == ledger) }.sorted { $0.date > $1.date }
        return Claims(pending: db.pendingClaims(ledgerID: ledger).map { claim in
            var row = item(claim.record)
            row.amount = "\(claim.owed)"
            return row
        }, paid: paid.prefix(100).map(item))
    }

    private func everything(_ db: Database, _ query: [String: String]) -> Everything {
        let asked = period(db, query)
        let from = asked?.start.timeIntervalSince1970 ?? query["from"].flatMap(Double.init) ?? 0
        let to = asked?.end.timeIntervalSince1970 ?? query["to"].flatMap(Double.init) ?? .greatestFiniteMagnitude
        let list = db.transactions.filter { $0.date.timeIntervalSince1970 >= from && $0.date.timeIntervalSince1970 < to }.sorted { $0.date > $1.date }
        let ids = Set(list.map(\.id)), balances = db.balances()
        var stats: [String: Stat] = [:]
        for e in db.entries(ledgerID: nil) where ids.contains(e.transactionID) { stats[e.transactionID.uuidString] = Stat(income: e.isIncome, amount: "\(e.amount)", categoryID: e.categoryID) }
        // The latest names first, to offer while typing.
        var payees: [String] = [], seen = Set<String>()
        for t in db.transactions.sorted(by: { $0.date > $1.date }) where payees.count < 200 && !t.payee.isEmpty && seen.insert(t.payee).inserted { payees.append(t.payee) }
        return Everything(
            ledgers: db.ledgers.filter { !$0.archived }.map { Choice(id: $0.id, name: $0.name, icon: $0.icon, color: $0.color) },
            accounts: db.accounts.filter { !$0.archived }.sorted { $0.order < $1.order }.map {
                Choice(id: $0.id, name: $0.name, currency: $0.currency, balance: "\(balances[$0.id] ?? 0)", group: $0.heading, type: $0.type.rawValue,
                       icon: $0.icon, color: $0.color, counted: !$0.excludeFromNetWorth)
            },
            categories: CategoryKind.allCases.flatMap { kind in
                db.topCategories(kind).flatMap { [$0] + db.children(of: $0.id) }.map {
                    Choice(id: $0.id, name: db.categoryPath($0.id), kind: kind.rawValue, parentID: $0.parentID, shortName: $0.name, icon: $0.icon, color: $0.color)
                }
            },
            items: list.map(item),
            ledgerID: db.settings.defaultLedgerID, accountID: db.settings.defaultAccountID, baseCurrency: db.settings.baseCurrency, stats: stats,
            budgets: db.budgets.map { b in
                let status = db.budgetStatus(b)
                return Limit(id: b.id, ledgerID: b.ledgerID, categoryID: b.categoryID, period: b.period, amount: "\(b.amount)", spent: "\(status.spent)", limit: "\(status.limit)")
            },
            accountTypes: AccountType.allCases.map { TypeName(id: $0.rawValue, name: $0.title) }, stamp: Self.stamp(db),
            templates: db.templates.sorted { $0.order < $1.order }.map { Saved(id: $0.id, name: $0.name, item: item($0.transaction)) },
            tags: Array(Set(db.transactions.flatMap(\.tags))).sorted(), payees: payees, accent: look.accent,
            from: asked?.start.timeIntervalSince1970, to: asked?.end.timeIntervalSince1970,
            weekStart: db.settings.weekStart)
    }

    private static func json(_ value: some Encodable) -> Data { reply(200, (try? JSONEncoder().encode(value)) ?? Data("{}".utf8), type: "application/json") }
    public static func message(_ status: Int, _ text: String) -> Data {
        reply(status, (try? JSONEncoder().encode(["error": text])) ?? Data(), type: "application/json")
    }

    /// A picture the app drew for the page.
    public static func picture(_ png: Data) -> Data { reply(200, png, type: "image/png", cache: "private, max-age=600") }

    /// Whether the request carries the token that login handed out, as a picture's address has to.
    public func knows(_ key: String?) -> Bool { key == token }

    private static func reply(_ status: Int, _ body: Data, type: String, cache: String = "no-store") -> Data {
        let head = "HTTP/1.1 \(status) \(status == 200 ? "OK" : "Error")\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nCache-Control: \(cache)\r\n"
            + "X-Content-Type-Options: nosniff\r\nX-Frame-Options: DENY\r\nContent-Security-Policy: default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src 'self' data:; connect-src 'self'; form-action 'none'\r\nConnection: close\r\n\r\n"
        return Data(head.utf8) + body
    }
}
