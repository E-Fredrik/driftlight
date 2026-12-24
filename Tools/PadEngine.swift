// SPDX-License-Identifier: GPL-3.0-or-later
// Added by Driftlight. Not part of Vorssaint.

import AppKit
import ApplicationServices
import CoreAudio
import IOKit
import IOKit.hid
import IOKit.pwr_mgt

/// The control pad and the knocks at work. What a touch or a bump means is decided in Pad.swift and Knock.swift; this file gives them
/// the trackpad and the motion sensor, keeps the pointer still, and runs the actions. Everything here lives on the main thread,
/// apart from the callbacks at the bottom.
final class PadEngine {
    static let shared = PadEngine()
    private(set) var config = PadConfig()
    private let hint = PadHintWindow()
    private var tap: EventTap?, pads: CFArray?, padWatch: IONotificationPortRef?, sensor: KnockSensor?
    private var observers: [NSObjectProtocol] = []
    private var locked = (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool == true

    private var touch = PadTouch(), fingers = 0, lastFrame = 0.0, lastKey = -10.0, lastButton = -10.0, clickless = -1.0
    private var held = false, spoiled = false, holding = false, swallowed = false  // spoiled: the key turned out to be for a shortcut
    private var steps = PadSteps(), ticks = PadSteps(), level = 0.0, sweep = 0.0
    private var count = KnockCount(), countTimer: Timer?, optionDown = false
    private var checking = false  // --pad-check has no key to hold
    private var teaching: String?  // "shape", "left", "right" or "try": the settings window wants to see, nothing runs

    // MARK: on and off

    func start() {
        PadFrames.sink = { [weak self] p in self?.frame(p) }
        read()
        for (c, name) in [(NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification), (NSWorkspace.shared.notificationCenter, NSWorkspace.sessionDidBecomeActiveNotification)] {
            observers.append(c.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.close(); self?.open() })
        }
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.close() })
        // a locked Mac takes no orders: a knock could otherwise type or run something behind the lock screen
        for (name, on) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            observers.append(DistributedNotificationCenter.default().addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in self?.locked = on; self?.close(); self?.open() })
        }
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in self?.close() })
    }
    /// The settings file changed.
    func read() { config = PadConfig.load(); close(); open(); report() }

    /// The settings window is teaching a shape or a side. It ends by itself when the window forgets to say so.
    func teach(_ what: String) {
        teaching = what.isEmpty ? nil : what
        teachEnd?.invalidate(); teachEnd = teaching == nil ? nil : .scheduledTimer(withTimeInterval: 120, repeats: false) { [weak self] _ in self?.teach("") }
        close(); open()
    }
    private var teachEnd: Timer?
    private var padWanted: Bool { config.on || teaching == "shape" }
    private var knockWanted: Bool { config.knock.on || ["left", "right", "try"].contains(teaching) }

    private func open() {
        guard padWanted || knockWanted, !locked, AXIsProcessTrusted() else { return }
        openTap(); openPads()
        if knockWanted { sensor = KnockSensor(config.knock.sensitivity) { [weak self] in self?.heard($0) } }
    }
    private func close() {
        letGo(); PadRunner.done(); touch = PadTouch(); hint.hide(); held = false; spoiled = false; swallowed = false
        tap?.stop(); tap = nil; sensor?.stop(); sensor = nil; countTimer?.invalidate(); countTimer = nil; count.forget()
        if let pads { PadFrames.stop(pads) }; pads = nil
        if let padWatch { IONotificationPortDestroy(padWatch) }; padWatch = nil
    }
    /// Shown on the settings pages.
    private func report() {
        let wanted = padWanted || knockWanted
        let s: String
        if !AXIsProcessTrusted() { s = "needs permission" }
        else if wanted && !CGPreflightListenEventAccess() { s = "needs keys" }
        else if padWanted && pads == nil { s = "no trackpad" }
        else if knockWanted && sensor?.works != true { s = "no sensor" }
        else { s = wanted ? "on" : "off" }
        UserDefaults.standard.set(s, forKey: "driftlightPad")
    }

    private func openPads() {
        pads = PadFrames.start()
        guard padWatch == nil, let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        IONotificationPortSetDispatchQueue(port, .main); padWatch = port
        for name in [kIOFirstMatchNotification, kIOTerminatedNotification] {  // a Magic Trackpad comes or goes
            var it: io_iterator_t = 0
            IOServiceAddMatchingNotification(port, name, IOServiceMatching("AppleMultitouchDevice"), { _, it in
                while case let e = IOIteratorNext(it), e != 0 { IOObjectRelease(e) }
                DispatchQueue.main.async { PadEngine.shared.padsChanged() }
            }, nil, &it)
            while case let e = IOIteratorNext(it), e != 0 { IOObjectRelease(e) }
        }
    }
    private func padsChanged() { guard padWatch != nil else { return }; cancel(); if let pads { PadFrames.stop(pads) }; pads = PadFrames.start(); report() }

    // MARK: keys, clicks and the pointer

    private func openTap() {
        let types: [CGEventType] = [.flagsChanged, .keyDown, .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp]  // no pointer moves: nothing here may slow the pointer down
        tap = EventTap(mask: types.reduce(0) { $0 | 1 << CGEventMask($1.rawValue) }, onRearmRefused: { [weak self] _ in self?.close() },
                       handler: { [weak self] t, e in self?.event(t, e) ?? Unmanaged.passUnretained(e) }, rearm: { AXIsProcessTrusted() })
        if tap?.install() != true { tap = nil }
    }
    private func event(_ type: CGEventType, _ e: CGEvent) -> Unmanaged<CGEvent>? {
        let now = ProcessInfo.processInfo.systemUptime
        if OwnKeyEvent.isPosted(e) { return Unmanaged.passUnretained(e) }  // what the actions press must reach the apps
        switch type {
        case .flagsChanged:
            optionDown = e.flags.contains(config.knock.hold.flag)
            lastKey = max(lastKey, now - 0.2)  // a modifier's own click on the case, shorter than typing
            let down = padWanted && HoldKey.down(config.keys, flags: e.flags.rawValue)
            if down != held { held = down; spoiled = false; if !down { cancel() } }
        case .keyDown:
            lastKey = now
            if held { spoiled = true; cancel() }  // the key was for a shortcut after all
        case .leftMouseDown, .rightMouseDown:
            lastButton = now
            swallowed = holding || now < clickless  // pressing, or tapping, the pad's own parts
            if swallowed { return nil }
        case .leftMouseUp, .rightMouseUp:
            lastButton = now
            if swallowed { swallowed = false; return nil }
        default: break
        }
        return Unmanaged.passUnretained(e)
    }
    /// The finger, the key or the trackpad went away in the middle of something: nothing runs.
    private func cancel() { for o in touch.frame([], held: false) { act(o) }; hold(false) }
    private func hold(_ on: Bool, lifted: Bool = false) {
        guard on != holding else { return }
        holding = on
        PointerHold.set(on)
        if !on && lifted { clickless = ProcessInfo.processInfo.systemUptime + 0.3 }  // tap to click sends its click after the finger is gone
    }
    private func letGo() { hold(false); clickless = -1 }

    // MARK: touches

    fileprivate func frame(_ p: [CGPoint]) {
        lastFrame = ProcessInfo.processInfo.systemUptime
        fingers = p.count
        feed(p)
    }
    private func feed(_ p: [CGPoint]) {
        guard padWanted, held || touch.zone != nil else { return }
        PointerHold.pin()
        if touch.zone == nil {  // a layout never changes under a finger
            // the event that said the key was let go can be missed, so ask the keyboard itself before taking the pointer
            if !p.isEmpty, !checking, !config.keys.allSatisfy({ CGEventSource.keyState(.combinedSessionState, key: $0.code) }) { held = false; return }
            touch.layout = teaching == "shape" ? PadLayout(left: PadSlider(.off), right: PadSlider(.off), bottom: PadSlider(.off), buttons: [], shapes: PadDrawing.starters) : config.layout(for: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
        }
        let out = touch.frame(p, held: held && !spoiled)
        if touch.ownsPointer != holding { hold(touch.ownsPointer, lifted: p.isEmpty) }
        for o in out { act(o) }
    }
    private func act(_ o: PadTouch.Out) {
        let l = touch.layout
        if teaching == "shape" {
            if case .drawing(let line) = o { hint.show(.line(line), config.hint, l) }
            if case .drawn(let line) = o { PadTalk.send("shape", line.map { String(format: "%.4f %.4f", $0.x, $0.y) }.joined(separator: " ")); hint.hide() }
            if o == .cancelled { hint.hide() }
            return
        }
        switch o {
        case .began(let z):
            steps = PadSteps(); ticks = PadSteps(); sweep = 0
            if let s = slider(z, l) { level = PadRunner.level(s.kind) ?? -1; hint.show(.slider(z, s, PadRunner.level(s.kind), 0), config.hint, l) }
        case .slide(let z, let d):
            guard let s = slider(z, l) else { return }
            if let step = s.kind.step {
                let n = steps.add(d, step: step)
                guard n != 0 else { return }
                for _ in 0..<min(8, abs(n)) { PadRunner.step(s, n > 0) }
                tick(); hint.show(.slider(z, s, nil, n), config.hint, l)
            } else if s.kind == .scroll {
                PadRunner.scroll(d)
                hint.show(.slider(z, s, nil, d > 0 ? 1 : -1), config.hint, l)
            } else if level >= 0 {  // not known: better no change than a jump to nothing
                let was = level
                level = min(1, max(0, level + d))
                PadRunner.set(s.kind, level)
                if ticks.add(level - was, step: 1.0 / 16) != 0 || (level != was && (level == 0 || level == 1)) { tick() }
                hint.show(.slider(z, s, level, 0), config.hint, l)
            }
        case .hover(let i):
            tick(); hint.show(.buttons(i), config.hint, l)
        case .press(let i):
            guard l.buttons.indices.contains(i) else { return hint.hide() }
            let a = l.buttons[i].action
            hint.show(.ran(a, nil), config.hint, l); PadRunner.run(a)
        case .drawing(let line): hint.show(.line(line), config.hint, l)
        case .drawn(let line):
            if let s = PadDrawing.match(line, in: l.shapes) { hint.show(.ran(s.action, (s.name, line)), config.hint, l); tick(); PadRunner.run(s.action) }
            else { hint.show(.unknown(line), config.hint, l) }
        case .tapped: break
        case .cancelled: PadRunner.done(); hint.hide()
        }
    }
    private func slider(_ z: PadTouch.Zone, _ l: PadLayout) -> PadSlider? { switch z { case .left: l.left; case .right: l.right; case .bottom: l.bottom; default: nil } }
    private func tick() { if config.ticks { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) } }

    // MARK: knocks

    private func heard(_ k: KnockHeard) {
        let now = ProcessInfo.processInfo.systemUptime
        // typing, clicking and fingers landing on the trackpad shake the case as well
        guard now - lastKey > 0.4, now - lastButton > 0.3, fingers == 0 || now - lastFrame > 0.5, now - lastFrame > 0.12, !CGEventSource.buttonState(.combinedSessionState, button: .left) else { return }
        let side = config.knock.model.map { $0.side(k.marks) } ?? .any
        if let teaching, teaching != "shape" {
            PadTalk.send("knock", "\(teaching) \(String(format: "%.3f", k.force)) \(side?.rawValue ?? "?") " + k.marks.map { String(format: "%.5f", $0) }.joined(separator: " ")); return
        }
        guard config.knock.on, let side else { return }
        let app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        if let key = count.add(side, held: optionDown, at: now, more: { config.knock.waits(after: $0, app: app) }) { knocked(key) }
        countTimer?.invalidate()
        countTimer = count.waiting ? .scheduledTimer(withTimeInterval: KnockCount.gap + 0.02, repeats: false) { [weak self] _ in
            guard let self, let key = count.quiet(at: ProcessInfo.processInfo.systemUptime) else { return }
            knocked(key)
        } : nil
    }
    private func knocked(_ k: KnockKey) {
        guard let a = config.knock.action(k, app: NSWorkspace.shared.frontmostApplication?.bundleIdentifier) else { return }
        hint.show(.ran(a, nil), config.hint == .pad ? .notch : config.hint, touch.layout)
        PadRunner.run(a)
    }
}

