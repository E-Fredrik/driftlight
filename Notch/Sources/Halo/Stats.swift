import AppKit
import IOKit
import SwiftUI

/// One look at the Mac. A value that cannot be read on this Mac is nil and its place stays empty.
struct Vitals: Equatable {
    var cpu = 0.0                          // 0...1 of all cores
    var gpu: Double?
    var memoryUsed: UInt64 = 0, memoryTotal = ProcessInfo.processInfo.physicalMemory
    var cpuTemperature: Double?, gpuTemperature: Double?
    var fan: Double?, watts: Double?
    var down: Double?, up: Double?         // bytes a second
    var busiest: Busy?
    var memory: Double { memoryTotal == 0 ? 0 : Double(memoryUsed) / Double(memoryTotal) }

    struct Busy: Equatable { var app: String, cores: Double }  // cores = 1 means one core fully used

    static func percent(_ v: Double?) -> String { v.map { "\(Int((min(max($0, 0), 1) * 100).rounded()))%" } ?? "-" }
    static func degrees(_ v: Double?) -> String { v.map { "\(Int($0.rounded()))°" } ?? "" }
    static func gigabytes(_ b: UInt64) -> String { String(format: "%.1f GB", Double(b) / 1_073_741_824) }

    static let hot = 95.0  // from here the ring and the menu bar number turn orange
}

/// Apple's sensor chip, read the way any app may: open, ask for a key, get bytes. Nothing is ever written to it.
final class SMC {
    private struct Message {  // the kernel's SMCParamStruct, 80 bytes
        var key: UInt32 = 0
        var version: (UInt8, UInt8, UInt8, UInt8, UInt16) = (0, 0, 0, 0, 0)
        var limits: (UInt16, UInt16, UInt32, UInt32, UInt32) = (0, 0, 0, 0, 0)
        var size: UInt32 = 0, type: UInt32 = 0, attributes: UInt8 = 0, pad: (UInt8, UInt8, UInt8) = (0, 0, 0)
        var result: UInt8 = 0, status: UInt8 = 0, command: UInt8 = 0, index: UInt32 = 0
        var bytes: (UInt64, UInt64, UInt64, UInt64) = (0, 0, 0, 0)
    }
    struct Key { let name: String; fileprivate let code: UInt32, size: UInt32 }
    private var port: io_connect_t = 0

    init?() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard MemoryLayout<Message>.stride == 80, service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service, mach_task_self_, 0, &port) == kIOReturnSuccess else { return nil }
    }
    deinit { IOServiceClose(port) }

    private func ask(_ m: Message) -> Message? {
        var input = m, output = Message(), size = 80
        guard IOConnectCallStructMethod(port, 2, &input, 80, &output, &size) == kIOReturnSuccess, output.result == 0 else { return nil }
        return output
    }
    private static func code(_ s: String) -> UInt32 { s.utf8.reduce(0) { $0 << 8 | UInt32($1) } }

    /// A decimal key ready to be read again and again; nil when this Mac has none by that name.
    func key(_ name: String) -> Key? {
        var m = Message(); m.key = Self.code(name); m.command = 9
        guard let info = ask(m), info.type == Self.code("flt "), info.size == 4 else { return nil }
        return Key(name: name, code: m.key, size: 4)
    }
    func value(_ k: Key) -> Double? {
        var m = Message(); m.key = k.code; m.size = k.size; m.command = 5
        guard let r = ask(m) else { return nil }
        let v = Double(Float(bitPattern: UInt32(truncatingIfNeeded: r.bytes.0)))
        return v.isFinite ? v : nil
    }
    /// Every key whose name starts with one of `prefixes`. Walks a few thousand keys, so ask once.
    func keys(startingWith prefixes: [String]) -> [Key] {
        var m = Message(); m.key = Self.code("#KEY"); m.command = 5; m.size = 4
        guard let r = ask(m) else { return [] }
        let count = min(UInt32(truncatingIfNeeded: r.bytes.0).byteSwapped, 20_000)
        return (0..<count).compactMap { i in
            var q = Message(); q.command = 8; q.index = i
            guard let k = ask(q)?.key else { return nil }
            let name = String(decoding: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: k >> $0) }, as: UTF8.self)
            return prefixes.contains(where: name.hasPrefix) ? key(name) : nil
        }
    }
}

