import AppIntents
import IRichCore
import SwiftUI

/// One file holding everything: the data and, if wanted, the photos.
struct Backup: Codable, Sendable {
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
            for name in database.allPhotos {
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

enum BackupProblem: LocalizedError {
    case noFolder, folderMissing

    var errorDescription: String? {
        switch self {
        case .noFolder: String(localized: "Choose a backup folder in iRich first.")
        case .folderMissing: String(localized: "The backup folder can't be found. Choose it again.")
        }
    }
}

/// The folder the user picked for automatic backups, such as one in iCloud Drive.
/// Photos sit next to the backups in a folder of their own, so each photo is only uploaded once.
enum BackupFolder {
    private static let key = "backupFolder", dueKey = "backupDue"
    static let lastKey = "lastFolderBackupDate"

    /// How many daily backups stay in the folder. 0 keeps them all.
    static let keepKey = "backupKeep", monthlyKey = "backupMonthly", localKeepKey = "localBackupKeep"
    static var keep: Int { UserDefaults.standard.object(forKey: keepKey) as? Int ?? 30 }
    static var keepsMonthly: Bool { UserDefaults.standard.object(forKey: monthlyKey) as? Bool ?? true }
    nonisolated static var localKeep: Int { UserDefaults.standard.object(forKey: localKeepKey) as? Int ?? 14 }

    static var isChosen: Bool { UserDefaults.standard.data(forKey: key) != nil }

    /// Whether something changed since the last backup.
    static var isDue: Bool {
        get { UserDefaults.standard.object(forKey: dueKey) as? Bool ?? true }
        set { if newValue != isDue { UserDefaults.standard.set(newValue, forKey: dueKey) } }
    }

    /// nil when no folder was chosen, or when the chosen one was deleted.
    static var url: URL? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, bookmarkDataIsStale: &stale), !url.pathComponents.contains(".Trash") else { return nil }
        if stale { save(url) }
        return url
    }

    static func set(_ url: URL?) {
        UserDefaults.standard.removeObject(forKey: lastKey)
        isDue = true
        if let url { save(url) } else { UserDefaults.standard.removeObject(forKey: key) }
    }

    private static func save(_ url: URL) {
        access(url) { if let data = try? url.bookmarkData() { UserDefaults.standard.set(data, forKey: key) } }
    }

    private static func access<T>(_ url: URL, _ body: () throws -> T) rethrows -> T {
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        return try body()
    }

    static func isInCloud(_ url: URL) -> Bool {
        url.pathComponents.contains("Mobile Documents") || FileManager.default.isUbiquitousItem(at: url)
    }

    struct Item: Identifiable, Hashable, Sendable {
        enum Upload: Hashable, Sendable { case unknown, waiting, done, failed(String) }
        var url: URL
        var date: Date?
        var isOwn: Bool
        var upload: Upload
        var size: Int?
        var id: String { url.lastPathComponent }
    }