/// What the engine tells the settings window while it is teaching. Never an action, and nothing is done because of it.
enum PadTalk { static func send(_ what: String, _ text: String) { DistributedNotificationCenter.default().postNotificationName(Notification.Name("dev.driftlight.pad"), object: "\(what)|\(text)", userInfo: nil, deliverImmediately: true) } }

// MARK: - Pointer

/// Taking a move out of the event stream does not stop the pointer, macOS has moved it already. This does.
private enum PointerHold {
    private static let allowed: Void = {  // an app in the background may hold the pointer only with this set
        typealias Main = @convention(c) () -> Int32
        typealias Set = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32
        let all = UnsafeMutableRawPointer(bitPattern: -2)
        guard let m = dlsym(all, "CGSMainConnectionID"), let s = dlsym(all, "CGSSetConnectionProperty") else { return }
        let id = unsafeBitCast(m, to: Main.self)()
        _ = unsafeBitCast(s, to: Set.self)(id, id, "SetsCursorInBackground" as CFString, kCFBooleanTrue)
    }()
    private static var safety: Timer?, at: CGPoint?
    /// In case macOS moves it anyway.
    static func pin() { if let at, let now = CGEvent(source: nil)?.location, hypot(now.x - at.x, now.y - at.y) > 2 { CGWarpMouseCursorPosition(at) } }
    static func set(_ on: Bool) {
        _ = allowed
        CGAssociateMouseAndMouseCursorPosition(on ? 0 : 1)
        at = on ? CGEvent(source: nil)?.location : nil
        safety?.invalidate()
        // if the finger's end is ever missed, the pointer must not stay stuck
        safety = on ? .scheduledTimer(withTimeInterval: 1, repeats: true) { _ in PadEngine.shared.checkPointer() } : nil
    }
}
extension PadEngine { fileprivate func checkPointer() { if ProcessInfo.processInfo.systemUptime - lastFrame > 1.5 { cancel(); letGo() } } }