/// Reads everything on its own queue. Rates (CPU, busiest app) need two looks, so the first one is only a start.
final class Sensors: @unchecked Sendable {
    static let queue = DispatchQueue(label: "dev.halo.stats", qos: .utility)
    private lazy var smc = SMC()
    private lazy var chips = smc?.keys(startingWith: ["Tp", "Te", "Tf", "Tg"]) ?? []
    /// Performance cores name their sensors Tp (Tf on some chips). Efficiency cores (Te) only count when there is nothing else.
    private lazy var cpuKeys: [SMC.Key] = { let fast = chips.filter { $0.name.hasPrefix("Tp") || $0.name.hasPrefix("Tf") }; return fast.isEmpty ? chips.filter { $0.name.hasPrefix("Te") } : fast }()
    private lazy var gpuKeys = chips.filter { $0.name.hasPrefix("Tg") }
    private lazy var fanKey = smc?.key("F0Ac")
    private lazy var wattKey = smc?.key("PSTR")
    private var ticks: (busy: UInt64, all: UInt64)?
    private var times: (at: UInt64, byProcess: [pid_t: UInt64])?
    private var traffic: (at: UInt64, down: UInt64, up: UInt64)?
    private var smoothCPU: Double?, smoothGPU: Double?

    /// Sensors of sleeping cores answer 0 or nonsense, so only believable values count. The hottest one is the reading.
    static func hottest(_ values: [Double]) -> Double? { values.filter { $0 > 10 && $0 < 125 }.max() }
    /// Core sensors jump 10 degrees in a second. This follows the trend: most of a real change shows after a few looks.
    static func smooth(_ old: Double?, _ new: Double?) -> Double? { new.map { n in old.map { $0 + (n - $0) * 0.4 } ?? n } }

    func read(apps: Bool) -> Vitals {
        var v = Vitals()
        v.cpu = cpuLoad(); v.gpu = gpuLoad(); v.memoryUsed = memoryUsed()
        (v.down, v.up) = network()
        if let smc {
            smoothCPU = Self.smooth(smoothCPU, Self.hottest(cpuKeys.compactMap(smc.value)))
            smoothGPU = Self.smooth(smoothGPU, Self.hottest(gpuKeys.compactMap(smc.value)))
            v.cpuTemperature = smoothCPU; v.gpuTemperature = smoothGPU
            v.fan = fanKey.flatMap(smc.value); v.watts = wattKey.flatMap(smc.value)
        }
        if apps { v.busiest = busiest() } else { times = nil }
        return v
    }

    /// Rates measured across a pause would mix old and new, and an old temperature must not drag a new one.
    func rest() { ticks = nil; times = nil; traffic = nil; smoothCPU = nil; smoothGPU = nil }

