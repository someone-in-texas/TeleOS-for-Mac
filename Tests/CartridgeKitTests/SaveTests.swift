import Foundation
import Testing

@testable import CartridgeKit

struct SaveTests {
    typealias Object = SaveVault.Object
    private let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Saves/fixtures")

    private func sample(_ name: String) throws -> String {
        try String(contentsOf: path.appendingPathComponent(name + ".json"), encoding: .utf8)
    }

    @Test func bundledPilotsUseVersionedUpdates() throws {
        let manifest = path.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Cartridges/CometRun/cartridge.xml")
        let game = try Cartridge(at: manifest)
        #expect(game.id == "teleos.comet-run")
        #expect(game.updatePolicy == .version)
        let version = try #require(game.version)
        let lastLegacy = try PackageVersion("4.0.1")
        #expect(try PackageVersion(version) > lastLegacy)
        #expect(game.portableSaves?.slots == 6)
        #expect(game.portableSaves?.model == "independent")
    }

    @Test func guideExamples() throws {
        let guide = path.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("docs/SAVE-AUTHORING.md")
        let markdown = try String(contentsOf: guide, encoding: .utf8)
        func examples(_ kind: String) -> [String] {
            markdown.components(separatedBy: "```" + kind + "\n").dropFirst().map {
                $0.components(separatedBy: "\n```")[0]
            }
        }
        let declarations = examples("xml"), validators = examples("json")
        try #require(declarations.count == 2 && validators.count == 2)
        for (i, model) in ["independent", "shared"].enumerated() {
            let element = try XMLElement(xmlString: declarations[i])
            let contract = try SaveDeclaration(node: element) { _ in Data(validators[i].utf8) }
            #expect(contract.slots == 1 && contract.schema == 1 && contract.model == model)
        }
    }

