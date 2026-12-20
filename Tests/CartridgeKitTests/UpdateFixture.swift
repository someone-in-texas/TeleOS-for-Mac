import Foundation
import Testing

@testable import CartridgeKit

/// No fixture creates a listener, reads a login or contacts a remote. Give
/// the production installer real Git object data and a pinned, fake API.
struct UpdateFixture {
    let fm = FileManager.default
    let root: URL
    let source: GitHubSource
    var personal: URL { root.appendingPathComponent("Library", isDirectory: true) }
    var gameFolder: URL { personal.appendingPathComponent("MyCartridges/Test Game", isDirectory: true) }
    var checkout: URL { root.appendingPathComponent("Test Project", isDirectory: true) }
    var catalog: ControllerCatalog {
        ControllerCatalog(
            bundled: root.appendingPathComponent("Controllers"),
            personal: personal.appendingPathComponent("MyControllers"))
    }
    init() throws {
        root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(
            "TeleOS checks " + UUID().uuidString, isDirectory: true)
        source = try GitHubSource("https://github.com/example/Test-Project")
        for dir in [checkout, gameFolder, root.appendingPathComponent("Controllers")] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }
    func finish() { try? fm.removeItem(at: root) }
    func write(_ content: String, _ path: String, under directory: URL? = nil) throws {
        let file = (directory ?? checkout).appendingPathComponent(path)
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(content.utf8).write(to: file)
    }

    func game(_ version: String = "1.0", id: String = "example.demo", extra: String = "", repository: String? = nil)
        -> String
    {
        """
        <cartridge schema="1" id="\(id)"><title>Test Game</title><version>\(version)</version>
          <repository>\(repository ?? source.url)</repository>\(extra)
          <runtime type="web" root="site" entry="index.html" network="offline"/>
        </cartridge>
        """
    }
    func controller(_ version: String = "1.0", repository: String? = nil) -> String {
        """
        <controller schema="1" id="example.pad" name="Test Pad" version="\(version)" driver="gamecontroller" layout="standard">
        <repository>\(repository ?? source.url)</repository>
        <match vendor="Test Controller"/>
        </controller>
        """
    }
    func system(_ version: String = "1.0") -> String {
        """
        <plist version="1.0"><dict>
        <key>CFBundleIdentifier</key><string>\(PackageKind.systemID)</string>
        <key>CFBundleName</key><string>TeleOS</string>
        <key>CFBundlePackageType</key><string>APPL</string>
        <key>CFBundleExecutable</key><string>TeleOS</string>
        <key>CFBundleShortVersionString</key><string>\(version)</string>
        <key>CFBundleVersion</key><string>15</string>
        </dict></plist>
        """
    }

    func start() throws -> GitCheckout {
        try GitCheckout.initialize(
            checkout,
            revision: GitRevision(source: source, branch: "main", commit: String(repeating: "a", count: 40)))
    }

    func commit(_ repo: GitCheckout, _ kind: PackageKind = .game) throws -> GitHubRelease {
        try repo.git(["add", "-A"])
        try repo.git([
            "-c", "user.name=Test", "-c", "user.email=test@example.invalid", "commit", "--quiet", "-m",
            "Test version",
        ])
        let info = try ReleaseInfo(
            kind: kind, data: Data(contentsOf: repo.root.appendingPathComponent(kind.manifest)))
        return try GitHubRelease(repositoryID: 209, ownerID: 52, revision: repo.revision(), info: info)
    }

    static func api(_ release: GitHubRelease, data: Data, owner: Int64 = 52, repoName: String? = nil)
        -> GitHubClient
    {
        GitHubClient(token: "test-only") { request, _ in
            let url = try #require(request.url)
            #expect(url.scheme == "https" && url.host == "api.github.com" && url.port == nil)
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-only")
            let rev = release.revision
            let stem = "/repos/" + rev.source.slug
            switch url.path {
            case stem:
                return Data(
                    """
                    {"id":\(release.repositoryID),"owner":{"id":\(owner)},"full_name":"\(repoName ?? rev.source.slug)","default_branch":"main","disabled":false}
                    """.utf8)
            case stem + "/git/ref/heads/" + rev.branch:
                return Data(
                    """
                    {"ref":"refs/heads/\(rev.branch)","object":{"type":"commit","sha":"\(rev.commit)"}}
                    """.utf8)
            case stem + "/contents/" + release.info.kind.manifest:
                #expect(url.query == "ref=" + rev.commit)
                #expect(request.value(forHTTPHeaderField: "Accept") == "application/vnd.github.raw+json")
                return data
            default:
                throw CartridgeError("Unexpected API call")
            }
        }
    }

    func installer(_ release: GitHubRelease, games: [Cartridge] = [], application: URL? = nil) throws
        -> GitHubInstaller
    {
        let data = try GitCheckout(checkout).git([
            "show", release.revision.commit + ":" + release.info.kind.manifest,
        ])
        var installer = GitHubInstaller(
            client: Self.api(release, data: data), personal: personal, games: games, controllers: catalog,
            application: application)
        installer.transfer = { destination, revision, _, _ in
            #expect(revision == release.revision)
            if destination.root.path != checkout.path {
                let src = checkout.appendingPathComponent(".git/objects")
                let to = destination.root.appendingPathComponent(".git/objects")
                for obj in try fm.contentsOfDirectory(at: src, includingPropertiesForKeys: nil)
                where obj.lastPathComponent.count == 2 {
                    let bucket = to.appendingPathComponent(obj.lastPathComponent)
                    try fm.createDirectory(at: bucket, withIntermediateDirectories: true)
                    // A second fetch can add objects to a directory we
                    // populated on the first install. Preserve existing ones.
                    for file in try fm.contentsOfDirectory(at: obj, includingPropertiesForKeys: nil) {
                        let target = bucket.appendingPathComponent(file.lastPathComponent)
                        if !fm.fileExists(atPath: target.path) { try fm.copyItem(at: file, to: target) }
                    }
                }
            }
            try destination.git(["cat-file", "-e", revision.commit + "^{commit}"])
        }
        return installer
    }
}