    private func cpuLoad() -> Double {
        var info = host_cpu_load_info(), count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let ok = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(Self.host, HOST_CPU_LOAD_INFO, $0, &count) } }
        guard ok == KERN_SUCCESS else { return 0 }
        let t = info.cpu_ticks, busy = UInt64(t.0) + UInt64(t.1) + UInt64(t.3), all = busy + UInt64(t.2)  // user, system, idle, nice
        defer { ticks = (busy, all) }
        guard let old = ticks, all > old.all, busy >= old.busy else { return 0 }
        return Double(busy - old.busy) / Double(all - old.all)
    }
    private static let host = mach_host_self()  // each call hands out another port reference, so keep one

    private func gpuLoad() -> Double? {
        var list: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &list) == kIOReturnSuccess else { return nil }
        defer { IOObjectRelease(list) }
        var most: Double?
        while case let s = IOIteratorNext(list), s != 0 {
            defer { IOObjectRelease(s) }
            guard let d = IORegistryEntryCreateCFProperty(s, "PerformanceStatistics" as CFString, nil, 0)?.takeRetainedValue() as? [String: Any],
                  let p = (d["Device Utilization %"] as? NSNumber)?.doubleValue else { continue }
            most = max(most ?? 0, p / 100)
        }
        return most
    }

    /// The same sum as "Memory Used" in Activity Monitor: apps, plus what the system pins, plus what is compressed.
    private func memoryUsed() -> UInt64 {
        var info = vm_statistics64(), count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let ok = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(Self.host, HOST_VM_INFO64, $0, &count) } }
        guard ok == KERN_SUCCESS else { return 0 }
        let apps = UInt64(info.internal_page_count) - min(UInt64(info.internal_page_count), UInt64(info.purgeable_count))
        return (apps + UInt64(info.wire_count) + UInt64(info.compressor_page_count)) * UInt64(getpagesize())
    }

    /// Wi-Fi and Ethernet (en0, en1...). A VPN's traffic also passes through these, so counting it too would double it.
    private func network() -> (Double?, Double?) {
        var name: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0], size = 0
        guard sysctl(&name, 6, nil, &size, nil, 0) == 0, size > 0 else { return (nil, nil) }
        size += 4096  // the list can grow between the two calls
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&name, 6, &bytes, &size, nil, 0) == 0 else { return (nil, nil) }
        var down: UInt64 = 0, up: UInt64 = 0
        bytes.withUnsafeBytes { b in
            var at = 0
            while at + MemoryLayout<if_msghdr>.size <= size {
                let length = Int(b.loadUnaligned(fromByteOffset: at, as: UInt16.self))
                guard length > 0 else { break }
                if Int32(b[at + 3]) == RTM_IFINFO2, at + MemoryLayout<if_msghdr2>.size <= size {
                    let m = b.loadUnaligned(fromByteOffset: at, as: if_msghdr2.self)
                    var n = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                    if if_indextoname(UInt32(m.ifm_index), &n) != nil, String(cString: n).hasPrefix("en") { down += m.ifm_data.ifi_ibytes; up += m.ifm_data.ifi_obytes }
                }
                at += length
            }
        }
        let now = DispatchTime.now().uptimeNanoseconds
        defer { traffic = (now, down, up) }
        guard let old = traffic, now > old.at, down >= old.down, up >= old.up else { return (nil, nil) }  // an adapter was unplugged
        let s = Double(now - old.at) / 1e9
        return (Double(down - old.down) / s, Double(up - old.up) / s)
    }

    /// Other users' and system processes keep their times to themselves, so this is the busiest of your own apps.
    private func busiest() -> Vitals.Busy? {
        var ids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 64)
        let n = Int(proc_listallpids(&ids, Int32(ids.count * MemoryLayout<pid_t>.size)))
        let now = mach_absolute_time()
        var used: [pid_t: UInt64] = [:]
        for id in ids.prefix(max(0, n)) where id > 0 {
            var r = rusage_info_v2()
            let ok = withUnsafeMutablePointer(to: &r) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(id, RUSAGE_INFO_V2, $0) } }
            if ok == 0 { used[id] = r.ri_user_time + r.ri_system_time }  // same unit as mach_absolute_time
        }
        defer { times = (now, used) }
        guard let old = times, now > old.at else { return nil }
        var apps: [String: Double] = [:]
        for (id, t) in used {
            guard let was = old.byProcess[id], t > was else { continue }
            apps[Self.app(id), default: 0] += Double(t - was) / Double(now - old.at)
        }
        return apps.max { $0.value < $1.value }.map { Vitals.Busy(app: $0.key, cores: $0.value) }
    }

    private static func app(_ id: pid_t) -> String {
        var b = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(id, &b, UInt32(b.count)) > 0 ? name(path: String(cString: b)) : "Another app"
    }
    /// Helpers count for the app they sit in: ".../Google Chrome.app/.../Google Chrome Helper" is Google Chrome.
    static func name(path: String) -> String {
        let parts = path.split(separator: "/")
        return parts.first { $0.hasSuffix(".app") }.map { String($0.dropLast(4)) } ?? parts.last.map(String.init) ?? "Another app"
    }
}

