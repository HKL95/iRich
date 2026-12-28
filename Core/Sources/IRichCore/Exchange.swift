import Foundation

public enum CSV {
    public static func parse(_ text: String) -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], field = "", quoted = false
        let body = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        let first = body.prefix { !$0.isNewline }
        let separator: Character = first.filter { $0 == "\t" }.count > first.filter { $0 == "," }.count ? "\t"
            : first.filter { $0 == ";" }.count > first.filter { $0 == "," }.count ? ";" : ","
        var previousQuote = false
        for c in body {
            if quoted {
                if c == "\"" { quoted = false; previousQuote = true } else { field.append(c) }
                continue
            }
            if c == "\"" {
                if previousQuote { field.append("\"") }
                quoted = true
            } else if c == separator {
                row.append(field); field = ""
            } else if c.isNewline {
                row.append(field); field = ""
                if row != [""] { rows.append(row) }
                row = []
            } else { field.append(c) }
            previousQuote = false
        }
        row.append(field)
        if row != [""] { rows.append(row) }
        return rows
    }

    public static func write(_ rows: [[String]]) -> String {
        rows.map { row in
            row.map { value in
                // A leading = or @ would run as a formula when the file is opened in Excel.
                let safe = value.first.map { "=@".contains($0) } == true ? "'" + value : value
                return safe.contains { ",\"\n\r".contains($0) } ? "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : safe
            }.joined(separator: ",")
        }.joined(separator: "\r\n") + "\r\n"
    }
}

public struct ImportPreview: Sendable {
    public struct Row: Identifiable, Sendable {
        public var id: Int
        public var transaction: Transaction
        public var categoryName: String
        public var parentName: String
        public var accountName: String
        public var toAccountName: String
        public var isDuplicate: Bool
    }
    public var rows: [Row] = []
    /// Lines that could not be read, numbered as in the file.
    public var skipped: [Int] = []
}

public enum ImportError: LocalizedError {
    case noHeader
    public var errorDescription: String? {
        tr("No heading row with a date and an amount was found. The file needs columns such as Date, Type, Amount, Category, Account and Note.")
    }
}

public extension Database {
    static let exportHeader = ["Date", "Type", "Amount", "Currency", "Discount", "Fee", "Category", "Subcategory", "Account", "To account",
                               "Received", "Payee", "Note", "Tags", "Place", "Ledger", "Reimbursement", "Refund"]

    func exportRows(_ list: [Transaction]) -> [[String]] {
        let format = Database.dateFormat("yyyy-MM-dd HH:mm:ss", periods.calendar)
        return [Database.exportHeader] + list.sorted { $0.date > $1.date }.map { t in
            let own = category(t.categoryID), parent = category(own?.parentID)
            return [format.string(from: t.date), t.kind.rawValue.capitalized, "\(t.amount)", t.currency, "\(t.discount)", "\(t.fee)",
                    (parent ?? own)?.name ?? "", parent == nil ? "" : own!.name, account(t.accountID)?.name ?? "", account(t.toAccountID)?.name ?? "",
                    t.toAmount.map { "\($0)" } ?? "", t.payee, t.note, t.tags.joined(separator: "#"), t.place, ledger(t.ledgerID)?.name ?? "",
                    t.claim == .none ? "" : t.claim.rawValue.capitalized, t.refundOf == nil ? "" : "Yes"]
        }
    }

