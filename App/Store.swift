import CryptoKit
import IRichCore
import Observation
import Security
import SwiftUI
import UserNotifications
import WidgetKit

/// Owns the user's data: loads it, saves every change, and keeps backups.
@MainActor @Observable
final class Store {
    static let shared = Store()

    private(set) var db: Database
    /// Shown to the user once, for example when a file could not be read.
    var notice: String?
    /// Set by links and shortcuts, and picked up by the main screen.
    var pendingLink: LinkAction?

    /// The data as it was before a deletion or a big change, offered back for a few seconds.
    struct Undo: Identifiable { let id = UUID(); var title: String; var before: Database; var revision: Int }
    private(set) var undo: Undo?

    struct SyncDevice { var id: String; var name: String; var written: Date }
    private(set) var syncDevices: [SyncDevice] = []
    private(set) var lastSync: Date?
    private(set) var syncProblem: String?
    /// Kept from the first sync on, so later changes and deletions can be told apart.
    @ObservationIgnored private var log: SyncLog?
    @ObservationIgnored private var sentLog: SyncLog?
    @ObservationIgnored private var isSyncing = false
    @ObservationIgnored private var syncTask: Task<Void, Never>?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored let isDemo: Bool

    /// The state of the backups in the user's folder. See Backups.swift.
    var isBackingUp = false
    var lastBackup = UserDefaults.standard.object(forKey: BackupFolder.lastKey) as? Date
    var backupProblem: String?
    @ObservationIgnored var backupToken = UIBackgroundTaskIdentifier.invalid
    /// Goes up with every change, to tell whether a backup is still up to date once it is written.
    @ObservationIgnored private(set) var revision = 0
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var savedRevision = -1
    private nonisolated static let writer = DispatchQueue(label: "irich.save")
    /// Apart from saving, so a big backup never holds up a save.
    private nonisolated static let backups = DispatchQueue(label: "irich.backup", qos: .utility)