/// Decides when to look: never while nothing shows the numbers or the Mac is locked or asleep.
@MainActor
enum Stats {
    enum Need: Equatable { case nothing, menuBar, page
        /// The page also names the busiest app, which costs more, so it is only done while someone is looking.
        var seconds: Double? { switch self { case .nothing: nil; case .menuBar: 3; case .page: 1.5 } }
    }
    private static let sensors = Sensors()
    private static var timer: Timer?, need = Need.nothing

    static func want(_ new: Need) {
        guard new != need else { return }
        need = new
        timer?.invalidate(); timer = nil
        guard let every = new.seconds else { Sensors.queue.async { sensors.rest() }; return }
        look()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { if need == new { look() } }  // the second look gives the first CPU number
        let t = Timer(timeInterval: every, repeats: true) { _ in MainActor.assumeIsolated { look() } }
        t.tolerance = every * 0.2
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private static func look() {
        let asked = need
        Sensors.queue.async {
            let v = sensors.read(apps: asked == .page)
            DispatchQueue.main.async {
                guard need != .nothing else { return }
                Store.shared.vitals = v
            }
        }
    }
}

// MARK: - Views

struct Gauge: View {
    let title: String, value: Double?, detail: String, warm: Bool, tint: Color
    var body: some View {
        HStack(spacing: 8) {
            ZStack {
                Circle().stroke(.white.opacity(0.16), lineWidth: 5)
                Circle().trim(from: 0, to: min(max(value ?? 0, 0), 1))
                    .stroke(warm ? .orange : tint, style: StrokeStyle(lineWidth: 5, lineCap: .round)).rotationEffect(.degrees(-90))
                Text(Vitals.percent(value)).font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit()).minimumScaleFactor(0.7).lineLimit(1).padding(.horizontal, 6)
            }.frame(width: 52, height: 52).animation(.smooth(duration: 0.6), value: value)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 11, weight: .semibold, design: .rounded)).foregroundStyle(.white.opacity(0.65))
                Text(detail).font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit()).foregroundStyle(warm ? .orange : .white).lineLimit(1).fixedSize()
            }
        }
        .accessibilityElement().accessibilityLabel("\(title) \(Vitals.percent(value)), \(detail)")
    }
}

/// The notch's Mac page, and what the menu bar numbers open.
struct StatsPage: View {
    let store: Store
    var body: some View {
        let v = store.vitals ?? Vitals()
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 0) {
                Gauge(title: "CPU", value: store.vitals == nil ? nil : v.cpu, detail: Vitals.degrees(v.cpuTemperature), warm: (v.cpuTemperature ?? 0) >= Vitals.hot, tint: store.accent)
                Spacer(minLength: 6)
                Gauge(title: "GPU", value: v.gpu, detail: Vitals.degrees(v.gpuTemperature), warm: (v.gpuTemperature ?? 0) >= Vitals.hot, tint: store.accent)
                Spacer(minLength: 6)
                Gauge(title: "Memory", value: store.vitals == nil ? nil : v.memory, detail: Vitals.gigabytes(v.memoryUsed), warm: false, tint: store.accent)
            }
            HStack(spacing: 12) {
                if let b = v.busiest, b.cores >= 0.05 {
                    Text("\(Text("Busiest").foregroundStyle(.white.opacity(0.65))) \(b.app)").lineLimit(1).help("\(b.app) uses \(String(format: "%.1f", b.cores)) CPU cores")
                }
                Spacer(minLength: 0)
                if let f = v.fan { Label(f < 1 ? "Fan off" : "\(Int(f)) rpm", systemImage: "fan.fill").fixedSize() }
                if let w = v.watts { Label("\(Int(w.rounded())) W", systemImage: "bolt.fill").fixedSize() }
            }
            .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit()).labelStyle(Tight())
        }
        .foregroundStyle(.white).frame(maxHeight: .infinity)
    }

    private struct Tight: LabelStyle {
        func makeBody(configuration: Configuration) -> some View { HStack(spacing: 4) { configuration.icon.foregroundStyle(.white.opacity(0.65)); configuration.title } }
    }
}

