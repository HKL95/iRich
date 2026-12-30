import XCTest
@testable import IRichCore

/// A pretend phone that saves and syncs the way the app does.
private struct Phone {
    var db: Database
    var log = SyncLog()
    init(chinese: Bool = false) { db = .starter(baseCurrency: "SGD", chinese: chinese) }

    mutating func change(_ time: Double, _ body: (inout Database) -> Void) {
        let old = db
        body(&db)
        log.record(from: old, to: db, now: Date(timeIntervalSince1970: time))
    }
    mutating func pull(_ other: Phone) throws {
        let file = try JSONDecoder().decode(SyncFile.self, from: JSONEncoder().encode(SyncFile(device: "x", name: "x", log: other.log, database: other.db)))
        try db.merge(file.database(), file.log, log: &log)
    }
}

final class SyncTests: XCTestCase {
    func spend(_ amount: Decimal, _ db: Database) -> Transaction {
        var t = Transaction(ledgerID: db.settings.defaultLedgerID, kind: .expense, amount: amount, currency: "SGD", date: Date(timeIntervalSince1970: 1_700_000_000))
        t.accountID = db.settings.defaultAccountID
        return t
    }

    func testTwoPhonesEndUpTheSame() throws {
        var a = Phone(), b = Phone(chinese: true)
        a.change(1) { $0.save(spend(5, $0)) }
        b.change(2) { $0.save(spend(7, $0)) }
        try a.pull(b); try b.pull(a)
        XCTAssertEqual(a.db.accounts.count, 1)
        XCTAssertEqual(a.db.categories.count, Database.starter(baseCurrency: "SGD").categories.count)
        XCTAssertEqual(Set(a.db.transactions), Set(b.db.transactions))
        XCTAssertEqual(a.db.netWorth().total, -12)
        // The newest edit wins, and a deletion isn't undone by an older copy.
        let id = a.db.transactions[0].id
        a.change(10) { $0.transactions[0].note = "old" }
        b.change(11) { db in db.batch([id]) { $0.note = "new" } }
        try a.pull(b); try b.pull(a)
        XCTAssertEqual(a.db.transaction(id)?.note, "new")
        a.change(12) { $0.delete([id]) }
        try a.pull(b)
        XCTAssertNil(a.db.transaction(id))
        try b.pull(a)
        XCTAssertNil(b.db.transaction(id))
        XCTAssertEqual(a.db.transactions.count, 1)
    }

    func testDeletionReachesAThirdPhoneThroughTheSecond() throws {
        var a = Phone(), b = Phone(), c = Phone()
        a.change(1) { $0.save(spend(5, $0)) }
        try b.pull(a); try c.pull(a)
        a.change(2) { $0.transactions = [] }
        try b.pull(a); try c.pull(b)
        XCTAssertTrue(c.db.transactions.isEmpty)
    }

    func testBothPhonesRecordRentOnce() throws {
        var a = Phone(), b = Phone()
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        a.change(1) { $0.recurring = [Recurring(name: "Rent", template: spend(900, $0), unit: .month, startDate: start)] }
        try b.pull(a)
        let later = start.addingTimeInterval(40 * 86400)
        a.change(2) { $0.postDue(now: later) }
        b.change(3) { $0.postDue(now: later) }
        try a.pull(b); try b.pull(a)
        XCTAssertEqual(a.db.transactions.count, 2)
        XCTAssertEqual(b.db.transactions.count, 2)
        // One phone renames the rule from an older position. Nothing is recorded again.
        b.change(4) { $0.recurring[0].name = "Flat"; $0.recurring[0].nextIndex = 0 }
        try a.pull(b)
        XCTAssertEqual(a.db.recurring[0].name, "Flat")
        XCTAssertEqual(a.db.postDue(now: later), 0)
    }

    func testRecordAddedToADeletedLedgerIsKept() throws {
        var a = Phone(), b = Phone()
        let trip = Ledger(name: "Trip")
        a.change(1) { $0.ledgers.append(trip) }
        try b.pull(a)
        a.change(2) { $0.deleteLedger(trip.id) }
        b.change(3) { db in var t = spend(5, db); t.ledgerID = trip.id; db.save(t) }
        try a.pull(b); try b.pull(a)
        XCTAssertEqual(a.db.transactions.first?.ledgerID, a.db.ledgers[0].id)
        XCTAssertEqual(b.db.transactions, a.db.transactions)
    }

    func testStarterIDsAreUnique() {
        let ids = Database.starter(baseCurrency: "SGD").categories.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertEqual(UUID(seed: "a"), UUID(seed: "a"))
    }