    nonisolated static let folder: URL = {
        let url = URL.applicationSupportDirectory.appendingPathComponent("iRich", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()
    private nonisolated static var file: URL { folder.appendingPathComponent("data.json") }
    private nonisolated static var logFile: URL { folder.appendingPathComponent("sync.json") }
    nonisolated static var photoFolder: URL { subfolder("Photos") }
    nonisolated static var backupFolder: URL { subfolder("Backups") }

    private nonisolated static func subfolder(_ name: String) -> URL {
        let url = folder.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private init() {
        let currency = Locale.current.currency?.identifier ?? "USD"
        isDemo = ProcessInfo.processInfo.arguments.contains("-demo")
        if isDemo {
            db = Demo.database()
            return
        }
        guard FileManager.default.fileExists(atPath: Self.file.path) else {
            db = .starter(baseCurrency: currency, chinese: Self.isChinese)
            return
        }
        log = (try? Data(contentsOf: Self.logFile)).flatMap { try? JSONDecoder().decode(SyncLog.self, from: $0) }
        do {
            db = try Database.decode(Data(contentsOf: Self.file))
        } catch {
            // Never write over a file we failed to read. Set it aside and use the newest backup.
            let aside = Self.folder.appendingPathComponent("unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: Self.file, to: aside)
            if let backup = Self.localBackups().lazy.compactMap({ try? Backup.read($0).database }).first {
                db = backup
                notice = String(localized: "Your data file could not be read, so iRich opened the latest backup. The original file was kept.")
            } else {
                db = .starter(baseCurrency: currency, chinese: Self.isChinese)
                notice = String(localized: "Your data file could not be read and there was no backup. The original file was kept.")
            }
        }
    }

    private static var isChinese: Bool { Bundle.main.preferredLocalizations.first?.hasPrefix("zh") == true }

    /// Makes a change that the user can take back for a few seconds.
    func change(undo title: String, _ body: (inout Database) -> Void) {
        let before = db
        change(body)
        let offer = Undo(title: title, before: before, revision: revision)
        undo = offer
        Task {
            try? await Task.sleep(for: .seconds(8))
            if undo?.id == offer.id { undo = nil }
        }
    }

    func takeBack() {
        guard let offer = undo else { return }
        undo = nil
        // Anything that changed since, such as a sync, would be lost.
        if offer.revision == revision { change { $0 = offer.before } }
    }

    func change(_ body: (inout Database) -> Void) {
        undo = nil
        let old = db
        body(&db)
        revision += 1
        log?.record(from: old, to: db)
        saveSoon()
        if SyncFolder.isSet {
            syncTask?.cancel()
            syncTask = Task {
                try? await Task.sleep(for: .seconds(4))
                if !Task.isCancelled { await sync() }
            }
        }
    }

    /// Takes new exchange rates. They are not a change by the user: they don't count as an edit for sync or make a backup due.
    func takeRates(_ new: [String: Decimal], isAsked: Bool) {
        // An offered Undo would no longer fit. The next minute brings new rates.
        if isAsked { undo = nil }
        guard undo == nil else { return }
        let moved = db.movedRates(new), now = Date()
        guard !moved.isEmpty || (db.settings.ratesUpdated.map { abs(now.timeIntervalSince($0)) > 600 } ?? true) || isAsked else { return }
        var kept = db
        if !moved.isEmpty, kept.keepPaidAmounts(now: now) { change { $0 = kept } }
        db.settings.rates.merge(moved) { $1 }
        db.settings.ratesUpdated = now
        saveSoon(isEdit: false)
    }

    /// Takes the latest prices of the holdings. Like the rates, not a change by the user.
    func takeHoldingPrices(_ new: [String: HoldingPrice]) {
        guard !new.isEmpty else { return }
        var merged = db.settings.holdingPrices ?? [:]
        merged.merge(new) { $1 }
        guard merged != db.settings.holdingPrices else { return }
        db.settings.holdingPrices = merged
        saveSoon(isEdit: false)
    }

    // MARK: Sync

    func startSync() {
        // Compare with an untouched copy, so only what the user really changed counts as an edit.
        if log == nil {
            var fresh = SyncLog()
            fresh.record(from: .starter(baseCurrency: Locale.current.currency?.identifier ?? "USD", chinese: Self.isChinese), to: db)
            log = fresh
        }
        sentLog = nil
        revision += 1
        saveSoon()
        Task { await sync() }
    }

    func sync() async {
        guard !isDemo, !isSyncing, SyncFolder.isSet, let log else { return }
        isSyncing = true
        defer { isSyncing = false }
        let device = SyncFolder.device, name = UIDevice.current.name
        let start = revision, before = db, sent = sentLog
        // Reading, combining and writing all happen away from the main thread, so the screen never waits for them.
        let result = await Task.detached(priority: .utility) { () -> (folder: URL, remotes: [SyncDevice], problem: String?, db: Database, log: SyncLog, changed: Bool)? in
            guard let folder = SyncFolder.url else { return nil }
            let found = SyncFolder.read(folder, except: device)
            var copy = before, merged = log
            for remote in found.remotes { copy.merge(remote.database, remote.file.log, log: &merged) }
            return (folder, found.remotes.map { SyncDevice(id: $0.file.device, name: $0.file.name, written: $0.file.written) },
                    found.problem ?? (found.waiting > 0 ? String(localized: "Waiting for iCloud to download changes.") : nil), copy, merged, merged != log)
        }.value
        guard let result else { return }
        // Something was recorded while this ran. The sync that follows the change picks everything up.
        guard revision == start else { return }
        if result.changed {
            db = result.db
            self.log = result.log
            revision += 1
            saveSoon()
        }
        syncDevices = result.remotes
        syncProblem = result.problem
        let merged = result.log, copy = result.db
        do {
            let wrote = try await Task.detached(priority: .utility) { () -> Bool in
                guard merged != sent else { return false }
                let file = try SyncFile(device: device, name: name, log: merged, database: copy)
                try SyncFolder.write(file, photos: copy.allPhotos, to: result.folder)
                return true
            }.value
            if wrote { sentLog = merged }
            lastSync = Date()
        } catch { syncProblem = error.localizedDescription }
    }

    private func saveSoon(isEdit: Bool = true) {
        revision += 1
        if isEdit { BackupFolder.isDue = true }
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            write()
        }
    }

    /// Saves now and waits for it, for when the app is about to be suspended.
    func flush() {
        if savedRevision != revision {
            saveTask?.cancel()
            write()
        }
        Self.writer.sync {}
        backUpIfDue()
    }

    private func write() {
        guard !isDemo else { return }
        let copy = db, log = log
        savedRevision = revision
        WatchLink.shared.send(copy)
        Self.writer.async {
            do {
                if let log { try JSONEncoder().encode(log).write(to: Self.logFile, options: .atomic) }
                try copy.encoded().write(to: Self.file, options: .atomic)
            } catch {
                Task { @MainActor in
                    Store.shared.savedRevision = -1
                    Store.shared.notice = String(localized: "Your last change could not be saved: \(error.localizedDescription)")
                }
            }
            if let url = AppGroup.snapshotURL, let data = try? JSONEncoder().encode(WidgetSnapshot(copy)) {
                try? data.write(to: url, options: .atomic)
                WidgetCenter.shared.reloadAllTimelines()
            }
        }
    }

    /// Runs whenever the app comes to the front.
    func refresh() {
        var copy = db
        if copy.postDue() > 0 { change { $0.postDue() } }
        guard !isDemo else { return }
        sortAccountsOnce()
        matchIconsOnce()
        // The rest can wait until the app has finished opening, and mostly runs away from the main thread.
        refreshTask?.cancel()
        refreshTask = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            makeDailyBackup()
            backUpIfDue()
            let copy = db
            Task.detached(priority: .utility) {
                Reminders.schedule(copy)
                IRichShortcuts.updateAppShortcutParameters()
            }
            await sync()
        }
        Task { await LiveRates.shared.update(self) }
    }

    /// Earlier imports left most accounts grey and in Other. Puts them right the first time this version opens, and tells the user on the Accounts page.
    private func sortAccountsOnce() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: "sortedAccountsOnce") else { return }
        defaults.set(true, forKey: "sortedAccountsOnce")
        let count = db.accountsToSort.count
        guard count > 0 else { return }
        change { $0.sortAccounts() }
        defaults.set(count, forKey: "sortedCount")
    }

