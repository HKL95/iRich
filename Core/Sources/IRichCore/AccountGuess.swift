import Foundation

/// What an account's name says about it.
public struct AccountGuess: Hashable, Sendable {
    /// nil when the name gives nothing away.
    public var type: AccountType?
    /// A heading of its own, such as Retirement. Empty means the heading of the type.
    public var group = ""
    public var icon: String
    public var color: String

    /// `isRepaid` is true when the file records repayments to the account, as for a credit card.
    public init(_ name: String, isRepaid: Bool = false) {
        let text = Brand.plain(name), brand = Brand.match(name)
        func has(_ words: String...) -> Bool {
            words.contains { word in word.unicodeScalars.contains { $0.value > 0x2E80 } ? text.contains(word) : text.contains(" \(word) ") }
        }
        let isCard = has("card", "cards", "visa", "mastercard", "master", "amex", "卡")
        if has("prepaid", "gift card", "预付") || brand?.kind == .prepaid { type = .prepaid }
        else if has("debit", "储蓄卡", "借记卡") { type = .bank }
        else if has("credit", "creditcard", "信用卡", "花呗", "spaylater") { type = .creditCard }
        else if brand?.kind == .pension || has("pension", "retirement", "401k", "superannuation", "ira", "srs", "养老") { type = .savings; group = tr("Retirement") }
        else if has("invest", "investment", "investments", "investing", "brokerage", "broker", "stock", "stocks", "shares", "securities", "crypto", "etf", "unit trust", "robo", "证券", "基金", "股票", "投资") { type = .investment }
        // Not .loan, which needs terms that a name can't give.
        else if brand?.kind == .studentLoan || has("loan", "mortgage", "tax", "taxes", "贷款", "房贷", "车贷") { type = .payable }
        else if brand?.id != "cashapp", has("cash", "现金", "現金") { type = .cash }
        else if has("wallet", "ewallet", "钱包", "零钱") { type = .eWallet }
        else if has("saving", "savings", "fixed deposit", "定期", "存款") { type = .savings }
        else if let kind = brand?.kind, kind != .phone {
            switch kind {
            // A bank account isn't repaid, but the bank's credit card is.
            case .bank: type = isCard || isRepaid ? .creditCard : .bank
            case .broker: type = .investment
            case .wallet: type = isRepaid ? .creditCard : .eWallet
            case .card: type = .creditCard
            default: type = nil
            }
        }
        else if has("bank", "banking", "current account", "checking", "chequing", "银行", "銀行") { type = isCard || isRepaid ? .creditCard : .bank }
        else if has("visa", "mastercard") { type = .creditCard }
        else if Self.isMoney(text) { type = .cash }
        else if isRepaid { type = isCard ? .creditCard : .payable }
        else { type = nil }

        icon = brand?.icon ?? (has("tax", "taxes") ? "doc.text" : (type ?? .other).icon)
        color = brand?.nearestColor ?? Self.color(type)
    }

    /// Colours that tell the types apart in the list.
    static func color(_ type: AccountType?) -> String {
        switch type {
        case .cash: "green"
        case .bank: "blue"
        case .eWallet: "teal"
        case .creditCard: "purple"
        case .investment: "orange"
        case .savings: "cyan"
        case .prepaid: "mint"
        case .loan, .payable: "red"
        case .receivable: "yellow"
        case .allowance: "pink"
        case .other, nil: "gray"
        }
    }

    /// Whether the name is only that of a currency, which people use for foreign notes they hold.
    private static func isMoney(_ text: String) -> Bool {
        let codes = ["sgd", "myr", "usd", "eur", "gbp", "jpy", "cny", "rmb", "hkd", "twd", "idr", "thb", "vnd", "php", "krw", "inr", "aud", "nzd", "cad", "chf", "aed", "mop"]
        let units = ["dollar", "yen", "yuan", "renminbi", "ringgit", "rupiah", "repiah", "baht", "euro", "pound", "won", "peso", "rupee", "dong", "franc", "人民币", "日元", "日圆", "港币", "美元", "新币", "马币", "欧元", "英镑", "台币", "韩元", "泰铢"]
        let places = ["singapore", "malaysian", "malaysia", "us", "american", "hong", "kong", "taiwan", "new", "japanese", "chinese", "indonesian", "thai", "vietnamese", "philippine", "korean", "indian", "australian", "zealand", "canadian", "swiss", "british", "sterling", "notes"]
        let words = text.split(separator: " ").map(String.init)
        func isUnit(_ word: String) -> Bool { codes.contains(word) || units.contains(word) || word.hasSuffix("s") && units.contains(String(word.dropLast())) }
        return words.contains(where: isUnit) && words.allSatisfy { isUnit($0) || places.contains($0) }
    }
}

public extension Account {
    /// The heading the account sits under.
    var heading: String { group.isEmpty ? type.title : group }

    /// Still looks the way an import made it: grey, with the plain icon of its type.
    var isUntouched: Bool { color == "gray" && icon == type.icon && loan == nil }

    /// The account with the type, heading, icon and colour its name suggests. Balances are never part of this.
    /// nil when there is nothing to improve, or when the user has already dressed it up.
    func sorted() -> Account? {
        guard isUntouched else { return nil }
        // An import calls whatever gets repaid a debt, which for a bank means its credit card.
        let guess = AccountGuess(name, isRepaid: type == .payable || type == .creditCard)
        var new = self
        if let better = guess.type, type == .other || type == .payable && better == .creditCard {
            new.type = better
            if group.isEmpty { new.group = guess.group }
        }
        new.icon = guess.icon.hasPrefix("brand:") || guess.type == new.type ? guess.icon : new.type.icon
        new.color = guess.icon.hasPrefix("brand:") ? guess.color : AccountGuess.color(new.type)
        return new == self ? nil : new
    }
}

public extension Database {
    /// Accounts that an import left in Other or without an icon, as they would look once sorted.
    var accountsToSort: [Account] { accounts.filter { !$0.archived }.compactMap { $0.sorted() } }

    /// Sorts them. Returns the ids of those that changed.
    @discardableResult
    mutating func sortAccounts() -> [UUID] {
        let better = accountsToSort
        for account in better { if let i = accounts.firstIndex(where: { $0.id == account.id }) { accounts[i] = account } }
        return better.map(\.id)
    }
}
