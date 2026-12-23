import CoreAudio
import Foundation
import IOKit.hid

/// One battery to show. AirPods give up to three: left, right and case.
struct Gadget: Equatable, Identifiable {
    var name: String, part: String, symbol: String, percent: Int
    var id: String { name + "|" + part }
}

/// Batteries of connected Bluetooth devices, read from `system_profiler` (no permission needed, about 0.2 s).
@MainActor
enum Devices {
    private static var timer: Timer?
    private static var reading: Task<Void, Never>?
    private static var port: IONotificationPortRef?

    /// Read now, when a device comes or goes, and every 5 minutes because levels change without any event.
    static func start() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: 300, repeats: true) { _ in MainActor.assumeIsolated { read() } }
        t.tolerance = 60
        RunLoop.main.add(t, forMode: .common)
        timer = t
        if port == nil { watch() }
        read()
    }

    static func stop() { timer?.invalidate(); timer = nil; reading?.cancel() }

    /// `delays`: a device that just connected needs a few seconds before it tells its level.
    private static func read(after delays: [Double] = [0]) {
        guard timer != nil else { return }
        reading?.cancel()
        reading = Task {
            for d in delays {
                try? await Task.sleep(for: .seconds(d))
                guard !Task.isCancelled else { return }
                let new = await profile()
                guard !Task.isCancelled else { return }
                if let new, new != Store.shared.gadgets { Store.shared.gadgets = new }
            }
        }
    }

    private static func watch() {
        var devices = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &devices, .main) { _, _ in MainActor.assumeIsolated { read(after: [2, 8, 20]) } }
        let p = IONotificationPortCreate(kIOMainPortDefault)
        port = p
        IONotificationPortSetDispatchQueue(p, .main)
        for event in [kIOFirstMatchNotification, kIOTerminatedNotification] {  // keyboards, mice, trackpads, gamepads
            var found: io_iterator_t = 0
            IOServiceAddMatchingNotification(p, event, IOServiceMatching(kIOHIDDeviceKey), { _, found in
                Devices.drain(found)
                MainActor.assumeIsolated { Devices.read(after: [2, 8, 20]) }
            }, nil, &found)
            drain(found)  // macOS sends nothing more until the first list is emptied
        }
    }

    nonisolated private static func drain(_ found: io_iterator_t) {
        while case let s = IOIteratorNext(found), s != 0 { IOObjectRelease(s) }
    }

    nonisolated private static func profile() async -> [Gadget]? {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .utility).async {
                let p = Process(), out = Pipe()
                p.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
                p.arguments = ["SPBluetoothDataType", "-json"]; p.standardOutput = out; p.standardError = FileHandle.nullDevice
                guard (try? p.run()) != nil else { return done.resume(returning: nil) }
                let data = out.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                done.resume(returning: parse(data))
            }
        }
    }

    /// nil = not readable (keep what is shown), [] = nothing connected reports a battery.
    nonisolated static func parse(_ json: Data) -> [Gadget]? {
        guard let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let sections = root["SPBluetoothDataType"] as? [[String: Any]] else { return nil }
        let connected = sections.flatMap { $0["device_connected"] as? [[String: Any]] ?? [] }
        return connected.flatMap { entry in
            entry.sorted { $0.key < $1.key }.flatMap { name, value -> [Gadget] in
                guard let info = value as? [String: Any] else { return [] }
                let kind = info["device_minorType"] as? String ?? ""
                let parts = [("Left", "left", "airpod.left"), ("Right", "right", "airpod.right"), ("Case", "case", "airpods.chargingcase.fill"), ("Main", "", symbol(kind, name: name))]
                return parts.compactMap { key, part, symbol in
                    guard let text = info["device_batteryLevel" + key] as? String,
                          let percent = Int(text.trimmingCharacters(in: CharacterSet(charactersIn: "% "))), (0...100).contains(percent) else { return nil }
                    return Gadget(name: name, part: part, symbol: symbol, percent: percent)
                }
            }
        }
    }

    nonisolated static func symbol(_ kind: String, name: String) -> String {
        let k = (kind + " " + name).lowercased()
        for (word, symbol) in [("airpods max", "airpods.max"), ("airpods", "airpods"), ("keyboard", "keyboard.fill"), ("trackpad", "rectangle.and.hand.point.up.left.fill"), ("mouse", "computermouse.fill"),
                               ("gamepad", "gamecontroller.fill"), ("controller", "gamecontroller.fill"), ("speaker", "hifispeaker.fill"), ("head", "headphones"), ("phone", "iphone")] where k.contains(word) { return symbol }
        return "dot.radiowaves.left.and.right"
    }
}