    internal static func dateFormat(_ format: String, _ calendar: Calendar) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.dateFormat = format
        f.isLenient = false
        return f
    }

    /// Reads bills exported by iRich, WeChat Pay, Alipay, or any sheet with clear headings.
    func previewImport(_ text: String) throws -> ImportPreview {
        let names: [String: [String]] = [
            "date": ["date", "time", "transaction date", "交易时间", "日期", "时间", "交易创建时间"],
            "kind": ["type", "income/expense", "收/支", "类型", "收支类型"],
            "amount": ["amount", "sum", "value", "金额", "金额(元)", "金额（元）"],
            "currency": ["currency", "币种", "货币"], "discount": ["discount", "优惠"], "fee": ["fee", "手续费"],
            "category": ["category", "分类", "交易分类", "一级分类", "类别"], "sub": ["subcategory", "二级分类", "子分类"],
            "account": ["account", "from account", "账户", "支付方式", "收/付款方式", "账户1"], "to": ["to account", "转入账户", "账户2"],
            "received": ["received"], "payee": ["payee", "merchant", "交易对方", "商家"],
            "note": ["note", "notes", "memo", "description", "remark", "备注", "商品", "商品说明"],
            "tags": ["tags", "tag", "标签"], "place": ["place", "location", "地点"], "ledger": ["ledger", "book", "账本"],
            "claim": ["reimbursement"], "refund": ["refund"], "status": ["status", "当前状态", "交易状态"],
        ]
        let table = CSV.parse(text)
        var columns: [String: Int] = [:]
        var headerIndex: Int?
        // WeChat and Alipay put a page of details above the heading row.
        for (i, row) in table.prefix(60).enumerated() {
            let cells = row.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            var found: [String: Int] = [:]
            for (key, options) in names {
                for option in options { if let c = cells.firstIndex(of: option) { found[key] = c; break } }
            }
            if found["date"] != nil, found["amount"] != nil { columns = found; headerIndex = i; break }
        }
        guard let headerIndex else { throw ImportError.noHeader }

        let p = periods
        let formats = ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy/MM/dd HH:mm:ss", "yyyy/MM/dd HH:mm", "yyyy-MM-dd", "yyyy/MM/dd",
                       "yyyy.MM.dd", "dd/MM/yyyy HH:mm", "dd/MM/yyyy", "MM/dd/yyyy", "dd MMM yyyy", "yyyy年MM月dd日"].map { Database.dateFormat($0, p.calendar) }
        let existing = Set(transactions.map(Self.fingerprint))
        var preview = ImportPreview()
        for (i, row) in table.enumerated() where i > headerIndex {
            func cell(_ key: String) -> String {
                guard let c = columns[key], c < row.count else { return "" }
                let value = row[c].trimmingCharacters(in: .whitespacesAndNewlines)
                return value == "/" ? "" : value
            }
            func number(_ key: String) -> Decimal? {
                let digits = cell(key).filter { $0.isASCII && ($0.isNumber || $0 == "." || $0 == "-") }
                return digits.isEmpty ? nil : Decimal(string: digits)
            }
            guard let raw = number("amount"), raw != 0, let date = formats.lazy.compactMap({ $0.date(from: cell("date")) }).first else {
                preview.skipped.append(i + 1); continue
            }
            // Closed or refunded orders never took any money.
            if ["交易关闭", "已全额退款"].contains(where: cell("status").contains) { preview.skipped.append(i + 1); continue }
            // WeChat writes "/" for moves between your own balances, which are neither income nor expense.
            if let c = columns["kind"], c < row.count, row[c].trimmingCharacters(in: .whitespaces) == "/" { preview.skipped.append(i + 1); continue }
            let kindText = cell("kind").lowercased()
            let kind: TransactionKind
            if kindText.contains("transfer") || kindText.contains("转账") { kind = .transfer }
            else if kindText.contains("income") || kindText.contains("收入") { kind = .income }
            else if kindText.contains("expense") || kindText.contains("支出") { kind = .expense }
            else if kindText.isEmpty { kind = raw < 0 || columns["kind"] == nil && !cell("amount").hasPrefix("+") ? .expense : .income }
            else { preview.skipped.append(i + 1); continue }

            let book = ledgers.first { !cell("ledger").isEmpty && $0.name.caseInsensitiveCompare(cell("ledger")) == .orderedSame }
            let from = accounts.first { $0.name.caseInsensitiveCompare(cell("account")) == .orderedSame }
            let currency = cell("currency").isEmpty ? from?.currency ?? settings.baseCurrency : cell("currency").uppercased()
            var t = Transaction(ledgerID: book?.id ?? settings.defaultLedgerID, kind: kind, amount: abs(raw), currency: currency, date: date)
            t.discount = min(max(number("discount") ?? 0, 0), abs(raw))
            t.fee = max(number("fee") ?? 0, 0)
            t.toAmount = kind == .transfer ? number("received") : nil
            t.payee = cell("payee")
            t.note = cell("note")
            t.tags = cell("tags").split(whereSeparator: { "#,;".contains($0) }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            t.place = cell("place")
            if kind == .expense, let claim = ClaimState(rawValue: cell("claim").lowercased()) { t.claim = claim }
            t.source = .imported
            let sub = cell("sub")
            preview.rows.append(.init(id: i, transaction: t, categoryName: sub.isEmpty ? cell("category") : sub,
                                      parentName: sub.isEmpty ? "" : cell("category"), accountName: cell("account"), toAccountName: cell("to"),
                                      isDuplicate: existing.contains(Self.fingerprint(t))))
        }
        return preview
    }

    private static func fingerprint(_ t: Transaction) -> String {
        "\(Int(t.date.timeIntervalSince1970 / 60))|\(t.kind.rawValue)|\(t.amount)|\(t.currency)|\(t.payee)|\(t.note)"
    }

    /// Saves previewed rows, creating any categories and accounts they name.
    @discardableResult
    mutating func importRows(_ rows: [ImportPreview.Row]) -> Int {
        func findAccount(_ name: String, _ currency: String) -> UUID? {
            guard !name.isEmpty else { return nil }
            if let match = accounts.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) { return match.id }
            let new = Account(name: name, type: .other, currency: currency, color: "gray")
            accounts.append(new)
            return new.id
        }
        func findCategory(_ name: String, _ kind: CategoryKind, parent: UUID?) -> UUID? {
            guard !name.isEmpty else { return nil }
            if let match = categories.first(where: {
                $0.kind == kind && $0.name.caseInsensitiveCompare(name) == .orderedSame && (parent == nil || $0.parentID == parent)
            }) { return match.id }
            let base = category(parent)
            let new = Category(kind: kind, name: name, icon: base?.icon ?? "tag", color: base?.color ?? "gray", parentID: parent, order: categories.count)
            categories.append(new)
            return new.id
        }
        for row in rows {
            var t = row.transaction
            t.accountID = findAccount(row.accountName, t.currency)
            if t.kind == .transfer {
                t.toAccountID = findAccount(row.toAccountName, t.currency)
            } else {
                let kind: CategoryKind = t.kind == .income ? .income : .expense
                let parent = findCategory(row.parentName, kind, parent: nil)
                t.categoryID = findCategory(row.categoryName, kind, parent: parent)
            }
            transactions.append(t)
        }
        return rows.count
    }
}

