// SPDX-License-Identifier: GPL-3.0-or-later
// Added by Driftlight. Not part of Vorssaint.

import AppKit
import CoreAudio
import SwiftUI

/// Does what the buttons, sliders, shapes and knocks stand for.
enum PadRunner {
    // MARK: actions

    static func run(_ a: PadAction) {
        guard a.isReady else { return }
        if let k = a.kind.keys.flatMap(KeyCombo.init) { return press(k) }
        switch a.kind {
        case .playPause: aux(16); case .next: aux(19); case .previous: aux(20)
        case .volumeUp: aux(0); case .volumeDown: aux(1); case .mute: aux(7); case .brighter: aux(2); case .darker: aux(3)
        case .displaySleep: start("/usr/bin/pmset", ["displaysleepnow"])
        case .lock:
            guard let l = dlopen("/System/Library/PrivateFrameworks/login.framework/login", RTLD_LAZY), let f = dlsym(l, "SACLockScreenImmediate") else { return NSSound.beep() }
            _ = unsafeBitCast(f, to: (@convention(c) () -> Int32).self)()
        case .missionControl: dock("com.apple.expose.awake"); case .appWindows: dock("com.apple.expose.front.awake"); case .showDesktop: dock("com.apple.showdesktop.awake")
        case .lastApp: LastApp.shared.open()
        case .leftHalf: place(.leftHalf); case .rightHalf: place(.rightHalf); case .maximize: place(.maximize); case .nextDisplay: place(.nextDisplay)
        case .item:
            let u = URL(fileURLWithPath: (a.value as NSString).expandingTildeInPath)
            if !NSWorkspace.shared.open(u) { NSSound.beep() }
        case .link: if let u = URL(string: a.value) { NSWorkspace.shared.open(u) }
        case .keys: if let k = KeyCombo(a.value) { press(k) }
        case .text: type(a.value)
        case .shortcut: start("/usr/bin/shortcuts", ["run", a.value])
        case .script: start("/bin/zsh", ["-lc", a.value])
        case .nextLook, .lyrics, .lyricsEarlier, .lyricsLater, .karaoke, .nextWallpaper, .vinyl: Handoff("do", a.kind.rawValue).send(Handoff.toDriftlight)
        default: break
        }
    }