// MARK: - Trackpad

/// Finger positions from MultitouchSupport, the only source there is for them. Without it the pad stays off.
private enum PadFrames {
    static var sink: (([CGPoint]) -> Void)?
    typealias Callback = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Int32
    private static let lib = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_NOW)
    private static func f<T>(_ n: String, _ t: T.Type) -> T? { lib.flatMap { dlsym($0, n) }.map { unsafeBitCast($0, to: t) } }
    private static let list = f("MTDeviceCreateList", (@convention(c) () -> Unmanaged<CFArray>?).self), add = f("MTRegisterContactFrameCallback", (@convention(c) (UnsafeMutableRawPointer, Callback) -> Void).self)
    private static let remove = f("MTUnregisterContactFrameCallback", (@convention(c) (UnsafeMutableRawPointer, Callback) -> Void).self), run = f("MTDeviceStart", (@convention(c) (UnsafeMutableRawPointer, Int32) -> Void).self)
    private static let end = f("MTDeviceStop", (@convention(c) (UnsafeMutableRawPointer) -> Void).self)

    private static func each(_ a: CFArray, _ body: (UnsafeMutableRawPointer) -> Void) { for i in 0..<CFArrayGetCount(a) { if let d = CFArrayGetValueAtIndex(a, i) { body(UnsafeMutableRawPointer(mutating: d)) } } }
    static func start() -> CFArray? {
        guard let list, let add, remove != nil, let run, let a = list()?.takeRetainedValue(), CFArrayGetCount(a) > 0 else { return nil }
        each(a) { add($0, padFrame); run($0, 0) }
        return a
    }
    /// Every list has device objects of its own, so stopping these leaves the middle click's running.
    static func stop(_ a: CFArray) { each(a) { remove?($0, padFrame); end?($0) } }

    /// 96 bytes a finger: its state at 20, its place at 32 and 36. Anything outside the pad means Apple changed this: then nothing is read.
    static func read(_ raw: UnsafeMutableRawPointer?, _ n: Int) -> [CGPoint]? {
        guard n > 0 else { return [] }
        guard let raw, n <= 20 else { return nil }
        var out: [CGPoint] = []
        for i in 0..<n {
            let b = raw + i * 96, state = b.loadUnaligned(fromByteOffset: 20, as: Int32.self), x = b.loadUnaligned(fromByteOffset: 32, as: Float.self), y = b.loadUnaligned(fromByteOffset: 36, as: Float.self)
            guard x.isFinite, y.isFinite, (-0.2...1.2).contains(x), (-0.2...1.2).contains(y), (0...7).contains(state) else { return nil }
            if (3...4).contains(state) { out.append(CGPoint(x: min(1, max(0, Double(x))), y: min(1, max(0, Double(y))))) }  // 3 landing, 4 touching; the rest hover or leave
        }
        return out
    }
}
private func padFrame(_ d: UnsafeMutableRawPointer?, _ touches: UnsafeMutableRawPointer?, _ n: Int32, _ t: Double, _ f: Int32) -> Int32 {
    guard let p = PadFrames.read(touches, Int(n)) else { return 0 }
    DispatchQueue.main.async { PadFrames.sink?(p) }
    return 0
}

