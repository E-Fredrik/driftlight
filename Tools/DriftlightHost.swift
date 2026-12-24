// SPDX-License-Identifier: GPL-3.0-or-later
// Added by Driftlight. Not part of Vorssaint.

import AppKit
import SwiftUI

/// Ties this app to Driftlight: it runs only beside it, never beside the original Vorssaint, and begins with the settings
/// the original had.
enum DriftlightHost {
    static let hostID = "dev.driftlight.app", originalID = "com.vorssaint.utils"
    static var isPacked: Bool { Bundle.main.bundlePath.contains("/Contents/Helpers/") }
    static var hidesIcon: Bool { UserDefaults.standard.bool(forKey: "driftlightHidesIcon") }
    static var opensAtLogin: Bool { FileManager.default.fileExists(atPath: NSHomeDirectory() + "/Library/LaunchAgents/dev.driftlight.app.plist") }

    struct LoginError: LocalizedError { var errorDescription: String? { "Driftlight starts this. Change \"Open at login\" on Driftlight's App page." } }

    private static var watcher: DispatchSourceProcess?
    private static func running(_ id: String) -> NSRunningApplication? { NSRunningApplication.runningApplications(withBundleIdentifier: id).first { !$0.isTerminated } }

    /// Before anything else is set up. A plain start only: the `--selftest` kind of commands leave settings alone, and so does
    /// `--trial`, which also runs beside the original (switch the input features off first).
    static func prepare() {
        if let i = CommandLine.arguments.firstIndex(of: "--key-check"), i + 1 < CommandLine.arguments.count {
            try? keyReport().write(toFile: CommandLine.arguments[i + 1], atomically: true, encoding: .utf8); exit(0)
        }
        if let i = CommandLine.arguments.firstIndex(of: "--pad-check"), i + 1 < CommandLine.arguments.count {
            _ = NSApplication.shared; NSApp.setActivationPolicy(.accessory)
            PadEngine.shared.check(to: CommandLine.arguments[i + 1], listen: CommandLine.arguments.dropFirst(i + 2).first.flatMap(Double.init) ?? 5); exit(0)
        }
        guard isPacked, !CommandLine.arguments.dropFirst().contains(where: { $0.hasPrefix("--") }) else { return }
        guard running(hostID) != nil, running(originalID) == nil else { exit(0) }  // two of these would fight over the mouse and the keys
        importOnce()
    }

