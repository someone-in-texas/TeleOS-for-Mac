import Foundation

public struct ControllerCatalog: Equatable, Sendable {
    public private(set) var profiles = [ControllerProfile]()
    public private(set) var issues = [String]()
    public let bundled: URL
    public let personal: URL

    public init(bundled: URL, personal: URL) {
        self.bundled = bundled
        self.personal = personal
        scan(bundled, bundled: true)
        scan(personal, bundled: false)
    }

    public var builtIns: [ControllerProfile] { profiles.filter(\.bundled) }

    public func profile(vendor: String?, category: String) -> ControllerProfile? {
        // macOS may report the same category for multiple Switch pads. A
        // vendor is more specific, but a personal rule can never claim a
        // vendor or category already handled by a built-in.
        for builtIn in [true, false] {
            if let vendor,
                let p = profiles.first(where: { $0.bundled == builtIn && $0.matches.contains(.vendor(vendor)) })
            {
                return p
            }
            if let p = profiles.first(where: { $0.bundled == builtIn && $0.matches.contains(.category(category)) })
            {
                return p
            }
        }
        return nil
    }

    private mutating func scan(_ directory: URL, bundled: Bool) {
        let fm = FileManager.default
        if !bundled && !fm.fileExists(atPath: directory.path) { return }
        do {
            let folders = try fm.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles])
            for folder in folders.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                do {
                    let meta = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                    guard meta.isDirectory == true && meta.isSymbolicLink != true else { continue }
                    let profile = try ControllerProfile(data: ControllerProfile.read(folder), bundled: bundled)
                    try check(profile)
                    profiles.append(profile)
                } catch {
                    issues.append("\(folder.lastPathComponent) · \(error.localizedDescription)")
                }
            }
        } catch {
            issues.append("\(directory.lastPathComponent) · \(error.localizedDescription)")
        }
    }

    func check(_ profile: ControllerProfile, replacing old: ControllerProfile? = nil) throws {
        for other in profiles where old?.id != other.id || other.bundled {
            guard other.id != profile.id else {
                throw CartridgeError("“\(other.name)” already uses \(profile.id).")
            }
            let sharedHID = other.device.map { profile.device?.matchesHardware($0) == true } ?? false
            if sharedHID || !profile.matches.isDisjoint(with: other.matches) {
                throw CartridgeError("This device already matches “\(other.name)”. Choose a distinct device.")
            }
        }
    }

    /// Import only the manifest we validated. Companions, links and programs
    /// from the selected folder never enter the library. No replacements.
    public func install(_ selection: URL) throws -> ControllerProfile {
        try install(selection, pinned: false)
    }

    func install(_ selection: URL, pinned: Bool) throws -> ControllerProfile {
        let data = try ControllerProfile.read(selection)
        let profile = try ControllerProfile(data: data, bundled: false)
        let fresh = ControllerCatalog(bundled: bundled, personal: personal)
        try fresh.check(profile)
        let fm = FileManager.default
        try fm.createDirectory(at: personal, withIntermediateDirectories: true)
        let destination = personal.appendingPathComponent(profile.name, isDirectory: true)
        guard !fm.fileExists(atPath: destination.path) else {
            throw CartridgeError("MyControllers already contains a folder named “\(profile.name)”.")
        }
        let staging = personal.appendingPathComponent(".import-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: staging) }
        try data.write(to: staging.appendingPathComponent("Controller.xml"), options: .withoutOverwriting)
        if pinned { try ShopPinMarker.mark(staging, checkout: false) }
        try Task.checkCancellation()
        try fm.moveItem(at: staging, to: destination)
        return profile
    }
}
