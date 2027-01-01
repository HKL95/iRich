import Foundation

/// "When the description says this, file it there." The user's own rules come before any guess.
public struct CategoryRule: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    /// Looked for anywhere in the description, whatever its capitals.
    public var text: String
    public var categoryID: UUID

    public init(text: String, categoryID: UUID) { (self.text, self.categoryID) = (text, categoryID) }
}

public extension Database {
    /// The category of the longest rule that the text matches, if it is of the right kind and still in use.
    func ruleCategory(for text: String, kind: CategoryKind) -> UUID? {
        let found = (categoryRules ?? []).filter { rule in
            !rule.text.isEmpty && text.range(of: rule.text, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                && category(rule.categoryID).map { $0.kind == kind && !$0.archived } == true
        }
        return found.max { $0.text.count < $1.text.count }?.categoryID
    }

    /// Adds a rule, replacing one for the same words.
    mutating func saveRule(_ rule: CategoryRule) {
        var rule = rule
        rule.text = rule.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rule.text.isEmpty, category(rule.categoryID) != nil else { return }
        var rules = (categoryRules ?? []).filter { $0.id == rule.id || $0.text.caseInsensitiveCompare(rule.text) != .orderedSame }
        if let i = rules.firstIndex(where: { $0.id == rule.id }) { rules[i] = rule } else { rules.append(rule) }
        categoryRules = rules
    }

    mutating func deleteRules(_ ids: Set<UUID>) {
        categoryRules?.removeAll { ids.contains($0.id) }
        if categoryRules?.isEmpty == true { categoryRules = nil }
    }
}

/// What was chosen for the same shop before, so a correction is remembered.
public struct PayeeMemory: Sendable {
    private var shops: [String: UUID] = [:]
    private var words: [String: UUID] = [:]

    /// Words that many unrelated payments share.
    private static let common: Set<String> = ["payment", "transfer", "card", "purchase", "paynow", "neft", "imps", "rtgs", "giro", "bank", "debit", "credit",
                                              "online", "order", "india", "singapore", "limited", "private", "pay", "pos", "upi", "the", "from", "received", "paid"]

    public init(_ db: Database) {
        var counts: [String: [UUID: Int]] = [:]
        for t in db.transactions.sorted(by: { $0.date < $1.date }) where t.kind != .transfer {
            guard let category = t.categoryID, db.category(category)?.archived == false else { continue }
            let key = Self.shop(t.payee)
            if !key.isEmpty { shops[key] = category }
            if let word = Self.name(t.payee) { counts[word, default: [:]][category, default: 0] += 1 }
        }
        words = counts.compactMapValues { uses in uses.max { ($0.value, $1.key.uuidString) < ($1.value, $0.key.uuidString) }?.key }
    }

    /// The same shop first, then the category most used for its name, such as "grab" in "GRAB *RIDE 8812".
    public func category(for payee: String, kind: CategoryKind, in db: Database) -> UUID? {
        for found in [shops[Self.shop(payee)], Self.name(payee).flatMap { words[$0] }] {
            if let found, db.category(found)?.kind == kind { return found }
        }
        return nil
    }

    static func shop(_ text: String) -> String { text.lowercased().split { !$0.isLetter }.prefix(2).joined(separator: " ") }

    /// The first word that says who it is.
    public static func name(_ payee: String) -> String? {
        payee.lowercased().split { !$0.isLetter }.map(String.init).first { $0.count >= 3 && !common.contains($0) }
    }
}

public extension Database {
    /// A rule, then what was chosen before, then the usual words for each starter category.
    func guessCategory(for text: String, kind: CategoryKind, memory: PayeeMemory) -> UUID? {
        ruleCategory(for: text, kind: kind) ?? memory.category(for: text, kind: kind, in: self) ?? SmartEntry.category(for: text.lowercased(), kind: kind, in: self)
    }
}