    @Test func durableBoundedService() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = "example.single"
        let c: Object = ["api":1, "slots":1, "id":id, "schema":1, "model":"independent",
                         "title":"One", "version":"1", "source":"fixture", "rules":try sample("one-v1")]
        let session = UUID().uuidString.lowercased()
        func message(_ vault: SaveVault, _ body: Object, confirmed: Bool = false) throws -> Object {
            let data = try JSONSerialization.data(withJSONObject: ["session":session, "request":body] as Object)
            return try vault.object(["op":"message", "session":session, "confirmed":confirmed,
                                     "text":String(decoding: data, as: UTF8.self)])
        }
        func start(_ store: SaveVault) throws {
            try store.call(["op":"begin", "id":id, "session":session, "c":c])
            _ = try message(store, ["method":"inventory","values":[]])
            _ = try message(store, ["method":"adopt","values":[]])
        }
        func descriptor(_ store: SaveVault) throws -> Object {
            let rows = try message(store, ["method":"list"])["value"] as? [Object]
            return try #require(rows?.first)
        }
        let token: String
        do {
            let vault = try SaveVault(at: dir)
            #expect(throws: SaveError.self) { _ = try SaveVault(at: dir) }
            try start(vault)
            let row = try descriptor(vault)
            #expect(row["status"] as? String == "empty")
            let write: Object = ["method":"write","slot":1,"token":try #require(row["token"]),
                                 "label":"One","payload":["score":42]]
            _ = try message(vault, write)
            let active = try descriptor(vault)
            token = try #require(active["token"] as? String)
            #expect(throws: SaveError.self) { _ = try message(vault, write) }
            try vault.call(["op":"freeze","session":session])
            #expect(throws: SaveError.self) { _ = try descriptor(vault) }
            try vault.call(["op":"checkpoint","session":session])
            try vault.call(["op":"end","session":session])
        }
        let reopened = try SaveVault(at: dir)
        try start(reopened)
        let active = try descriptor(reopened)
        #expect(active["token"] as? String == token)
        let erase: Object = ["method":"erase","slot":1,"token":token]
        let dialog = try message(reopened, erase)
        #expect(dialog["ask"] as? String == "erase")
        #expect(try descriptor(reopened)["token"] as? String == token)
        _ = try message(reopened, erase, confirmed:true)
        let snapshot = try reopened.object(["op":"snapshot","id":id])
        #expect((snapshot["history"] as? [Object])?.count == 1)
        #expect(try descriptor(reopened)["status"] as? String == "empty")
    }

    @Test func profileIdentityIsCheckedOnEveryRequest() throws {
        let fm = FileManager.default
        let scope = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: scope) }
        let root = scope.appendingPathComponent("book")
        let list: Object = ["op":"games"]
        do {
            let vault = try SaveVault(at: root)
            #expect(try vault.call(list) as? [String] == [])
            let link = scope.appendingPathComponent("duplicate")
            try fm.linkItem(at: root.appendingPathComponent("progress.sqlite"), to: link)
            #expect(throws: SaveError.self) { try vault.call(list) }
            try fm.removeItem(at: link)
            // Never reuse a session after the ownership check failed.
            #expect(throws: SaveError.self) { try vault.call(list) }
        }
        let vault = try SaveVault(at: root)
        #expect(try vault.call(list) as? [String] == [])
        let moved = scope.appendingPathComponent("moved")
        try fm.moveItem(at: root, to: moved)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        #expect(throws: SaveError.self) { try vault.call(list) }
        #expect(try fm.contentsOfDirectory(atPath: root.path).isEmpty)
    }

    @Test func manifestAndShopAssets() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        defer { try? fm.removeItem(at: root) }
        let site = root.appendingPathComponent("site")
        let file = root.appendingPathComponent("cartridge.xml")
        let asset = site.appendingPathComponent("pilot.json")
        try fm.createDirectory(at: site, withIntermediateDirectories: true)
        try Data("Hello".utf8).write(to: site.appendingPathComponent("index.html"))
        let node = #"<portableSaves api="1" model="independent" slots="6" schema="1" validator="pilot.json"/>"#
        func check(_ declaration: String, shop: Bool) throws -> Cartridge {
            let xml = """
                <cartridge schema="1" id="teleos.comet-run">
                  <title>Test</title><runtime type="web" root="site"/>\(declaration)
                </cartridge>
                """
            let bytes = Data(xml.utf8)
            try bytes.write(to: file)
            if shop { return try Cartridge(snapshot: bytes, in: ShopResources(root: root)) }
            return try Cartridge(at: file)
        }
        for shop in [false,true] {
            try Data(sample("pilot-v1").utf8).write(to: asset)
            #expect(try check(node, shop: shop).portableSaves?.slots == 6)
            for bad in [node+node, node.replacingOccurrences(of:"independent", with:"shared"),
                        node.replacingOccurrences(of:"pilot.json", with:"../cartridge.xml")] {
                #expect(throws: Error.self) { _ = try check(bad, shop:shop) }
            }
            try Data(#"{"type":"object","properties":{},"additionalProperties":false,"ty\u0070e":"object"}"#.utf8)
                .write(to: asset)
            #expect(throws: Error.self) { _ = try check(node, shop:shop) }
            try fm.removeItem(at: asset)
            #expect(throws: Error.self) { _ = try check(node, shop:shop) }
        }
    }
}

extension SaveTests {
    @Test func boundedTransfersAndPublication() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let directory = try SaveDirectory(root)
        let original = Data("sentinel".utf8)
        try directory.publish("existing.teleos-save", bytes:original)
        #expect(throws: Error.self) { try directory.publish("existing.teleos-save",bytes:Data("new".utf8)) }
        #expect(try directory.read("existing.teleos-save",limit:8) == original)
        let stage = try SaveBatch()
        let file = try sample("ivy-01")
        try stage.append(0,Data(file.utf8))
        let target = try stage.publish(to:root,index:nil)
        let read = try SaveBatch()
        try read.load(target,kind:.single)
        #expect(try read.member(0) == file)
        try original.write(to:target,options:.atomic)
        #expect(throws: Error.self) { try read.verifySource() }
        #expect(try read.member(0) == file)
        let link = root.appendingPathComponent("bad.teleos-save")
        try fm.createSymbolicLink(at:link, withDestinationURL:target)
        #expect(throws: Error.self) { try SaveBatch().load(link,kind:.single) }
        let set = try stage.publish(to:root,index:"{}")
        let index = set.appendingPathComponent("index.json")
        let other = try SaveBatch()
        try other.load(index,kind:.backup)
        #expect(other.count == 1)
        try fm.createSymbolicLink(at:set.appendingPathComponent("000002.teleos-save"), withDestinationURL:target)
        #expect(throws: Error.self) { try SaveBatch().load(index,kind:.backup) }
        #expect(throws: Error.self) { try other.verifySource() }
    }
}