    /// Subcategories used to share their parent's icon. Gives those nobody chose an icon for one that fits their name, the first time this version opens.
    private func matchIconsOnce() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: "matchedIconsOnce") else { return }
        defaults.set(true, forKey: "matchedIconsOnce")
        if !db.categoriesToMatch.isEmpty { change { $0.matchCategoryIcons() } }
    }

    func replace(with new: Database) {
        change { db in
            db = new
            db.postDue()
        }
    }

    // MARK: Backups

    nonisolated static func localBackups() -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: backupFolder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "irich" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    /// Keeps the chosen number of daily copies, and the last few taken before a restore or a deletion.
    nonisolated static func clearLocalBackups() {
        let all = localBackups()
        let daily = all.filter { $0.deletingPathExtension().lastPathComponent.count == "iRich-2027-01-01".count }
        let safety = all.filter { !daily.contains($0) }
        for old in daily.dropFirst(BackupFolder.localKeep) + safety.dropFirst(5) { try? FileManager.default.removeItem(at: old) }
    }

    static func stamp(_ format: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = format
        return f.string(from: Date())
    }

    private func makeDailyBackup() {
        let name = "iRich-\(Self.stamp("yyyy-MM-dd")).irich"
        let local = Self.backupFolder.appendingPathComponent(name)
        guard !db.transactions.isEmpty else { return }
        let copy = db
        Self.backups.async {
            guard !FileManager.default.fileExists(atPath: local.path) else { return }
            // Photos stay on the phone already.
            try? Backup(database: copy, withPhotos: false).data().write(to: local, options: .atomic)
            Self.clearLocalBackups()
        }
    }

    // MARK: Photos

    func addPhoto(_ data: Data) -> String? {
        guard let image = UIImage(data: data) else { return nil }
        let scale = min(1, 1800 / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let small = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        let name = UUID().uuidString + ".jpg"
        guard let jpeg = small.jpegData(compressionQuality: 0.75),
              (try? jpeg.write(to: Self.photoFolder.appendingPathComponent(name))) != nil else { return nil }
        return name
    }

    nonisolated static func photo(_ name: String) -> UIImage? {
        UIImage(contentsOfFile: photoFolder.appendingPathComponent(name).path)
    }
}