    /// macOS leaves key presses out of an event tap, without an error, when this app may not read the keyboard. So look at the tap itself.
    static func receivesKeys() -> Bool {
        var n: UInt32 = 0
        guard CGGetEventTapList(0, nil, &n) == .success, n > 0 else { return false }
        var all = [CGEventTapInformation](repeating: CGEventTapInformation(), count: Int(n))
        guard CGGetEventTapList(n, &all, &n) == .success else { return false }
        return all.prefix(Int(n)).contains { $0.tappingProcess == getpid() && $0.options == .defaultTap && $0.tapPoint == .cghidEventTap && $0.eventsOfInterest & (1 << CGEventType.keyDown.rawValue) != 0 }
    }
    static var mayReadKeys: Bool { CGPreflightListenEventAccess() }
    private static var keyTimer: Timer?
    /// Input Monitoring is a permission of its own, beside Accessibility. The hooks already made keep missing the keys after it is
    /// given, so the tools start again then.
    static func watchKeys() {
        UserDefaults.standard.set(mayReadKeys, forKey: "driftlightKeys")
        guard isPacked, !mayReadKeys, keyTimer == nil else { return }
        CGRequestListenEventAccess()  // macOS asks once and puts this app in its list
        keyTimer = .scheduledTimer(withTimeInterval: 2, repeats: true) { t in
            guard mayReadKeys else { return }
            t.invalidate(); keyTimer = nil
            UserDefaults.standard.set(true, forKey: "driftlightKeys")
            Handoff("restart").send(Handoff.toDriftlight)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { NSApp.terminate(nil) }
        }
    }
    static func openKeySettings() {
        CGRequestListenEventAccess()
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!)
    }
    /// Cleaning Mode must not cover the screens when it cannot hear Escape.
    static func explainKeys() {
        DispatchQueue.main.async {
            let a = NSAlert()
            a.messageText = "Cleaning Mode cannot hear the keyboard yet"
            a.informativeText = "Turn on \u{201C}Driftlight Tools\u{201D} under Input Monitoring in System Settings. Without it the keyboard would not be locked, and pressing Escape would not end Cleaning Mode."
            a.addButton(withTitle: "Open System Settings"); a.addButton(withTitle: "Cancel")
            NSApp.activate(ignoringOtherApps: true)
            if a.runModal() == .alertFirstButtonReturn { openKeySettings() }
        }
    }

    /// Alt+Tab as on Windows: Option is where Alt is. macOS keeps its own Command+Tab.
    static func altTab(_ on: Bool) {
        let d = UserDefaults.standard
        if on { d.set("option:48", forKey: DefaultsKey.switcherShortcut); d.set(false, forKey: DefaultsKey.switcherTakeOverSystemShortcuts) }
        FeatureRuntime.shared.setAvailable([.switcher], on)
        if on { d.set(true, forKey: DefaultsKey.switcherEnabled); FeatureRuntime.shared.sync([.switcher]) }
        publish()
    }

    private static func keyReport() -> String {
        let mask: CGEventMask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue) | (1 << CGEventType.flagsChanged.rawValue)
        let tap = CGEvent.tapCreate(tap: .cghidEventTap, place: .tailAppendEventTap, options: .defaultTap, eventsOfInterest: mask, callback: { _, _, e, _ in Unmanaged.passUnretained(e) }, userInfo: nil)
        defer { if let tap { CFMachPortInvalidate(tap) } }
        return "accessibility \(AXIsProcessTrusted()), input monitoring \(CGPreflightListenEventAccess()), post \(CGPreflightPostEventAccess()), tap made \(tap != nil), tap gets keys \(receivesKeys())\n"
    }

    /// Copies the original's settings and files the first time. The original keeps its own.
    static func importOnce(from: String = originalID, into defaults: UserDefaults = .standard, support: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0],
                           id: String = Bundle.main.bundleIdentifier ?? "dev.driftlight.tools") {
        guard !defaults.bool(forKey: "driftlightImported") else { return }
        let fm = FileManager.default, old = support.appendingPathComponent(from), new = support.appendingPathComponent(id)
        if fm.fileExists(atPath: old.path) {
            try? fm.createDirectory(at: new, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            for name in (try? fm.contentsOfDirectory(atPath: old.path)) ?? [] where name != "MouseAccelerationRecovery.json" {  // that one is the original's promise to undo its own change
                let to = new.appendingPathComponent(name)
                if !fm.fileExists(atPath: to.path) { try? fm.copyItem(at: old.appendingPathComponent(name), to: to) }
            }
        }
        let settings = UserDefaults.standard.persistentDomain(forName: from) ?? [:]
        if !settings.isEmpty { defaults.removePersistentDomain(forName: id) }  // the self test after a build leaves a few values here
        for (key, value) in settings where !key.hasPrefix("NSStatusItem ") { defaults.set(moved(value, from: from, to: id), forKey: key) }
        for key in ["CPU", "GPU", "Memory", "CPUTemperature", "GPUTemperature", "BatteryTemperature", "Temperature", "Network", "DiskUsage", "DiskActivity", "Battery", "BatteryTime",
                    "PeripheralBattery", "ConnectedDevices", "Power", "FanSpeed"] { defaults.set(false, forKey: "menuBar" + key) }  // Driftlight shows these numbers
        for key in ["menuBarHideIconWithMetrics", "notchEnabled", "launchAtLoginWanted", "startupDidNotFinish"] { defaults.set(false, forKey: key) }  // Driftlight has the notch
        defaults.set(true, forKey: "driftlightHidesIcon")  // the numbers open the panel
        defaults.set(true, forKey: "driftlightImported")
    }

    /// Saved paths into the original's folder point at the copy.
    static func moved(_ value: Any, from: String, to: String) -> Any {
        func text(_ s: String) -> String { s.replacingOccurrences(of: "Application Support/" + from, with: "Application Support/" + to).replacingOccurrences(of: "Application Support\\/" + from, with: "Application Support\\/" + to) }
        switch value {
        case let s as String: return text(s)
        case let d as Data: return String(data: d, encoding: .utf8).map { Data(text($0).utf8) } ?? d
        case let a as [Any]: return a.map { moved($0, from: from, to: to) }
        case let d as [String: Any]: return d.mapValues { moved($0, from: from, to: to) }
        default: return value
        }
    }

    static func follow(openSettings: @escaping () -> Void, closeSettings: @escaping () -> Void, togglePanel: @escaping (NSRect) -> Void) {
        guard isPacked else { return }
        if let pid = running(hostID)?.processIdentifier {
            let end = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
            end.setEventHandler { NSApp.terminate(nil) }
            end.resume(); watcher = end
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { n in
            if (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == originalID { NSApp.terminate(nil) }
        }
        DistributedNotificationCenter.default().addObserver(forName: Handoff.toTools, object: nil, queue: .main) { n in
            guard let h = Handoff(message: n.object) else { return }
            switch h.what {
            case "page": frame = h.frame ?? frame; if open(h.page) { openSettings() }
            case "hide": closeSettings()
            case "panel": if let r = h.frame { numbers = r; togglePanel(r) }
            case "keys": openKeySettings()
            case "alt tab on": altTab(true)
            case "alt tab off": altTab(false)
            case "pad": PadEngine.shared.read()
            case "teach": PadEngine.shared.teach(h.page)
            case "icon on": UserDefaults.standard.set(false, forKey: "driftlightHidesIcon")
            case "icon off": UserDefaults.standard.set(true, forKey: "driftlightHidesIcon")
            default: break
            }
        }
        publish()
        watchKeys()
        _ = LastApp.shared
        PadEngine.shared.start()
    }

    // MARK: one settings window, see UnifiedSidebar.swift

    static func pageID(_ i: SettingsSidebarItem) -> String { "tool:" + String(describing: i.id).replacingOccurrences(of: "|", with: "-") }
    static func sections() -> [SettingsSidebarSection] {
        SettingsDirectory.sidebarSections(L10n.shared.s, language: L10n.shared.language, isAvailable: { FeatureRuntime.shared.isAvailable($0) })
    }
    /// Tells Driftlight which pages there are, with everything on them that can be searched.
    static func publish() {
        let all = sections(), items = all.flatMap(\.items)
        var words: [String: [String]] = [:]
        for s in SettingsDirectory.searchItems(L10n.shared.s, language: L10n.shared.language) {
            guard let id = SettingsSidebarSupport.selection(for: s.destination, in: items, preferredID: s.feature.map { .feature($0) }), let i = items.first(where: { $0.id == id }) else { continue }
            words[pageID(i), default: []] += [s.title] + s.keywords
        }
        // the same name twice in one list would send people to the wrong page
        let taken = SideList.load(.driftlight), names = Set(taken.flatMap(\.pages).map(\.title) + ["General"]), heads = Set(taken.map(\.title) + taken.flatMap(\.pages).map(\.title))
        func title(_ i: SettingsSidebarItem) -> String { names.contains(i.title) ? i.title + " (tools)" : i.title }
        pages = all.map { s in SideSection(title: heads.contains(s.title) ? s.title + " (tools)" : s.title, pages: s.items.map { SidePage(id: pageID($0), title: title($0), icon: $0.icon, keywords: words[pageID($0)] ?? []) }) }
        SideList.save(pages, .tools)
    }
    private(set) static var pages: [SideSection] = []
    static func open(_ id: String) -> Bool {
        guard let i = sections().flatMap(\.items).first(where: { pageID($0) == id }) else { return false }
        var feature: AppFeature?
        if case .feature(let f) = i.id { feature = f }
        SettingsRouter.shared.request(i.destination, sidebarFeature: feature)
        return true
    }

    /// Where the window stands: where Driftlight's half was, else where it was last time.
    static var frame: NSRect? = {
        let n = (CFPreferencesCopyAppValue("NSWindow Frame settings" as CFString, hostID as CFString) as? String ?? "").split(separator: " ").compactMap { Double($0) }
        return n.count >= 4 && n[2] > 0 && n[3] > 0 ? NSRect(x: n[0], y: n[1], width: n[2], height: n[3]) : nil
    }()
    /// True when the window has its place from here.
    static func place(_ w: NSWindow) -> Bool {
        guard isPacked else { return false }
        if w.titleVisibility != .hidden { UnifiedWindow.dress(w) }
        if let f = frame, NSScreen.screens.contains(where: { $0.frame.intersects(f) }) { w.setFrame(f, display: true) } else if !w.isVisible { w.setContentSize(UnifiedWindow.usual); w.center() }
        frame = nil
        return true
    }
    static func shown() { if isPacked { DispatchQueue.main.async { Handoff("shown").send(Handoff.toDriftlight) } } }
    static func closed() { if isPacked { Handoff("closed").send(Handoff.toDriftlight) } }
    static func openStorage() { Handoff("page", "Storage").send(Handoff.toDriftlight) }
    static func quit() { if isPacked { Handoff("quit").send(Handoff.toDriftlight) } else { NSApp.terminate(nil) } }

    // MARK: the panel under Driftlight's numbers

    private(set) static var numbers: NSRect?
    static func isOverNumbers(_ p: NSPoint) -> Bool { numbers.map { NSMouseInRect(p, $0, false) } ?? false }
    /// The panel hangs from a menu bar button. The numbers belong to another process, so this is an unseen one in the same spot.
    private static var hook: NSPanel?
    static func button(at r: NSRect) -> NSStatusBarButton {
        let p = hook ?? NSPanel(contentRect: r, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        if hook == nil {
            p.level = .statusBar; p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false; p.ignoresMouseEvents = true
            p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
            let b = NSStatusBarButton(frame: NSRect(origin: .zero, size: r.size)); b.title = ""; b.setAccessibilityElement(false)
            p.contentView = b; hook = p
        }
        p.setFrame(r, display: false); p.orderFrontRegardless()
        return p.contentView as! NSStatusBarButton
    }
}

/// The tools' half of the settings window: Driftlight's sidebar around the page it had anyway.
struct DriftlightFrame<Page: View>: View {
    let selected: String
    @ViewBuilder var page: Page
    private let picture = NSImage(contentsOf: SideList.picture), own = SideList.load(.driftlight)
    var body: some View {
        HStack(spacing: 0) {
            UnifiedSidebar(sections: own + DriftlightHost.pages, selected: selected, picture: picture, shortcut: "⌃⌥D",
                           pick: { id in if !DriftlightHost.open(id) { Handoff("page", id, NSApp.keyWindow?.frame).send(Handoff.toDriftlight) } },
                           hide: { NSApp.keyWindow?.performClose(nil) })
            VStack(alignment: .leading, spacing: 0) {
                UnifiedTitle(text: DriftlightHost.pages.flatMap(\.pages).first { $0.id == selected }?.title ?? "Tools")
                page
            }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(NSColor.windowBackgroundColor))
        }.ignoresSafeArea()
    }
}
