import Foundation

/// The two formats banks offer for money apps, OFX (also called QFX) and QIF, turned into the table that
/// the spreadsheet import reads, so accounts, categories, duplicates and Undo work the same way.
enum BankFiles {
    private static let header = ["Date", "Amount", "Currency", "Account", "Payee", "Note", "Category", "Subcategory", "Transfers", "Name", "CurrentBalance"]

    private static func row(date: String = "", amount: String = "", currency: String = "", account: String = "", payee: String = "", note: String = "",
                            category: String = "", sub: String = "", transfer: String = "", name: String = "", balance: String = "") -> [String] {
        [date, amount, currency, account, payee, note, category, sub, transfer, name, balance]
    }

    /// A plus marks money coming in, so a file with no payments at all isn't taken for one.
    private static func signed(_ amount: Decimal) -> String { amount > 0 ? "+\(amount)" : "\(amount)" }

    /// nil when the text is neither.
    static func table(_ text: String) -> [[String]]? {
        let start = text.prefix(600).trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}")))
        if start.hasPrefix("OFXHEADER") || start.range(of: "<OFX>", options: .caseInsensitive) != nil { return ofx(text) }
        if ["!Type:", "!Account", "!Option:"].contains(where: { start.lowercased().hasPrefix($0.lowercased()) }) { return qif(text) }
        return nil
    }

    // MARK: OFX

    private static func ofx(_ text: String) -> [[String]] {
        // Older files are SGML, where a value ends at the next tag or line rather than at a closing tag.
        func value(_ tag: String, in block: Substring) -> String {
            guard let open = block.range(of: "<\(tag)>", options: .caseInsensitive) else { return "" }
            let rest = block[open.upperBound...]
            let raw = rest.prefix { $0 != "<" && !$0.isNewline }
            return raw.trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
                .replacingOccurrences(of: "&apos;", with: "'").replacingOccurrences(of: "&quot;", with: "\"")
                .replacingOccurrences(of: "&amp;", with: "&")
        }
        func blocks(_ tag: String, in part: Substring) -> [Substring] {
            var found: [Substring] = [], rest = part
            while let open = rest.range(of: "<\(tag)>", options: .caseInsensitive) {
                rest = rest[open.upperBound...]
                let end = rest.range(of: "</\(tag)>", options: .caseInsensitive)
                found.append(rest[..<(end?.lowerBound ?? rest.endIndex)])
                if let end { rest = rest[end.upperBound...] }
            }
            return found
        }
        func amount(_ raw: String) -> Decimal? { Decimal(string: raw.replacingOccurrences(of: ",", with: raw.contains(".") ? "" : ".")) }

        var table = [header]
        let all = text[...]
        let bank = value("ORG", in: all)
        var statements = blocks("STMTRS", in: all) + blocks("CCSTMTRS", in: all)
        if statements.isEmpty { statements = [all] }
        for statement in statements {
            let number = value("ACCTID", in: statement)
            let card = statement.range(of: "<CCACCTFROM>", options: .caseInsensitive) != nil
            var account = [bank, card ? "credit card" : "", String(number.suffix(4))].filter { !$0.isEmpty }.joined(separator: " ")
            if account.isEmpty { account = card ? "Credit card" : "Bank account" }
            let currency = value("CURDEF", in: statement)
            for entry in blocks("STMTTRN", in: statement) {
                let day = value("DTPOSTED", in: entry)
                guard day.count >= 8, let money = amount(value("TRNAMT", in: entry)) else { continue }
                let date = "\(day.prefix(4))-\(day.dropFirst(4).prefix(2))-\(day.dropFirst(6).prefix(2))"
                var payee = value("NAME", in: entry)
                let memo = value("MEMO", in: entry)
                if payee.isEmpty { payee = memo }
                table.append(row(date: date, amount: signed(money), currency: currency, account: account, payee: payee, note: memo == payee ? "" : memo))
            }
            if let ledger = blocks("LEDGERBAL", in: statement).first, let balance = amount(value("BALAMT", in: ledger)) {
                table.append(row(name: account, balance: "\(balance)"))
            }
        }
        return table
    }

    // MARK: QIF

    private static func qif(_ text: String) -> [[String]] {
        var table = [header]
        var account = "", type = "", listing = false
        var fields: [Character: String] = [:]
        var splits: [(category: String, memo: String, amount: String)] = []
        var records: [(account: String, fields: [Character: String], splits: [(category: String, memo: String, amount: String)])] = []
        for line in text.split(whereSeparator: \.isNewline).map({ $0.trimmingCharacters(in: .whitespaces) }) where !line.isEmpty {
            let code = line.first!, rest = String(line.dropFirst())
            if code == "!" {
                let lower = rest.lowercased()
                listing = lower.hasPrefix("account")
                if lower.hasPrefix("type:") { type = String(lower.dropFirst(5)) }
                fields = [:]
                splits = []
                continue
            }
            if code == "^" {
                // A list of accounts names them, and the last one named owns what follows.
                if listing { account = fields["N"] ?? account }
                else if ["bank", "cash", "ccard", "oth a", "oth l", ""].contains(type), fields["D"] != nil { records.append((account, fields, splits)) }
                fields = [:]
                splits = []
                continue
            }
            switch code {
            case "S": splits.append((rest, "", ""))
            case "E" where !splits.isEmpty: splits[splits.count - 1].memo = rest
            case "$" where !splits.isEmpty: splits[splits.count - 1].amount = rest
            default: fields[code] = rest
            }
        }
        // QIF comes from American software, so the month is first unless a date shows otherwise.
        let dates = records.map { ($0.fields["D"] ?? "").replacingOccurrences(of: "'", with: "/").replacingOccurrences(of: " ", with: "") }
        let monthFirst = NumericDate.isMonthFirst(dates) ?? true
        for (record, raw) in zip(records, dates) {
            var parts = raw.split { !$0.isNumber }.compactMap { Int($0) }
            guard parts.count == 3 else { continue }
            if parts[0] < 1000 {
                if !monthFirst { parts.swapAt(0, 1) }
                parts = [parts[2] < 100 ? parts[2] + (parts[2] < 70 ? 2000 : 1900) : parts[2], parts[0], parts[1]]
            }
            let date = String(format: "%04d-%02d-%02d", parts[0], parts[1], parts[2])
            let lines = record.splits.isEmpty ? [(record.fields["L"] ?? "", record.fields["M"] ?? "", record.fields["T"] ?? record.fields["U"] ?? "")] : record.splits
            for (label, memo, figure) in lines {
                guard let money = Decimal(string: figure.replacingOccurrences(of: ",", with: "")) else { continue }
                var category = "", sub = "", transfer = ""
                // A category in square brackets is the account at the other end of a transfer. A class follows a slash.
                let name = label.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
                if name.hasPrefix("["), name.hasSuffix("]") { transfer = String(name.dropFirst().dropLast()) }
                else {
                    let path = name.split(separator: ":", maxSplits: 1).map(String.init)
                    category = path.first ?? ""
                    sub = path.count > 1 ? path[1] : ""
                }
                // The opening balance is written as a transfer of an account to itself.
                if !transfer.isEmpty, transfer == record.account || record.fields["P"] == "Opening Balance" { continue }
                table.append(row(date: date, amount: signed(money), account: record.account.isEmpty ? "QIF account" : record.account,
                                 payee: record.fields["P"] ?? "", note: memo, category: category, sub: sub, transfer: transfer))
            }
        }
        return table
    }
}