    /// Every backup in the folder, newest first, including ones that only iCloud holds right now.
    static func list(_ folder: URL, device: String) throws -> [Item] {
        try access(folder) {
            let keys: Set<URLResourceKey> = [.contentModificationDateKey, .ubiquitousItemIsUploadedKey, .ubiquitousItemUploadingErrorKey, .fileSizeKey]
            let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))
            return files.compactMap { file -> Item? in
                let url = folder.appendingPathComponent(BackupFile.realName(file.lastPathComponent))
                guard url.pathExtension == "irich" else { return nil }
                let values = try? file.resourceValues(forKeys: keys)
                var upload = Item.Upload.unknown
                if let problem = values?.ubiquitousItemUploadingError { upload = .failed(problem.localizedDescription) }
                else if let done = values?.ubiquitousItemIsUploaded { upload = done ? .done : .waiting }
                let own = BackupFile(name: url.lastPathComponent)?.device == BackupFile.short(device)
                return Item(url: url, date: values?.contentModificationDate, isOwn: own, upload: upload, size: values?.fileSize)
            }
            .sorted { ($0.date ?? .distantPast, $0.id) > ($1.date ?? .distantPast, $1.id) }
        }
    }

    /// Writes today's backup, then clears away old ones made by this installation.
    static func write(_ db: Database, to folder: URL, file: BackupFile) throws {
        try access(folder) {
            guard (try? folder.checkResourceIsReachable()) == true else { throw BackupProblem.folderMissing }
            // Photos go first, so a backup never counts on one that isn't there yet.
            try copyPhotos(db.allPhotos, to: folder.appendingPathComponent("Photos", isDirectory: true))
            try SyncFolder.coordinatedWrite(Backup(database: db, withPhotos: false).data(), to: folder.appendingPathComponent(file.name))
            for old in BackupFile.surplus(names(in: folder), device: file.device, keep: keep, monthly: keepsMonthly) {
                try? FileManager.default.removeItem(at: folder.appendingPathComponent(old))
            }
        }
    }

    /// Removes one backup the user no longer wants, here and in iCloud.
    static func delete(_ url: URL, in folder: URL) throws {
        try access(folder) {
            var failure: Error?, refused: NSError?
            NSFileCoordinator().coordinate(writingItemAt: url, options: .forDeleting, error: &refused) { target in
                do { try FileManager.default.removeItem(at: target) } catch { failure = error }
            }
            if let problem = failure ?? refused { throw problem }
        }
    }

    private static func names(in folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).map(BackupFile.realName)
    }

    /// Photos never change once added, so only the missing ones are copied.
    private static func copyPhotos(_ photos: Set<String>, to shared: URL) throws {
        guard !photos.isEmpty else { return }
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        for name in photos.subtracting(names(in: shared)) where isPlain(name) {
            let here = Store.photoFolder.appendingPathComponent(name)
            // A photo can be missing here when another device's copy hasn't arrived yet.
            guard FileManager.default.fileExists(atPath: here.path) else { continue }
            try SyncFolder.coordinatedWrite(Data(contentsOf: here), to: shared.appendingPathComponent(name))
        }
    }

    static func read(_ url: URL, in folder: URL?) throws -> Backup {
        try access(folder ?? url) { try JSONDecoder().decode(Backup.self, from: SyncFolder.coordinatedRead(url)) }
    }

    /// Puts a backup's photos back on this phone and says how many could not be found.
    static func restorePhotos(of backup: Backup, from folder: URL?) throws -> Int {
        for (name, data) in backup.photos where isPlain(name) {
            try data.write(to: Store.photoFolder.appendingPathComponent(name), options: .atomic)
        }
        let absent = backup.database.allPhotos.filter {
            isPlain($0) && !FileManager.default.fileExists(atPath: Store.photoFolder.appendingPathComponent($0).path)
        }
        guard let folder, !absent.isEmpty else { return absent.count }
        return access(folder) {
            let shared = folder.appendingPathComponent("Photos", isDirectory: true)
            let found = absent.intersection(names(in: shared))
            var missing = absent.count - found.count, offline = false
            for name in found {
                // One failed download means the rest would only wait in vain too.
                guard !offline, let data = try? SyncFolder.coordinatedRead(shared.appendingPathComponent(name)) else {
                    offline = true
                    missing += 1
                    continue
                }
                if (try? data.write(to: Store.photoFolder.appendingPathComponent(name), options: .atomic)) == nil { missing += 1 }
            }
            return missing
        }
    }

    /// Only plain file names, so a crafted backup can't write elsewhere.
    private static func isPlain(_ name: String) -> Bool { name == (name as NSString).lastPathComponent && !name.hasPrefix(".") }
}

extension Store {
    /// Backs up in the background when something changed since the last time.
    func backUpIfDue() {
        guard !isDemo, !isBackingUp, BackupFolder.isChosen, BackupFolder.isDue, !db.transactions.isEmpty else { return }
        let hadProblem = backupProblem != nil
        Task {
            do { try await backUp() } catch {
                // Say it once. After that the Backups screen shows it until a backup works again.
                if !hadProblem { notice = String(localized: "The automatic backup to your folder failed: \(error.localizedDescription)") }
            }
        }
    }