// MARK: - Motion sensor

/// The accelerometer and gyroscope of an Apple silicon MacBook, read without any permission. Runs on a thread of its own.
final class KnockSensor {
    private(set) var works = false, readings = 0
    var noise: Double { ear.noise }
    private var devices: [IOHIDDevice] = [], buffers: [UnsafeMutablePointer<UInt8>] = [], ear: KnockEar, spin = [0.0, 0.0, 0.0], loop: CFRunLoop?
    private let found: (KnockHeard) -> Void
    private static var open = 0  // main thread

    init(_ sensitivity: Double, _ found: @escaping (KnockHeard) -> Void) {
        ear = KnockEar(sensitivity: sensitivity); self.found = found
        Self.rate(1000)
        for usage in [3, 9] {
            guard let s = Self.service("AppleSPUHIDDevice", usage), let d = IOHIDDeviceCreate(nil, s), IOHIDDeviceOpen(d, 0) == kIOReturnSuccess else { continue }
            devices.append(d); buffers.append(.allocate(capacity: 64)); IOObjectRelease(s)
        }
        works = devices.count == 2
        guard works else { return }
        Self.open += 1
        let ready = DispatchSemaphore(value: 0), me = Unmanaged.passUnretained(self).toOpaque()
        let devices = devices, buffers = buffers
        let t = Thread { [self] in  // keeps this alive until `stop`
            loop = CFRunLoopGetCurrent()
            for (d, b) in zip(devices, buffers) {
                IOHIDDeviceRegisterInputReportCallback(d, b, 64, { me, _, sender, _, _, r, n in
                    guard let me, n >= 18 else { return }
                    let s = Unmanaged<KnockSensor>.fromOpaque(me).takeUnretainedValue()
                    let v = (0..<3).map { i in Double(UnsafeRawPointer(r).loadUnaligned(fromByteOffset: 6 + i * 4, as: Int32.self)) / 65536 }
                    s.hear(v, spin: sender == Unmanaged.passUnretained(s.devices[1]).toOpaque())
                }, me)
                IOHIDDeviceScheduleWithRunLoop(d, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
            }
            ready.signal()
            CFRunLoopRun()
            for d in devices { IOHIDDeviceUnscheduleFromRunLoop(d, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue); IOHIDDeviceClose(d, 0) }
            buffers.forEach { $0.deallocate() }
            DispatchQueue.main.async { if Self.open == 0 { Self.rate(0) } }  // a new one may have started meanwhile
        }
        t.name = "Driftlight knocks"; t.qualityOfService = .userInteractive; t.start(); ready.wait()
    }
    /// Has to be called: the thread above holds on to this object.
    func stop() {
        guard let loop else { return }
        self.loop = nil; works = false; Self.open -= 1
        CFRunLoopPerformBlock(loop, CFRunLoopMode.defaultMode.rawValue) { CFRunLoopStop(CFRunLoopGetCurrent()) }
        CFRunLoopWakeUp(loop)
    }
    private func hear(_ v: [Double], spin isSpin: Bool) {
        if isSpin { spin = v; return }
        readings += 1
        guard let k = ear.hear(v, spin, at: ProcessInfo.processInfo.systemUptime) else { return }
        DispatchQueue.main.async { [found] in found(k) }
    }
    private static func service(_ name: String, _ usage: Int) -> io_service_t? {
        var it: io_iterator_t = 0, hit: io_service_t?
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(name), &it) == KERN_SUCCESS else { return nil }
        while case let s = IOIteratorNext(it), s != 0 {
            if hit == nil, IORegistryEntryCreateCFProperty(s, "PrimaryUsagePage" as CFString, nil, 0)?.takeRetainedValue() as? Int == 0xFF00, IORegistryEntryCreateCFProperty(s, "PrimaryUsage" as CFString, nil, 0)?.takeRetainedValue() as? Int == usage { hit = s } else { IOObjectRelease(s) }
        }
        IOObjectRelease(it)
        return hit
    }
    /// Microseconds between readings. 0 gives the sensor back to macOS.
    private static func rate(_ us: Int) {
        for usage in [3, 9] {
            guard let s = service("AppleSPUHIDDriver", usage) else { continue }
            if us > 0 { for k in ["SensorPropertyReportingState", "SensorPropertyPowerState"] { IORegistryEntrySetCFProperty(s, k as CFString, 1 as CFNumber) } }
            IORegistryEntrySetCFProperty(s, "ReportInterval" as CFString, us as CFNumber); IOObjectRelease(s)
        }
    }
}

