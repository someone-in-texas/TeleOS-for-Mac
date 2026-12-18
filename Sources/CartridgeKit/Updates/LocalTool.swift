import Foundation

/// Only fixed system tools or the user's explicit GitHub CLI login run here.
/// Commands receive argument arrays and a clean environment. In particular,
/// credentials for fetching a commit cannot reach build tools or child games.
enum LocalTool {
    static var environment: [String: String] {
        [
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "en_US.UTF-8",
            "HOME": FileManager.default.homeDirectoryForCurrentUser.path,
            "TMPDIR": FileManager.default.temporaryDirectory.path,
        ]
    }
    static func run(
        _ program: String, _ args: [String], at directory: URL,
        environment env: [String: String] = [:], limit: Int = 65536, timeout: TimeInterval = 45,
        failure: String
    ) throws -> Data {
        try Task.checkCancellation()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: program)
        process.currentDirectoryURL = directory
        process.environment = environment.merging(env, uniquingKeysWith: { _, new in new })
        process.arguments = args
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        do { try process.run() } catch { throw CartridgeError(failure) }
        let timer = DispatchSource.makeTimerSource(queue: .global())
        timer.setEventHandler { [weak process] in
            if let process, process.isRunning { process.terminate() }
        }
        timer.schedule(deadline: .now() + timeout)
        timer.resume()
        defer {
            timer.cancel()
            try? pipe.fileHandleForReading.close()
            if process.isRunning { process.terminate() }
        }
        var result = Data()
        while let piece = try pipe.fileHandleForReading.read(upToCount: 65_536), !piece.isEmpty {
            guard result.count + piece.count <= limit else { throw CartridgeError(failure) }
            result.append(piece)
        }
        process.waitUntilExit()
        try Task.checkCancellation()
        guard process.terminationReason == .exit, process.terminationStatus == 0 else {
            throw CartridgeError(failure)
        }
        return result
    }

    static func githubLogin() throws -> String {
        let message =
            "Install GitHub CLI and sign in with gh auth login --hostname github.com, or turn off GitHub CLI access."
        let fm = FileManager.default
        guard
            let gh = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", "/opt/local/bin/gh"].first(
                where: fm.isExecutableFile(atPath:))
        else { throw CartridgeError(message) }
        let output = try run(
            gh, ["auth", "token", "--hostname", "github.com"], at: fm.homeDirectoryForCurrentUser,
            environment: [
                "GH_PROMPT_DISABLED": "1", "GH_NO_UPDATE_NOTIFIER": "1", "GH_NO_EXTENSION_UPDATE_NOTIFIER": "1",
            ],
            limit: 4096, timeout: 20, failure: message)
        let token = String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty, token.utf8.allSatisfy({ $0 > 32 && $0 < 127 }) else { throw CartridgeError(message) }
        return token
    }
}