    func backUp() async throws {
        while isBackingUp { try await Task.sleep(for: .milliseconds(200)) }
        guard !isDemo else { return }
        isBackingUp = true
        // Asks iOS for time to finish when the app has just been left.
        backupToken = UIApplication.shared.beginBackgroundTask { Store.shared.endBackupTime() }
        defer {
            isBackingUp = false
            endBackupTime()
        }
        do {
            guard BackupFolder.isChosen else { throw BackupProblem.noFolder }
            guard let folder = BackupFolder.url else { throw BackupProblem.folderMissing }
            let copy = db, saved = revision, file = BackupFile(day: Self.stamp("yyyy-MM-dd"), device: SyncFolder.device)
            try await Task.detached { try BackupFolder.write(copy, to: folder, file: file) }.value
            if saved == revision { BackupFolder.isDue = false }
            let now = Date()
            lastBackup = now
            UserDefaults.standard.set(now, forKey: BackupFolder.lastKey)
            backupProblem = nil
        } catch {
            backupProblem = error.localizedDescription
            throw error
        }
    }

    private func endBackupTime() {
        guard backupToken != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backupToken)
        backupToken = .invalid
    }

    /// Restores a backup, first keeping a copy of what is there now. Returns how many photos could not be found.
    func restore(_ backup: Backup, photosFrom folder: URL?) async throws -> Int {
        let missing = try await Task.detached { try BackupFolder.restorePhotos(of: backup, from: folder) }.value
        try keepCopy("before-restore")
        replace(with: backup.database)
        flush()
        return missing
    }

    /// Deletes every record, or every record in one ledger, after keeping a copy on this iPhone.
    /// Accounts, categories, budgets and plans stay. Returns how many records went.
    @discardableResult
    func deleteAllRecords(in ledgerID: UUID? = nil) throws -> Int {
        let ids = Set(db.transactions.lazy.filter { ledgerID == nil || $0.ledgerID == ledgerID }.map(\.id))
        guard !ids.isEmpty else { return 0 }
        try keepCopy("before-delete")
        let before = db.transactions.count
        change { $0.delete(ids) }
        flush()
        return before - db.transactions.count
    }

    /// Photos stay on the phone, so the copy doesn't need them.
    private func keepCopy(_ reason: String) throws {
        let file = Self.backupFolder.appendingPathComponent("iRich-\(Self.stamp("yyyy-MM-dd-HHmmss"))-\(reason).irich")
        try Backup(database: db, withPhotos: false).data().write(to: file, options: .atomic)
    }
}

struct BackupsView: View {
    @Environment(Store.self) private var store
    @State private var file: ShareFile?
    @State private var picking = false
    @State private var kind = Picking.backup
    @State private var opened: Opened?
    @State private var busy: LocalizedStringKey?
    @State private var message: String?
    @State private var folder = BackupFolder.url
    @State private var isChosen = BackupFolder.isChosen
    @State private var items: [BackupFolder.Item] = []
    @State private var showAll = false
    @State private var localFiles: [URL] = []
    @AppStorage(BackupFolder.keepKey) private var keep = 30
    @AppStorage(BackupFolder.monthlyKey) private var monthly = true
    @AppStorage(BackupFolder.localKeepKey) private var localKeep = 14

    enum Picking { case folder, backup }
    /// A backup that was read and waits for the user's yes.
    struct Opened { var backup: Backup; var folder: URL? }

    var body: some View {
        List { Group {
            if let busy { HStack(spacing: 12) { ProgressView(); Text(busy) } }
            if let message { Text(message) }
            automatic
            if folder != nil { inFolder }
            Section {
                Button("Save a full backup", systemImage: "square.and.arrow.up") {
                    do {
                        file = .make("iRich-\(Store.stamp("yyyy-MM-dd-HHmm")).irich", try Backup(database: store.db, withPhotos: true).data())
                    } catch { message = error.localizedDescription }
                }
                Button("Restore from a file", systemImage: "arrow.counterclockwise") { kind = .backup; picking = true }
            } header: { Text("One file") } footer: { Text("A full backup holds all your records, settings and photos. It isn't encrypted, so keep it somewhere private.") }
            onThisPhone
        }.listRowBackground(Color.cardRow) }
        .listLook()
        .disabled(busy != nil)
        .navigationTitle("Backups")
        .task(id: store.lastBackup) {
            localFiles = Store.localBackups()
            await load()
            // iCloud uploads in its own time, so look again until it is done.
            while !Task.isCancelled, items.first(where: \.isOwn)?.upload == .waiting {
                try? await Task.sleep(for: .seconds(5))
                await load()
            }
        }
        .refreshable { await load() }
        .sheet(item: $file) { ShareSheet(url: $0.url) }
        .fileImporter(isPresented: $picking, allowedContentTypes: kind == .folder ? [.folder] : [.data]) { result in
            guard let url = try? result.get() else { return }
            if kind == .folder { choose(url) } else { open(url, in: nil) }
        }
        .confirmationDialog("Replace everything in iRich with this backup?", isPresented: Binding(get: { opened != nil }, set: { if !$0 { opened = nil } }),
                            titleVisibility: .visible, presenting: opened) { opened in
            Button("Restore", role: .destructive) { restore(opened) }
        } message: { opened in
            Text(summary(opened.backup.database))
        }
    }

