import Foundation
import Testing

@testable import CartridgeKit

struct MinimumTeleOSVersionTests {
    private func manifest(_ kind: PackageKind, _ fields: String, attributes: String = "") -> Data {
        let game = """
            <cartridge schema="1" id="studio.flight" \(attributes)>
              <title>Flight</title><version>Summer Edition</version><runtime type="web"/>\(fields)
            </cartridge>
            """
        let controller = """
            <controller schema="1" id="studio.flightpad" name="Flight Pad" version="Legacy"
                        driver="gamecontroller" layout="standard" \(attributes)>
              <match vendor="Flight"/>\(fields)
            </controller>
            """
        return Data((kind == .game ? game : controller).utf8)
    }

    @Test func futurePackagesStillParseForLocalReviewAndShopBrowsing() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("<title>Flight</title>".utf8).write(to: folder.appendingPathComponent("index.html"))
        for kind in [PackageKind.game, .controller] {
            let data = manifest(kind, "<minimumTeleOSVersion>\n  99.0.0  \n</minimumTeleOSVersion>")
            let file = folder.appendingPathComponent(kind.manifest)
            try data.write(to: file)
            let local =
                kind == .game
                ? try Cartridge(at: file).minimumTeleOSVersion
                : try ControllerProfile(at: folder).minimumTeleOSVersion
            let info = try ReleaseInfo(kind: kind, data: data)
            #expect(local == "99.0.0")
            #expect(info.minimumTeleOSVersion == local)
            #expect(try ShopPackage(kind: kind, in: ShopResources(root: folder)).info == info)
            #expect(info.requiresUpgrade(from: "2.0"))
            for current in [nil, "", "v99", "98.1", "99.0.0-rc.1"] {
                let message =
                    "Requires TeleOS 99.0.0 or later. Update TeleOS in Settings → Updates before installing."
                #expect(throws: CartridgeError(message)) { try info.checkCompatibility(with: current) }
            }
            try info.checkCompatibility(with: "99")
            try info.checkCompatibility(with: "99.1")
        }
    }

    @Test func comparesSemVerIndependentlyOfThePackageLabel() throws {
        let data = manifest(.game, "<minimumTeleOSVersion>1.10.0-rc.10+abc</minimumTeleOSVersion>")
        let info = try ReleaseInfo(kind: .game, data: data)
        #expect(info.version == "Summer Edition")
        #expect(info.requiresUpgrade(from: "1.9.99"))
        #expect(info.requiresUpgrade(from: "1.10.0-rc.2"))
        #expect(!info.requiresUpgrade(from: "1.10-rc.10+xyz"))
        #expect(!info.requiresUpgrade(from: "1.10"))
        #expect(ReleaseInfo.requiresUpgrade(from: "99", minimum: "broken"))
    }

    @Test func unrestrictedLegacyAndNativeUpdates() throws {
        let system = try PropertyListSerialization.data(
            fromPropertyList: [
                "CFBundleIdentifier": PackageKind.systemID, "CFBundleExecutable": "TeleOS",
                "CFBundleShortVersionString": "2.0", "CFBundleVersion": "7", "minimumTeleOSVersion": "99",
            ], format: .binary, options: 0)
        for kind in [PackageKind.game, .controller, .system] {
            let info = try ReleaseInfo(kind: kind, data: kind == .system ? system : manifest(kind, ""))
            #expect(info.minimumTeleOSVersion == nil)
            #expect(!info.requiresUpgrade(from: "unknown"))
            try info.checkCompatibility(with: nil)
        }
    }

    @Test func rejectsMalformedOrAmbiguousRequirements() throws {
        let valid = "<minimumTeleOSVersion>2</minimumTeleOSVersion>"
        let malformed = [
            "", " ", "v2.0", "2.01", "2.0.0.0", "2 .0", "2-rc.01", String(repeating: "9", count: 33),
            "2\u{202e}", "<version>2</version>", "2<!-- ambiguous -->.0",
        ].map { "<minimumTeleOSVersion>\($0)</minimumTeleOSVersion>" }
        for kind in [PackageKind.game, .controller] {
            for fields in malformed + [
                valid + valid, "<wrapper>\(valid)</wrapper>",
                "<minimumTeleOSVersion build=\"8\">2</minimumTeleOSVersion>",
                "<m:minimumTeleOSVersion xmlns:m=\"urn:m\">2</m:minimumTeleOSVersion>",
                "<minimumTeleOSVersion xmlns=\"urn:m\">2</minimumTeleOSVersion>",
                "<wrapper minimumTeleOSVersion=\"2\"/>",
            ] {
                #expect(throws: CartridgeError.self) {
                    try ReleaseInfo(kind: kind, data: manifest(kind, fields))
                }
            }
            for fields in ["", valid] {
                let data = manifest(kind, fields, attributes: "minimumTeleOSVersion=\"3\"")
                #expect(throws: CartridgeError.self) { try ReleaseInfo(kind: kind, data: data) }
            }
        }
    }
}
