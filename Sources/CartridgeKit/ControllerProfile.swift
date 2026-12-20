import Foundation

/// A controller package is data. Only TeleOS's two verified protocols can
/// send output reports. Personal packages map inputs without loading code.
public struct ControllerProfile: Identifiable, Equatable, Sendable {
    public enum Driver: String, Sendable {
        case gameController = "gamecontroller"
        case hid, horipad
        case switchPro = "switch-pro"

        public var model: SwitchPad? {
            switch self {
            case .switchPro: return .proController
            case .horipad: return .horipad
            default: return nil
            }
        }
    }

    public struct Device: Equatable, Sendable {
        public let vendorID: Int
        public let productID: Int
        public let product: String
        public let transport: String
        public let usage: Int

        // An IOHID endpoint can conform to both gamepad and joystick.
        // Usage alone cannot distinguish two profiles for the same pad.
        func matchesHardware(_ other: Device) -> Bool {
            vendorID == other.vendorID && productID == other.productID && product == other.product
                && transport == other.transport
        }

        init(_ node: XMLElement) throws {
            try node.check(["vendorID", "productID", "product", "transport", "usage"])
            vendorID = try node.number("vendorID", in: 1...65535)
            productID = try node.number("productID", in: 0...65535)
            product = try node.field("product")
            transport = try node.field("transport")
            guard ["USB", "Bluetooth", "Bluetooth Low Energy"].contains(transport) else {
                throw CartridgeError("Choose USB, Bluetooth or Bluetooth Low Energy.")
            }
            switch try node.field("usage") {
            case "gamepad": usage = 5
            case "joystick": usage = 4
            default: throw CartridgeError("Use a gamepad or joystick interface.")
            }
        }
    }

    enum Match: Hashable, Sendable {
        case vendor(String)
        case category(String)
    }

    static let buttons = [
        "south", "east", "west", "north", "leftShoulder", "rightShoulder", "leftTrigger", "rightTrigger",
        "view", "menu", "leftStick", "rightStick", "up", "down", "left", "right",
    ]
    static let axes = ["leftX", "leftY", "rightX", "rightY"]

    public let id: String
    public let name: String
    public let version: String
    public let minimumTeleOSVersion: String?
    public let updatePolicy: UpdatePolicy?
    public let shopListing: PackageListing?
    public let repository: GitHubSource?
    public let driver: Driver
    public let switchLayout: Bool
    public let device: Device?
    public let report: ControllerReport?
    public let bundled: Bool
    let matches: Set<Match>
    private let mapping: Mapping?

    public var gamepadID: String {
        if let model = driver.model { return model.gamepadID }
        if let device {
            return String(format: "%04x-%04x-", device.vendorID, device.productID) + name
        }
        return name
    }

    public func map(_ input: PadState) -> PadState {
        mapping?.apply(input) ?? input
    }

    private struct Mapping: Equatable, Sendable {
        let buttons: [Int?]
        let axes: [Int]
        let signs: [Float]

        init(_ node: XMLElement) throws {
            let keys = ControllerProfile.buttons + ["capture"]
            let swaps = try node.single("buttons")
            try swaps?.check(keys)
            buttons = try keys.map { key in
                let value = try swaps?.field(key, fallback: key) ?? key
                if value == "none" { return nil }
                guard let source = keys.firstIndex(of: value), key == "capture" || value != "capture" else {
                    throw CartridgeError("Invalid source for \(key). Capture is reserved for TeleOS.")
                }
                return source
            }
            guard Set(buttons.compactMap { $0 }).count == buttons.compactMap({ $0 }).count else {
                throw CartridgeError("A button is used twice. Swap it or set the old assignment to none.")
            }
            let names = ControllerProfile.axes
            let sticks = try node.single("axes")
            try sticks?.check(names)
            let labels = try names.map { try sticks?.field($0, fallback: $0) ?? $0 }
            signs = labels.map { $0.hasPrefix("-") ? -1 : 1 }
            axes = try labels.map { name in
                let key = name.hasPrefix("-") ? String(name.dropFirst()) : name
                guard let index = names.firstIndex(of: key) else { throw CartridgeError("Unknown axis \(name).") }
                return index
            }
            guard Set(axes).count == 4 else { throw CartridgeError("Use each stick axis once.") }
        }

        func apply(_ input: PadState) -> PadState {
            let sources = input.buttons + [input.capture ? 1 : 0]
            let mapped = buttons.map { key in key.map { sources[$0] } ?? 0 }
            return PadState(
                buttons: Array(mapped.prefix(16)), axes: axes.indices.map { input.axes[axes[$0]] * signs[$0] },
                home: input.home, capture: mapped[16] > 0.5)
        }
    }

    /// Parse a personal package. Built-in driver privileges are assigned
    /// exclusively by the bundled-directory scan in ControllerCatalog.
    public init(at selection: URL) throws {
        try self.init(data: Self.read(selection), bundled: false)
    }

    static func read(_ selection: URL) throws -> Data {
        guard selection.isFileURL else { throw CartridgeError("Choose a local controller folder.") }
        let meta = try selection.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard meta.isSymbolicLink != true else { throw CartridgeError("Choose the controller folder directly.") }
        let file = meta.isDirectory == true ? selection.appendingPathComponent("Controller.xml") : selection
        let info = try file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard file.lastPathComponent == "Controller.xml", info.isRegularFile == true, info.isSymbolicLink != true,
            let size = info.fileSize, (1...65536).contains(size)
        else { throw CartridgeError("Choose Controller.xml (up to 64 KiB) or its folder.") }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        return try handle.read(upToCount: 65537) ?? Data()
    }

