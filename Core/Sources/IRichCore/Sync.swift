import Foundation

public extension UUID {
    /// The same words always give the same id, so two devices that make the same thing agree on it.
    init(seed: String) {
        func hash(_ start: UInt64) -> UInt64 {
            seed.utf8.reduce(start) { ($0 ^ UInt64($1)) &* 0x100_0000_01B3 }
        }
        let a = hash(0xCBF2_9CE4_8422_2325), b = hash(0x8422_2325_CBF2_9CE4 ^ a)
        var bytes = [a, b].flatMap { v in (0..<8).map { UInt8(truncatingIfNeeded: v >> ($0 * 8)) } }
        bytes[6] = bytes[6] & 0x0F | 0x80
        bytes[8] = bytes[8] & 0x3F | 0x80
        self.init(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                         bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }
}

/// When each thing was last changed or deleted. This is what lets two copies be combined.
public struct SyncLog: Codable, Hashable, Sendable {
    public struct Stamp: Codable, Hashable, Sendable {
        public var date: Date
        public var deleted: Bool
    }
    public var stamps: [String: Stamp] = [:]
    public var settings = Date(timeIntervalSince1970: 0)
    public init() {}
}

/// What one device writes for the others to read.
public struct SyncFile: Codable, Sendable {
    public var version = Database.currentVersion
    public var device: String
    public var name: String
    public var written: Date
    public var log: SyncLog
    public var content: Data

    public init(device: String, name: String, log: SyncLog, database: Database, now: Date = Date()) throws {
        self.device = device; self.name = name; self.log = log
        written = now
        content = try database.encoded()
    }

    public func database() throws -> Database {
        guard version <= Database.currentVersion else { throw DatabaseError.newerVersion }
        return try Database.decode(content)
    }
}

public extension Settings {
    /// The parts every device shares. Which ledger and account are in use stays each device's own choice.
    fileprivate func sameShared(as other: Settings) -> Bool {
        baseCurrency == other.baseCurrency && rates == other.rates && monthStartDay == other.monthStartDay && weekStart == other.weekStart
    }
}

public extension SyncLog {
    /// Notes everything that differs between two versions of the data.
    mutating func record(from old: Database, to new: Database, now: Date = Date()) {
        compare(old.ledgers, new.ledgers, now)
        compare(old.accounts, new.accounts, now)
        compare(old.categories, new.categories, now)
        compare(old.transactions, new.transactions, now)
        compare(old.budgets, new.budgets, now)
        compare(old.recurring, new.recurring, now)
        compare(old.templates, new.templates, now)
        compare(old.installments, new.installments, now)
        compare(old.savings, new.savings, now)
        compare(old.tagStyles ?? [], new.tagStyles ?? [], now)
        compare(old.accountKinds ?? [], new.accountKinds ?? [], now)
        compare(old.categoryRules ?? [], new.categoryRules ?? [], now)
        if !old.settings.sameShared(as: new.settings) { settings = now }
    }

    private mutating func compare<T: Identifiable & Hashable>(_ old: [T], _ new: [T], _ now: Date) where T.ID == UUID {
        if old == new { return }
        var before = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        for item in new {
            if before.removeValue(forKey: item.id) != item { stamps[item.id.uuidString] = Stamp(date: now, deleted: false) }
        }
        for id in before.keys { stamps[id.uuidString] = Stamp(date: now, deleted: true) }
    }
}

public extension Database {
    /// Brings in another device's newer changes and deletions. The newest version of each item wins.
    mutating func merge(_ other: Database, _ theirs: SyncLog, log: inout SyncLog) {
        var merged = log
        func combine<T: Identifiable & Hashable>(_ mine: [T], _ yours: [T]) -> [T] where T.ID == UUID {
            var result: [T] = []
            var incoming = Dictionary(yours.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
            func theyWin(_ id: String) -> Bool {
                guard let b = theirs.stamps[id] else { return false }
                guard let a = log.stamps[id] else { return true }
                // On an exact tie a deletion wins, so both sides settle on the same answer.
                return b.date > a.date || (b.date == a.date && b.deleted && !a.deleted)
            }
            for item in mine {
                let id = item.id.uuidString, yours = incoming.removeValue(forKey: item.id)
                if theyWin(id) {
                    merged.stamps[id] = theirs.stamps[id]
                    if let yours { result.append(yours) }
                } else { result.append(item) }
            }
            // Keep their order for what is new here.
            for item in yours where incoming[item.id] != nil {
                let id = item.id.uuidString
                incoming[item.id] = nil
                if log.stamps[id] == nil || theyWin(id) {
                    merged.stamps[id] = theirs.stamps[id]
                    result.append(item)
                }
            }
            return result
        }
        let progress = Dictionary((recurring + other.recurring).map { ($0.id, $0) }, uniquingKeysWith: { $0.nextIndex >= $1.nextIndex ? $0 : $1 })
        ledgers = combine(ledgers, other.ledgers)
        accounts = combine(accounts, other.accounts)
        categories = combine(categories, other.categories)
        transactions = combine(transactions, other.transactions)
        budgets = combine(budgets, other.budgets)
        recurring = combine(recurring, other.recurring)
        templates = combine(templates, other.templates)
        installments = combine(installments, other.installments)
        savings = combine(savings, other.savings)
        let styles = combine(tagStyles ?? [], other.tagStyles ?? [])
        tagStyles = styles.isEmpty ? nil : styles
        let kinds = combine(accountKinds ?? [], other.accountKinds ?? [])
        accountKinds = kinds.isEmpty ? nil : kinds
        let rules = combine(categoryRules ?? [], other.categoryRules ?? [])
        categoryRules = rules.isEmpty ? nil : rules
        // Remember deletions of things this device never had.
        for (id, stamp) in theirs.stamps where merged.stamps[id] == nil { merged.stamps[id] = stamp }

        // Never go back to an occurrence that either device has already recorded.
        for i in recurring.indices {
            if let ahead = progress[recurring[i].id], ahead.startDate == recurring[i].startDate, ahead.unit == recurring[i].unit, ahead.every == recurring[i].every {
                recurring[i].nextIndex = max(recurring[i].nextIndex, ahead.nextIndex)
            }
        }
        if theirs.settings > log.settings {
            settings.baseCurrency = other.settings.baseCurrency
            settings.rates = other.settings.rates
            settings.ratesUpdated = other.settings.ratesUpdated
            settings.monthStartDay = other.settings.monthStartDay
            settings.weekStart = other.settings.weekStart
            merged.settings = theirs.settings
        }
        log = merged
        repair()
    }

    /// Fixes what two sides' separate changes can leave behind, such as a record added to a ledger the other side deleted.
    private mutating func repair() {
        if ledgers.isEmpty { ledgers = [Ledger(name: "Personal")] }
        if !ledgers.contains(where: { !$0.archived }) { ledgers[0].archived = false }
        let known = Set(ledgers.map(\.id))
        // Every device has to pick the same home, so go by id rather than by order.
        let home = ledgers.map(\.id).min { $0.uuidString < $1.uuidString }!
        for i in transactions.indices where !known.contains(transactions[i].ledgerID) { transactions[i].ledgerID = home }
        budgets.removeAll { !known.contains($0.ledgerID) }
        if ledger(settings.defaultLedgerID)?.archived != false { settings.defaultLedgerID = ledgers.first { !$0.archived }!.id }
        if account(settings.defaultAccountID) == nil { settings.defaultAccountID = accounts.first { !$0.archived }?.id }
    }
}