    // MARK: Sections

    private var automatic: some View {
        Section {
            if let folder {
                LabeledContent("Folder", value: folder.lastPathComponent)
                if let last = store.lastBackup { LabeledContent("Last backup", value: last.formatted(date: .abbreviated, time: .shortened)) }
                status(folder)
                Button { Task { try? await store.backUp() } } label: {
                    HStack {
                        Label("Back up now", systemImage: "icloud.and.arrow.up")
                        if store.isBackingUp { Spacer(); ProgressView() }
                    }
                }
                .disabled(store.isBackingUp)
                Picker("Keep the latest", selection: $keep) {
                    ForEach([3, 7, 14, 30, 60, 90], id: \.self) { Text("\($0) backups").tag($0) }
                    Text("All").tag(0)
                }
                if keep > 0 { Toggle("Also keep one for each earlier month", isOn: $monthly) }
                Button("Choose another folder", systemImage: "folder") { kind = .folder; picking = true }
                Button("Stop automatic backup", role: .destructive) {
                    BackupFolder.set(nil)
                    store.lastBackup = nil
                    store.backupProblem = nil
                    (self.folder, isChosen, items) = (nil, false, [])
                }
            } else {
                if isChosen { Text("The backup folder can't be found. Choose it again.").foregroundStyle(.red) }
                Button("Choose a folder in iCloud Drive", systemImage: "icloud") { kind = .folder; picking = true }
            }
        } header: { Text("iCloud backup") } footer: {
            Text("iRich backs up to this folder whenever you leave the app after a change. Older ones are cleared at the next backup. After reinstalling iRich or on a new iPhone, choose the same folder to get everything back.")
        }
    }

    @ViewBuilder private func status(_ folder: URL) -> some View {
        if let problem = store.backupProblem {
            Text(problem).foregroundStyle(.red)
        } else if !BackupFolder.isInCloud(folder) {
            Text("This folder isn't in iCloud Drive, so these backups may be lost with your iPhone.").foregroundStyle(.orange)
        } else if let newest = items.first(where: \.isOwn) {
            switch newest.upload {
            case .done: Label("Uploaded to iCloud", systemImage: "checkmark.icloud").foregroundStyle(.secondary)
            case .waiting: Label("Waiting to upload to iCloud", systemImage: "icloud").foregroundStyle(.secondary)
            case .failed(let reason): Text("iCloud could not upload the backup: \(reason)").foregroundStyle(.red)
            case .unknown: EmptyView()
            }
        }
    }

    private var inFolder: some View {
        Section("Restore from the folder") {
            if items.isEmpty { Text("No backups here yet.").foregroundStyle(.secondary) }
            ForEach(showAll ? items : Array(items.prefix(5))) { item in
                Button { open(item.url, in: folder) } label: {
                    backupLabel(item.date, item.size, item.isOwn ? "From this iPhone" : BackupFile(name: item.id) != nil ? "From another device or an earlier install" : LocalizedStringKey(item.id))
                }
                .foregroundStyle(.primary)
                // A full swipe would be too easy to do by mistake, and this can't be undone.
                .swipeActions(allowsFullSwipe: false) { Button("Delete", systemImage: "trash", role: .destructive) { delete(item) } }
            }
            if !showAll, items.count > 5 { Button("Show all \(items.count)") { showAll = true } }
        }
    }

