import Foundation

/// Reads a sentence, a spoken phrase or a receipt into a draft transaction, entirely on the device.
public struct SmartEntry: Sendable {
    private static let words: [(category: String, keys: [String])] = [
        ("Groceries", ["grocer", "supermarket", "fairprice", "sheng siong", "cold storage", "instamart", "bigbasket", "blinkit", "zepto", "nature's basket", "ntuc", "giant", "tesco", "walmart", "lotus's", "aeon", "超市", "买菜"]),
        ("Coffee & snacks", ["coffee", "latte", "tea", "snack", "starbucks", "bubble", "咖啡", "奶茶", "零食"]),
        ("Eating out", ["breakfast", "lunch", "dinner", "restaurant", "food", "meal", "mcdonald", "kfc", "swiggy", "zomato", "foodpanda", "deliveroo", "pizza", "burger", "cafe", "早餐", "午餐", "午饭", "晚餐", "晚饭", "吃饭", "外卖"]),
        ("Taxi", ["taxi", "grab", "uber", "gojek", "cab", "打车", "滴滴"]),
        ("Public transport", ["bus", "mrt", "train", "metro", "subway", "地铁", "公交"]),
        ("Fuel & parking", ["petrol", "fuel", "parking", "gas station", "indian oil", "shell", "caltex", "esso", "petronas", "bharat petroleum", "加油", "停车"]),
        ("Clothes", ["clothes", "shirt", "shoes", "uniqlo", "zara", "h&m", "myntra", "衣服", "鞋"]),
        ("Household", ["household", "furniture", "ikea", "amazon", "flipkart", "shopee", "lazada", "日用品", "家具"]),
        ("Electronics", ["laptop", "headphone", "charger", "手机", "电脑"]),
        ("Rent & mortgage", ["rent", "mortgage", "房租", "房贷"]),
        ("Utilities", ["electricity", "water bill", "utilities", "水费", "电费"]),
        ("Phone & internet", ["phone bill", "internet", "broadband", "airtel", "jio", "singtel", "starhub", "maxis", "vodafone", "mobile plan", "话费", "宽带"]),
        ("Medical", ["doctor", "clinic", "hospital", "pharmacy", "medicine", "医院", "药"]),
        ("Fitness", ["gym", "yoga", "健身"]),
        ("Movies & shows", ["movie", "cinema", "pvr", "inox", "golden village", "concert", "电影"]),
        ("Subscriptions", ["netflix", "spotify", "subscription", "icloud", "会员"]),
        ("Games", ["game", "steam", "游戏"]),
        ("Flights", ["flight", "airline", "airlines", "indigo", "air india", "scoot", "airasia", "jetstar", "机票"]),
        ("Hotels", ["hotel", "airbnb", "酒店"]),
        ("Education", ["tuition", "course", "textbook", "学费", "课程"]),
        ("Gifts", ["gift", "present", "红包", "礼物"]),
        ("Salary", ["salary", "payroll", "wage", "工资", "薪水"]),
        ("Bonus", ["bonus", "奖金"]),
        ("Investment", ["dividend", "interest received", "分红", "利息"]),
    ]
    private static let incomeWords = ["salary", "payroll", "wage", "bonus", "received", "income", "earned", "dividend", "refund", "收入", "工资", "薪水", "奖金", "收到", "分红"]
    private static let transferWords = ["transfer", "moved", "top up", "转账", "转到", "充值"]
    private static let symbols: [(String, String)] = [
        // "US$" contains "S$", so it has to come first.
        ("US$", "USD"), ("S$", "SGD"), ("HK$", "HKD"), ("A$", "AUD"), ("NT$", "TWD"), ("RM", "MYR"),
        ("€", "EUR"), ("£", "GBP"), ("₹", "INR"), ("฿", "THB"), ("₩", "KRW"),
    ]

    public static func parse(_ text: String, in db: Database, now: Date = Date()) -> Transaction? {
        parse(text, in: db, now: now, amount: amount(in: text))
    }

