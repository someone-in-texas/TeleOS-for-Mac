import Foundation

/// Network operations always use a reconstructed GitHub HTTPS URL. Reading
/// an origin never authorizes Git to run a command from that checkout.
public struct GitCheckout: Sendable {
    public let root: URL
    private var gitDirectory: URL { root.appendingPathComponent(".git", isDirectory: true) }
    private static let gitOptions = [
        "-c", "core.hooksPath=/dev/null", "-c", "core.fsmonitor=false", "-c", "credential.helper=",
        "-c", "http.followRedirects=false", "-c", "http.sslVerify=true", "-c", "http.lowSpeedLimit=512",
        "-c", "http.lowSpeedTime=45", "-c", "submodule.recurse=false", "-c", "fetch.fsckObjects=true",
        "-c", "core.protectHFS=true", "-c", "gc.auto=0", "-c", "maintenance.auto=false",
        "-c", "core.autocrlf=false", "-c", "core.filemode=true",
    ]
    private static let gitEnvironment = [
        "HOME": "/var/empty", "XDG_CONFIG_HOME": "/var/empty", "GIT_CONFIG_NOSYSTEM": "1",
        "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_ATTR_NOSYSTEM": "1",
        "GIT_ALLOW_PROTOCOL": "https", "GIT_TERMINAL_PROMPT": "0", "GIT_NO_REPLACE_OBJECTS": "1",
        "GIT_NO_LAZY_FETCH": "1", "GIT_LFS_SKIP_SMUDGE": "1", "GIT_OPTIONAL_LOCKS": "0",
    ]
    public init(_ folder: URL) {
        root = folder.standardizedFileURL
    }

    public var isClone: Bool {
        let data = try? gitDirectory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        return data?.isDirectory == true && data?.isSymbolicLink != true
    }

    @discardableResult
    func git(
        _ arguments: [String], env: [String: String] = [:], timeout: TimeInterval = 45, limit: Int = 65536,
        failure: String = "Git couldn’t read this checkout. Check the Command Line Tools and repository."
    ) throws -> Data {
        try LocalTool.run(
            "/usr/bin/git", Self.gitOptions + arguments, at: root,
            environment: Self.gitEnvironment.merging(env, uniquingKeysWith: { _, new in new }),
            limit: limit, timeout: timeout, failure: failure)
    }

    private func line(_ arguments: [String]) throws -> String {
        let data = try git(arguments)
        guard let text = String(data: data, encoding: .utf8), text.last == "\n",
            !text.dropLast().contains("\n")
        else {
            throw CartridgeError("This checkout needs a single origin and branch.")
        }
        return String(text.dropLast())
    }

    // Ignore system and user Git configuration. A local rewrite, proxy,
    // include, clean/smudge filter or alternate work tree can also change a
    // fetch or run a program. Accept only the settings used by ordinary clones.
    private func checkConfiguration() throws {
        let unsupported = CartridgeError(
            "This checkout uses custom Git settings or links. Update it manually to keep those settings intact.")
        guard root.isFileURL, root.resolvingSymlinksInPath().path == root.path, isClone else { throw unsupported }
        let fm = FileManager.default
        for part in ["config", "objects", "refs", "HEAD", "index", "objects/info", "objects/pack", "info"] {
            let item = gitDirectory.appendingPathComponent(part)
            if (try? fm.destinationOfSymbolicLink(atPath: item.path)) != nil { throw unsupported }
        }
        for part in [
            "objects/info/alternates", "objects/info/http-alternates", "commondir", "config.worktree",
            "info/grafts", "info/sparse-checkout", "shallow.lock",
        ] {
            if fm.fileExists(atPath: gitDirectory.appendingPathComponent(part).path) { throw unsupported }
        }
        let keys = try git([
            "config", "--file", gitDirectory.appendingPathComponent("config").path, "--no-includes", "--null",
            "--name-only", "--list",
        ])
        let basic: Set<String> = [
            "core.repositoryformatversion", "core.filemode", "core.bare", "core.logallrefupdates",
            "core.ignorecase", "core.precomposeunicode", "core.autocrlf", "core.safecrlf", "core.symlinks",
            "user.name", "user.email", "user.signingkey", "commit.gpgsign", "tag.gpgsign", "pull.rebase", "pull.ff",
            "push.default", "push.autosetupremote", "fetch.prune", "rebase.autostash",
        ]
        for data in keys.split(separator: 0) {
            let key = String(decoding: data, as: UTF8.self).lowercased()
            let parts = key.split(separator: ".")
            if basic.contains(key) { continue }
            if parts.count >= 3, let last = parts.last {
                if parts.first == "remote", ["url", "pushurl", "fetch", "tagopt", "prune"].contains(last) {
                    continue
                }
                if parts.first == "branch",
                    [
                        "remote", "merge", "pushremote", "rebase", "description", "vscode-merge-base",
                        "gh-merge-base",
                    ].contains(last)
                {
                    continue
                }
            }
            throw unsupported
        }
    }