// MARK: - Check (--pad-check <file> [seconds])

/// The real trackpad driver, sensor, volume, brightness and key presses, for a few seconds, beside the running app. Every value is put
/// back, and the keys it presses are caught again before any app gets them.
extension PadEngine {
    func check(to file: String, listen seconds: Double) {
        var lines: [String] = [], bad = 0
        func say(_ ok: Bool, _ what: String) { if !ok { bad += 1 }; lines.append((ok ? "ok   " : "BAD  ") + what) }
        func wait(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
        let mouse = CGEvent(source: nil)?.location ?? .zero

        say(AXIsProcessTrusted(), "Accessibility")
        // keys: caught by a tap of our own
        var caught: [(Int64, UInt64)] = []
        let net = EventTap(mask: 1 << CGEventMask(CGEventType.keyDown.rawValue) | 1 << CGEventMask(CGEventType.keyUp.rawValue), handler: { t, e in
            guard OwnKeyEvent.isPosted(e) else { return Unmanaged.passUnretained(e) }
            if t == .keyDown { caught.append((e.getIntegerValueField(.keyboardEventKeycode), e.flags.rawValue & 0xFF_0000)) }
            return nil
        }, rearm: { true })
        say(net.install(), "key tap")
        if net.isInstalled {
            let combos = ["cmd+c", "ctrl+tab", "cmd+shift+z", "left", "f5"]
            combos.forEach { PadRunner.press(KeyCombo($0)!) }; wait(0.3)
            say(caught.map(\.0) == combos.map { Int64(KeyCombo($0)!.code) }, "keys arrive in order: \(caught.map(\.0))")
            say(caught.count == 5 && caught[0].1 == CGEventFlags.maskCommand.rawValue && caught[1].1 == CGEventFlags.maskControl.rawValue && caught[2].1 == CGEventFlags([.maskCommand, .maskShift]).rawValue, "with exactly their own modifiers: \(caught.map { String($0.1, radix: 16) })")
            caught = []; PadRunner.run(PadAction(.text, "héllo 世界 👋")); wait(0.2)
            say(!caught.isEmpty, "typed text goes out")
        }
        net.stop()
        // sliders on the real thing
        for (name, k) in [("volume", PadSlide.volume), ("brightness", .brightness)] {
            guard let was = PadRunner.level(k) else { lines.append("     \(name): this output or screen has none"); continue }
            let to = was > 0.5 ? was - 0.1 : was + 0.1
            PadRunner.set(k, to); wait(0.25)
            let now = PadRunner.level(k) ?? -1
            PadRunner.set(k, was); wait(0.25)
            say(abs(now - to) < 0.04, String(format: "\(name) %.2f to %.2f, got %.2f, back at %.2f", was, to, now, PadRunner.level(k) ?? -1))
        }
        // the engine, with made up fingers
        config = PadConfig(); config.on = true; config.ticks = false; config.hint = .notch
        config.layouts[0].buttons = [PadButton(PadAction(.nothing)), PadButton(PadAction(.nothing))]
        config.layouts[0].right = PadSlider(.volume); config.layouts[0].bottom = PadSlider(.off); config.layouts[0].shapes[0].action = PadAction(.nothing)
        held = true; checking = true
        let v = PadRunner.volume()
        for i in 0...10 { frame([CGPoint(x: 0.97, y: 0.5 - Double(i) * 0.02)]); wait(0.016) }
        say(holding, "the pointer is held while a finger is on an edge")
        CGWarpMouseCursorPosition(CGPoint(x: mouse.x + 40, y: mouse.y)); frame([CGPoint(x: 0.97, y: 0.29)]); wait(0.1)
        say(hypot((CGEvent(source: nil)?.location.x ?? 0) - mouse.x, (CGEvent(source: nil)?.location.y ?? 0) - mouse.y) < 3, "and put back when something moves it")
        if let v, let now = PadRunner.volume(), v > 0.3 { say(now < v - 0.1, String(format: "sliding down lowers the volume, %.2f to %.2f", v, now)) }
        wait(0.8)  // time for a picture
        frame([]); wait(0.05)
        say(!holding, "lifting lets the pointer go")
        if let v { PadRunner.set(.volume, v) }
        frame([CGPoint(x: 0.2, y: 0.95)]); wait(0.6); frame([CGPoint(x: 0.8, y: 0.95)]); wait(0.6); frame([]); wait(0.4)
        for p in PadDrawing.circle(from: 1.4, clockwise: true) { frame([p]); wait(0.012) }
        wait(0.5); frame([]); wait(1.2)
        frame([CGPoint(x: 0.97, y: 0.5)]); frame([CGPoint(x: 0.97, y: 0.6)]); wait(0.05)
        let stuck = holding; wait(2.8)
        say(stuck && !holding, "a finger whose end is missed does not hold the pointer for ever")
        if let v { PadRunner.set(.volume, v) }
        held = false; touch = PadTouch(); hint.hide(); letGo()
        // drivers
        var frames = 0, most = 0
        PadFrames.sink = { frames += 1; most = max(most, $0.count) }
        let p = PadFrames.start()
        say(p != nil, "trackpads: \(p.map { CFArrayGetCount($0) } ?? 0)")
        var knocks: [Double] = []
        let s = KnockSensor(0.5) { knocks.append($0.force) }
        say(s.works, "motion sensor opens"); wait(seconds)
        let n = s.readings; s.stop(); wait(0.2)
        say(Double(n) > 500 * seconds, "\(Int(Double(n) / seconds)) readings a second")
        say(s.readings - n < 100, "and it stops when told to")
        s.stop(); let second = KnockSensor(0.5) { _ in }; wait(0.8); let m = second.readings; second.stop()
        say(m > 300, "one opened right after another was closed keeps getting readings (\(m))")
        config.layouts[0].buttons = [PadButton(PadAction(.volumeDown))]; let loud = PadRunner.volume(); held = true; checking = true
        frame([CGPoint(x: 0.5, y: 0.95)]); wait(0.1); lastFrame -= 5; wait(1.4)
        say(!holding && PadRunner.volume() == loud, "a trackpad that disappears under a finger runs no button")
        held = false; cancel(); hint.hide()
        lines.append("     in \(Int(seconds)) s: \(frames) touch frames, at most \(most) fingers; \(knocks.count) bumps sharp enough to be knocks, before leaving out typing: \(knocks.map { String(format: "%.2f", $0) })")
        lines.append(String(format: "     usual shaking %.4f g", s.noise))
        if let p { PadFrames.stop(p) }
        lines.append("pad check, failures \(bad)")
        try? lines.joined(separator: "\n").appending("\n").write(toFile: file, atomically: true, encoding: .utf8)
    }
}
