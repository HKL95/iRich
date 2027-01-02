import IRichCore
import UIKit
import XCTest
@testable import iRich

/// Backs up to a real folder and restores from it, as after reinstalling the app.
@MainActor
final class BackupTests: XCTestCase {
    private var store: Store { .shared }
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        store.change { $0 = Demo.database() }
        BackupFolder.set(folder)
        store.lastBackup = nil
    }

    override func tearDown() async throws {
        while store.isBackingUp { try await Task.sleep(for: .milliseconds(50)) }
        BackupFolder.set(nil)
        try? FileManager.default.removeItem(at: folder)
    }

    func testBackUpWipeAndRestoreWithPhotos() async throws {
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).pngData { $0.fill(CGRect(x: 0, y: 0, width: 20, height: 20)) }
        let photo = try XCTUnwrap(store.addPhoto(picture)), local = Store.photoFolder.appendingPathComponent(photo)
        store.change { $0.transactions[0].photos = [photo] }
        let before = store.db.transactions
        try await store.backUp()
        XCTAssertFalse(BackupFolder.isDue)
        XCTAssertNotNil(store.lastBackup)

        // The app is reinstalled: no records, no photos, and a new device id.
        try FileManager.default.removeItem(at: local)
        store.change { $0 = .starter(baseCurrency: "SGD") }
        let items = try BackupFolder.list(folder, device: "another")
        XCTAssertEqual(items.count, 1)
        XCTAssertFalse(items[0].isOwn)
        let backup = try BackupFolder.read(items[0].url, in: folder)
        let missing = try await store.restore(backup, photosFrom: folder)
        XCTAssertEqual(missing, 0)
        XCTAssertEqual(Set(store.db.transactions), Set(before))
        XCTAssertTrue(FileManager.default.fileExists(atPath: local.path))
        XCTAssertTrue(Store.localBackups().contains { $0.lastPathComponent.contains("before-restore") })
    }

    func testDeletingOneBackup() async throws {
        try await store.backUp()
        let item = try XCTUnwrap(BackupFolder.list(folder, device: SyncFolder.device).first)
        XCTAssertGreaterThan(item.size ?? 0, 0)
        try BackupFolder.delete(item.url, in: folder)
        XCTAssertTrue(try BackupFolder.list(folder, device: SyncFolder.device).isEmpty)
    }

    func testLeavingTheAppBacksUpOnlyAfterAChange() async throws {
        store.flush()
        while store.isBackingUp || store.lastBackup == nil { try await Task.sleep(for: .milliseconds(50)) }
        let first = store.lastBackup
        store.flush()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(store.lastBackup, first)
        store.change { $0.transactions[0].note = "changed" }
        XCTAssertTrue(BackupFolder.isDue)
        try await store.backUp()
        // Still one file for the day, holding the newest data.
        let items = try BackupFolder.list(folder, device: SyncFolder.device)
        XCTAssertEqual(items.map(\.isOwn), [true])
        XCTAssertEqual(try BackupFolder.read(items[0].url, in: folder).database.transactions[0].note, "changed")
    }

    func testAFullFileCarriesItsPhotosAndAMissingFolderIsReported() async throws {
        let photo = try XCTUnwrap(store.addPhoto(UIGraphicsImageRenderer(size: CGSize(width: 9, height: 9)).pngData { _ in }))
        store.change { $0.transactions[0].photos = [photo, "gone.jpg"] }
        let file = folder.appendingPathComponent("iRich-2026-12-28-0930.irich")
        try Backup(database: store.db, withPhotos: true).data().write(to: file)
        try FileManager.default.removeItem(at: Store.photoFolder.appendingPathComponent(photo))
        let missing = try await store.restore(BackupFolder.read(file, in: nil), photosFrom: nil)
        XCTAssertEqual(missing, 1)
        XCTAssertNotNil(Store.photo(photo))

        while store.isBackingUp { try await Task.sleep(for: .milliseconds(50)) }
        try FileManager.default.removeItem(at: folder)
        do { try await store.backUp(); XCTFail("The folder is gone") } catch {}
        XCTAssertNotNil(store.backupProblem)
    }
}
