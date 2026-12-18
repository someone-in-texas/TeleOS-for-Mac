// swift-tools-version: 5.10
import Foundation
import PackageDescription

// Some standalone Command Line Tools builds lose Swift Testing's macro
// search path on an incremental build. Apply the workaround to tests only.
let env = ProcessInfo.processInfo.environment
let developer = env["DEVELOPER_DIR"] ?? "/Library/Developer/CommandLineTools"
let testingMacros = developer + "/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib"
let useStandaloneMacros =
    !(env["SDKROOT"] ?? "").contains("Xcode.app")
    && FileManager.default.isReadableFile(atPath: testingMacros)
let testSettings: [SwiftSetting] =
    useStandaloneMacros ? [.unsafeFlags(["-load-plugin-library", testingMacros])] : []

let package = Package(
    name: "TeleOS",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "TeleOS", targets: ["TeleOS"])],
    targets: [
        .target(name: "CartridgeKit"),
        .executableTarget(name: "TeleOS", dependencies: ["CartridgeKit"]),
        .testTarget(name: "CartridgeKitTests", dependencies: ["CartridgeKit"], swiftSettings: testSettings),
    ]
)
