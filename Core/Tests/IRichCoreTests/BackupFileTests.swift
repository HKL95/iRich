import XCTest
@testable import IRichCore

final class BackupFileTests: XCTestCase {
    private let phone = "1A2B3C4D-0000-0000-0000-000000000000"

    func testNames() {
        let file = BackupFile(day: "2026-12-28", device: phone)
        XCTAssertEqual(file.name, "iRich-2026-12-28-1A2B3C4D.irich")
        XCTAssertEqual(BackupFile(name: file.name), file)
        for other in ["iRich-2026-12-28.irich", "iRich-2026-12-28-0930.irich", "iRich-2026-12-28-1A2B3C4D 2.irich", "notes.txt"] {
            XCTAssertNil(BackupFile(name: other), other)
        }
        XCTAssertEqual(BackupFile.realName(".iRich-2026-12-28.irich.icloud"), "iRich-2026-12-28.irich")
        XCTAssertEqual(BackupFile.realName("a.irich"), "a.irich")
    }

    func testClearingKeepsRecentDaysOnePerMonthAndOtherPhones() {
        func names(_ month: String, _ device: String) -> [String] {
            (1...28).map { BackupFile(day: "2026-\(month)-" + ($0 < 10 ? "0\($0)" : "\($0)"), device: device).name }
        }
        let others = names("09", "FFFFFFFF-1") + ["iRich-2026-01-01.irich", "iRich-2026-01-02-0930.irich"]
        let mine = names("10", phone) + names("11", phone) + names("12", phone)
        let gone = BackupFile.surplus((others + mine).shuffled(), device: phone)
        // 28 days of December and 2 of November stay, and so does the last day of October.
        XCTAssertEqual(Set(gone), Set(names("11", phone).prefix(26) + names("10", phone).prefix(27)))
        XCTAssertTrue(BackupFile.surplus(names("12", phone), device: phone).isEmpty)
    }

    func testKeepingAChosenNumber() {
        let mine = (1...9).map { BackupFile(day: "2026-1\($0 < 5 ? 1 : 2)-0\($0)", device: phone).name }
        XCTAssertEqual(BackupFile.surplus(mine, device: phone, keep: 3, monthly: false).count, 6)
        // The last of November is kept as that month's.
        XCTAssertEqual(BackupFile.surplus(mine, device: phone, keep: 3).count, 5)
        XCTAssertTrue(BackupFile.surplus(mine, device: phone, keep: 0).isEmpty)
    }
}
