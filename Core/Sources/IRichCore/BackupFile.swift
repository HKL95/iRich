import Foundation

/// The name of an automatic backup, such as `iRich-2026-12-28-1A2B3C4D.irich`.
/// The last part says which installation made it, so two phones, or a phone and its fresh reinstall, never write over each other.
public struct BackupFile: Hashable, Sendable {
    public var day: String
    public var device: String

    public init(day: String, device: String) {
        self.day = day
        self.device = Self.short(device)
    }

    /// nil for anything that is not an automatic backup, such as a file the user saved or renamed.
    public init?(name: String) {
        guard let match = name.wholeMatch(of: #/iRich-([0-9]{4}-[0-9]{2}-[0-9]{2})-([0-9A-F]{8})\.irich/#) else { return nil }
        day = String(match.1)
        device = String(match.2)
    }

    public var name: String { "iRich-\(day)-\(device).irich" }

    public static func short(_ device: String) -> String { String(device.prefix(8)).uppercased() }

    /// The old backups this installation can clear away. It keeps the newest `keep` days and, with `monthly`, the last one
    /// of each month before that. A `keep` of 0 keeps everything. Files made by another installation or by hand are never picked.
    public static func surplus(_ names: [String], device: String, keep: Int = 30, monthly: Bool = true) -> [String] {
        guard keep > 0 else { return [] }
        let own = names.compactMap(BackupFile.init(name:)).filter { $0.device == short(device) }.sorted { $0.day > $1.day }
        var months = Set(own.prefix(keep).map { $0.day.prefix(7) })
        return own.dropFirst(keep).filter { !monthly || !months.insert($0.day.prefix(7)).inserted }.map(\.name)
    }

    /// The real name of a file that iCloud has listed but not downloaded, which can appear as `.name.icloud`.
    public static func realName(_ listed: String) -> String {
        guard listed.hasPrefix("."), listed.hasSuffix(".icloud") else { return listed }
        return String(listed.dropFirst().dropLast(7))
    }
}
