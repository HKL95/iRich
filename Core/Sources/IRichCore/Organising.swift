import Foundation

public extension Account {
    func isOffered(in ledger: UUID?) -> Bool { ledger == nil || ledgerIDs == nil || ledgerIDs!.contains(ledger!) }
}

public extension Category {
    func isOffered(in ledger: UUID?) -> Bool { ledger == nil || ledgerIDs == nil || ledgerIDs!.contains(ledger!) }
}

public extension Database {
    /// The same data with the accounts numbered in this ledger's order. Accounts it never arranged come after.
    func ordered(for ledger: UUID?) -> Database {
        guard let list = self.ledger(ledger)?.accountOrder else { return self }
        var copy = self
        let places = Dictionary(list.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        let sorted = accounts.enumerated().sorted { (places[$0.element.id] ?? .max, $0.element.order, $0.offset) < (places[$1.element.id] ?? .max, $1.element.order, $1.offset) }
        for (n, item) in sorted.enumerated() { copy.accounts[item.offset].order = n }
        return copy
    }

    /// Puts these accounts in this order, in one ledger only, or in the order shared by all of them when `ledger` is nil.
    mutating func arrange(_ ids: [UUID], in ledger: UUID?) {
        if let i = ledgers.firstIndex(where: { $0.id == ledger }) {
            var copy = ordered(for: ledger)
            copy.arrange(ids)
            ledgers[i].accountOrder = copy.accounts.sorted { $0.order < $1.order }.map(\.id)
        } else {
            // A ledger that still follows the shared order keeps what it shows now.
            if ledgers.filter({ !$0.archived }).count > 1 {
                let now = accounts.sorted { $0.order < $1.order }.map(\.id)
                for i in ledgers.indices where ledgers[i].accountOrder == nil { ledgers[i].accountOrder = now }
            }
            arrange(ids)
        }
    }

    /// The same data with only the accounts that `ledger` shows, in its order, for that ledger's totals. nil keeps them all.
    func scoped(to ledger: UUID?) -> Database {
        guard let ledger else { return self }
        var copy = ordered(for: ledger)
        copy.accounts.removeAll { !$0.isOffered(in: ledger) }
        return copy
    }

    /// Shows or hides one account in one ledger.
    mutating func show(account id: UUID, in ledger: UUID, _ isShown: Bool) {
        guard let i = accounts.firstIndex(where: { $0.id == id }), accounts[i].isOffered(in: ledger) != isShown else { return }
        let all = ledgers.filter { !$0.archived }.map(\.id)
        var list = accounts[i].ledgerIDs ?? all
        if isShown { list.append(ledger) } else { list.removeAll { $0 == ledger } }
        // Shown everywhere again, including ledgers made later.
        accounts[i].ledgerIDs = Set(all).isSubset(of: list) ? nil : list
    }
}

extension Optional where Wrapped == [UUID] {
    /// Leaves out one ledger. Once none are left, the item is offered everywhere again rather than nowhere.
    func without(_ id: UUID) -> [UUID]? {
        guard let rest = self?.filter({ $0 != id }), !rest.isEmpty else { return nil }
        return rest
    }
}

/// An icon is the name of a system symbol, an emoji, or `photo:` and the file name of a picture.
public extension String {
    var isEmojiIcon: Bool { unicodeScalars.first.map { !$0.isASCII } ?? false }
    var iconPhoto: String? { hasPrefix("photo:") ? String(dropFirst(6)) : nil }
}

public enum RecordOrder: String, Codable, CaseIterable, Sendable {
    case newest, oldest, largest, smallest

    var areInOrder: (Transaction, Transaction) -> Bool {
        switch self {
        case .newest: { $0.date > $1.date }
        case .oldest: { $0.date < $1.date }
        case .largest: { ($0.net, $0.date) > ($1.net, $1.date) }
        case .smallest: { ($0.net, $1.date) < ($1.net, $0.date) }
        }
    }
    public var isByDate: Bool { self == .newest || self == .oldest }
}

extension SearchFilter {
    func matchesMore(_ t: Transaction) -> Bool {
        if !tags.isEmpty, needsEveryTag ? !tags.isSubset(of: t.tags) : tags.isDisjoint(with: t.tags) { return false }
        if let payee, t.payee != payee { return false }
        if let currency, t.currency != currency { return false }
        if let claim, t.claim != claim { return false }
        if noAccount, t.accountID != nil || t.toAccountID != nil { return false }
        if noCategory, t.categoryID != nil || t.kind == .transfer { return false }
        if hasPhotos, t.photos.isEmpty { return false }
        if isExcluded, !t.excludeFromStats && !t.excludeFromBudget { return false }
        if hasDiscount, t.discount == 0 { return false }
        return true
    }
}

public extension Database {
    /// Every picture the data needs, including the ones used as icons.
    var allPhotos: Set<String> {
        Set(transactions.flatMap(\.photos)).union((categories.map(\.icon) + accounts.map(\.icon) + savings.map(\.icon) + ledgers.map(\.icon)).compactMap(\.iconPhoto))
    }

