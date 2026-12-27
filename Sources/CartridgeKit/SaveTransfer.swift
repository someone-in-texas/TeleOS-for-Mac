import Darwin
import Foundation

/// All leaf access is relative to a held directory descriptor. Only an
/// explicit picker may supply a source name, never the contents of an index.
public final class SaveDirectory {
    public let root: URL
    private let fd: Int32
    private let identity: stat

    public init(_ directory: URL) throws {
        guard directory.isFileURL else { throw SaveError("INVALID") }
        let root = directory.standardizedFileURL
        guard root.path == root.resolvingSymlinksInPath().path else { throw SaveError("INVALID") }
        let handle = Darwin.open(root.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard handle >= 0 else { throw SaveError() }
        var info = stat()
        guard fstat(handle, &info) == 0 else { close(handle); throw SaveError() }
        self.fd = handle
        self.root = root
        self.identity = info
    }

    deinit { close(fd) }

    private func same(_ a: stat, _ b: stat) -> Bool { a.st_ino == b.st_ino && a.st_dev == b.st_dev }

    public func verify() throws {
        var info = stat()
        guard lstat(root.path, &info) == 0, same(info, identity), info.st_mode & S_IFMT == S_IFDIR,
            root.path == root.resolvingSymlinksInPath().path else { throw SaveError("STALE") }
    }

    private func safe(_ name: String) throws {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\0"),
              !name.contains("\\") else { throw SaveError("INVALID") }
        try verify()
    }

    public func names() throws -> Set<String> {
        try verify()
        let names = try FileManager.default.contentsOfDirectory(atPath: root.path)
        try verify()
        return Set(names)
    }

    public func stamp(_ name: String) throws -> String {
        try safe(name)
        var info = stat()
        guard fstatat(fd,name,&info,AT_SYMLINK_NOFOLLOW) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_nlink == 1 else { throw SaveError("INVALID") }
        return Self.stamp(info)
    }

    private static func stamp(_ s: stat) -> String {
        "\(s.st_dev).\(s.st_ino).\(s.st_size).\(s.st_ctimespec.tv_sec).\(s.st_ctimespec.tv_nsec)"
    }

    public func read(_ name: String, limit: Int) throws -> Data {
        let before = try stamp(name)
        let input = openat(fd,name,O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard input >= 0 else { throw SaveError() }
        let handle = FileHandle(fileDescriptor: input, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(input,&info) == 0, Self.stamp(info) == before, info.st_size > 0,
              info.st_size <= limit, let data = try handle.read(upToCount:Int(info.st_size)+1),
              data.count == Int(info.st_size), try stamp(name) == before else { throw SaveError("INVALID") }
        return data
    }

    private func sync() throws {
        guard fsync(fd) == 0 || errno == EINVAL || errno == ENOTSUP else { throw SaveError() }
        try verify()
    }

    public func create(_ name: String) throws -> SaveDirectory {
        try safe(name)
        guard mkdirat(fd,name,0o700) == 0 else { throw SaveError(errno == EEXIST ? "COLLISION" : "IO") }
        try sync()
        return try SaveDirectory(root.appendingPathComponent(name,isDirectory:true))
    }

    /// Verify bytes and identity before the no-replace publication point.
    public func publish(_ name: String, bytes: Data) throws {
        try safe(name)
        let temp = ".teleos-" + UUID().uuidString
        let output = openat(fd,temp,O_RDWR | O_CLOEXEC | O_CREAT | O_EXCL | O_NOFOLLOW,0o600)
        guard output >= 0 else { throw SaveError(errno == ENOSPC ? "QUOTA" : "IO") }
        let handle = FileHandle(fileDescriptor:output, closeOnDealloc:true)
        var original = stat()
        guard fstat(output,&original) == 0 else { throw SaveError() }
        func ours() -> Bool {
            var item = stat()
            return fstatat(fd,temp,&item,AT_SYMLINK_NOFOLLOW) == 0 && same(item,original) && item.st_nlink == 1
        }
        defer {
            if ours() { unlinkat(fd,temp,0) }
            try? handle.close()
        }
        try handle.write(contentsOf:bytes)
        try handle.synchronize()
        try handle.seek(toOffset:0)
        guard let data = try handle.read(upToCount:bytes.count+1), data == bytes, ours() else { throw SaveError() }
        try verify()
        guard renameatx_np(fd,temp,fd,name,UInt32(RENAME_EXCL | RENAME_NOFOLLOW_ANY)) == 0 else {
            let code = errno
            if [ENOTSUP, EOPNOTSUPP, ENOSYS, EXDEV, EINVAL, EPERM].contains(code) { throw SaveError("LOCAL_COPY") }
            throw SaveError(code == EEXIST ? "COLLISION" : code == ENOSPC ? "QUOTA" : "IO")
        }
        do { try sync() } catch { throw SaveError("UNCERTAIN") }
        var published = stat()
        guard fstatat(fd,name,&published,AT_SYMLINK_NOFOLLOW) == 0, same(published,original) else {
            throw SaveError("UNCERTAIN")
        }
    }

    public func removePhoto(_ name: String, expected: String) throws {
        guard name.lowercased().hasSuffix(".png"), try stamp(name) == expected else { throw SaveError("STALE") }
        var prior = stat()
        guard fstatat(fd,name,&prior,AT_SYMLINK_NOFOLLOW) == 0, Self.stamp(prior) == expected else {
            throw SaveError("STALE")
        }
        let temp = ".teleos-" + UUID().uuidString
        let flags = UInt32(RENAME_EXCL | RENAME_NOFOLLOW_ANY)
        guard renameatx_np(fd,name,fd,temp,flags) == 0 else { throw SaveError() }
        var actual = stat()
        guard fstatat(fd,temp,&actual,AT_SYMLINK_NOFOLLOW) == 0, same(prior,actual), unlinkat(fd,temp,0) == 0 else {
            renameatx_np(fd,temp,fd,name,flags)
            throw SaveError()
        }
        try sync()
    }
}

/// Private staging for one picker session. A validated index is published last.
public final class SaveBatch {
    public enum Kind: String {
        case single = "teleos-save", backup = "teleos-backup", gallery = "teleos-gallery"
    }
    public let stage: SaveDirectory
    public private(set) var count = 0
    public private(set) var indexText: String?
    private var source: SaveDirectory?
    private var sources: [String:String] = [:]
    private let photos: Bool
    private var length = 0
    private var made = [String:String]()

    public init(photos: Bool = false) throws {
        self.photos = photos
        let temporary = FileManager.default.temporaryDirectory
        let dir = temporary.appendingPathComponent("teleos-" + UUID().uuidString, isDirectory:true)
        guard mkdir(dir.path,0o700) == 0 else { throw SaveError() }
        stage = try SaveDirectory(dir)
    }

    deinit {
        guard (try? stage.verify()) != nil else { return }
        for (name, stamp) in made where (try? stage.stamp(name)) == stamp {
            try? FileManager.default.removeItem(at: stage.root.appendingPathComponent(name))
        }
        rmdir(stage.root.path)
    }

    private func name(_ i: Int) -> String {
        String(format:"%06d",i+1) + (photos ? ".png" : ".teleos-save")
    }
    private var limit: Int { photos ? 220_000_000 : 16 * 1024 * 1024 }
    private var maxCount: Int { photos ? 4096 : 512 }
    private var maxSize: Int { (photos ? 16 : 2) * 1024 * 1024 * 1024 }

    public func append(_ i: Int, _ data: Data) throws {
        guard i == count, i < maxCount, data.count <= limit, !data.isEmpty, data.count + length <= maxSize
        else { throw SaveError("QUOTA") }
        try stage.publish(name(i), bytes:data)
        made[name(i)] = try stage.stamp(name(i))
        count += 1
        length += data.count
    }
    public func data(_ i: Int) throws -> Data {
        guard (0..<count).contains(i), try stage.stamp(name(i)) == made[name(i)] else { throw SaveError("STALE") }
        return try stage.read(name(i),limit:limit)
    }
    private static func decode(_ data: Data) throws -> String {
        guard let value = String(data:data,encoding:.utf8), value.utf8.elementsEqual(data),
            !value.hasPrefix("\u{feff}") else { throw SaveError("INVALID") }
        return value
    }
    public func member(_ i: Int) throws -> String { try Self.decode(data(i)) }

    public func load(_ file: URL, kind: Kind) throws {
        guard count == 0, photos == (kind == .gallery) else { throw SaveError("INVALID") }
        let dir = try SaveDirectory(file.deletingLastPathComponent())
        source = dir
        if kind == .single {
            guard file.pathExtension == kind.rawValue else { throw SaveError("INVALID") }
            sources[file.lastPathComponent] = try dir.stamp(file.lastPathComponent)
            try append(0,dir.read(file.lastPathComponent, limit:limit))
        } else {
            guard file.lastPathComponent == "index.json", dir.root.pathExtension == kind.rawValue else {
                throw SaveError("INVALID")
            }
            let names = try dir.names()
            let n = names.count-1
            guard (1...maxCount).contains(n), names == Set((0..<n).map(name)+["index.json"]) else {
                throw SaveError("INVALID")
            }
            sources["index.json"] = try dir.stamp("index.json")
            indexText = try Self.decode(dir.read("index.json", limit:photos ? 1048576 : 262144))
            for i in 0..<n {
                sources[name(i)] = try dir.stamp(name(i))
                try autoreleasepool { try append(i,dir.read(name(i),limit:limit)) }
            }
        }
        try verifySource()
    }
    public func verifySource() throws {
        guard let dir = source else { throw SaveError("STALE") }
        try dir.verify()
        if indexText != nil, try dir.names() != Set(sources.keys) { throw SaveError("STALE") }
        for (name,stamp) in sources where try dir.stamp(name) != stamp { throw SaveError("STALE") }
    }

    public func publish(to folder: URL, index: String?) throws -> URL {
        let parent = try SaveDirectory(folder)
        let kind: Kind = photos ? .gallery : index == nil ? .single : .backup
        guard count > 0, index != nil || (kind == .single && count == 1) else { throw SaveError() }
        let time = DateFormatter()
        time.locale = Locale(identifier:"en_US_POSIX")
        time.dateFormat = "yyyyMMdd-HHmmss"
        for _ in 0..<8 {
            let output = "TeleOS-" + time.string(from:Date()) + "-" +
                UUID().uuidString.lowercased().prefix(8) + "." + kind.rawValue
            do {
                if let index {
                    let folder = try parent.create(output)
                    for i in 0..<count { try autoreleasepool { try folder.publish(name(i),bytes:data(i)) } }
                    try folder.publish("index.json",bytes:Data(index.utf8))
                } else { try parent.publish(output,bytes:data(0)) }
                return parent.root.appendingPathComponent(output)
            } catch let error as SaveError where error.code == "COLLISION" { continue }
        }
        throw SaveError()
    }
}
