import IRichCore
import SwiftUI

/// Reads and writes the folder that keeps several devices in step. Each device writes only its own file.
enum SyncFolder {
    private static let bookmarkKey = "syncFolder"
    private static let ext = "irichsync"

    static var isSet: Bool { UserDefaults.standard.data(forKey: bookmarkKey) != nil }

    static var url: URL? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var stale = false
        return try? URL(resolvingBookmarkData: data, bookmarkDataIsStale: &stale)
    }

    static func set(_ url: URL?) {
        guard let url else { return UserDefaults.standard.removeObject(forKey: bookmarkKey) }
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        UserDefaults.standard.set(try? url.bookmarkData(), forKey: bookmarkKey)
    }

    static var device: String {
        if let id = UserDefaults.standard.string(forKey: "syncDevice") { return id }
        let id = UUID().uuidString
        UserDefaults.standard.set(id, forKey: "syncDevice")
        return id
    }

    struct Remote: Sendable {
        var file: SyncFile
        var database: Database
    }
    struct Result: Sendable {
        var remotes: [Remote] = []
        /// Files iCloud still has to download. The next pass picks them up.
        var waiting = 0
        var problem: String?
    }

    static func read(_ folder: URL, except own: String) -> Result {
        let ok = folder.startAccessingSecurityScopedResource()
        defer { if ok { folder.stopAccessingSecurityScopedResource() } }
        var result = Result()
        do {
            let keys: [URLResourceKey] = [.ubiquitousItemDownloadingStatusKey]
            for url in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys) where !url.lastPathComponent.hasPrefix(own) {
                if url.pathExtension == "icloud", url.lastPathComponent.contains(".\(ext)") {
                    try? FileManager.default.startDownloadingUbiquitousItem(at: url)
                    result.waiting += 1
                    continue
                }
                guard url.pathExtension == ext else { continue }
                if let status = try? url.resourceValues(forKeys: Set(keys)).ubiquitousItemDownloadingStatus, status != .current {
                    try? FileManager.default.startDownloadingUbiquitousItem(at: url)
                    result.waiting += 1
                    if status == .notDownloaded { continue }
                }
                do {
                    let file = try JSONDecoder().decode(SyncFile.self, from: coordinatedRead(url))
                    result.remotes.append(Remote(file: file, database: try file.database()))
                } catch DatabaseError.newerVersion {
                    result.problem = String(localized: "Another device uses a newer version of iRich. Update this one to keep syncing.")
                } catch {
                    // Usually a file that is only half copied. It is read again on the next pass.
                    result.waiting += 1
                }
            }
        } catch { result.problem = error.localizedDescription }
        return result
    }

    static func write(_ file: SyncFile, photos: Set<String>, to folder: URL) throws {
        let ok = folder.startAccessingSecurityScopedResource()
        defer { if ok { folder.stopAccessingSecurityScopedResource() } }
        let data = try JSONEncoder().encode(file)
        try coordinatedWrite(data, to: folder.appendingPathComponent("\(file.device).\(ext)"))
        copyPhotos(photos, folder)
    }

    /// Photos never change once added, so copying the missing ones each way is enough.
    private static func copyPhotos(_ names: Set<String>, _ folder: URL) {
        let shared = folder.appendingPathComponent("Photos", isDirectory: true), files = FileManager.default
        try? files.createDirectory(at: shared, withIntermediateDirectories: true)
        for name in names where name == (name as NSString).lastPathComponent && !name.hasPrefix(".") {
            let here = Store.photoFolder.appendingPathComponent(name), there = shared.appendingPathComponent(name)
            let isHere = files.fileExists(atPath: here.path), isThere = files.fileExists(atPath: there.path)
            if isHere, !isThere { try? files.copyItem(at: here, to: there) }
            if !isHere {
                if isThere { try? files.copyItem(at: there, to: here) } else { try? files.startDownloadingUbiquitousItem(at: there) }
            }
        }
    }

    /// Reads a file, first downloading it if only iCloud has it. Gives up after two minutes, for when the phone is offline.
    static func coordinatedRead(_ url: URL) throws -> Data {
        var failure: NSError?, inner: Error?, data = Data()
        let coordinator = NSFileCoordinator()
        let giveUp = DispatchWorkItem { coordinator.cancel() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 120, execute: giveUp)
        defer { giveUp.cancel() }
        coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &failure) { url in
            do { data = try Data(contentsOf: url) } catch { inner = error }
        }
        if let problem = failure ?? inner { throw problem }
        return data
    }

    static func coordinatedWrite(_ data: Data, to url: URL) throws {
        var failure: NSError?, inner: Error?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &failure) { url in
            do { try data.write(to: url, options: .atomic) } catch { inner = error }
        }
        if let problem = failure ?? inner { throw problem }
    }
}

struct SyncView: View {
    @Environment(Store.self) private var store
    @State private var picking = false
    @State private var folder = SyncFolder.url
    @State private var confirming: URL?

    var body: some View {
        List { Group {
            Section {
                if let folder {
                    LabeledContent("Folder", value: folder.lastPathComponent)
                    Button("Sync now") { Task { await store.sync() } }
                    if let last = store.lastSync { LabeledContent("Last synced", value: last.formatted(date: .omitted, time: .standard)) }
                    if let problem = store.syncProblem { Text(problem).foregroundStyle(.secondary) }
                    Button("Stop syncing on this device", role: .destructive) { SyncFolder.set(nil); self.folder = nil }
                } else { Button("Choose a folder", systemImage: "arrow.triangle.2.circlepath.icloud") { picking = true } }
            } footer: { Text("Make a folder in iCloud Drive and choose it on each of your devices. Changes are combined, and the newest edit to a record wins.") }
            if !store.syncDevices.isEmpty {
                Section("Other devices") {
                    ForEach(store.syncDevices, id: \.id) { d in LabeledContent(d.name, value: d.written.formatted(date: .abbreviated, time: .shortened)) }
                }
            }
            Section("Share with family") {
                Text("In the Files app, hold down the folder, choose Share, and invite the other person so they can make changes. They then choose the same folder here in their iRich.")
                Text("Everyone who uses the folder sees all the ledgers, accounts and records in it.")
            }
        }.listRowBackground(Color.cardRow) }
        .listLook()
        .navigationTitle("Sync and family")
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in if let url = try? result.get() { confirming = url } }
        .confirmationDialog("Combine this device's records with everything in that folder?", isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }), titleVisibility: .visible, presenting: confirming) { url in
            Button("Combine") {
                SyncFolder.set(url)
                folder = SyncFolder.url
                store.startSync()
            }
        }
    }
}
