import AppKit

/// The notch, edge glow and desktop widget. They are a small app of their own (../Halo) packed inside this one, so a crash
/// in one leaves the other running. Driftlight starts it; it quits by itself when Driftlight ends.
enum NotchApp {
    static let id = "dev.halo.notch"
    static let parts = ["notch", "glow", "widgets", "stats"]
    static var url: URL? {  // nil in a bare build, which keeps the checks away from the user's own notch
        let u = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/Halo.app")
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    static func isOn(_ part: String) -> Bool {
        CFPreferencesAppSynchronize(id as CFString)
        return CFPreferencesCopyAppValue(part as CFString, id as CFString) as? Bool ?? true
    }

    static func value(_ key: String) -> Any? { CFPreferencesAppSynchronize(id as CFString); return CFPreferencesCopyAppValue(key as CFString, id as CFString) }
    /// Buttons whose work the notch app does: "mood rain", "restore", "elearn".
    static func tell(_ what: String) { DistributedNotificationCenter.default().postNotificationName(Notification.Name("dev.halo.do"), object: what, userInfo: nil, deliverImmediately: true) }

    static func set(_ part: String, _ on: Bool) { set(part, on as CFBoolean) }
    static func set(_ key: String, _ value: CFPropertyList?) {
        guard url != nil else { return }
        CFPreferencesSetAppValue(key as CFString, value, id as CFString)
        CFPreferencesAppSynchronize(id as CFString)
        DistributedNotificationCenter.default().postNotificationName(Notification.Name("dev.halo.settings"), object: nil, userInfo: nil, deliverImmediately: true)
        sync()
    }

    /// Runs the packed copy while any part is on, and only that copy.
    static func sync() {
        guard let url else { return }
        let wanted = parts.contains(where: isOn), running = NSRunningApplication.runningApplications(withBundleIdentifier: id)
        let ours = running.filter { $0.bundleURL?.standardizedFileURL == url.standardizedFileURL }
        running.filter { r in !wanted || !ours.contains(r) }.forEach { $0.terminate() }
        if wanted, ours.isEmpty { open(after: running.isEmpty ? 0 : 1.5) }
    }

    private static func open(after seconds: Double) {
        guard let url else { return }
        let c = NSWorkspace.OpenConfiguration()
        c.activates = false; c.addsToRecentItems = false; c.allowsRunningApplicationSubstitution = false
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            NSWorkspace.shared.openApplication(at: url, configuration: c) { _, error in if let error { NSLog("Driftlight: notch did not start: %@", "\(error)") } }
        }
    }
}