    func openAccounts(in ledger: UUID? = nil) -> [Account] {
        ordered(for: ledger).accounts.filter { !$0.archived && $0.isOffered(in: ledger) }.sorted { $0.order < $1.order }
    }

    // MARK: Tags and payees

    func tagStyle(_ name: String) -> TagStyle { tagStyles?.first { $0.name == name } ?? TagStyle(name: name) }

    /// Every tag, in the user's order. Tags that were never arranged come last, by name.
    var arrangedTags: [TagStyle] {
        let styles = tagStyles ?? [], known = Set(styles.map(\.name))
        return styles.sorted { ($0.order, $0.name) < ($1.order, $1.name) } + allTags.filter { !known.contains($0) }.map { TagStyle(name: $0) }
    }

    var offeredTags: [String] { arrangedTags.filter { !$0.archived }.map(\.name) }

    mutating func saveTag(_ style: TagStyle) {
        var list = tagStyles ?? []
        if let i = list.firstIndex(where: { $0.name == style.name }) { list[i] = style } else { list.append(style) }
        tagStyles = list
    }

    /// Renames a tag everywhere. A name that is already taken joins the two.
    mutating func renameTag(_ old: String, to new: String) {
        guard old != new, !new.isEmpty else { return }
        changeTags { tags in
            guard tags.contains(old) else { return }
            tags = tags.map { $0 == old ? new : $0 }.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
        }
        if let i = tagStyles?.firstIndex(where: { $0.name == old }) {
            let style = tagStyles!.remove(at: i)
            if !tagStyles!.contains(where: { $0.name == new }) {
                var renamed = TagStyle(name: new)
                (renamed.color, renamed.group, renamed.archived, renamed.order) = (style.color, style.group, style.archived, style.order)
                tagStyles!.append(renamed)
            }
        }
    }

    mutating func deleteTag(_ name: String) {
        changeTags { $0.removeAll { $0 == name } }
        tagStyles?.removeAll { $0.name == name }
    }

    private mutating func changeTags(_ change: (inout [String]) -> Void) {
        for i in transactions.indices where !transactions[i].tags.isEmpty { change(&transactions[i].tags) }
        for i in recurring.indices { change(&recurring[i].template.tags) }
        for i in templates.indices { change(&templates[i].transaction.tags) }
    }

    /// Renames a payee everywhere. An empty name removes it, and a taken one joins the two.
    mutating func renamePayee(_ old: String, to new: String) {
        guard old != new, !old.isEmpty else { return }
        for i in transactions.indices where transactions[i].payee == old { transactions[i].payee = new }
        for i in recurring.indices where recurring[i].template.payee == old { recurring[i].template.payee = new }
        for i in templates.indices where templates[i].transaction.payee == old { templates[i].transaction.payee = new }
    }

    /// Notes used before, most used first. Ones from the same category come ahead of the rest.
    func noteSuggestions(for categoryID: UUID?, matching text: String, limit: Int = 8) -> [String] {
        var counts: [String: Int] = [:]
        for t in transactions where t.source == nil && t.refundOf == nil && t.claimOf == nil && !t.note.isEmpty && t.note.count <= 40 {
            guard t.note != text, text.isEmpty || t.note.localizedCaseInsensitiveContains(text) else { continue }
            counts[t.note, default: 0] += categoryID != nil && t.categoryID == categoryID ? 1000 : 1
        }
        return counts.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(limit).map(\.key)
    }

    // MARK: Categories

    /// Gives a category's colour, and its icon if wanted, to everything inside it.
    mutating func passDownLook(of id: UUID, icon: Bool) {
        guard let parent = category(id) else { return }
        for i in categories.indices where categories[i].parentID == id {
            categories[i].color = parent.color
            if icon { categories[i].icon = parent.icon }
        }
    }

    // MARK: Changing many records

    struct BatchResult: Hashable, Sendable {
        public var changed = 0
        public var skipped = 0
    }