    private static func parse(_ text: String, in db: Database, now: Date, amount: Decimal?) -> Transaction? {
        guard let amount, amount > 0 else { return nil }
        let lower = text.lowercased()
        let p = db.periods
        var kind: TransactionKind = .expense
        if incomeWords.contains(where: { contains(lower, $0) }) { kind = .income }
        // Longest name first, so "DBS Savings" wins over "DBS".
        var rest = lower
        var mentioned: [(position: Int, account: Account)] = []
        for account in db.accounts.filter({ !$0.archived && $0.name.count > 1 }).sorted(by: { $0.name.count > $1.name.count }) {
            guard let range = rest.range(of: account.name.lowercased()) else { continue }
            mentioned.append((rest.distance(from: rest.startIndex, to: range.lowerBound), account))
            rest.replaceSubrange(range, with: String(repeating: " ", count: account.name.count))
        }
        mentioned.sort { $0.position < $1.position }
        if transferWords.contains(where: { contains(lower, $0) }), mentioned.count >= 2 { kind = .transfer }

        let account = mentioned.first?.account ?? db.account(db.settings.defaultAccountID)
        var currency = account?.currency ?? db.settings.baseCurrency
        if let match = symbols.first(where: { text.contains($0.0) && ($0.0 != "RM" || text.range(of: #"\bRM\s?\d"#, options: .regularExpression) != nil) }) {
            currency = match.1
        } else if let code = text.range(of: #"\b(SGD|USD|EUR|GBP|JPY|CNY|HKD|TWD|MYR|THB|AUD|INR|KRW|IDR|PHP|VND)\b"#, options: .regularExpression) {
            currency = String(text[code])
        }

        var t = Transaction(ledgerID: db.settings.defaultLedgerID, kind: kind, amount: amount, currency: currency, date: date(in: lower, p, now: now))
        t.accountID = account?.id
        if kind == .transfer {
            t.toAccountID = mentioned[1].account.id
        } else {
            t.categoryID = category(for: lower, kind: kind == .income ? .income : .expense, in: db)
        }
        t.note = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ").prefixString(120)
        return t
    }

    /// Reads recognised receipt lines, preferring the grand total over item prices.
    public static func parseReceipt(_ lines: [String], in db: Database, now: Date = Date()) -> Transaction? {
        let strong = ["grand total", "total amount", "amount paid", "total due", "实付", "合计", "总计"]
        let skip = ["subtotal", "sub total", "sub-total", "total qty", "total item", "total saving", "tax total", "change"]
        func find(_ match: (String) -> Bool) -> Decimal? {
            for (i, line) in lines.enumerated() {
                let l = line.lowercased()
                guard match(l), !skip.contains(where: l.contains) else { continue }
                if let value = money(in: line) { return value }
                // Text recognition often puts the figure on its own line.
                if i + 1 < lines.count, let value = money(in: lines[i + 1]) { return value }
            }
            return nil
        }
        let total = find { l in strong.contains { l.contains($0) } }
            ?? find { $0.contains("total") }
            ?? lines.compactMap(money(in:)).max()
        guard var t = parse(lines.joined(separator: "\n"), in: db, now: now, amount: total) else { return nil }
        if t.kind == .transfer {
            t.kind = .expense
            t.toAccountID = nil
        }
        t.payee = lines.first { $0.contains(where: \.isLetter) }?.trimmingCharacters(in: .whitespaces).prefixString(40) ?? ""
        t.note = ""
        return t
    }

    static func contains(_ text: String, _ word: String) -> Bool {
        guard word.first?.isASCII == true else { return text.contains(word) }
        return text.range(of: "\\b" + NSRegularExpression.escapedPattern(for: word), options: .regularExpression) != nil
    }

    private static func matches(_ pattern: String, _ text: String) -> [[String]] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { m in
            (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : ns.substring(with: m.range(at: $0)) }
        }
    }

    /// An amount written with two decimals, as receipts print them.
    private static func money(in line: String) -> Decimal? {
        matches(#"(\d{1,3}(?:,\d{3})+|\d+)\.(\d{2})(?!\d)"#, line).compactMap {
            Decimal(string: $0[1].replacingOccurrences(of: ",", with: "") + "." + $0[2])
        }.last
    }

    static func amount(in text: String) -> Decimal? {
        // Take dates and times out first so their digits aren't read as money.
        var clean = text
        for pattern in [#"\d{4}[-/.年]\d{1,2}[-/.月]\d{1,2}日?"#, #"\b\d{1,2}[/-]\d{1,2}([/-]\d{2,4})?\b"#, #"\d{1,2}月\d{1,2}[日号]"#,
                        #"\b\d{1,2}:\d{2}(:\d{2})?\s?([ap]m)?\b"#, #"\b\d{1,2}\s?[ap]m\b"#, #"\b\d+ days? ago\b"#] {
            clean = clean.replacingOccurrences(of: pattern, with: " ", options: [.regularExpression, .caseInsensitive])
        }
        let number = #"(\d{1,3}(?:,\d{3})+(?:\.\d+)?|\d+(?:\.\d+)?)"#
        func value(_ s: String) -> Decimal? { Decimal(string: s.replacingOccurrences(of: ",", with: "")) }
        if let m = matches(#"(?:[$€£¥₹฿₩]|\bRM)\s?"# + number, clean).first { return value(m[1]) }
        if let m = matches(number + #"\s?(?:dollars?|bucks|元|块|sgd|usd|cny|eur|myr|jpy)"#, clean).first { return value(m[1]) }
        // Prefer figures with decimals: "2 coffees 9.80" means 9.80.
        let all = matches(number, clean).map { $0[1] }
        return (all.first { $0.contains(".") } ?? all.last).flatMap(value)
    }

    private static func date(in text: String, _ p: Periods, now: Date) -> Date {
        let c = p.calendar
        func back(_ days: Int) -> Date { c.date(byAdding: .day, value: -days, to: now)! }
        if text.contains("前天") || text.contains("day before yesterday") { return back(2) }
        if text.contains("yesterday") || text.contains("昨天") { return back(1) }
        if let m = matches(#"\b(\d{1,3}) days? ago\b"#, text).first, let n = Int(m[1]) { return back(n) }
        if let m = matches(#"(\d{4})[-/.年](\d{1,2})[-/.月](\d{1,2})"#, text).first, let d = day(c, m[1], m[2], m[3], now) { return d }
        if let m = matches(#"\b(\d{1,2})[/-](\d{1,2})[/-](\d{4}|\d{2})\b"#, text).first {
            let year = m[3].count == 2 ? "20" + m[3] : m[3]
            if let d = day(c, year, m[2], m[1], now) ?? day(c, year, m[1], m[2], now) { return d }
        }
        let names = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
        if let i = names.firstIndex(where: { contains(text, $0) }) {
            let gap = (c.component(.weekday, from: now) - 1 - i + 7) % 7
            return back(gap == 0 ? 7 : gap)
        }
        return now
    }

    /// Rejects impossible and future dates, which are usually misread digits.
    private static func day(_ c: Calendar, _ y: String, _ m: String, _ d: String, _ now: Date) -> Date? {
        var parts = DateComponents()
        parts.year = Int(y); parts.month = Int(m); parts.day = Int(d); parts.hour = 12
        guard parts.isValidDate(in: c), let date = c.date(from: parts), date <= now.addingTimeInterval(86400) else { return nil }
        return date
    }

    static func category(for text: String, kind: CategoryKind, in db: Database) -> UUID? {
        let open = db.categories.filter { $0.kind == kind && !$0.archived }
        // The user's rules come first, then their own category names, then the word list.
        if let ruled = db.ruleCategory(for: text, kind: kind) { return ruled }
        if let own = open.filter({ $0.name.count > 1 && contains(text, $0.name.lowercased()) }).max(by: { $0.name.count < $1.name.count }) { return own.id }
        for row in words where row.keys.contains(where: { contains(text, $0) }) {
            if let match = open.first(where: { $0.id == Database.starterID(row.category, kind) || $0.name == row.category }) { return match.id }
        }
        return nil
    }
}

extension String {
    func prefixString(_ count: Int) -> String { String(prefix(count)) }
}