/// Writes a one-sheet Excel workbook.
public enum XLSX {
    public static func write(_ rows: [[String]], numberColumns: Set<Int>) -> Data {
        func escape(_ s: String) -> String {
            // Control characters are not allowed in XML at all.
            String(s.unicodeScalars.filter { $0.value >= 32 || $0 == "\n" || $0 == "\t" }.map(Character.init))
                .replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        }
        var sheet = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>"#
        for (r, row) in rows.enumerated() {
            sheet += "<row r=\"\(r + 1)\">"
            for (c, value) in row.enumerated() where !value.isEmpty {
                if r > 0, numberColumns.contains(c), Decimal(string: value) != nil {
                    sheet += "<c r=\"\(column(c))\(r + 1)\"><v>\(value)</v></c>"
                } else {
                    sheet += "<c r=\"\(column(c))\(r + 1)\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(escape(value))</t></is></c>"
                }
            }
            sheet += "</row>"
        }
        sheet += "</sheetData></worksheet>"
        let head = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"#
        return Zip.store([
            ("[Content_Types].xml", head + #"<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/></Types>"#),
            ("_rels/.rels", head + #"<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>"#),
            ("xl/workbook.xml", head + #"<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="Transactions" sheetId="1" r:id="rId1"/></sheets></workbook>"#),
            ("xl/_rels/workbook.xml.rels", head + #"<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/></Relationships>"#),
            ("xl/worksheets/sheet1.xml", sheet),
        ].map { ($0.0, Data($0.1.utf8)) })
    }

    static func column(_ index: Int) -> String {
        var n = index + 1, name = ""
        while n > 0 {
            name = String(UnicodeScalar(UInt8(65 + (n - 1) % 26))) + name
            n = (n - 1) / 26
        }
        return name
    }
}

/// A zip archive without compression, which is all a workbook needs.
enum Zip {
    private static let table: [UInt32] = (0..<256).map { i in
        (0..<8).reduce(UInt32(i)) { c, _ in c & 1 == 1 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
    }

    static func crc(_ data: Data) -> UInt32 {
        ~data.reduce(UInt32.max) { table[Int(($0 ^ UInt32($1)) & 0xFF)] ^ ($0 >> 8) }
    }

    static func store(_ files: [(name: String, data: Data)]) -> Data {
        var out = Data(), directory = Data()
        func put16(_ v: Int, _ d: inout Data) { d.append(contentsOf: [UInt8(v & 255), UInt8(v >> 8 & 255)]) }
        func put32(_ v: UInt32, _ d: inout Data) { d.append(contentsOf: (0..<4).map { UInt8(v >> ($0 * 8) & 255) }) }
        for file in files {
            let offset = UInt32(out.count), name = Data(file.name.utf8)
            var common = Data()
            put16(20, &common); put16(0x0800, &common); put16(0, &common); put16(0, &common); put16(0x21, &common)
            put32(crc(file.data), &common)
            put32(UInt32(file.data.count), &common); put32(UInt32(file.data.count), &common)
            put16(name.count, &common); put16(0, &common)
            put32(0x0403_4B50, &out); out += common; out += name; out += file.data
            put32(0x0201_4B50, &directory); put16(20, &directory); directory += common
            put16(0, &directory); put16(0, &directory); put16(0, &directory); put32(0, &directory); put32(offset, &directory)
            directory += name
        }
        let start = UInt32(out.count)
        out += directory
        put32(0x0605_4B50, &out); put16(0, &out); put16(0, &out); put16(files.count, &out); put16(files.count, &out)
        put32(UInt32(directory.count), &out); put32(start, &out); put16(0, &out)
        return out
    }
}
