import AppKit
import SwiftUI

/// Vorssaint's tools (volume mixer, window layouts, scrolling, shelf, cleaner and the rest), built from its public source in
/// Tools and packed inside this app. Two copies would undo each other (both turn the scroll direction around), so it only
/// runs while the original Vorssaint does not. It quits by itself when Driftlight or the original says so.
enum ToolsApp {
    static let id = "dev.driftlight.tools", original = "com.vorssaint.utils"
    static var url: URL? {  // nil in a bare build, which keeps the checks away from the user's own tools
        let u = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/Driftlight Tools.app")
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }
    static var isOn: Bool { UserDefaults.standard.object(forKey: "tools") as? Bool ?? true }
    static func running(_ id: String) -> [NSRunningApplication] {
        let all = NSRunningApplication.runningApplications(withBundleIdentifier: id).filter { !$0.isTerminated }
        return id == Self.id && url != nil ? all.filter { isOurs($0.bundleURL, ours: url) } : all
    }
    static func isOurs(_ copy: URL?, ours: URL?) -> Bool { copy != nil && copy?.standardizedFileURL.path == ours?.standardizedFileURL.path }
    /// Copies from a build folder have the same identifier. macOS may open one, and it would neither follow nor end with this app.
    private static var strays: [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: id).filter { !$0.isTerminated && !isOurs($0.bundleURL, ours: url) }
    }

    enum State: Equatable { case missing, off, waiting, running, stopped }  // waiting = the original Vorssaint is open
    static var state: State { state(packed: url != nil, on: isOn, running: !running(id).isEmpty, original: !running(original).isEmpty) }
    static func state(packed: Bool, on: Bool, running: Bool, original: Bool) -> State {
        !packed ? .missing : !on ? .off : original ? .waiting : running ? .running : .stopped
    }

    static func set(_ on: Bool) { UserDefaults.standard.set(on, forKey: "tools"); sync() }

    static func sync(tries: Int = 10) {
        guard let url else { return }
        let others = strays
        if !others.isEmpty, tries > 0 {  // two would fight over the mouse and the keys, so ours starts once they are gone
            others.forEach { $0.terminate() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { sync(tries: tries - 1) }
            return
        }
        switch state {
        case .missing: break
        case .running: guardIt()
        case .off, .waiting: running(id).forEach { $0.terminate() }
        case .stopped:
            let c = NSWorkspace.OpenConfiguration()
            c.activates = false; c.addsToRecentItems = false; c.allowsRunningApplicationSubstitution = false
            NSWorkspace.shared.openApplication(at: url, configuration: c) { _, error in
                if let error { NSLog("Driftlight: tools did not start: %@", "\(error)") }
                DispatchQueue.main.async { guardIt() }
            }
        }
    }

    /// Takes over the moment the original is closed, and steps back when it is opened.
    static func watch() {
        let c = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didTerminateApplicationNotification, NSWorkspace.didLaunchApplicationNotification] {
            c.addObserver(forName: name, object: nil, queue: .main) { n in
                guard (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == original else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { sync() }  // let it put the mouse and keys back first
            }
        }
        sync()
    }

    private static var guarded: (pid: pid_t, source: DispatchSourceProcess)?
    private static var ends: [Date] = []
    /// macOS closes the tools when a permission changes, and a crash can too. Start them again, but not over and over.
    private static func guardIt() {
        guard let pid = running(id).first?.processIdentifier, guarded?.pid != pid else { return }
        guarded?.source.cancel()
        let s = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        s.setEventHandler {
            guarded?.source.cancel(); guarded = nil
            ends = again(ends, now: Date())
            if ends.count <= 3 { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { sync() } }
        }
        s.resume(); guarded = (pid, s)
    }
    /// The ends of the last minute, this one included.
    static func again(_ ends: [Date], now: Date) -> [Date] { ends.filter { now.timeIntervalSince($0) < 60 } + [now] }

    /// The tools asked for it and are quitting: start them again once they are gone.
    static func restart(tries: Int = 40) {
        guard tries > 0 else { return }
        if running(id).isEmpty { sync() } else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { restart(tries: tries - 1) } }
    }
    static func takeOver() { running(original).forEach { $0.terminate() } }  // `watch` does the rest
    static func tell(_ what: String) { Handoff(what).send(Handoff.toTools) }
    private static func value(_ key: String) -> Any? { CFPreferencesAppSynchronize(id as CFString); return CFPreferencesCopyAppValue(key as CFString, id as CFString) }
    static var hidesIcon: Bool { value("driftlightHidesIcon") as? Bool ?? false }
    static var hearsKeys: Bool { value("driftlightKeys") as? Bool ?? true }
    static var altTab: Bool { value("featureAvailable.switcher") as? Bool == true && value("switcherEnabled") as? Bool != false && value("switcherShortcut") as? String == "option:48" }
}

struct ToolsPage: View {
    @ObservedObject var model: SettingsModel
    private var state: ToolsApp.State { ToolsApp.state }

    var body: some View {
        Form {
            Section {
                Toggle(isOn: model.bind({ ToolsApp.isOn }, ToolsApp.set)) {
                    Text("Tools")
                    Text("Volume per app, window layouts, smooth scrolling, shelf, radial menu, brightness keys, text from screen, cleaner and more")
                }
            } footer: { if state == .missing { Text("The tools are not part of this build. Run build.sh.") } }
            if state == .waiting {
                Section {
                    LabeledContent {
                        Button("Quit Vorssaint and switch") { model.act { ToolsApp.takeOver() } }
                    } label: { Text("Vorssaint is open"); Text("The tools start when it closes. Your settings are copied the first time, and Vorssaint keeps its own") }
                }
            }
            Section {
                LabeledContent("Status", value: status)
                if state == .running, !ToolsApp.hearsKeys {
                    LabeledContent {
                        Button("Open System Settings") { ToolsApp.tell("keys") }
                    } label: { Text("Keyboard access is missing"); Text("Turn on Driftlight Tools under Input Monitoring. Cleaning Mode, Alt+Tab and other key shortcuts need it") }
                }
                Toggle(isOn: model.bind({ ToolsApp.altTab }, { ToolsApp.tell($0 ? "alt tab on" : "alt tab off") })) {
                    Text("Alt+Tab like Windows")
                    Text("Hold Option (Alt) and press Tab to pick a window. Command+Tab stays as macOS has it")
                }.disabled(state != .running)
                Toggle(isOn: model.bind({ !ToolsApp.hidesIcon }, { ToolsApp.tell($0 ? "icon on" : "icon off") })) {
                    Text("Extra icon in the menu bar")
                    Text("Clicking the stats opens the same panel, so you only need this when the stats are off")
                }.disabled(state != .running)
            } footer: { Text("Each tool has its own page in the list on the left while the tools run. Built from Vorssaint 3.4.7, open source under GPL-3.0. macOS lists it as Driftlight Tools when a tool asks for a permission.") }
        }
        .formStyle(.grouped).scrollContentBackground(.hidden).padding(.horizontal, 8)
    }

    private var status: String {
        switch state {
        case .running: "Running"
        case .waiting: "Waiting for Vorssaint to close"
        case .off: "Off"
        case .stopped: "Not running. Turn the switch off and on to start it"
        case .missing: "Not included"
        }
    }
}
