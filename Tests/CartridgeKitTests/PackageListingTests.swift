import Foundation
import Testing

@testable import CartridgeKit

struct PackageListingTests {
    private func manifest(_ extra: String, kind: PackageKind) -> Data {
        let game = """
            <cartridge schema="1" id="studio.kite">
              <title>Kite</title><developer>Sea Studio</developer><description>Fly high.</description>
              <runtime type="web"/>\(extra)
            </cartridge>
            """
        let controller = """
            <controller schema="1" id="studio.kitepad" name="Kite Pad" version="1.0"
                        driver="gamecontroller" layout="standard">
              <match vendor="Kite"/>\(extra)
            </controller>
            """
        return Data((kind == .game ? game : controller).utf8)
    }

    private func listing(_ content: String, kind: PackageKind = .game) throws -> PackageListing? {
        let data = manifest("<shopListing>\(content)</shopListing>", kind: kind)
        return try ReleaseInfo(kind: kind, data: data).shopListing
    }

    @Test func artworkReferencesNeedNoLocalFilesDuringImportOrReview() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let fields = """
            <icon src="assets/shop.png"/>
            <screenshot src="screens/race 1.jpg" caption="Glide &amp; turn"/>
            <screenshot src="screens/race 2.JPEG" caption="Take the lead"/>
            <screenshot src="screens/race 3.webp" caption="Finish"/>
            <minimumAge>7</minimumAge>
            <requirement>Two players</requirement><requirement>Two controllers</requirement>
            <detail name="Session length">5 minutes</detail>
            """
        let xml = manifest("<shopListing>\(fields)</shopListing>", kind: .game)
        let url = folder.appendingPathComponent("cartridge.xml")
        try xml.write(to: url)
        try Data("<title>Kite</title>".utf8).write(to: folder.appendingPathComponent("index.html"))
        let game = try Cartridge(at: url)
        let info = try #require(game.shopListing)
        #expect(try info == listing(fields))
        #expect(game.developer == "Sea Studio" && game.summary == "Fly high.")
        #expect(info.developer == nil && info.summary == nil)
        #expect(info.icon == "assets/shop.png" && info.minimumAge == 7)
        #expect(info.screenshots.map(\.caption) == ["Glide & turn", "Take the lead", "Finish"])
        #expect(info.screenshots.first?.src == "screens/race 1.jpg")
        #expect(info.requirements == ["Two players", "Two controllers"])
        #expect(info.details == [.init(name: "Session length", value: "5 minutes")])

        let credit = "<developer>Sea Studio</developer><description>Extra grip.</description>"
        let pad = manifest("<shopListing>\(credit)\(fields)</shopListing>", kind: .controller)
        try pad.write(to: folder.appendingPathComponent("Controller.xml"))
        let profile = try ControllerProfile(at: folder)
        #expect(try profile.shopListing == listing(credit + fields, kind: .controller))
        #expect(profile.shopListing?.developer == "Sea Studio" && profile.shopListing?.summary == "Extra grip.")
        #expect(profile.shopListing?.screenshots == info.screenshots)
        #expect(throws: CartridgeError.self) { try listing(credit) }
        #expect(throws: CartridgeError.self) { try listing(credit + credit, kind: .controller) }
        for (field, limit) in [("developer", 100), ("description", 480)] {
            let text = String(repeating: "a", count: limit)
            #expect(try listing("<\(field)>\(text)</\(field)>", kind: .controller) != nil)
            #expect(throws: CartridgeError.self) { try listing("<\(field)>\(text)b</\(field)>", kind: .controller) }
        }
    }

    @Test func optionalListingHasAStrictStructure() throws {
        for kind in [PackageKind.game, .controller] {
            #expect(try ReleaseInfo(kind: kind, data: manifest("", kind: kind)).shopListing == nil)
            for extra in [
                "<shopListing/>", "<shopListing>Reviews</shopListing>",
                "<shopListing official='true'><minimumAge>7</minimumAge></shopListing>",
                "<shopListing xmlns='urn:example'><minimumAge>7</minimumAge></shopListing>",
                "<x:shopListing xmlns:x='urn:example'><minimumAge>7</minimumAge></x:shopListing>",
                String(repeating: "<shopListing><minimumAge>0</minimumAge></shopListing>", count: 2),
            ] {
                #expect(throws: CartridgeError.self) {
                    try ReleaseInfo(kind: kind, data: manifest(extra, kind: kind))
                }
            }
            for bad in [
                "<script/>", "<requirement><b>Mac</b></requirement>", "<detail>Missing label</detail>",
                "<icon src='a.png'>Text</icon>", "<icon src='a.png' extra='1'/>", "<screenshot src='a.png'/>",
                "<screenshot caption='Missing'/>", "<requirement xmlns:x='urn:example'>Mac</requirement>",
                "<minimumAge>7</minimumAge><minimumAge>8</minimumAge>", "<icon src='a.png'/><icon src='b.png'/>",
                "<screenshot src='a.jpg' caption='A'/><screenshot src='A.jpg' caption='B'/>",
                "<requirement>Good</requirement><?test bad?>",
            ] {
                #expect(throws: CartridgeError.self) { try listing(bad, kind: kind) }
            }
        }
    }

    @Test func pathsTextAndAgeStayBounded() throws {
        for path in [
            "", "../a.png", "/a.png", "a//b.png", ".hidden/a.png", "a%2Fb.png", "a.png?b", "https://a/b.png",
            "a\\b.png", "data:image/png", "a.svg", "a.html", "a.gif", "a\u{202e}b.png",
        ] {
            #expect(throws: CartridgeError.self) { try listing("<icon src='\(path)'/>") }
            #expect(throws: CartridgeError.self) { try listing("<screenshot src='\(path)' caption='Test'/>") }
        }
        for age in ["", "-1", "+3", "00", "07", "100", " 7", "7.0", "７"] {
            #expect(throws: CartridgeError.self) { try listing("<minimumAge>\(age)</minimumAge>") }
        }
        for age in [0, 99] {
            #expect(try listing("<minimumAge>\(age)</minimumAge>")?.minimumAge == age)
        }
        for bad in ["", " ", "a&#10;b", "a&#x202E;b", String(repeating: "x", count: 161)] {
            #expect(throws: CartridgeError.self) { try listing("<screenshot src='a.png' caption='\(bad)'/>") }
            #expect(throws: CartridgeError.self) { try listing("<requirement>\(bad)</requirement>") }
            #expect(throws: CartridgeError.self) { try listing("<detail name='\(bad)'>Test</detail>") }
        }
        let oversized = "A" + String(repeating: "\u{301}", count: 321)
        #expect(throws: CartridgeError.self) { try listing("<requirement>\(oversized)</requirement>") }
        for format in [
            "<screenshot src='aN.png' caption='Test'/>", "<requirement>Test N</requirement>",
            "<detail name='Item N'>Text</detail>",
        ] {
            let eight = (1...8).map { format.replacingOccurrences(of: "N", with: String($0)) }.joined()
            #expect(try listing(eight) != nil)
            #expect(throws: CartridgeError.self) { try listing(eight + format) }
        }
    }
}