    func testChineseStarterStillUnderstandsWords() {
        let db = Database.starter(baseCurrency: "CNY", chinese: true)
        XCTAssertEqual(db.categoryPath(SmartEntry.parse("昨天打车35元", in: db)?.categoryID), "交通 › 打车")
    }

    // MARK: Computer page

    private func request(_ text: String) -> HTTPRequest? {
        if case .ready(let r) = HTTPRequest.parse(Data(text.utf8)) { return r }
        return nil
    }
    private func body(_ data: Data) -> [String: Any] {
        let text = String(decoding: data, as: UTF8.self)
        return (try? JSONSerialization.jsonObject(with: Data(text.components(separatedBy: "\r\n\r\n").dropFirst().joined().utf8))) as? [String: Any] ?? [:]
    }
    private func post(_ path: String, _ json: String, token: String = "") -> HTTPRequest {
        request("POST \(path) HTTP/1.1\r\nHost: x\r\nX-iRich-Token: \(token)\r\nContent-Length: \(json.utf8.count)\r\n\r\n\(json)")!
    }

    func testRequestParsing() {
        if case .incomplete = HTTPRequest.parse(Data("GET / HT".utf8)) {} else { XCTFail() }
        if case .incomplete = HTTPRequest.parse(Data("POST / HTTP/1.1\r\nContent-Length: 5\r\n\r\nab".utf8)) {} else { XCTFail() }
        if case .invalid = HTTPRequest.parse(Data("POST / HTTP/1.1\r\nContent-Length: -5\r\n\r\nab".utf8)) {} else { XCTFail() }
        XCTAssertEqual(request("GET /api/data?from=1&to=2 HTTP/1.1\r\nHost: a\r\n\r\n")?.query, ["from": "1", "to": "2"])
    }