enum Reminders {
    static let dailyKey = "dailyReminder", timeKey = "dailyReminderMinutes", cardKey = "cardReminder"

    static func allow() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    static func schedule(_ db: Database) {
        let center = UNUserNotificationCenter.current()
        let defaults = UserDefaults.standard
        center.removeAllPendingNotificationRequests()
        if defaults.bool(forKey: dailyKey) {
            let minutes = defaults.object(forKey: timeKey) as? Int ?? 21 * 60
            let content = UNMutableNotificationContent()
            content.title = String(localized: "Anything to record today?")
            content.body = String(localized: "Add today's spending while you still remember it.")
            let when = DateComponents(hour: minutes / 60, minute: minutes % 60)
            center.add(UNNotificationRequest(identifier: "daily", content: content, trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: true)))
        }
        guard defaults.bool(forKey: cardKey) else { return }
        for account in db.accounts where !account.archived && (account.type == .receivable || account.type == .payable) {
            guard let day = account.settleBy, day > Date() else { continue }
            let left = abs(db.balance(account.id))
            guard left > 0 else { continue }
            var when = Calendar.current.dateComponents([.year, .month, .day], from: day)
            when.hour = 10
            let content = UNMutableNotificationContent()
            content.title = account.type == .payable ? String(localized: "Time to pay back \(account.name)") : String(localized: "\(account.name) should pay you back today")
            content.body = String(localized: "\(left.money(account.currency)) is still open.")
            center.add(UNNotificationRequest(identifier: account.id.uuidString, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false)))
        }
        for account in db.accounts where !account.archived {
            guard let credit = db.creditStatus(account.id), credit.statementDue > 0,
                  let day = Calendar.current.date(byAdding: .day, value: -2, to: credit.dueDate) else { continue }
            var when = Calendar.current.dateComponents([.year, .month, .day], from: day)
            when.hour = 10
            let content = UNMutableNotificationContent()
            content.title = String(localized: "\(account.name) payment due in 2 days")
            content.body = String(localized: "\(credit.statementDue.money(account.currency)) is still unpaid.")
            center.add(UNNotificationRequest(identifier: account.id.uuidString, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false)))
        }
    }
}

/// The app passcode, stored only as a salted hash in the keychain.
enum Passcode {
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "iRich", kSecAttrAccount as String: "passcode",
    ]

    /// Remembered, because this is asked each time the app comes and goes and the keychain is slow to answer.
    private static var known: Bool?
    /// Sample data never touches the real passcode.
    private static var demo: String?
    private static let isDemo = ProcessInfo.processInfo.arguments.contains("-demo")

    static var isSet: Bool {
        if isDemo { return demo != nil }
        if let known { return known }
        switch SecItemCopyMatching(query as CFDictionary, nil) {
        case errSecSuccess: known = true
        case errSecItemNotFound: known = false
        // The iPhone itself is still locked, so the answer isn't known yet. Stay locked to be safe.
        case errSecInteractionNotAllowed: return true
        default: return false
        }
        return known == true
    }

    private static var stored: Data? {
        var q = query, result: CFTypeRef?
        q[kSecReturnData as String] = true
        return SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess ? result as? Data : nil
    }

    private static func hash(_ code: String, _ salt: Data) -> Data {
        var digest = Data(SHA256.hash(data: salt + Data(code.utf8)))
        for _ in 0..<20_000 { digest = Data(SHA256.hash(data: salt + digest)) }
        return digest
    }

    static func set(_ code: String?) -> Bool {
        if isDemo { demo = code; return true }
        known = nil
        SecItemDelete(query as CFDictionary)
        guard let code else { return true }
        let salt = Data((0..<16).map { _ in UInt8.random(in: 0...255) })
        var q = query
        q[kSecValueData as String] = salt + hash(code, salt)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    static func matches(_ code: String) -> Bool {
        if isDemo { return code == demo }
        guard let stored, stored.count == 48 else { return false }
        return hash(code, Data(stored.prefix(16))) == Data(stored.suffix(32))
    }
}