// MARK: - Menu bar

extension Reading {
    func text(_ v: Vitals) -> String {
        func heat(_ d: Double?) -> String { d == nil ? "-" : Vitals.degrees(d) }
        switch self {
        case .cpuHeat: return heat(v.cpuTemperature)
        case .gpuHeat: return heat(v.gpuTemperature)
        case .cpu: return Vitals.percent(v.cpu)
        case .gpu: return Vitals.percent(v.gpu)
        case .memory: return Vitals.percent(v.memory)
        case .memoryUsed: return String(format: "%.1fG", Double(v.memoryUsed) / 1_073_741_824)
        case .power: return v.watts.map { "\(Int($0.rounded()))W" } ?? "-"
        case .fan: return v.fan.map { String(Int($0)) } ?? "-"
        case .down: return "↓" + Self.speed(v.down)
        case .up: return "↑" + Self.speed(v.up)
        }
    }
    func isHot(_ v: Vitals) -> Bool { switch self { case .cpuHeat: (v.cpuTemperature ?? 0) >= Vitals.hot; case .gpuHeat: (v.gpuTemperature ?? 0) >= Vitals.hot; default: false } }

    /// Bytes a second in at most three digits and a letter.
    static func speed(_ b: Double?) -> String {
        guard let b else { return "-" }
        if b < 999_500 { return "\(Int((max(b, 0) / 1000).rounded()))K" }
        return b < 9_950_000 ? String(format: "%.1fM", b / 1_000_000) : "\(min(999, Int((b / 1_000_000).rounded())))M"
    }
}

/// The numbers in the menu bar, stacked the way `store.barLayout` says. A click opens the full page and the editor.
@MainActor
final class StatsBar: NSObject, NSPopoverDelegate {
    private var item: NSStatusItem?
    private var popover: NSPopover?

    func refresh(_ store: Store) {
        guard store.statsOn else {
            popover?.close()
            if let item { NSStatusBar.system.removeStatusItem(item) }
            item = nil
            return
        }
        if item == nil {
            let i = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            i.autosaveName = "dev.halo.stats"
            i.button?.target = self; i.button?.action = #selector(toggle)
            item = i
        }
        let v = store.vitals ?? Vitals()
        item?.button?.image = Self.picture(v, store.barLayout, labels: store.barLabels)
        let words = store.barLayout.columns.joined().map { "\($0.title) \($0.text(v))" }.joined(separator: ", ")
        item?.button?.setAccessibilityLabel(words.isEmpty ? "Mac stats" : words); item?.button?.toolTip = words
    }