    func testComputerPageNeedsTheCode() {
        var desk = WebDesk(), db = Database.starter(baseCurrency: "SGD")
        XCTAssertNotNil(body(desk.respond(to: request("GET /api/data HTTP/1.1\r\n\r\n")!, db: &db))["error"])
        for _ in 0..<5 { _ = desk.respond(to: post("/api/login", #"{"code":"wrong"}"#), db: &db) }
        XCTAssertTrue(desk.isLocked)
        XCTAssertNil(body(desk.respond(to: post("/api/login", "{\"code\":\"\(desk.code)\"}"), db: &db))["token"])
    }

    func testComputerPageSavesAndDeletes() throws {
        var desk = WebDesk(), db = Database.starter(baseCurrency: "SGD")
        let token = try XCTUnwrap(body(desk.respond(to: post("/api/login", "{\"code\":\"\(desk.code)\"}"), db: &db))["token"] as? String)
        func item(_ id: String, _ amount: String) -> String {
            "{\"id\":\(id),\"kind\":\"expense\",\"amount\":\"\(amount)\",\"currency\":\"SGD\",\"date\":1700000000,\"ledgerID\":\"\(db.ledgers[0].id)\",\"accountID\":\"\(db.accounts[0].id)\",\"payee\":\"<b>\",\"note\":\"\",\"tags\":[]}"
        }
        XCTAssertNil(body(desk.respond(to: post("/api/save", item("null", "12.5"), token: token), db: &db))["error"])
        XCTAssertEqual(db.balance(db.accounts[0].id), Decimal(string: "-12.5"))
        let id = db.transactions[0].id
        db.transactions[0].discount = 1
        db.transactions[0].photos = ["a.jpg"]
        XCTAssertNil(body(desk.respond(to: post("/api/save", item("\"\(id)\"", "20"), token: token), db: &db))["error"])
        XCTAssertEqual(db.transactions.map(\.net), [20])
        XCTAssertEqual(db.transactions[0].photos, ["a.jpg"])
        XCTAssertNotNil(body(desk.respond(to: post("/api/save", item("\"\(id)\"", "-1"), token: token), db: &db))["error"])
        let all = body(desk.respond(to: request("GET /api/data HTTP/1.1\r\nX-iRich-Token: \(token)\r\n\r\n")!, db: &db))
        XCTAssertEqual((all["items"] as? [Any])?.count, 1)
        _ = desk.respond(to: post("/api/delete", "[\"\(id)\"]", token: token), db: &db)
        XCTAssertTrue(db.transactions.isEmpty)
    }

    func testCheckedRules() throws {
        var db = Database.starter(baseCurrency: "SGD")
        let t = spend(10, db)
        db.save(t)
        db.refund(t.id, amount: 6, to: nil)
        var smaller = t
        smaller.amount = 5
        XCTAssertThrowsError(try db.checked(smaller))
        var refund = db.transactions[1]
        refund.amount = 10
        XCTAssertNoThrow(try db.checked(refund))
        refund.amount = 11
        XCTAssertThrowsError(try db.checked(refund))
        var move = t
        move.kind = .transfer
        move.id = UUID()
        XCTAssertThrowsError(try db.checked(move))
    }

    func testComputerPageManagesBudgetsAccountsAndCategories() throws {
        var desk = WebDesk(), db = Database.starter(baseCurrency: "SGD")
        let token = try XCTUnwrap(body(desk.respond(to: post("/api/login", "{\"code\":\"\(desk.code)\"}"), db: &db))["token"] as? String)
        func send(_ path: String, _ json: String) -> String? { body(desk.respond(to: post(path, json, token: token), db: &db))["error"] as? String }
        XCTAssertNotNil(body(desk.respond(to: post("/api/account", "{}"), db: &db))["error"])

        let budget = "{\"ledgerID\":\"\(db.ledgers[0].id)\",\"period\":\"month\",\"amount\":\"300\"}"
        XCTAssertNil(send("/api/budget", budget))
        XCTAssertNotNil(send("/api/budget", budget))
        XCTAssertEqual(db.budgets.map(\.amount), [300])

        XCTAssertNil(send("/api/account", #"{"name":" Bank ","type":"bank","currency":"USD","balance":"100"}"#))
        let bank = try XCTUnwrap(db.accounts.last)
        XCTAssertEqual(bank.name, "Bank")
        XCTAssertNil(send("/api/account", "{\"id\":\"\(bank.id)\",\"name\":\"Main\",\"type\":\"bank\",\"currency\":\"USD\",\"balance\":\"80\"}"))
        XCTAssertEqual(db.balance(bank.id), 80)
        XCTAssertNotNil(send("/api/account", #"{"name":"","type":"bank","currency":"USD","balance":"0"}"#))

        let food = db.categories.first { $0.name == "Food" }!
        XCTAssertNil(send("/api/category", "{\"name\":\"Tea\",\"kind\":\"expense\",\"parentID\":\"\(food.id)\"}"))
        XCTAssertNotNil(send("/api/category", "{\"name\":\"Tea\",\"kind\":\"income\",\"parentID\":\"\(food.id)\"}"))
        XCTAssertTrue(db.children(of: food.id).contains { $0.name == "Tea" })
    }

    func testBulkEditChangesAllOrNothing() throws {
        var desk = WebDesk(), db = Database.starter(baseCurrency: "SGD")
        let token = try XCTUnwrap(body(desk.respond(to: post("/api/login", "{\"code\":\"\(desk.code)\"}"), db: &db))["token"] as? String)
        for text in ["lunch 5", "taxi 6", "salary 100"] { db.save(try XCTUnwrap(SmartEntry.parse(text, in: db))) }
        let food = db.categories.first { $0.name == "Food" }!, ids = db.transactions.map { "\"\($0.id)\"" }, before = db.transactions
        let mixed = post("/api/batch", "{\"ids\":[\(ids.joined(separator: ","))],\"categoryID\":\"\(food.id)\",\"tag\":\"#x\"}", token: token)
        XCTAssertNotNil(body(desk.respond(to: mixed, db: &db))["error"])
        XCTAssertEqual(db.transactions, before)
        let same = post("/api/batch", "{\"ids\":[\(ids.prefix(2).joined(separator: ","))],\"categoryID\":\"\(food.id)\",\"tag\":\"#x\"}", token: token)
        XCTAssertNil(body(desk.respond(to: same, db: &db))["error"])
        XCTAssertEqual(db.transactions.map(\.tags), [["x"], ["x"], []])
    }
}

final class ComputerPageTests: XCTestCase {
    private func request(_ text: String) -> HTTPRequest {
        guard case .ready(let request) = HTTPRequest.parse(Data(text.utf8)) else { fatalError() }
        return request
    }
    private func body(_ data: Data) -> [String: Any] {
        let text = String(decoding: data, as: UTF8.self).components(separatedBy: "\r\n\r\n").dropFirst().joined()
        return (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] ?? [:]
    }

    /// A signed-in page: `send` posts and returns what went wrong, `get` reads.
    private func signIn(_ desk: inout WebDesk, _ db: inout Database) throws -> String {
        let login = "{\"code\":\"\(desk.code)\"}"
        let reply = desk.respond(to: request("POST /api/login HTTP/1.1\r\nContent-Length: \(login.utf8.count)\r\n\r\n\(login)"), db: &db)
        return try XCTUnwrap(body(reply)["token"] as? String)
    }
    private func send(_ path: String, _ json: String, _ token: String, _ desk: inout WebDesk, _ db: inout Database) -> String? {
        body(desk.respond(to: request("POST \(path) HTTP/1.1\r\nX-iRich-Token: \(token)\r\nContent-Length: \(json.utf8.count)\r\n\r\n\(json)"), db: &db))["error"] as? String
    }
    private func get(_ path: String, _ token: String, _ desk: inout WebDesk, _ db: inout Database) -> [String: Any] {
        body(desk.respond(to: request("GET \(path) HTTP/1.1\r\nX-iRich-Token: \(token)\r\n\r\n"), db: &db))
    }

    func testEveryCardCanBeShown() throws {
        var db = Database.starter(baseCurrency: "SGD"), desk = WebDesk()
        let kinds = ["page.summary", "page.trend", "page.calendar", "page.categories", "page.budget", "page.templates", "page.accounts", "claims.pending",
                     "stats.breakdown", "stats.number", "stats.bars", "stats.pace", "stats.balance", "stats.steps", "stats.flow", "stats.shape", "stats.map",
                     "stats.days", "stats.heat", "stats.years", "stats.rhythm", "stats.trend", "stats.changes", "stats.kept", "stats.sizes", "stats.largest",
                     "stats.budgets", "assets.worth", "assets.parts", "assets.history", "assets.balances", "assets.gains", "assets.flow", "assets.balance",
                     "assets.changes", "assets.limits", "assets.cards", "assets.debts", "assets.account", "live.clock"]
        desk.look.records = kinds.map { WebCardSpec(kind: $0) } + [WebCardSpec(kind: "live.news")]
        let token = try signIn(&desk, &db)
        for round in 0..<2 {
            for unit in ["week", "month", "year", "all"] {
                let cards = try XCTUnwrap(get("/api/cards?page=records&unit=\(unit)", token, &desk, &db)["cards"] as? [[String: Any]])
                // Weather, news and prices stay on the iPhone.
                XCTAssertEqual(cards.compactMap { $0["kind"] as? String }, kinds, "round \(round), \(unit)")
            }
            db.save(try XCTUnwrap(SmartEntry.parse("lunch 5", in: db)))
            db.budgets.append(Budget(ledgerID: db.ledgers[0].id, period: .month, amount: 100, startDate: Date()))
        }
    }

    func testClaimsRefundsRemovalAndOrder() throws {
        var db = Database.starter(baseCurrency: "SGD"), desk = WebDesk()
        let token = try signIn(&desk, &db)
        var lunch = try XCTUnwrap(SmartEntry.parse("lunch 20", in: db))
        lunch.claim = .pending
        db.save(lunch)
        XCTAssertNil(send("/api/claim", "{\"id\":\"\(lunch.id)\",\"received\":\"15\",\"keep\":true}", token, &desk, &db))
        let claims = get("/api/claims", token, &desk, &db)
        XCTAssertEqual((claims["pending"] as? [[String: Any]])?.map { $0["amount"] as? String }, ["5"])
        XCTAssertEqual((claims["paid"] as? [Any])?.count, 1)

        let taxi = try XCTUnwrap(SmartEntry.parse("taxi 10", in: db))
        db.save(taxi)
        XCTAssertNil(send("/api/refund", "{\"id\":\"\(taxi.id)\",\"amount\":\"4\"}", token, &desk, &db))
        XCTAssertNotNil(send("/api/refund", "{\"id\":\"\(taxi.id)\",\"amount\":\"7\"}", token, &desk, &db))

        let food = db.categories.first { $0.name == "Food" }!, transport = db.categories.first { $0.name == "Transport" }!
        XCTAssertNil(send("/api/order", "{\"what\":\"category\",\"ids\":[\"\(transport.id)\",\"\(food.id)\"]}", token, &desk, &db))
        XCTAssertEqual(db.topCategories(.expense).first?.name, "Transport")
        XCTAssertNil(send("/api/remove", "{\"what\":\"category\",\"id\":\"\(transport.id)\",\"into\":\"\(food.id)\"}", token, &desk, &db))
        XCTAssertNil(db.category(transport.id))
        XCTAssertNotNil(send("/api/remove", "{\"what\":\"ledger\",\"id\":\"\(db.ledgers[0].id)\"}", token, &desk, &db))

        XCTAssertNil(send("/api/ledger", "{\"name\":\"Trip\"}", token, &desk, &db))
        XCTAssertEqual(db.ledgers.last?.name, "Trip")
        let account = db.accounts[0]
        XCTAssertNil(send("/api/account", "{\"id\":\"\(account.id)\",\"name\":\"Cash\",\"type\":\"cash\",\"currency\":\"SGD\",\"balance\":\"\(db.balance(account.id))\",\"color\":\"pink\",\"counted\":false}", token, &desk, &db))
        XCTAssertEqual(db.accounts[0].color, "pink")
        XCTAssertTrue(db.accounts[0].excludeFromNetWorth)
    }
}