/// Exchange rates published by the European Central Bank, through frankfurter.dev.
enum Rates {
    private struct Response: Decodable { var rates: [String: Double] }

    static func fetch(base: String) async throws -> [String: Decimal] {
        var url = URLComponents(string: "https://api.frankfurter.dev/v1/latest")!
        url.queryItems = [URLQueryItem(name: "base", value: base)]
        let (data, response) = try await URLSession.shared.data(from: url.url!)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        // The service gives foreign units per base unit. The app keeps the opposite.
        return try JSONDecoder().decode(Response.self, from: data).rates.compactMapValues { rate in
            rate > 0 ? Decimal(1 / rate).rounded(8) : nil
        }
    }

    private struct Days: Decodable { var rates: [String: [String: Double]] }

    /// Rates since `start`, for records from the past.
    static func history(base: String, currencies: [String], since start: Date) async throws -> RateHistory {
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        // A week earlier, in case the first record falls on a holiday.
        var url = URLComponents(string: "https://api.frankfurter.dev/v1/\(day.string(from: start.addingTimeInterval(-7 * 86400)))..")!
        url.queryItems = [URLQueryItem(name: "base", value: base), URLQueryItem(name: "symbols", value: currencies.joined(separator: ","))]
        let (data, response) = try await URLSession.shared.data(from: url.url!)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return RateHistory(try JSONDecoder().decode(Days.self, from: data).rates.mapValues { rates in
            rates.compactMapValues { $0 > 0 ? Decimal(1 / $0).rounded(8) : nil }
        })
    }
}

