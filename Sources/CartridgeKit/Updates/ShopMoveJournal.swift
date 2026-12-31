import Darwin
import Foundation

/// The existing receipt ledger is the commit point. A crash after the atomic
/// exchange but before the receipt write restores the old, still-approved
/// tree. A crash after the write keeps the new tree. Never copy saves, run
/// cartridge scripts or infer approval by inspecting a new installation.
public struct ShopMoveJournal: Codable, Equatable, Sendable {
    static let name = ".TeleOS-Shop-Move.json"
    let format: Int
    let game: String
    let folder: String
    let recovery: String
    let before: InstallReceipt
    let after: InstallReceipt
    let originalFiles: String
    let newFiles: String
    var key: String { InstalledPackage.key(.game, game) }

    private static func path(in games: URL) -> URL { games.appendingPathComponent(name) }

    static func prepare(
        in games: URL, old: InstalledPackage, backup: URL, approval: ShopSourceApproval, receipt: InstallReceipt
    ) throws -> Self {
        guard let before = old.receipt, let files = approval.review.files,
            try read(in: games) == nil, approval.review.offer.installed == old,
            approval.review.offer.replacing, let pin = receipt.pin,
            receipt == InstallReceipt(approval.review.destination, pin: approval.review.offer.pin)
        else { throw ShopSourceError.ineligible }
        let fresh = try InstalledPackage(folder: backup, kind: .game, receipt: receipt)
        guard fresh.itemID == old.itemID else { throw ShopSourceError.ineligible }
        try ShopPinMarker.require(backup, checkout: pin.subdirectory == nil)
        let next = try ShopGameFiles.read(fresh)
        let record = Self(
            format: 1, game: old.itemID, folder: old.folder.lastPathComponent,
            recovery: backup.deletingLastPathComponent().lastPathComponent,
            before: before, after: receipt, originalFiles: files.fingerprint, newFiles: next.fingerprint)
        let paths = try record.locations(in: games)
        guard paths.live.path == old.folder.path, paths.backup.path == backup.path else {
            throw ShopSourceError.ineligible
        }
        let data = try JSONEncoder().encode(record)
        guard data.count <= 65_536 else { throw ShopSourceError.ineligible }
        let temp = games.appendingPathComponent(".Move-Intent-" + UUID().uuidString)
        try data.write(to: temp, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: temp) }
        guard renamex_np(temp.path, path(in: games).path, UInt32(RENAME_EXCL)) == 0 else {
            throw ShopSourceError.ineligible
        }
        guard try read(in: games) == record else { throw ShopSourceError.ineligible }
        return record
    }

    private func locations(in games: URL) throws -> (live: URL, backup: URL) {
        _ = try ShopResources(root: games)
        let prefix = ".Game-Recovery-"
        guard format == 1, Cartridge.validIdentifier(game), !folder.hasPrefix("."), !folder.contains("/"),
            recovery.hasPrefix(prefix), UUID(uuidString: String(recovery.dropFirst(prefix.count))) != nil,
            let shop = before.pin?.shopKey, shop == after.pin?.shopKey, before != after,
            originalFiles.count == 64, newFiles.count == 64, originalFiles != newFiles
        else { throw ShopSourceError.ineligible }
        try LocalFile.validate(folder)
        let root = games.appendingPathComponent(recovery, isDirectory: true)
        _ = try ShopResources(root: root)
        return (
            games.appendingPathComponent(folder, isDirectory: true),
            root.appendingPathComponent(folder, isDirectory: true)
        )
    }

    private static func read(in games: URL) throws -> Self? {
        // Match ShopResources' handling of the two system temporary aliases.
        // Keep O_NOFOLLOW_ANY for every player-controlled component.
        let root = games.path
        let alias = root.hasPrefix("/var/") || root.hasPrefix("/tmp/")
        let path = path(in: alias ? URL(fileURLWithPath: "/private" + root, isDirectory: true) : games)
        var info = stat()
        let result = path.withUnsafeFileSystemRepresentation { name -> (Int32, Int32) in
            guard let name else { return (-1, EINVAL) }
            let fd = open(name, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW_ANY)
            return (fd, errno)
        }
        let fd = result.0
        if fd < 0, result.1 == ENOENT { return nil }
        guard fd >= 0 else { throw ShopSourceError.ineligible }
        defer { close(fd) }
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
            (1...65_536).contains(info.st_size),
            let bytes = try FileHandle(fileDescriptor: fd, closeOnDealloc: false).read(upToCount: 65_536),
            bytes.count == info.st_size
        else { throw ShopSourceError.ineligible }
        return try JSONDecoder().decode(Self.self, from: bytes)
    }

    func clear(in games: URL) throws {
        guard try Self.read(in: games) == self else { throw ShopSourceError.ineligible }
        try FileManager.default.removeItem(at: Self.path(in: games))
    }

    /// No intent means no file access beyond checking for the journal. If
    /// either tree changed independently, preserve both for manual recovery.
    public static func recover(personal: URL, receipts: [String: InstallReceipt]) throws {
        let games = personal.appendingPathComponent("MyCartridges", isDirectory: true)
        guard let journal = try read(in: games) else { return }
        let paths = try journal.locations(in: games)
        let saved = receipts[journal.key]
        guard saved == journal.before || saved == journal.after else { throw ShopSourceError.ineligible }
        func matches(_ path: URL, _ receipt: InstallReceipt, _ fingerprint: String) -> Bool {
            guard let copy = try? InstalledPackage(folder: path, kind: .game, receipt: receipt),
                copy.itemID == journal.game, let files = try? ShopGameFiles.read(copy)
            else { return false }
            return files.fingerprint == fingerprint
        }
        if matches(paths.live, journal.after, journal.newFiles),
            matches(paths.backup, journal.before, journal.originalFiles)
        {
            if saved == journal.before { try SystemReplacement.exchange(paths.live, paths.backup) }
        } else {
            guard saved == journal.before, matches(paths.live, journal.before, journal.originalFiles),
                matches(paths.backup, journal.after, journal.newFiles)
            else { throw ShopSourceError.ineligible }
        }
        try journal.clear(in: games)
    }
}