    /// Applies the same change to many records. Refunds, reimbursements and settled claims are left alone, since they depend on each other.
    @discardableResult
    mutating func apply(_ change: BatchChange, to ids: Set<UUID>) -> BatchResult {
        var result = BatchResult()
        let refunded = Set(transactions.compactMap(\.refundOf))
        let kinds = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0.kind) })
        for i in transactions.indices where ids.contains(transactions[i].id) {
            var t = transactions[i]
            if t.refundOf != nil || t.claimOf != nil || t.claim == .settled || t.source == .claimDifference { result.skipped += 1; continue }
            if let v = change.ledgerID { t.ledgerID = v }
            if let v = change.accountID, t.kind != .transfer, t.accountID != v { t.accountID = v; t.accountAmount = nil }
            if let v = change.categoryID, (kinds[v] == .expense && t.kind == .expense) || (kinds[v] == .income && t.kind == .income) { t.categoryID = v }
            if let v = change.currency, t.currency != v, !refunded.contains(t.id) { t.currency = v; t.accountAmount = nil; t.toAmount = nil }
            if let v = change.day {
                let c = Calendar.current, time = c.dateComponents([.hour, .minute, .second], from: t.date)
                t.date = c.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0, second: time.second ?? 0, of: v) ?? v
            }
            if let v = change.note { t.note = change.addsToNote && !t.note.isEmpty ? "\(t.note) \(v)" : v }
            if let v = change.payee { t.payee = v }
            if let v = change.addTag, !t.tags.contains(v) { t.tags.append(v) }
            if let v = change.removeTag { t.tags.removeAll { $0 == v } }
            if let v = change.excludeFromBudget { t.excludeFromBudget = v }
            if let v = change.excludeFromStats { t.excludeFromStats = v }
            if let v = change.toClaim, t.kind == .expense { t.claim = v ? .pending : .none }
            if t != transactions[i] { transactions[i] = t; result.changed += 1 }
        }
        return result
    }

    // MARK: Paying from several accounts

    /// Records one purchase as a part for each account that paid. The parts have to add up to what was paid.
    @discardableResult
    mutating func saveSplit(_ t: Transaction, parts: [(account: UUID, amount: Decimal)]) -> Bool {
        let used = parts.filter { $0.amount > 0 }
        guard used.count > 1, used.reduce(Decimal(0), { $0 + $1.amount }) == t.net, t.kind != .transfer else { return false }
        let group = UUID()
        for (n, part) in used.enumerated() {
            var piece = t
            if n > 0 { piece.id = UUID(); piece.photos = [] }
            // The whole discount goes on the first part, so it is only counted once.
            piece.discount = n == 0 ? t.discount : 0
            piece.amount = part.amount + piece.discount
            piece.accountID = part.account
            piece.accountAmount = nil
            piece.splitID = group
            save(piece)
        }
        return true
    }

    /// The other parts of a purchase that was paid from several accounts.
    func otherParts(of t: Transaction) -> [Transaction] {
        guard let group = t.splitID else { return [] }
        return transactions.filter { $0.splitID == group && $0.id != t.id }
    }

    // MARK: Claims

    /// Shares one payment over several claims in the same currency, oldest first. What it doesn't cover stays unpaid.
    @discardableResult
    mutating func settleClaims(_ ids: Set<UUID>, received: Decimal, to accountID: UUID?, date: Date = Date()) -> Int {
        let list = pendingClaims.filter { ids.contains($0.id) }.sorted { $0.date < $1.date }
        guard Set(list.map(\.currency)).count == 1 else { return 0 }
        var left = received, done = 0
        for (n, claim) in list.enumerated() where left > 0 {
            let owed = claim.net - refunded(claim.id)
            guard owed > 0 else { continue }
            // Anything above the total arrives with the last one.
            let part = n == list.count - 1 ? left : min(left, owed)
            if settleClaim(claim.id, received: part, to: accountID, shortfall: .keepPending, date: max(date, claim.date)) { left -= part; done += 1 }
        }
        return done
    }
}

/// What to change on many records at once. Anything left nil stays as it is.
public struct BatchChange: Hashable, Sendable {
    public var ledgerID: UUID?
    public var accountID: UUID?
    public var categoryID: UUID?
    public var currency: String?
    /// Moves the record to this day and keeps its time.
    public var day: Date?
    public var note: String?
    public var addsToNote = false
    public var payee: String?
    public var addTag: String?
    public var removeTag: String?
    public var excludeFromBudget: Bool?
    public var excludeFromStats: Bool?
    public var toClaim: Bool?
    public init() {}
}