/// Made-up data for screenshots and trying things out. Never saved.
enum Demo {
    static func database() -> Database {
        var db = Database.starter(baseCurrency: "SGD")
        // Whole seconds, because saving and reading back can shift a fraction.
        let c = Calendar.current, now = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
        // The last few days stay in this month, so it isn't nearly empty at the start of a month or a year.
        let monthStart = c.dateInterval(of: .month, for: now)!.start
        func ago(_ days: Int, _ hour: Int = 12) -> Date {
            let date = c.date(bySettingHour: hour, minute: 20, second: 0, of: c.date(byAdding: .day, value: -days, to: now)!)!
            return min(now, days < 12 ? max(date, monthStart) : date)
        }
        func category(_ name: String) -> UUID? { db.categories.first { $0.name == name }?.id }
        var bank = Account(name: "Everyday Bank", type: .bank, currency: "SGD", color: "blue")
        bank.openingBalance = 8200
        var card = Account(name: "Rewards Card", type: .creditCard, currency: "SGD", color: "purple")
        card.creditLimit = 9000; card.statementDay = 12; card.dueDay = 5
        var pot = Account(name: "Rainy Day", type: .savings, currency: "SGD", color: "teal")
        pot.openingBalance = 15000
        var usd = Account(name: "Brokerage", type: .investment, currency: "USD", color: "green")
        usd.openingBalance = 6400
        db.accounts[0].openingBalance = 180
        db.accounts += [bank, card, pot, usd]
        db.settings.rates = ["USD": Decimal(string: "1.29")!, "EUR": Decimal(string: "1.5")!, "MYR": Decimal(string: "0.31")!]
        let ledger = db.settings.defaultLedgerID
        func add(_ kind: TransactionKind, _ amount: String, _ name: String, _ days: Int, _ account: UUID, _ payee: String = "", _ hour: Int = 12) {
            var t = Transaction(ledgerID: ledger, kind: kind, amount: Decimal(string: amount)!, currency: "SGD", date: ago(days, hour))
            t.categoryID = category(name); t.accountID = account; t.payee = payee
            db.transactions.append(t)
        }
        for m in 0..<8 {
            let d = m * 30
            add(.income, "5400", "Salary", d + 3, bank.id, "Northwind", 9)
            add(.expense, "1450", "Rent & mortgage", d + 2, bank.id, "Landlord", 10)
            add(.expense, "\(86 + m * 7).40", "Utilities", d + 5, bank.id)
            add(.expense, "\(210 + m * 23).15", "Groceries", d + 1, card.id, "Corner Market", 18)
            add(.expense, "\(64 + m * 9).30", "Groceries", d + 9, card.id, "Corner Market", 18)
            add(.expense, "\(140 - m * 6).00", "Eating out", d + 4, card.id, "Noodle House", 20)
            add(.expense, "\(55 + m * 4).80", "Public transport", d + 6, card.id)
            add(.expense, "\(12 + m).50", "Coffee & snacks", d, db.accounts[0].id, "Bean Bar", 9)
            add(.expense, "\(120 + m * 15).00", "Clothes", d + 11, card.id)
            add(.expense, "18.98", "Subscriptions", d + 8, card.id, "Streamly")
        }
        add(.expense, "32.60", "Eating out", 0, card.id, "Noodle House", 13)
        var claim = Transaction(ledgerID: ledger, kind: .expense, amount: 268, currency: "SGD", date: ago(6))
        claim.categoryID = category("Hotels"); claim.accountID = card.id; claim.claim = .pending; claim.note = "Client visit"
        db.transactions.append(claim)
        db.budgets = [
            Budget(ledgerID: ledger, period: .month, amount: 2800, startDate: now),
            Budget(ledgerID: ledger, categoryID: category("Food"), period: .month, amount: 600, carryForward: true, startDate: now),
            Budget(ledgerID: ledger, categoryID: category("Transport"), period: .month, amount: 120, startDate: now),
        ]
        var trip = SavingGoal(name: "Japan trip", currency: "SGD", mode: .fixed, startDate: ago(120), amount: 400)
        trip.icon = "airplane"; trip.steps = 10
        trip.deposits = (0..<4).map { SavingDeposit(step: $0, amount: 400, date: ago(120 - $0 * 30)) }
        db.savings = [trip]
        // A few places around Singapore, tags, and plans, so every page has something to show.
        let places: [String: (String, Double, Double)] = ["Corner Market": ("Tiong Bahru Market", 1.2850, 103.8325), "Noodle House": ("Maxwell Food Centre", 1.2804, 103.8447),
                                                          "Bean Bar": ("Raffles Place", 1.2840, 103.8515), "Northwind": ("Marina Bay", 1.2806, 103.8540)]
        for i in db.transactions.indices {
            if let place = places[db.transactions[i].payee] { (db.transactions[i].place, db.transactions[i].latitude, db.transactions[i].longitude) = (place.0, place.1, place.2) }
            if db.transactions[i].payee == "Noodle House" { db.transactions[i].tags = ["friends"] }
            if db.transactions[i].claim == .pending { db.transactions[i].tags = ["work"] }
        }
        var work = TagStyle(name: "work"), friends = TagStyle(name: "friends")
        (work.color, work.group, friends.color, friends.order) = ("indigo", "Projects", "orange", 1)
        db.tagStyles = [work, friends]
        var music = Transaction(ledgerID: ledger, kind: .expense, amount: Decimal(string: "18.98")!, currency: "SGD", date: now)
        music.categoryID = category("Subscriptions"); music.accountID = card.id; music.payee = "Streamly"
        let next = c.date(byAdding: .day, value: 9, to: c.startOfDay(for: now))!
        db.recurring = [Recurring(name: "Streamly", template: music, unit: .month, startDate: next)]
        var coffee = Transaction(ledgerID: ledger, kind: .expense, amount: 0, currency: "SGD", date: now)
        coffee.categoryID = category("Coffee & snacks"); coffee.accountID = db.accounts[0].id
        db.templates = [Template(name: "Coffee", transaction: coffee)]
        var shared = Account(name: "Family card", type: .allowance, currency: "SGD", color: "pink")
        shared.creditLimit = 500; shared.statementDay = 1; shared.order = 9
        db.accounts.append(shared)
        // A second ledger that shows only some of the accounts.
        if ProcessInfo.processInfo.arguments.contains("-twoLedgers") {
            let work = Ledger(name: "Work", icon: "briefcase", color: "blue")
            db.ledgers.append(work)
            let shown = Set(db.accounts.prefix(2).map(\.id))
            for account in db.accounts where !shown.contains(account.id) { db.show(account: account.id, in: work.id, false) }
        }
        // For pictures and tests of a long account list.
        if ProcessInfo.processInfo.arguments.contains("-manyAccounts") {
            let more: [(String, String, String, Bool)] = [("OCBC 360", "SGD", "12450", false), ("DBS Multiplier", "SGD", "8300", false), ("UOB One Card", "SGD", "-640", true), ("Maybank", "MYR", "5200", false),
                                                          ("Touch 'n Go", "MYR", "182", false), ("GrabPay", "SGD", "46", false), ("Wise", "USD", "930", false), ("moomoo", "USD", "7100", false), ("CPF", "SGD", "21000", false)]
            for (i, item) in more.enumerated() {
                let guess = AccountGuess(item.0, isRepaid: item.3)
                var account = Account(name: item.0, type: guess.type ?? .bank, currency: item.1, color: guess.color)
                (account.icon, account.group, account.openingBalance, account.order) = (guess.icon, guess.group, Decimal(string: item.2)!, 20 + i)
                if account.type == .creditCard { account.creditLimit = 5000 }
                db.accounts.append(account)
            }
        }
        // For pictures and tests of the Claims page: more claims over several months, and one already paid back.
        if ProcessInfo.processInfo.arguments.contains("-manyClaims") {
            let more: [(String, String, String, Int)] = [("Team dinner", "Eating out", "186.40", 3), ("Taxi to airport", "Public transport", "42.00", 34),
                                                         ("Conference flight", "Flights", "612.00", 41), ("Office supplies", "Groceries", "73.90", 68), ("Parking", "Public transport", "18.00", 72)]
            for (note, name, amount, daysAgo) in more {
                var t = Transaction(ledgerID: ledger, kind: .expense, amount: Decimal(string: amount)!, currency: "SGD", date: ago(daysAgo))
                t.categoryID = category(name); t.accountID = card.id; t.claim = .pending; t.note = note
                db.transactions.append(t)
            }
            var repaid = Transaction(ledgerID: ledger, kind: .expense, amount: 96, currency: "SGD", date: ago(20))
            repaid.categoryID = category("Eating out"); repaid.accountID = card.id; repaid.claim = .pending; repaid.note = "Client lunch"
            db.transactions.append(repaid)
            db.settleClaim(repaid.id, received: 96, to: bank.id, shortfall: .keepPending, date: ago(5))
        }
        // Many categories, a few very large and most very small, as real records often are.
        if ProcessInfo.processInfo.arguments.contains("-uneven") {
            for (i, one) in db.topCategories(.expense).enumerated() {
                var t = Transaction(ledgerID: ledger, kind: .expense, amount: [Decimal(6840), 1912, 604, 188, 96, 41, 23, 12, 7, 3, 2][min(i, 10)], currency: "SGD", date: ago(i % 4))
                t.categoryID = one.id; t.accountID = card.id
                db.transactions.append(t)
            }
            add(.income, "380", "Interest", 1, pot.id)
        }
        db.lend(150, isBorrowed: false, person: "Ben", account: bank.id, date: ago(12), settleBy: c.date(byAdding: .day, value: 14, to: c.startOfDay(for: now)))
        return db
    }
}