    private static func start(_ tool: String, _ args: [String]) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool); p.arguments = args
        p.standardInput = FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        p.terminationHandler = { if $0.terminationStatus != 0 { DispatchQueue.main.async { NSSound.beep() } } }
        do { try p.run() } catch { NSSound.beep() }
    }
    private static func place(_ a: WindowLayoutAction) { if case .failure = WindowLayoutService.shared.apply(a) { NSSound.beep() } }
    private static func dock(_ what: String) {
        guard let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CoreDockSendNotification") else { return NSSound.beep() }
        _ = unsafeBitCast(f, to: (@convention(c) (CFString, Int32) -> Int32).self)(what as CFString, 0)
    }

    // MARK: keys. The pad's own key is still down, so each event says itself which modifiers count.

    private static let source = CGEventSource(stateID: .privateState)
    static func press(_ k: KeyCombo) {
        var f = k.flags
        if (115...126).contains(k.code) || [96, 97, 98, 99, 100, 101, 103, 109, 111].contains(k.code) { f.insert(.maskSecondaryFn) }
        if (123...126).contains(k.code) { f.insert(.maskNumericPad) }
        send(k.code, f, true); send(k.code, f, false)
    }
    private static func send(_ code: UInt16, _ flags: CGEventFlags, _ down: Bool) {
        guard let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { return }
        e.flags = flags; e.post(tap: .cghidEventTap)
    }
    private static func type(_ s: String) {
        let all = Array(s.utf16)
        for i in stride(from: 0, to: all.count, by: 16) {
            let part = Array(all[i..<min(i + 16, all.count)])
            for down in [true, false] {
                guard let e = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else { continue }
                e.flags = []; e.keyboardSetUnicodeString(stringLength: part.count, unicodeString: part); e.post(tap: .cghidEventTap)
            }
        }
    }
    /// The keys with pictures on them: 0 and 1 volume, 2 and 3 brightness, 7 mute, 16 play, 19 next, 20 previous.
    private static func aux(_ key: Int) {
        for down in [0xA, 0xB] {
            NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(down << 8)), timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0, context: nil,
                               subtype: 8, data1: key << 16 | down << 8, data2: -1)?.cgEvent?.post(tap: .cghidEventTap)
        }
    }

    // MARK: sliders

    private static var switching = false
    private static let films: Set<String> = ["com.apple.Safari", "com.google.Chrome", "company.thebrowser.Browser", "org.mozilla.firefox", "com.microsoft.edgemac", "com.brave.Browser", "com.apple.QuickTimePlayerX", "com.apple.TV",
                                             "org.videolan.vlc", "com.colliderli.iina", "com.firecore.infuse"]
    static func step(_ s: PadSlider, _ more: Bool) {
        func key(_ t: String) { if let k = KeyCombo(t) { press(k) } }
        switch s.kind {
        case .zoom: key(more ? "cmd+=" : "cmd+-")
        case .undo: key(more ? "cmd+shift+z" : "cmd+z")
        case .tabs: key(more ? "ctrl+tab" : "ctrl+shift+tab")
        case .desktops: key(more ? "ctrl+right" : "ctrl+left")
        case .apps:
            if !switching { switching = true; send(55, .maskCommand, true) }  // ⌘ stays down until the finger lifts, so the list stays open
            press(KeyCombo(more ? "cmd+tab" : "cmd+shift+tab")!)
        case .track:  // a film in front gets its arrow keys; anywhere else it is the song that moves
            if films.contains(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "") { key(more ? "right" : "left") } else { Handoff("do", more ? "later in song" : "earlier in song").send(Handoff.toDriftlight) }
        case .own: run(more ? s.more : s.less)
        default: break
        }
    }
    static func done() { if switching { switching = false; send(55, [], false) } }

    private static var scrollRest = 0.0
    static func scroll(_ d: Double) {
        scrollRest += d * 1400
        let px = scrollRest.rounded(.towardZero); scrollRest -= px
        guard px != 0, let e = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 1, wheel1: Int32(px), wheel2: 0, wheel3: 0) else { return }
        e.flags = []; e.post(tap: .cghidEventTap)  // the finger goes up, the page goes up
    }

    static func level(_ k: PadSlide) -> Double? {
        switch k {
        case .volume: volume()
        case .brightness: brightness()
        case .keyboardLight: { BrightnessService.shared.refreshKeyboardLight(); return BrightnessService.shared.keyboardLightLevel.map(Double.init) }()
        default: nil
        }
    }
    static func set(_ k: PadSlide, _ v: Double) {
        switch k {
        case .volume: setVolume(v)
        case .brightness: setBrightness(v)
        case .keyboardLight: BrightnessService.shared.setKeyboardLightLevel(Float(v))
        default: break
        }
    }

    private static func output() -> AudioObjectID? {
        var id = AudioObjectID(0), n = UInt32(4), a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
        return AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &n, &id) == noErr && id != 0 ? id : nil
    }
    private static let main = AudioObjectPropertyAddress(mSelector: AudioObjectPropertySelector(0x766D_7663), mScope: kAudioObjectPropertyScopeOutput, mElement: 0)  // 'vmvc', the volume the system's own slider shows
    static func volume() -> Double? {
        guard let d = output() else { return nil }
        var a = main, v = Float32(0), n = UInt32(4)
        return AudioObjectGetPropertyData(d, &a, 0, nil, &n, &v) == noErr ? Double(v) : nil
    }
    private static func setVolume(_ x: Double) {
        guard let d = output() else { return }
        var a = main, v = Float32(x), off = UInt32(x <= 0 ? 1 : 0)
        AudioObjectSetPropertyData(d, &a, 0, nil, 4, &v)
        var m = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioObjectPropertyScopeOutput, mElement: 0), can: DarwinBoolean = false
        if AudioObjectIsPropertySettable(d, &m, &can) == noErr, can.boolValue { AudioObjectSetPropertyData(d, &m, 0, nil, 4, &off) }
    }

    /// The screen under the pointer. Vorssaint knows how to talk to other makers' monitors, macOS to Apple's own.
    private static let panel = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)
    private static func display() -> CGDirectDisplayID {
        var id = CGMainDisplayID(), n = UInt32(0)
        if let p = CGEvent(source: nil)?.location { CGGetDisplaysWithPoint(p, 1, &id, &n) }
        return id
    }
    private static func other(_ id: CGDirectDisplayID) -> BrightnessDisplay? { CGDisplayIsBuiltin(id) != 0 ? nil : BrightnessService.shared.displays.first { $0.id == id } }
    static func brightness() -> Double? {
        let id = display()
        if let o = other(id) { return o.brightness }
        guard let f = dlsym(panel, "DisplayServicesGetBrightness") else { return nil }
        var v = Float(0)
        return unsafeBitCast(f, to: (@convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32).self)(id, &v) == 0 ? Double(v) : nil
    }
    private static func setBrightness(_ v: Double) {
        let id = display()
        if other(id) != nil { return BrightnessService.shared.setBrightness(v, for: id, announces: false) }
        guard let f = dlsym(panel, "DisplayServicesSetBrightness") else { return }
        _ = unsafeBitCast(f, to: (@convention(c) (UInt32, Float) -> Int32).self)(id, Float(v))
    }
}

