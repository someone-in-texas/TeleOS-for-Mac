import Foundation
@preconcurrency import IOBluetooth

/// The GameController framework owns pairing and automatic reconnect. Only
/// enumerate Classic Bluetooth records in Controllers or on confirmed shutdown.
/// A device chosen here is retained in memory only. Never remove a pairing.
@MainActor
final class PairedControllers: ObservableObject {
    struct Pad: Identifiable {
        let id = UUID()
        let device: IOBluetoothDevice
        let name: String
        let connected: Bool
    }
    @Published private(set) var pads: [Pad] = []
    @Published private(set) var busy = false
    @Published private(set) var message = ""

    private nonisolated static func isPad(_ device: IOBluetoothDevice) -> Bool {
        // Peripheral class, minor joystick or gamepad. Exclude accessories
        // that advertise a keyboard, mouse or unrelated HID service.
        let code = device.classOfDevice & 0x1ffc
        return device.isPaired() && (code == 0x0504 || code == 0x0508)
    }

    /// Limit the shutdown fallback to connected gamepads matching controllers
    /// known to the console. Never unpair devices or change the Mac's radio.
    func disconnectForShutdown(named names: Set<String>) {
        guard !names.isEmpty else { return }
        let matches = Set(names.map { $0.lowercased() })
        DispatchQueue.global(qos: .userInitiated).async {
            for pad in IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? [] {
                guard Self.isPad(pad), pad.isConnected(), let name = pad.name,
                    matches.contains(name.lowercased())
                else { continue }
                // closeConnection is synchronous. One slow device must not
                // prevent the others from receiving their own request.
                DispatchQueue.global(qos: .userInitiated).async {
                    if pad.isConnected() { _ = pad.closeConnection() }
                }
            }
        }
    }

    func refresh() {
        guard !busy else { return }
        pads = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? [])
            .filter(Self.isPad)
            .map { Pad(device: $0, name: $0.name ?? "Game controller", connected: $0.isConnected()) }
        message =
            pads.isEmpty
            ? "No Classic Bluetooth gamepads found. For other devices use Bluetooth Settings."
            : "Select a paired controller to connect or disconnect it. Pairing is preserved."
    }

    func toggle(_ pad: Pad) {
        let device = pad.device
        guard !busy, pads.contains(where: { $0.id == pad.id }), Self.isPad(device),
            device.isConnected() == pad.connected
        else {
            refresh()
            return
        }
        busy = true
        let disconnect = pad.connected
        message = disconnect ? "Disconnecting…" : "Connecting… Wake the controller with a button."
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = disconnect ? device.closeConnection() : device.openConnection()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                guard let self else { return }
                self.busy = false
                self.refresh()
                if result != kIOReturnSuccess || device.isConnected() == disconnect {
                    self.message = "Connection unchanged. Wake the pad or use Bluetooth Settings."
                } else {
                    self.message =
                        disconnect ? "Disconnected. Press a button to wake it." : "Bluetooth link connected."
                }
            }
        }
    }
}
