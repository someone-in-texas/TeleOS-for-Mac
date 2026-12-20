import Foundation
import Testing

@testable import CartridgeKit

/// Compile a small Mach-O in a disposable folder. Exercise real macOS
/// signing, metadata and app exchange without touching an installed app.
private let buildFixture = #"""
    set -euo pipefail
    test "$PORTABLE" = 1
    if env | grep -qE '^(GIT_CONFIG_VALUE_0|GH_TOKEN|GITHUB_TOKEN)='; then exit 1; fi
    app="build/TeleOS.app/Contents"
    mkdir -p "$app/MacOS" "$app/Resources"
    cp Resources/Info.plist "$app/"
    echo 'fixture' >"$app/Resources/marker"
    echo 'int main(void){return 0;}' | /usr/bin/clang -x c - -o "$app/MacOS/TeleOS"
    /usr/bin/codesign --force --sign - --timestamp=none build/TeleOS.app
    """#

private func prepare(_ f: UpdateFixture) throws -> (GitCheckout, GitHubRelease, URL) {
    let repo = try f.start()
    for folder in ["MyCartridges", "MyControllers", "MyPhotos"] { try f.write("", folder + "/.gitkeep") }
    try f.write("/build/\n/MyPhotos/*\n!/MyPhotos/.gitkeep\n", ".gitignore")
    try f.write(f.system(), "Resources/Info.plist")
    try f.write("// swift-tools-version: 5.10", "Package.swift")
    try f.write(buildFixture, "scripts/build.sh")
    let first = try f.commit(repo, .system)
    try f.write("This stays", "MyPhotos/keep.txt")
    let installed = f.root.appendingPathComponent("TeleOS.app", isDirectory: true)
    _ = try LocalTool.run(
        "/bin/bash", ["scripts/build.sh"], at: f.checkout, environment: ["PORTABLE": "1"],
        failure: "Couldn’t sign test app")
    try f.fm.moveItem(at: f.checkout.appendingPathComponent("build/TeleOS.app"), to: installed)
    return (repo, first, installed)
}

@Test func nativeUpdateRequiresApprovalAndIsRecoverable() async throws {
    let f = try UpdateFixture()
    defer { f.finish() }
    let (repo, first, app) = try prepare(f)
    try f.write(f.system("2.0"), "Resources/Info.plist")
    let next = try f.commit(repo, .system)
    try repo.git(["checkout", "--quiet", "-B", "main", first.revision.commit])
    let old = try InstalledPackage(folder: f.checkout, kind: .system, installed: first.revision)
    let installer = try f.installer(next, application: app)
    func version(_ file: URL) throws -> String? {
        try ReleaseInfo(kind: .system, data: Data(contentsOf: file.appendingPathComponent("Contents/Info.plist")))
            .version
    }
    await #expect(throws: CartridgeError.self) { try await installer.install(next, updating: old) }
    #expect(try version(app) == first.info.version)
    #expect(try repo.revision(requireClean: true) == first.revision)
    let installed = try await installer.install(next, updating: old, confirmedNativeBuild: true)
    let replacement = try #require(installed.application)
    #expect(try version(app) == next.info.version)
    #expect(try version(replacement.previous) == first.info.version)
    let resources = app.appendingPathComponent("Contents/Resources")
    let revision = try JSONDecoder().decode(
        GitRevision.self, from: Data(contentsOf: resources.appendingPathComponent("Repository.json")))
    #expect(revision == next.revision)
    #expect(
        try String(contentsOf: resources.appendingPathComponent("LocalCartridges.txt"), encoding: .utf8) == f
            .checkout.path + "/MyCartridges\n")
    #expect(
        try String(contentsOf: f.checkout.appendingPathComponent("MyPhotos/keep.txt"), encoding: .utf8)
            == "This stays")
    #expect(try repo.revision(requireClean: true) == next.revision)
    try replacement.restore()
    #expect(try version(app) == first.info.version)
    let needsRebuild = try InstalledPackage(folder: f.checkout, kind: .system, installed: first.revision)
    #expect(try needsRebuild.hasUpdate(next))
    let recovered = try await installer.install(next, updating: needsRebuild, confirmedNativeBuild: true)
    let rebuilt = try #require(recovered.application)
    #expect(try version(rebuilt.application) == next.info.version)
}

@Test func failedBuildLeavesOriginalAppAndCheckout() async throws {
    let f = try UpdateFixture()
    defer { f.finish() }
    let (repo, first, app) = try prepare(f)
    try f.write(f.system("3.0"), "Resources/Info.plist")
    try f.write("exit 1", "scripts/build.sh")
    let broken = try f.commit(repo, .system)
    try repo.git(["checkout", "--quiet", "-B", "main", first.revision.commit])
    let old = try InstalledPackage(folder: f.checkout, kind: .system, installed: first.revision)
    let installer = try f.installer(broken, application: app)
    let bytes = try Data(contentsOf: app.appendingPathComponent("Contents/MacOS/TeleOS"))
    await #expect(throws: CartridgeError.self) {
        try await installer.install(broken, updating: old, confirmedNativeBuild: true)
    }
    #expect(try Data(contentsOf: app.appendingPathComponent("Contents/MacOS/TeleOS")) == bytes)
    #expect(try repo.revision(requireClean: true) == first.revision)
}

@Test func provenanceDoesNotFollowAChangedRemoteOrBranch() throws {
    let f = try UpdateFixture()
    defer { f.finish() }
    let repo = try f.start()
    try f.write(f.system(), "Resources/Info.plist")
    let release = try f.commit(repo, .system)
    try repo.git(["branch", "--move", "different"])
    #expect(throws: CartridgeError.self) {
        try InstalledPackage(folder: f.checkout, kind: .system, installed: release.revision)
    }
    try repo.git(["branch", "--move", "main"])
    try repo.git(["remote", "set-url", "origin", "https://github.com/example/Other"])
    #expect(throws: CartridgeError.self) {
        try InstalledPackage(folder: f.checkout, kind: .system, installed: release.revision)
    }
}
