import AppKit
import CartridgeKit

@MainActor
enum ApplicationRestart {
    /// Launch Services can report a process while AppKit is still starting.
    /// Leave the current process alive until the replacement is actually ready.
    @discardableResult
    static func launch(_ swap: SystemReplacement, using config: NSWorkspace.OpenConfiguration) async throws
        -> NSRunningApplication
    {
        func restore() throws -> Never {
            try swap.restore()
            throw CartridgeError(
                "The new app couldn’t start. Your previous app was restored. You can rebuild from the updated checkout."
            )
        }
        config.createsNewApplicationInstance = true
        config.addsToRecentItems = false
        let running: NSRunningApplication
        do {
            running = try await NSWorkspace.shared.openApplication(at: swap.application, configuration: config)
        } catch { try restore() }
        let deadline = ContinuousClock.now.advanced(by: .seconds(20))
        while ContinuousClock.now < deadline {
            guard running.processIdentifier > 0,
                running.processIdentifier != ProcessInfo.processInfo.processIdentifier,
                !running.isTerminated
            else { try restore() }
            if running.isFinishedLaunching,
                running.bundleIdentifier == PackageKind.systemID,
                running.bundleURL?.standardizedFileURL.path == swap.application.standardizedFileURL.path
            {
                return running
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        // A slow launch may still own the bundle. Do not replace a live app
        // under its feet, or close another copy the user had running.
        guard !running.isTerminated else { try restore() }
        throw CartridgeError(
            "The new TeleOS was installed but hasn’t finished opening. Your previous app is in the recovery folder. Check the open windows before restarting manually."
        )
    }
}
