import AppKit
import Observation
import ServiceManagement

@MainActor
final class App: NSObject, NSApplicationDelegate {
    private var notch: NotchController!, glow: GlowController!, widgets: WidgetsController!
    private let bar = StatsBar()
    private let store = Store.shared
    private var locked = false, asleep = false

    func applicationDidFinishLaunching(_ n: Notification) {
        notch = NotchController(); glow = GlowController(); widgets = WidgetsController()
        Moods.loadWallpaperColors()
        Power.watch()
        ScreenWatch.start()
        Music.shared.start()
        Jobs.listen()
        Claude.listen()
        watchSystem()
        if let session = CGSessionCopyCurrentDictionary() as? [String: Any], session["CGSSessionScreenIsLocked"] as? Bool == true { locked = true; store.away = true }
        notch.placeOnScreen(); glow.rebuild()
        observe(); observeStats()
        if Self.packed { followDriftlight() }
        else if !store.defaults.bool(forKey: "opened") { store.defaults.set(true, forKey: "opened"); SettingsWindow.shared.show() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool { SettingsWindow.shared.show(); return false }

    /// Running from inside Driftlight.app, which starts it and has the switches for its parts.
    static let packed = Bundle.main.bundlePath.contains("/Driftlight.app/Contents/Helpers/")

    private func followDriftlight() {
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("dev.halo.settings"), object: nil, queue: .main) { [store] _ in
            MainActor.assumeIsolated {
                CFPreferencesAppSynchronize(kCFPreferencesCurrentApplication)
                store.reload()
            }
        }
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("dev.halo.do"), object: nil, queue: .main) { n in  // buttons on Driftlight's Notch page
            MainActor.assumeIsolated {
                let what = n.object as? String ?? ""
                if what == "restore" { Moods.restore() } else if what == "elearn" { Elearn.load() }
                else if let m = Mood.all.first(where: { "mood " + $0.id == what }) { Moods.apply(m) }
            }
        }
        // NSWorkspace says nothing when an app without a Dock icon ends, so watch the process itself.
        guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: Moods.driftlight).first?.processIdentifier else { return }
        let end = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        end.setEventHandler { MainActor.assumeIsolated { NSApp.terminate(nil) } }
        end.resume()
        driftlightEnd = end
    }
    private var driftlightEnd: DispatchSourceProcess?

    /// Redraw the windows whenever something they depend on changes, and only then.
    private func observe() {
        withObservationTracking {
            notch.refresh(); glow.refresh(); widgets.refresh(); Downloads.set(store.downloadsOn); Elearn.set(store.elearnOn, away: store.away)
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
    }

    /// Apart from `observe`: new numbers every few seconds must not redraw the notch, the glow and the widget.
    private func observeStats() {
        withObservationTracking {
            Stats.want(store.statsNeed(page: notch.model.stage == .open && notch.model.page == .mac)); bar.refresh(store)
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeStats() }
        }
    }

    private func watchSystem() {
        func on(_ c: NotificationCenter, _ name: Notification.Name, _ act: @escaping @MainActor () -> Void) {
            c.addObserver(forName: name, object: nil, queue: .main) { _ in MainActor.assumeIsolated(act) }
        }
        let ws = NSWorkspace.shared.notificationCenter, dnc = DistributedNotificationCenter.default()
        func away() { store.away = locked || asleep; if !store.away { Moods.loadWallpaperColors() } }
        on(ws, NSWorkspace.screensDidSleepNotification) { [self] in asleep = true; away() }
        on(ws, NSWorkspace.screensDidWakeNotification) { [self] in asleep = false; away() }
        on(dnc, Notification.Name("com.apple.screenIsLocked")) { [self] in locked = true; away() }
        on(dnc, Notification.Name("com.apple.screenIsUnlocked")) { [self] in locked = false; away() }
        on(.default, .NSProcessInfoPowerStateDidChange) { [self] in store.lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled }
        on(.default, NSApplication.didChangeScreenParametersNotification) { [self] in screensChanged() }
    }

    private var frames = NSScreen.screens.map(\.frame)
    private func screensChanged() {  // macOS sends this in bursts even when no screen moved
        let new = NSScreen.screens.map(\.frame)
        guard new != frames else { return }
        frames = new
        notch.placeOnScreen(); glow.rebuild(); widgets.keepOnScreen()
    }
}

let args = CommandLine.arguments
if args.count > 1, args[1] == "run" { Jobs.run(Array(args.dropFirst(2))) }
if args.count > 1, args[1] == "claude" { Claude.hook() }
if args.count > 2, args[1] == "say" { Jobs.say(Array(args.dropFirst(2))) }
if args.contains("--login-off") {  // from inside a bundle: Driftlight opens the notch now
    print("opened at login:", SMAppService.mainApp.status == .enabled); try? SMAppService.mainApp.unregister(); exit(0)
}
if args.contains("--test") { MainActor.assumeIsolated { Checks.run() } }
if let i = args.firstIndex(of: "--snap"), i + 1 < args.count { MainActor.assumeIsolated { Checks.snap(to: args[i + 1]) } }

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { App() }
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