    static func validIdentifier(_ id: String, bundled: Bool = false) -> Bool {
        id.count <= 96 && (bundled || !id.hasPrefix("teleos."))
            && id.range(of: #"^[a-z][a-z0-9-]*(\.[a-z][a-z0-9-]*)+$"#, options: .regularExpression) != nil
    }

    init(data: Data, bundled: Bool) throws {
        guard data.count <= 65536, let xml = String(data: data, encoding: .utf8),
            !xml.contains("\0"), !xml.contains("<!DOCTYPE"), !xml.contains("<!ENTITY")
        else { throw CartridgeError("Use UTF-8 XML up to 64 KiB without a DTD or entities.") }
        let document = try XMLDocument(xmlString: xml, options: [.nodeLoadExternalEntitiesNever])
        guard let root = document.rootElement(), root.name == "controller", try root.field("schema") == "1"
        else { throw CartridgeError("Expected a schema 1 controller.") }
        self.bundled = bundled
        name = try root.field("name", limit: 64)
        guard !name.hasPrefix("."), name.utf8.count <= 240,
            name.rangeOfCharacter(from: CharacterSet(charactersIn: "/\\:")) == nil
        else {
            throw CartridgeError("Choose a controller name that can also be used as a folder name.")
        }
        version = try root.field("version", limit: 24)
        minimumTeleOSVersion = try root.minimumTeleOSRequirement()
        guard root.elements(forName: "updatePolicy").isEmpty else {
            throw CartridgeError("Use the updatePolicy attribute on <controller>.")
        }
        updatePolicy = try root.attribute(forName: "updatePolicy").map { _ in
            try UpdatePolicy(declaration: root.field("updatePolicy"))
        }
        try updatePolicy?.validate(version: version)
        repository = try root.repositorySource()
        shopListing = try PackageListing(package: root)
        id = try root.field("id", limit: 96)
        guard Self.validIdentifier(id, bundled: bundled)
        else { throw CartridgeError("Use a stable ID like studio.pad. The teleos prefix is reserved.") }
        guard let driver = Driver(rawValue: try root.field("driver")), bundled || driver.model == nil else {
            throw CartridgeError("Personal controllers can use gamecontroller or hid.")
        }
        self.driver = driver
        let layout = try root.field("layout")
        guard layout == "standard" || layout == "switch" else { throw CartridgeError("Unknown button layout.") }
        switchLayout = layout == "switch"
        let allowed =
            driver == .gameController
            ? ["match", "buttons", "axes"]
            : driver == .hid ? ["device", "match", "report"] : ["device", "match"]
        try root.check(
            ["schema", "id", "name", "version", "updatePolicy", "driver", "layout"],
            children: allowed + ["repository", "shopListing", "minimumTeleOSVersion"])

        var rules = Set<Match>()
        for element in root.elements(forName: "match") {
            try element.check(["vendor", "category"])
            guard element.attributes?.count == 1 else {
                throw CartridgeError("Use one vendor or category per match.")
            }
            let rule: Match =
                element.attribute(forName: "vendor") == nil
                ? .category(try element.field("category")) : .vendor(try element.field("vendor"))
            guard rules.insert(rule).inserted else { throw CartridgeError("Repeated controller match.") }
        }
        matches = rules
        if driver == .gameController {
            guard !matches.isEmpty else { throw CartridgeError("Provide the vendor or product category.") }
            mapping = try Mapping(root)
            device = nil
            report = nil
        } else {
            guard let d = try root.single("device") else { throw CartridgeError("Missing HID device identity.") }
            let hardware = try Device(d)
            device = hardware
            mapping = nil
            if let model = driver.model {
                guard hardware.vendorID == model.vendor, hardware.productID == model.product,
                    hardware.product == model.name, hardware.usage == 5, hardware.transport == "Bluetooth",
                    switchLayout, id == "teleos." + driver.rawValue, matches.contains(.vendor(model.name))
                else { throw CartridgeError("This driver requires its verified Bluetooth device.") }
                report = nil
            } else {
                guard let node = try root.single("report") else { throw CartridgeError("Missing input report.") }
                report = try ControllerReport(node)
            }
        }
    }
}

extension XMLElement {
    func check(_ attributes: [String], children: [String] = []) throws {
        for field in self.attributes ?? [] where !attributes.contains(field.name ?? "") {
            throw CartridgeError("Unknown attribute \(field.name ?? "") on <\(name ?? "")>.")
        }
        for node in self.children ?? [] {
            if node.kind == .comment { continue }
            if node.kind == .text
                && (node.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            {
                continue
            }
            guard node.kind == .element && children.contains(node.name ?? "") else {
                throw CartridgeError("Unexpected content inside <\(name ?? "")>.")
            }
        }
    }

    func single(_ tag: String) throws -> XMLElement? {
        let found = elements(forName: tag)
        guard found.count < 2 else { throw CartridgeError("Duplicate <\(tag)>.") }
        return found.first
    }

    func field(_ key: String, fallback: String? = nil, limit: Int = 120) throws -> String {
        let value =
            attribute(forName: key)?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? fallback
        guard let value, !value.isEmpty, value.count <= limit,
            value.rangeOfCharacter(from: .controlCharacters) == nil
        else {
            throw CartridgeError("Check \(key) on <\(name ?? "")>.")
        }
        return value
    }

    func number(_ key: String, in range: ClosedRange<Int>, fallback: Int? = nil) throws -> Int {
        let text = try field(key, fallback: fallback.map(String.init))
        let value = text.lowercased().hasPrefix("0x") ? Int(text.dropFirst(2), radix: 16) : Int(text)
        guard let value, range.contains(value) else { throw CartridgeError("Invalid \(key) on <\(name ?? "")>.") }
        return value
    }
}
