import CryptoKit
import Darwin
import Foundation
import JavaScriptCore
import SQLite3

public struct SaveError: LocalizedError {
    public let code: String
    public init(_ code: String = "IO") { self.code = code }
    public var errorDescription: String? {
        switch code {
        case "CANCELLED": return "Cancelled. Your files are unchanged."
        case "QUOTA": return "Insufficient space. Export or free some space, then try again."
        case "BUSY": return "Close the game or the other TeleOS window, then try again."
        case "UNCERTAIN": return "Storage disconnected after writing. Check the destination and keep your originals."
        case "LOCAL_COPY": return "This drive cannot publish a protected copy. Export to a local folder first."
        case "STALE": return "The files or game changed. Review them again."
        case "REOPEN": return "The save location changed or the last write could not be verified. Check the original folder and reopen TeleOS before retrying."
        case "UNSUPPORTED": return "This save needs a compatible game and save format. Keep the original."
        case "DOWNGRADE": return "This game no longer supports your managed saves. Reinstall a compatible version to avoid losing progress."
        case "INVALID": return "Check the file format and integrity. Use an intact copy."
        default: return "Save Data is unavailable. Check access and storage. Keep the original files and verify the last successful save before retrying."
        }
    }
}

/// Private, one-writer profile. The game never gets a handle, a path or a
/// choice of database. Only the bundled code runs in this JSContext.
public final class SaveVault {
    public typealias Object = [String: Any]
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    private let context: JSContext
    private var engine: JSValue!
    private let root: URL
    private var identity: (root: stat, file: stat, guardFile: stat)?
    private var db: OpaquePointer?
    private var lock: Int32 = -1
    private var touched = [String: String]()
    private var failure: SaveError?
    private var uncertain = false
    private var currentSource: (() -> Bool)?
    private let mutex = NSLock()
    public var member: ((Int) throws -> String)?
    public var emit: ((Int, String) throws -> Void)?

