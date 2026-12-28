import CartridgeKit
import Foundation

enum Resources {
    // A packaged app is entirely relocatable. swift run reads the same files
    // from the checkout for development builds.
    #if DEBUG
    static let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    #else
    // Avoid embedding the developer's absolute source path in a release.
    static let project = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
    #endif
    static let bundled = Bundle.main.bundleURL.pathExtension == "app"
    static var root: URL {
        if bundled, let url = Bundle.main.resourceURL { return url }
        return project.appendingPathComponent("Resources")
    }
    static var controllers: URL {
        (bundled ? root : project).appendingPathComponent("Controllers", isDirectory: true)
    }
    static var shops: URL {
        (bundled ? root : project).appendingPathComponent("Shops", isDirectory: true)
    }
    static var personalShops: URL { personal.appendingPathComponent("MyShops", isDirectory: true) }

    // Use the existing checkout link for all personal folders. The
    // portable app has no link to the Mac that built it.
    static var checkout: URL? {
        if !bundled { return project }
        guard
            let path = try? String(contentsOf: root.appendingPathComponent("LocalCartridges.txt"), encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines), path.hasPrefix("/")
        else { return nil }
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        let directory = folder.deletingLastPathComponent()
        guard folder.lastPathComponent == "MyCartridges",
            (try? directory.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        else { return nil }
        return directory
    }

    static var updateCheckout: URL? {
        if bundled, FileManager.default.fileExists(atPath: root.appendingPathComponent("SeparateLibrary.txt").path) {
            return nil
        }
        return checkout
    }

    static var installedRevision: GitRevision? {
        guard bundled, let data = try? Data(contentsOf: root.appendingPathComponent("Repository.json"))
        else { return nil }
        return try? JSONDecoder().decode(GitRevision.self, from: data)
    }

    static var personal: URL {
        checkout
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
                "Games/TeleOS", isDirectory: true)
    }

    // Never walk sibling repositories looking for personal projects.
    static func localManifests(in checkout: URL) -> [URL] {
        Library.discover(in: checkout.appendingPathComponent("MyCartridges", isDirectory: true))
    }

    static func library(
        external: [String], lastPlayed: [String: Date], testing: Bool = false, testPersonal: URL? = nil
    ) -> Library {
        let fm = FileManager.default
        var candidates = (testing ? testPersonal : checkout).map { localManifests(in: $0) } ?? []
        if !testing {
            if checkout == nil { candidates += localManifests(in: personal) }
            candidates += Library.discover(
                in: fm.homeDirectoryForCurrentUser.appendingPathComponent("Games/TeleOS"),
                excluding: ["myshops"])
        }
        candidates += external.map { URL(fileURLWithPath: $0) }
        return Library(manifests: candidates, lastPlayed: lastPlayed)
    }

    static let updateNotice = Notification.Name("com.someoneintexas.TeleOS.updateMarked")
    static let version: String = buildInfo.version
    static let build: String = buildInfo.build
    static let versionLabel: String = buildInfo.label
    static var copyright: String {
        "© \(Calendar(identifier: .gregorian).component(.year, from: Date()))"
    }
    private static let buildInfo: (version: String, build: String, label: String) = {
        var info = Bundle.main.infoDictionary
        if !bundled, let data = try? Data(contentsOf: root.appendingPathComponent("Info.plist")) {
            info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        }
        guard let version = info?["CFBundleShortVersionString"] as? String,
            let build = info?["CFBundleVersion"] as? String
        else { return ("Development", "—", "Development build") }
        return (version, build, "Version \(version)  ·  Build \(build)")
    }()
}