    public func revision(requireClean: Bool = false) throws -> GitRevision {
        try checkConfiguration()
        let origin = try line(["config", "--local", "--no-includes", "--get-all", "remote.origin.url"])
        let source = try GitHubSource(origin, existingClone: true)
        let branch = try line(["symbolic-ref", "--quiet", "--short", "HEAD"])
        let head = try line(["rev-parse", "--verify", "HEAD^{commit}"])
        let result = try GitRevision(source: source, branch: branch, commit: head)
        if requireClean {
            let dirty = CartridgeError(
                "Local changes or unfinished Git operations need attention. Commit or set them aside yourself, then check again."
            )
            for file in [
                "index.lock", "MERGE_HEAD", "CHERRY_PICK_HEAD", "REVERT_HEAD", "BISECT_START", "rebase-apply",
                "rebase-merge", "sequencer",
            ] {
                if FileManager.default.fileExists(atPath: gitDirectory.appendingPathComponent(file).path) {
                    throw dirty
                }
            }
            guard
                try git(
                    ["status", "--porcelain=v1", "-z", "--untracked-files=normal", "--ignore-submodules=none"],
                    limit: 1_048_576, failure: dirty.localizedDescription
                ).isEmpty
            else { throw dirty }
        }
        return result
    }

    static func initialize(_ folder: URL, revision: GitRevision) throws -> Self {
        let repo = Self(folder)
        try repo.git(["init", "--quiet", "--template=", "--initial-branch=" + revision.branch])
        try repo.git(["remote", "add", "origin", revision.source.cloneURL])
        try repo.checkConfiguration()
        return repo
    }

    /// Fetch exactly the object verified by GitHub. Never pull, merge or
    /// invoke a package installer on the basis of a mutable branch name.
    func fetch(_ revision: GitRevision, client: GitHubClient, shallow: Bool) throws {
        try checkConfiguration()
        if (try? git(["cat-file", "-e", revision.commit + "^{commit}"])) != nil { return }
        var options = [
            "fetch", "--quiet", "--no-tags", "--no-write-fetch-head", "--no-recurse-submodules",
            "--no-auto-maintenance",
        ]
        if shallow { options.append("--depth=1") }
        var env = [String: String]()
        if let token = client.token {
            let basic = Data("x-access-token:\(token)".utf8).base64EncodedString()
            env["GIT_CONFIG_COUNT"] = "1"
            env["GIT_CONFIG_KEY_0"] = "http.https://github.com/.extraHeader"
            env["GIT_CONFIG_VALUE_0"] = "Authorization: Basic " + basic
        }
        try git(
            options + ["--", revision.source.cloneURL, revision.commit], env: env, timeout: 900,
            failure: "Git couldn’t fetch the reviewed GitHub commit. Check access and your connection.")
        try git(["cat-file", "-e", revision.commit + "^{commit}"])
    }

    static func validateTree(_ tree: Data, kind: PackageKind, rootManifest: String? = nil) throws {
        let unsafe = CartridgeError(
            "Use a ready-to-install Git tree with regular files, unique names and no symbolic links or submodules.")
        var total = 0
        var seen = Set<String>()
        var directories = [String: String]()
        for item in tree.split(separator: 0) {
            let sides = item.split(separator: 9, maxSplits: 1)
            guard sides.count == 2, let path = String(data: sides[1], encoding: .utf8), path.utf8.count < 1024,
                path.rangeOfCharacter(from: .controlCharacters) == nil, !path.contains(":")
            else { throw unsafe }
            let meta = String(decoding: sides[0], as: UTF8.self).split(separator: " ")
            guard meta.count == 4, ["100644", "100755"].contains(meta[0]), meta[1] == "blob",
                let size = Int(meta[3]), size >= 0
            else { throw unsafe }
            try LocalFile.validate(path)
            let key = path.precomposedStringWithCanonicalMapping.lowercased()
            let parts = key.split(separator: "/")
            guard !parts.contains(".gitmodules"), !parts.contains(".lfsconfig"),
                parts.count <= 64, directories[key] == nil, seen.insert(key).inserted
            else { throw unsafe }
            // Files and their parent directories must agree even when the
            // destination volume folds case or normalizes Unicode names.
            var directory = ""
            for component in path.split(separator: "/").dropLast() {
                directory += (directory.isEmpty ? "" : "/") + component
                let normalized = directory.precomposedStringWithCanonicalMapping.lowercased()
                guard !seen.contains(normalized), directories[normalized].map({ $0 == directory }) != false
                else { throw unsafe }
                directories[normalized] = directory
            }
            if kind == .system, let first = parts.first,
                ["mycartridges", "mycontrollers", "myphotos", "myshops", "build", ".build"].contains(first),
                !(parts.count == 2 && parts.last == ".gitkeep" && size == 0)
            {
                throw CartridgeError(
                    "A TeleOS release may not overwrite local games, photos, controllers, shops or build files.")
            }
            guard size <= 512 * 1024 * 1024, seen.count <= 30_000 else { throw unsafe }
            total += size
            if total > 2 * 1024 * 1024 * 1024 { throw CartridgeError("The expanded package is larger than 2 GiB.") }
        }
        let manifest = rootManifest ?? kind.manifest
        guard seen.contains(manifest.lowercased()) else {
            throw CartridgeError("The repository is missing \(manifest).")
        }
    }
    func checkTree(_ release: GitHubRelease) throws {
        let tree = try git(["ls-tree", "-r", "-l", "-z", release.revision.commit], limit: 16 * 1024 * 1024)
        try Self.validateTree(tree, kind: release.info.kind)
    }