/// The app in front before this one.
final class LastApp {
    static let shared = LastApp()
    private var now = NSWorkspace.shared.frontmostApplication, before: NSRunningApplication?
    private init() {
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard let self, let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, a != now else { return }
            before = now; now = a
        }
    }
    func open() { if let b = before, !b.isTerminated, let u = b.bundleURL { NSWorkspace.shared.openApplication(at: u, configuration: .init()) } else { NSSound.beep() } }
}

// MARK: - The indicator, drawn in PadPicture.swift

/// Shows what the finger does: grown out of the notch, as a pill, or as the whole pad. Never in the way of a click.
final class PadHintWindow {
    private let model = PadHintModel()
    private var panel: NSPanel?, away: DispatchWorkItem?

    func show(_ s: PadHintState, _ place: PadHint, _ l: PadLayout) {
        guard place != .none else { return }
        away?.cancel()
        let p = panel ?? make()
        model.state = s; model.layout = l
        let mouse = NSEvent.mouseLocation, screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
        let notch = place == .notch ? NSScreen.screens.first { $0.safeAreaInsets.top > 0 && $0.auxiliaryTopLeftArea != nil } : nil
        model.place = place == .notch && (notch == nil || notch != screen) ? .bottom : place  // looked for where the pointer is, and only one screen has a notch
        let size = NSSize(width: 520, height: 300), f: NSRect
        switch model.place {
        case .notch:
            let s = notch!
            model.notch = CGSize(width: s.frame.width - s.auxiliaryTopLeftArea!.width - (s.auxiliaryTopRightArea?.width ?? 0), height: s.safeAreaInsets.top)
            f = NSRect(x: s.frame.midX - size.width / 2, y: s.frame.maxY - size.height, width: size.width, height: size.height)
        case .pointer:
            let v = screen.visibleFrame
            f = NSRect(x: min(max(mouse.x - size.width / 2, v.minX), v.maxX - size.width), y: min(max(mouse.y - size.height / 2 - 60, v.minY), v.maxY - size.height), width: size.width, height: size.height)
        default: f = NSRect(x: screen.frame.midX - size.width / 2, y: screen.visibleFrame.minY + 24, width: size.width, height: size.height)
        }
        if p.frame != f { p.setFrame(f, display: true) }
        if !p.isVisible { p.orderFrontRegardless() }
        withAnimation(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .spring(duration: 0.28, bounce: 0.18)) { model.shown = true }
        if s.isBrief { hide(after: 0.9) }
    }
    func hide() { if model.shown, away == nil || away?.isCancelled == true { hide(after: 0.35) } }
    private func hide(after s: Double) {
        away?.cancel()
        let w = DispatchWorkItem { [weak self] in
            withAnimation(.easeIn(duration: 0.2)) { self?.model.shown = false }
            let gone = DispatchWorkItem { self?.panel?.orderOut(nil); self?.away = nil }
            self?.away = gone
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: gone)
        }
        away = w
        DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: w)
    }
    private func make() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 6)  // above Driftlight's notch
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false; p.ignoresMouseEvents = true; p.hidesOnDeactivate = false; p.animationBehavior = .none
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        p.contentView = NSHostingView(rootView: PadHintView(model: model))
        panel = p
        return p
    }
}