    private var onThisPhone: some View {
        Section {
            if localFiles.isEmpty { Text("The first daily backup is made after you add a record.").foregroundStyle(.secondary) }
            ForEach(localFiles, id: \.self) { url in
                let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
                let name = url.lastPathComponent
                Button { open(url, in: nil) } label: {
                    backupLabel(values?.contentModificationDate, values?.fileSize,
                                name.contains("before-restore") ? "Before a restore" : name.contains("before-delete") ? "Before a deletion" : "Daily")
                }
                .foregroundStyle(.primary)
                .swipeActions(allowsFullSwipe: false) {
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        do { try FileManager.default.removeItem(at: url) } catch { message = error.localizedDescription }
                        localFiles = Store.localBackups()
                    }
                }
            }
            Picker("Keep the latest", selection: $localKeep) { ForEach([3, 7, 14, 30], id: \.self) { Text("\($0) backups").tag($0) } }
        } header: { Text("On this iPhone") } footer: { Text("Tap a backup to restore it, or swipe left to delete it.") }
    }

    private func backupLabel(_ date: Date?, _ size: Int?, _ what: LocalizedStringKey) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(date?.formatted(date: .abbreviated, time: .shortened) ?? "")
                Text(what).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let size { Text(Int64(size).formatted(.byteCount(style: .file))).font(.caption).foregroundStyle(.secondary) }
        }
        .contentShape(Rectangle())
    }

    // MARK: Actions

    private func delete(_ item: BackupFolder.Item) {
        guard let folder else { return }
        Task {
            do { try await Task.detached { try BackupFolder.delete(item.url, in: folder) }.value } catch { message = error.localizedDescription }
            await load()
        }
    }

    private func load() async {
        guard let folder else { return }
        let device = SyncFolder.device
        do { items = try await Task.detached { try BackupFolder.list(folder, device: device) }.value } catch { message = error.localizedDescription }
    }

    private func choose(_ url: URL) {
        BackupFolder.set(url)
        store.lastBackup = nil
        store.backupProblem = nil
        (folder, isChosen, items, message) = (BackupFolder.url, BackupFolder.isChosen, [], nil)
        Task {
            await load()
            // A new or reinstalled iRich most likely wants the old records back.
            if store.db.transactions.isEmpty, let newest = items.first { open(newest.url, in: folder) } else { store.backUpIfDue() }
        }
    }

    private func open(_ url: URL, in folder: URL?) {
        busy = "Opening the backup…"
        message = nil
        Task {
            defer { busy = nil }
            do { opened = Opened(backup: try await Task.detached { try BackupFolder.read(url, in: folder) }.value, folder: folder) } catch { failed(error) }
        }
    }

    private func restore(_ opened: Opened) {
        busy = "Restoring…"
        Task {
            defer { busy = nil }
            do {
                let missing = try await store.restore(opened.backup, photosFrom: opened.folder)
                message = missing == 0 ? String(localized: "Backup restored.")
                    : String(localized: "Backup restored, but \(missing) photos could not be found. If they are in your backup folder, restore from it again while online.")
            } catch { failed(error) }
        }
    }

    private func failed(_ error: Error) { message = String(localized: "That backup could not be restored: \(error.localizedDescription)") }

    private func summary(_ db: Database) -> String {
        var lines = [String(localized: "It holds \(db.transactions.count) records.")]
        if let newest = db.transactions.map(\.date).max() { lines.append(String(localized: "The newest is from \(newest.formatted(date: .abbreviated, time: .omitted)).")) }
        lines.append(String(localized: "A copy of your current data is kept on this iPhone."))
        if SyncFolder.url != nil { lines.append(String(localized: "Devices that sync with this one will change too.")) }
        return lines.joined(separator: " ")
    }
}

/// Lets a Shortcuts automation back up at a set time, without opening iRich.
struct BackUpIntent: AppIntent {
    static let isDiscoverable = false
    static let title: LocalizedStringResource = "Back Up Now"
    static let description = IntentDescription("Saves a backup to the folder chosen in iRich.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        do { try await Store.shared.backUp() } catch { throw IntentProblem(localizedStringResource: "\(error.localizedDescription)") }
        return .result(dialog: "Backup saved.")
    }
}