    /// Export through a private index to avoid moving the running checkout,
    /// applying archive substitutions or including ignored local files.
    func export(_ revision: GitRevision, under temporary: URL) throws -> URL {
        let target = temporary.appendingPathComponent("source", isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        let env = [
            "GIT_INDEX_FILE": temporary.appendingPathComponent("index").path,
            "GIT_WORK_TREE": target.path, "GIT_DIR": gitDirectory.path,
        ]
        try git(["read-tree", revision.commit], env: env)
        try git(["checkout-index", "--all", "--prefix=" + target.path + "/"], env: env, timeout: 240)
        return target
    }

    func checkoutNew(_ revision: GitRevision, branchTip: Bool) throws {
        if branchTip { try git(["update-ref", "refs/remotes/origin/" + revision.branch, revision.commit]) }
        try git(["checkout", "--quiet", "--no-recurse-submodules", "-B", revision.branch, revision.commit])
        // A release can predate the branch tip. Configure tracking without
        // pretending that this historical commit is the remote's current HEAD.
        try git(["config", "--local", "branch." + revision.branch + ".remote", "origin"])
        try git(["config", "--local", "branch." + revision.branch + ".merge", "refs/heads/" + revision.branch])
    }

    /// An unpublished local commit can be newer than GitHub. Don't invite
    /// a developer to install an ancestor or a known divergent history.
    func isAhead(of current: GitRevision, candidate: GitRevision) throws -> Bool {
        if current.commit == candidate.commit { return true }
        try checkConfiguration()
        if (try? git(["cat-file", "-e", candidate.commit + "^{commit}"])) == nil { return true }
        if (try? git(["merge-base", "--is-ancestor", candidate.commit, current.commit])) != nil { return false }
        try git(
            ["merge-base", "--is-ancestor", current.commit, candidate.commit],
            failure: "The local and GitHub branches differ. Review them in Git to keep your work intact.")
        return true
    }

    func checkForward(from old: GitRevision, to next: GitRevision) throws {
        guard old.source.matches(next.source), old.branch == next.branch, try revision(requireClean: true) == old
        else {
            throw CartridgeError("The local origin, branch or commit changed. Check again before updating.")
        }
        try git(
            ["merge-base", "--is-ancestor", old.commit, next.commit],
            failure:
                "This branch is ahead or has diverged. No files were changed. Reconcile it manually and check again."
        )
        let files = try git(
            [
                "diff", "--no-ext-diff", "--no-renames", "--diff-filter=A", "--name-only", "-z", old.commit,
                next.commit, "--",
            ], limit: 16 * 1024 * 1024)
        for file in files.split(separator: 0) {
            let parts = String(decoding: file, as: UTF8.self).split(separator: "/")
            var path = root
            for (i, component) in parts.enumerated() {
                path = path.appendingPathComponent(String(component))
                let fm = FileManager.default
                if (try? fm.destinationOfSymbolicLink(atPath: path.path)) != nil
                    || (i == parts.count - 1 && fm.fileExists(atPath: path.path))
                {
                    throw CartridgeError(
                        "The update would replace a local or ignored file. Move it aside and check again.")
                }
            }
        }
    }

    func advance(from old: GitRevision, to next: GitRevision, branchTip: Bool = true) throws {
        try checkForward(from: old, to: next)
        if old.commit == next.commit { return }
        try git(["update-ref", "refs/teleos/previous", old.commit])
        try git(
            [
                "merge", "--ff-only", "--no-overwrite-ignore", "--no-autostash", "--no-edit", "--quiet",
                "--no-stat", next.commit,
            ],
            timeout: 240,
            failure: "Git couldn’t fast-forward safely. Check local files and the branch before retrying.")
        guard try revision().commit == next.commit else {
            throw CartridgeError("Git did not install the reviewed commit.")
        }
        // Preserve the existing remote URL, including an SSH clone used for development.
        if branchTip { _ = try? git(["update-ref", "refs/remotes/origin/" + next.branch, next.commit]) }
    }
}
