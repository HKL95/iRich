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
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    /// Goes up with every change, so slow work can tell that the data moved on in the meantime.
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private var savedRevision = -1
    @ObservationIgnored private let isDemo: Bool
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

    func change(_ body: (inout Database) -> Void) {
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
                try SyncFolder.write(file, photos: Set(copy.transactions.flatMap(\.photos)), to: result.folder)
                return true
            }.value
            if wrote { sentLog = merged }
            lastSync = Date()
        } catch { syncProblem = error.localizedDescription }
    }

    private func saveSoon() {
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
        // The rest can wait until the app has finished opening, and mostly runs away from the main thread.
        refreshTask?.cancel()
        refreshTask = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            makeDailyBackup()
            let copy = db
            Task.detached(priority: .utility) {
                Reminders.schedule(copy)
                IRichShortcuts.updateAppShortcutParameters()
            }
            await sync()
        }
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
            // Finding the outside folder can take a while when it is in iCloud, so it happens here too.
            let isNew = !FileManager.default.fileExists(atPath: local.path), external = BackupFolder.url
            guard isNew || (external != nil && UserDefaults.standard.string(forKey: BackupFolder.lastKey) != name) else { return }
            // Photos stay on the phone already, so only the outside copy carries them.
            if isNew { try? Backup(database: copy, withPhotos: false).data().write(to: local, options: .atomic) }
            for old in Self.localBackups().dropFirst(14) { try? FileManager.default.removeItem(at: old) }
            guard let external else { return }
            let ok = external.startAccessingSecurityScopedResource()
            defer { if ok { external.stopAccessingSecurityScopedResource() } }
            do {
                try Backup(database: copy, withPhotos: true).data().write(to: external.appendingPathComponent(name), options: .atomic)
                UserDefaults.standard.set(name, forKey: BackupFolder.lastKey)
            } catch {
                Task { @MainActor in Store.shared.notice = String(localized: "The automatic backup to your folder failed: \(error.localizedDescription)") }
            }
        }
    }

    /// Restores a backup, first keeping a copy of what is there now.
    func restore(from url: URL) throws {
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        let backup = try Backup.read(url)
        let current = Self.backupFolder.appendingPathComponent("iRich-\(Self.stamp("yyyy-MM-dd-HHmmss"))-before-restore.irich")
        try Backup(database: db, withPhotos: false).data().write(to: current, options: .atomic)
        for (name, data) in backup.photos {
            // Only plain file names, so a crafted backup can't write elsewhere.
            guard name == (name as NSString).lastPathComponent, !name.hasPrefix(".") else { continue }
            try data.write(to: Self.photoFolder.appendingPathComponent(name), options: .atomic)
        }
        replace(with: backup.database)
        flush()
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

/// One file holding everything: the data and, if wanted, the photos.
struct Backup: Codable {
    var app = "iRich"
    var content: Data
    var photos: [String: Data]
    var database: Database

    enum CodingKeys: String, CodingKey { case app, content, photos }

    init(database: Database, withPhotos: Bool) throws {
        self.database = database
        content = try database.encoded()
        photos = [:]
        if withPhotos {
            for name in Set(database.transactions.flatMap(\.photos)) {
                photos[name] = try? Data(contentsOf: Store.photoFolder.appendingPathComponent(name))
            }
        }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        content = try c.decode(Data.self, forKey: .content)
        photos = try c.decode([String: Data].self, forKey: .photos)
        database = try Database.decode(content)
    }

    func data() throws -> Data { try JSONEncoder().encode(self) }
    static func read(_ url: URL) throws -> Backup { try JSONDecoder().decode(Backup.self, from: Data(contentsOf: url)) }
}

/// The folder the user picked for automatic backups, such as one in iCloud Drive.
enum BackupFolder {
    private static let key = "backupFolder"
    static let lastKey = "lastFolderBackup"

    static var url: URL? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        var stale = false
        return try? URL(resolvingBookmarkData: data, bookmarkDataIsStale: &stale)
    }

    static func set(_ url: URL?) {
        UserDefaults.standard.removeObject(forKey: lastKey)
        guard let url else { return UserDefaults.standard.removeObject(forKey: key) }
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        UserDefaults.standard.set(try? url.bookmarkData(), forKey: key)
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
}

/// Made-up data for screenshots and trying things out. Never saved.
enum Demo {
    static func database() -> Database {
        var db = Database.starter(baseCurrency: "SGD")
        let c = Calendar.current, now = Date()
        func ago(_ days: Int, _ hour: Int = 12) -> Date {
            min(now, c.date(bySettingHour: hour, minute: 20, second: 0, of: c.date(byAdding: .day, value: -days, to: now)!)!)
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
        return db
    }
}