    public static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public init(at directory: URL) throws {
        guard directory.isFileURL, let js = JSContext() else { throw SaveError() }
        self.context = js
        let fm = FileManager.default
        let parent = directory.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        root = parent.appendingPathComponent(directory.lastPathComponent, isDirectory: true)
        if mkdir(root.path, 0o700) != 0 && errno != EEXIST { throw SaveError() }
        var info = stat()
        guard lstat(root.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
            info.st_uid == geteuid(), info.st_mode & 0o077 == 0
        else { throw SaveError() }
        let origin = info
        let path = root.appendingPathComponent("progress.sqlite").path
        lock = Darwin.open(root.appendingPathComponent("owner").path,
                           O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard lock >= 0, fstat(lock, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
            info.st_nlink == 1, info.st_uid == geteuid(), info.st_mode & 0o077 == 0,
            flock(lock, LOCK_EX | LOCK_NB) == 0 else { throw SaveError("BUSY") }
        let guardFile = info
        if lstat(path, &info) != 0 {
            guard errno == ENOENT else { throw SaveError() }
            for suffix in ["-journal", "-wal", "-shm"] {
                guard lstat(path + suffix, &info) != 0, errno == ENOENT else { throw SaveError() }
            }
        }
        let file = Darwin.open(path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard file >= 0 else { throw SaveError() }
        defer { Darwin.close(file) }
        guard fstat(file, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
            info.st_uid == geteuid(), info.st_mode & 0o077 == 0 else { throw SaveError() }
        identity = (origin, info, guardFile)
        try verify()
        // Foundation can shorten /private/var to /var. Give SQLite the
        // physical spelling while retaining its no-follow open policy.
        guard let physical = Darwin.realpath(path, nil) else { throw SaveError() }
        defer { Darwin.free(physical) }
        var opened = stat(), actual = stat()
        guard fstat(file, &opened) == 0, lstat(physical, &actual) == 0, opened.st_ino == actual.st_ino,
            opened.st_dev == actual.st_dev,
            sqlite3_open_v2(physical, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOFOLLOW | SQLITE_OPEN_FULLMUTEX,
                              nil) == SQLITE_OK else { throw SaveError() }
        try verify()
        try sql("PRAGMA trusted_schema=OFF; PRAGMA locking_mode=EXCLUSIVE; PRAGMA journal_mode=DELETE;" +
                "PRAGMA synchronous=FULL; PRAGMA fullfsync=ON;")
        guard try string("PRAGMA quick_check") == "ok" else { throw SaveError() }
        if try string("PRAGMA user_version") == "0" {
            guard try string("SELECT count(*) FROM sqlite_schema") == "0" else { throw SaveError() }
            try sql("BEGIN IMMEDIATE; CREATE TABLE vault (k TEXT PRIMARY KEY, v TEXT NOT NULL) WITHOUT ROWID;" +
                    "PRAGMA user_version=1; COMMIT;")
        }
        guard try string("PRAGMA user_version") == "1" else { throw SaveError("UNSUPPORTED") }
        guard try string("SELECT count(*) FROM sqlite_schema") == "1",
            try string("SELECT sql FROM sqlite_schema WHERE name='vault'") ==
                "CREATE TABLE vault (k TEXT PRIMARY KEY, v TEXT NOT NULL) WITHOUT ROWID"
        else { throw SaveError("UNSUPPORTED") }
        try install()
    }

    // A moved profile or a second link must invalidate an already-open
    // desktop review, even if SQLite can still access its old descriptor.
    private func verify() throws {
        // Keep this connection closed to further requests after a failed
        // identity check. File locks may have been invalidated in the process.
        let previous = uncertain
        uncertain = true
        guard let identity else { throw SaveError() }
        func match(_ url: URL, _ expected: stat?, directory: Bool = false) throws {
            var current = stat()
            if lstat(url.path, &current) != 0 {
                if expected == nil && errno == ENOENT { return }
                throw SaveError("STALE")
            }
            guard current.st_uid == geteuid(), current.st_mode & 0o077 == 0,
                current.st_mode & S_IFMT == (directory ? S_IFDIR : S_IFREG),
                directory || current.st_nlink == 1 else { throw SaveError("STALE") }
            if let expected {
                guard current.st_dev == expected.st_dev, current.st_ino == expected.st_ino
                else { throw SaveError("STALE") }
            }
        }
        try match(root, identity.root, directory:true)
        try match(root.appendingPathComponent("owner"), identity.guardFile)
        try match(root.appendingPathComponent("progress.sqlite"), identity.file)
        for suffix in ["-journal", "-wal", "-shm"] {
            try match(root.appendingPathComponent("progress.sqlite" + suffix), nil)
        }
        uncertain = previous
    }

    deinit {
        if let db { sqlite3_close_v2(db) }
        if lock >= 0 { Darwin.close(lock) }
    }

    private func databaseError() -> SaveError {
        switch sqlite3_errcode(db) {
        case SQLITE_FULL: return SaveError("QUOTA")
        case SQLITE_BUSY, SQLITE_LOCKED: return SaveError("BUSY")
        default: return SaveError()
        }
    }

    private func sql(_ command: String) throws {
        guard sqlite3_exec(db, command, nil, nil, nil) == SQLITE_OK else { throw databaseError() }
    }

    private func statement(_ sql: String, _ values: [String]) throws -> OpaquePointer {
        var handle: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &handle, nil) == SQLITE_OK, let handle else { throw databaseError() }
        for (i, value) in values.enumerated() {
            guard sqlite3_bind_text(handle, Int32(i + 1), value, -1, Self.transient) == SQLITE_OK else {
                sqlite3_finalize(handle)
                throw databaseError()
            }
        }
        return handle
    }

    private func string(_ sql: String, _ values: [String] = []) throws -> String? {
        let handle = try statement(sql, values)
        defer { sqlite3_finalize(handle) }
        switch sqlite3_step(handle) {
        case SQLITE_DONE: return nil
        case SQLITE_ROW:
            guard let ptr = sqlite3_column_text(handle, 0) else { throw SaveError() }
            let count = Int(sqlite3_column_bytes(handle, 0))
            guard count <= 64 * 1024 * 1024, let text = String(bytes: UnsafeBufferPointer(start: ptr, count: count),
                                                                encoding: .utf8)
            else { throw SaveError() }
            return text
        default: throw databaseError()
        }
    }

    private func read(_ key: String) throws -> String? { try string("SELECT v FROM vault WHERE k=?", [key]) }

    private func put(_ key: String, _ value: String?) throws {
        let handle: OpaquePointer
        if let value {
            handle = try statement("INSERT INTO vault VALUES (?,?) ON CONFLICT(k) DO UPDATE SET v=excluded.v", [key,value])
        } else {
            handle = try statement("DELETE FROM vault WHERE k=?", [key])
        }
        defer { sqlite3_finalize(handle) }
        guard sqlite3_step(handle) == SQLITE_DONE else { throw databaseError() }
        touched[key] = value.map { Self.digest(Data($0.utf8)) } ?? "-"
    }

    private func install() throws {
        let sha: @convention(block) (String) -> String = { Self.digest(Data($0.utf8)) }
        let uuid: @convention(block) () -> String = { UUID().uuidString.lowercased() }
        let clock = ISO8601DateFormatter()
        clock.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let now: @convention(block) () -> String = { clock.string(from: Date()) }
        let free: @convention(block) () -> Double = { [weak self] in
            guard let self, let attributes = try? FileManager.default.attributesOfFileSystem(forPath: self.root.path)
            else { return 0 }
            return (attributes[.systemFreeSize] as? NSNumber)?.doubleValue ?? 0
        }
        let get: @convention(block) (String) -> String? = { [weak self] key in
            do { return try self?.read(key) }
            catch { self?.failure = error as? SaveError ?? SaveError(); return nil }
        }
        let set: @convention(block) (String, JSValue) -> Bool = { [weak self] key, value in
            guard let self, self.failure == nil else { return false }
            do { try self.put(key, value.isNull ? nil : value.toString()); return true }
            catch { self.failure = error as? SaveError ?? SaveError(); return false }
        }
        let input: @convention(block) (Int32) -> String? = { [weak self] index in
            do { return try self?.member?(Int(index)) }
            catch { self?.failure = error as? SaveError ?? SaveError(); return nil }
        }
        let output: @convention(block) (Int32, String) -> Bool = { [weak self] index, text in
            guard let writer = self?.emit else { return false }
            do { try writer(Int(index), text); return true }
            catch { self?.failure = error as? SaveError ?? SaveError(); return false }
        }
        let current: @convention(block) () -> Bool = { [weak self] in self?.currentSource?() ?? true }
        let host = JSValue(newObjectIn: context)!
        for (key, value) in [("sha", sha as Any), ("uuid", uuid as Any), ("now", now as Any),
                             ("free", free as Any), ("read", get as Any), ("write", set as Any),
                             ("member", input as Any), ("emit", output as Any), ("currentSource", current as Any)] {
            host.setObject(value, forKeyedSubscript: key as NSString)
        }
        for name in ["SaveCodec","SaveLegacy","SaveValidator","SavePlanner","SaveCatalog","SaveArchive",
                     "SaveGallery","SaveDesk","SaveService"] {
            context.evaluateScript(try SaveDeclaration.program(name))
            guard context.exception == nil else { throw SaveError() }
        }
        let bootstrap = context.evaluateScript("""
            (host) => {
              const run = saveService(host)
              return text => {
                try { return JSON.stringify(run(JSON.parse(text))) }
                catch (e) { return '!' + (e.code || 'INVALID') }
              }
            }
            """)
        engine = bootstrap?.call(withArguments: [host])
        guard context.exception == nil, engine?.isObject == true else { throw SaveError() }
    }

    /// JSON strings cross the native boundary intact, including binary64
    /// numbers, distinct Unicode spellings and sparse-array nulls.
    public func raw(_ command: Object, currentSource: (() -> Bool)? = nil) throws -> String {
        guard mutex.try() else { throw SaveError("BUSY") }
        self.currentSource = currentSource
        defer { self.currentSource = nil; mutex.unlock() }
        guard !uncertain else { throw SaveError("REOPEN") }
        try verify()
        let encoded = try JSONSerialization.data(withJSONObject: command)
        let text = String(decoding: encoded, as: UTF8.self)
        touched.removeAll(keepingCapacity: true)
        failure = nil
        try sql("BEGIN IMMEDIATE")
        do {
            let result = engine.call(withArguments: [text])?.toString()
            if let error = failure { throw error }
            guard context.exception == nil, let result else { throw SaveError() }
            if result.hasPrefix("!") { throw SaveError(String(result.dropFirst())) }
            try verify()
            uncertain = true
            try sql("COMMIT")
            try verify()
            for (key, expected) in touched {
                let actual = try read(key).map { Self.digest(Data($0.utf8)) } ?? "-"
                guard actual == expected else { throw SaveError() }
            }
            uncertain = false
            return result
        } catch {
            if sqlite3_get_autocommit(db) == 0 { try? sql("ROLLBACK") }
            throw error
        }
    }

    @discardableResult public func call(_ command: Object) throws -> Any {
        let text = try raw(command)
        return try JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed])
    }

    public func object(_ command: Object) throws -> Object {
        guard let value = try call(command) as? Object else { throw SaveError() }
        return value
    }
}