    @objc private func toggle() {
        if let popover { popover.close(); return }
        guard let button = item?.button else { return }
        // the tools have the full panel: ask for it right under these numbers
        if App.packed, !NSRunningApplication.runningApplications(withBundleIdentifier: "dev.driftlight.tools").isEmpty {
            let r = Self.place(button.window?.frame ?? .zero, mouse: NSEvent.mouseLocation, screens: NSScreen.screens.map { ($0.frame, $0.visibleFrame) })
            DistributedNotificationCenter.default().postNotificationName(Notification.Name("dev.driftlight.tools"), object: "panel||\(r.minX),\(r.minY),\(r.width),\(r.height)", userInfo: nil, deliverImmediately: true)
            return
        }
        let p = NSPopover(), host = NSHostingController(rootView: StatsPopover(store: .shared))
        host.sizingOptions = .preferredContentSize
        p.behavior = .transient; p.delegate = self
        p.appearance = NSAppearance(named: .darkAqua)
        p.contentViewController = host
        popover = p
        Store.shared.statsOpen = true
        p.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }
    /// Where the numbers were clicked. With several screens each has its own menu bar, but the item only knows one place: then the
    /// pointer tells where it is.
    static func place(_ item: NSRect, mouse: NSPoint, screens: [(frame: NSRect, visible: NSRect)]) -> NSRect {
        if item.insetBy(dx: -4, dy: -4).contains(mouse) { return item }
        guard let s = screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) else { return item }
        let bar = max(s.frame.maxY - s.visible.maxY, 22), w = max(item.width, 24)
        return NSRect(x: mouse.x - w / 2, y: s.frame.maxY - bar, width: w, height: bar)
    }

    func popoverDidClose(_ n: Notification) { popover = nil; Store.shared.statsOpen = false }

    /// Drawn when shown, so the text follows the menu bar's own light or dark look.
    static func picture(_ v: Vitals, _ layout: BarLayout, labels: Bool) -> NSImage {
        guard !layout.columns.isEmpty else {  // nothing chosen: still something to click
            let i = NSImage(systemSymbolName: "gauge.with.needle", accessibilityDescription: "Mac stats") ?? NSImage()
            i.isTemplate = true
            return i
        }
        func font(_ s: CGFloat, _ w: NSFont.Weight) -> NSFont {
            let f = NSFont.monospacedDigitSystemFont(ofSize: s, weight: w)
            return f.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: s) } ?? f
        }
        func width(_ s: String, _ f: NSFont) -> CGFloat { s.isEmpty ? 0 : ceil((s as NSString).size(withAttributes: [.font: f]).width) }
        let height: CGFloat = 22, gap: CGFloat = 7, space: CGFloat = 3
        let columns = layout.columns.map { rows -> (rows: [Reading], number: NSFont, name: NSFont, names: CGFloat, width: CGFloat) in
            let number = font(rows.count == 2 ? 10.5 : 13, .bold), name = font(rows.count == 2 ? 8.5 : 9.5, .semibold)
            let names = labels ? rows.map { width($0.label, name) }.max() ?? 0 : 0
            return (rows, number, name, names, (names > 0 ? names + space : 0) + (rows.map { width($0.widest, number) }.max() ?? 0))
        }
        let size = NSSize(width: columns.reduce(0) { $0 + $1.width } + gap * CGFloat(columns.count - 1), height: height)
        return NSImage(size: size, flipped: true) { _ in
            var x: CGFloat = 0
            for c in columns {
                for (n, r) in c.rows.enumerated() {
                    let middle = c.rows.count == 2 ? (n == 0 ? 5.8 : 16.2) : height / 2
                    func draw(_ s: String, _ f: NSFont, _ color: NSColor, x: CGFloat) {
                        // centred on the digits' own height, so two rows sit evenly in the bar
                        (s as NSString).draw(at: NSPoint(x: x, y: middle + f.capHeight / 2 - f.ascender), withAttributes: [.font: f, .foregroundColor: color])
                    }
                    if labels { draw(r.label, c.name, .labelColor.withAlphaComponent(0.7), x: x) }
                    let t = r.text(v)
                    draw(t, c.number, r.isHot(v) ? .systemOrange : .labelColor, x: x + c.width - width(t, c.number))
                }
                x += c.width + gap
            }
            return true
        }
    }
}

struct StatsPopover: View {
    @Bindable var store: Store
    @State var editing = false
    var body: some View {
        VStack(spacing: 14) {
            StatsPage(store: store).frame(height: 96)
            Button { editing.toggle() } label: { Label(editing ? "Done" : "Arrange the menu bar", systemImage: editing ? "checkmark" : "slider.horizontal.3").modifier(Chip()) }.buttonStyle(Press())
            if App.packed {
                if !NSRunningApplication.runningApplications(withBundleIdentifier: "com.vorssaint.utils").isEmpty {
                    Text("The full panel opens here once Vorssaint is closed.").font(.system(size: 11)).foregroundStyle(.white.opacity(0.65))
                    Button { SettingsWindow.openDriftlight("Tools") } label: { Text("Switch from Vorssaint…").modifier(Chip()) }.buttonStyle(Press())
                }
                Button { SettingsWindow.openDriftlight("Menu bar") } label: { Text("Settings…").modifier(Chip()) }.buttonStyle(Press())
            }
            if editing { BarEditor(layout: $store.barLayout, labels: $store.barLabels) }
        }
        .padding(18).frame(width: 372).background(.black.opacity(0.55)).environment(\.colorScheme, .dark)
    }
}
