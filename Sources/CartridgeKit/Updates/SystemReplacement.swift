import Darwin
import Foundation

/// A verified build lives next to the installed application on the same
/// volume. Exchanging the directories is atomic, including a failed launch
/// recovery. Keep the old signed app until the owner chooses to remove it.
public struct SystemReplacement: Sendable {
    public let application: URL
    public let previous: URL

    static func exchange(_ a: URL, _ b: URL) throws {
        let r = a.withUnsafeFileSystemRepresentation { x in
            b.withUnsafeFileSystemRepresentation { y in
                renameatx_np(AT_FDCWD, x!, AT_FDCWD, y!, UInt32(RENAME_SWAP))
            }
        }
        guard r == 0 else {
            throw CartridgeError("The volume couldn’t exchange these folders. The previous installation is intact.")
        }
    }
    public func restore() throws { try Self.exchange(application, previous) }

    private static func validate(_ app: URL, expected: ReleaseInfo? = nil) throws {
        let info = app.appendingPathComponent("Contents/Info.plist")
        let executable = app.appendingPathComponent("Contents/MacOS/TeleOS")
        let resources = app.appendingPathComponent("Contents/Resources", isDirectory: true)
        let fm = FileManager.default
        for path in [app, info, executable, resources] {
            guard path.standardizedFileURL.path == path.resolvingSymlinksInPath().path else {
                throw CartridgeError("The application contains a redirected path.")
            }
        }
        let parsed = try ReleaseInfo(kind: .system, data: LocalFile.read(info, limit: 131072))
        guard expected == nil || expected == parsed, fm.isExecutableFile(atPath: executable.path) else {
            throw CartridgeError("The built app doesn’t match the TeleOS version you reviewed.")
        }
        try verifySignature(app)
    }

    private static func verifySignature(_ app: URL) throws {
        _ = try LocalTool.run(
            "/usr/bin/codesign", ["--verify", "--strict", app.path], at: app.deletingLastPathComponent(),
            failure: "The TeleOS build failed its local signature check. Your existing app is unchanged.")
    }

    /// Called only after the separate native-code warning and confirmation.
    /// The approved script runs as the current user, with no GitHub headers,
    /// login token, global environment or admin privileges passed to it.
    static func build(at source: URL, application: URL, checkout: URL, release: GitHubRelease) throws -> Self {
        let fm = FileManager.default
        guard application.lastPathComponent == "TeleOS.app", release.info.kind == .system,
            !checkout.path.contains("\n")
        else { throw CartridgeError("Update a locally installed TeleOS.app.") }
        try validate(application)
        let script = try LocalFile.resolve("scripts/build.sh", under: source)
        _ = try LocalFile.resolve("Package.swift", under: source)
        _ = try LocalTool.run(
            "/bin/bash", [script.path], at: source,
            environment: ["PORTABLE": "1", "CONFIGURATION": "release"],
            limit: 4 * 1024 * 1024, timeout: 1800,
            failure:
                "TeleOS couldn’t build the new app. Check your Command Line Tools, free space and the repository’s build instructions. Your app is unchanged."
        )
        let build = source.appendingPathComponent("build/TeleOS.app", isDirectory: true)
        try validate(build, expected: release.info)
        let stage = try GitHubInstaller.temporary(
            in: application.deletingLastPathComponent(), prefix: "TeleOS-Recovery")
        let replacement = stage.appendingPathComponent("TeleOS.app", isDirectory: true)
        do {
            try fm.copyItem(at: build, to: replacement)
            let resources = replacement.appendingPathComponent("Contents/Resources", isDirectory: true)
            let link = resources.appendingPathComponent("LocalCartridges.txt")
            let metadata = resources.appendingPathComponent("Repository.json")
            try Data((checkout.appendingPathComponent("MyCartridges").path + "\n").utf8).write(
                to: link, options: .withoutOverwriting)
            try JSONEncoder().encode(release.revision).write(to: metadata, options: .withoutOverwriting)
            _ = try LocalTool.run(
                "/usr/bin/codesign", ["--force", "--sign", "-", "--timestamp=none", replacement.path], at: stage,
                failure: "Local signing failed. The previous app is still installed.")
            try validate(replacement, expected: release.info)
            return Self(application: application, previous: replacement)
        } catch {
            try? fm.removeItem(at: stage)
            throw error
        }
    }
}
