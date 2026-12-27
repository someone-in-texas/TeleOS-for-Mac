import AppKit
import CartridgeKit

@MainActor
extension Console {
    var showingTypes: Bool {
        switch panel {
        case .settings: return settingsCategory == .controllers && !settingsRail
        case .controllerTypes: return true
        default: return false
        }
    }

    var importType: Choice {
        Choice(
            "square.and.arrow.down", "Import Controller…",
            detail: inSettings ? (allowsDesktop && !usingPad
                ? "Add a mapping from your Mac or GitHub."
                : "Use a keyboard or mouse in a window.") : nil,
            id: "importController",
            enabled: allowsDesktop, desktopOnly: true
        ) { self.chooseController() }
    }

    var controllerTypeChoices: [Choice] {
        var entries = hub.catalog.profiles.map { profile in
            let driver: String
            switch profile.driver {
            case .gameController: driver = "macOS Game Controller"
            case .hid: driver = "\(profile.device?.transport ?? "") HID"
            case .switchPro, .horipad: driver = "Bluetooth"
            }
            return Choice(
                profile.bundled ? "gamecontroller.fill" : "gamecontroller", profile.name,
                detail: "\(driver)  ·  v\(profile.version)", value: profile.bundled ? "Built in" : "Personal",
                id: profile.id
            ) { self.present(.profile(profile.id)) }
        }
        entries.append(importType)
        entries.append(
            Choice("arrow.clockwise", "Refresh Controller Types", id: "refreshTypes") {
                self.hub.refreshProfiles()
                self.row = self.choices.firstIndex(where: { $0.id == "refreshTypes" }) ?? 0
                self.audio.play(.select)
            })
        entries.append(
            Choice("folder", "Open MyControllers", enabled: allowsDesktop, desktopOnly: true) {
                guard self.allowsDesktop else { return }
                let folder = self.hub.catalog.personal
                do {
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(folder)
                } catch { self.present(.controllerProblem(error.localizedDescription)) }
            })
        if !hub.catalog.issues.isEmpty {
            entries.insert(
                Choice(
                    "exclamationmark.triangle", "Review Skipped Profiles",
                    value: "\(hub.catalog.issues.count)"
                ) {
                    self.present(.controllerProblem(self.hub.catalog.issues.prefix(4).joined(separator: "\n")))
                }, at: 0)
        }
        return entries
    }

    func chooseController() {
        guard showingTypes else { return }
        chooseSource(.controller) { [weak self] in self?.chooseLocalController() }
    }

    private func chooseLocalController() {
        guard atHome, allowsDesktop, !usingPad, showingTypes, let window = host?.window,
            window.attachedSheet == nil
        else { return }
        let picker = NSOpenPanel()
        picker.title = "Import Controller"
        picker.prompt = "Import"
        picker.message = "Choose Controller.xml or its folder. Only the mapping is copied to MyControllers."
        picker.allowedContentTypes = [.xml]
        picker.canChooseDirectories = true
        picker.canChooseFiles = true
        picker.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let selection = picker.url else { return }
            self?.importController(selection)
        }
    }

    func importController(_ selection: URL) {
        // Recheck on completion. A picker opened before a transition must
        // never install a package into a now full-screen console.
        guard atHome, allowsDesktop, !usingPad, showingTypes else { return }
        do {
            let profile = try hub.catalog.install(selection)
            hub.refreshProfiles()
            guard hub.catalog.profiles.contains(profile) else {
                throw CartridgeError("Couldn’t reload the profile. Check MyControllers.")
            }
            present(.controllerTypes)
            row = choices.firstIndex(where: { $0.id == profile.id }) ?? 0
        } catch {
            hub.refreshProfiles()
            present(.controllerProblem(error.localizedDescription))
        }
    }
}
