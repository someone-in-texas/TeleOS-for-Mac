import CryptoKit
import Darwin
import Foundation

/// An older subtree receipt only recorded its manifest digest. Compare every
/// installed file, including ignored files, to the original immutable Git tree.
/// Never run the old or proposed game to check whether it is safe to replace.
struct ShopGameFiles: Equatable, Sendable {
    struct File: Equatable, Sendable {
        let blob: String
        let size: Int
        let executable: Bool
    }
    let files: [String: File]

    static func match(_ item: InstalledPackage, tree: [ShopTreeCache.Object]) throws -> Self {
        guard let pin = item.pin else { throw ShopSourceError.ineligible }
        let prefix = pin.subdirectory.map { $0 + "/" } ?? ""
        var entries: [String: File] = [:]
        for node in tree where node.path.utf8.starts(with: prefix.utf8) {
            if node.type == "tree", node.mode == "040000" { continue }
            let name = String(node.path.dropFirst(prefix.count))
            try LocalFile.validate(name)
            guard node.type == "blob", ["100644", "100755"].contains(node.mode),
                let size = node.size, size >= 0, entries[name] == nil, GitRevision.validCommit(node.sha)
            else { throw ShopSourceError.ineligible }
            entries[name] = File(blob: node.sha, size: size, executable: node.mode == "100755")
        }
        guard entries[PackageKind.game.manifest] != nil, entries.count <= 30_000,
            try read(item).files == entries
        else { throw ShopSourceError.ineligible }
        return Self(files: entries)
    }

    static func read(_ item: InstalledPackage) throws -> Self {
        guard let pin = item.pin, item.kind == .game, let receipt = item.receipt,
            try InstalledPackage(
                folder: item.folder, kind: .game, receipt: receipt,
                observation: item.observation) == item
        else { throw ShopSourceError.ineligible }
        try ShopPinMarker.require(item.folder, checkout: pin.subdirectory == nil)
        if let checkout = item.checkout {
            guard try GitCheckout(item.folder).revision(requireClean: true) == checkout else {
                throw ShopSourceError.ineligible
            }
        }
        return try scan(item.folder, checkout: pin.subdirectory == nil)
    }

    static func scan(_ root: URL, checkout: Bool) throws -> Self {
        let folder = try ShopResources(root: root).root
        var entries = [String: File]()
        var remaining: Int64 = 2 * 1024 * 1_048_576
        var count = 0
        func walk(_ relative: String, depth: Int) throws {
            guard depth <= 64 else { throw ShopSourceError.ineligible }
            let dir = relative.isEmpty ? folder : folder.appendingPathComponent(relative)
            _ = try ShopResources(root: dir)
            for name in try FileManager.default.contentsOfDirectory(atPath: dir.path) {
                try Task.checkCancellation()
                if relative.isEmpty, name == ".git", checkout { continue }
                count += 1
                let path = relative.isEmpty ? name : relative + "/" + name
                guard count <= 30_000, entries[path] == nil, name.lowercased() != ".git" else {
                    throw ShopSourceError.ineligible
                }
                try LocalFile.validate(path)
                let file = folder.appendingPathComponent(path)
                var info = stat()
                guard lstat(file.path, &info) == 0 else { throw ShopSourceError.ineligible }
                if info.st_mode & S_IFMT == S_IFDIR {
                    try walk(path, depth: depth + 1)
                    continue
                }
                let fd = open(file.path, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW_ANY)
                guard fd >= 0 else { throw ShopSourceError.ineligible }
                defer { close(fd) }
                guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
                    info.st_size >= 0, info.st_size <= 512 * 1_048_576, info.st_size <= remaining
                else { throw ShopSourceError.ineligible }
                remaining -= info.st_size
                var git = Insecure.SHA1()
                git.update(data: Data("blob \(info.st_size)\0".utf8))
                let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
                var size = 0
                while let block = try handle.read(upToCount: 1_048_576), !block.isEmpty {
                    try Task.checkCancellation()
                    size += block.count
                    guard size <= info.st_size else { throw ShopSourceError.ineligible }
                    git.update(data: block)
                }
                guard size == info.st_size else { throw ShopSourceError.ineligible }
                let blob = git.finalize().map { String(format: "%02x", $0) }.joined()
                entries[path] = File(blob: blob, size: size, executable: info.st_mode & S_IXUSR != 0)
            }
        }
        try walk("", depth: 0)
        return Self(files: entries)
    }

    var fingerprint: String {
        var data = Data()
        for path in files.keys.sorted() {
            guard let item = files[path] else { continue }
            data += Data("\(path)\0\(item.blob)\0\(item.size)\0\(item.executable)\0".utf8)
        }
        return ReleaseInfo.hash(data)
    }
}
