import CoreGraphics
import Foundation

// Knocks on the palm rest, from the motion sensor inside the MacBook (about 800 readings a second). This file is the listening:
// what is a knock, on which side, and how many in a row. Reading the sensor and doing the work is in Tools/PadEngine.swift.

enum KnockSide: String, Codable, CaseIterable {
    case left = "L", right = "R", any = "A"  // any: not taught yet, so the side is unknown
    var title: String { switch self { case .left: "Left"; case .right: "Right"; case .any: "Anywhere" } }
}

struct KnockKey: Hashable {
    var side: KnockSide, count: Int, held = false
    var text: String { "\(side.rawValue)\(count)" + (held ? "+" : "") }
}

struct KnockLayout: Codable, Equatable, Identifiable {
    var app = "", name = "Everything", actions: [String: PadAction] = [:]  // KnockKey.text to action
    var id: String { app }
    func action(_ k: KnockKey) -> PadAction? { actions[k.text].flatMap { $0.isReady ? $0 : nil } }
    static let usual = KnockLayout(actions: ["L2": PadAction(.previous), "R2": PadAction(.next), "A2": PadAction(.playPause), "L3": PadAction(.missionControl), "R3": PadAction(.playPause),
                                             "L2+": PadAction(.lyrics), "R2+": PadAction(.nextLook)])
}

struct KnockConfig: Codable, Equatable {
    enum Hold: String, CaseIterable, Codable {
        case option, control, command, shift, fn
        var flag: CGEventFlags { switch self { case .option: .maskAlternate; case .control: .maskControl; case .command: .maskCommand; case .shift: .maskShift; case .fn: .maskSecondaryFn } }
        var title: String { switch self { case .option: "⌥ Option"; case .control: "⌃ Control"; case .command: "⌘ Command"; case .shift: "⇧ Shift"; case .fn: "fn" } }
    }
    var on = false, sensitivity = 0.5, hold = Hold.option, model: KnockModel?, layouts = [KnockLayout.usual]
    /// The app's own action, else the one for every app.
    func action(_ k: KnockKey, app: String?) -> PadAction? {
        (layouts.first { !$0.app.isEmpty && $0.app == app }?.action(k)) ?? layouts.first { $0.app.isEmpty }?.action(k)
    }
    /// Is it worth waiting for one more knock?
    func waits(after k: KnockKey, app: String?) -> Bool { (k.count + 1...3).contains { n in action(KnockKey(side: k.side, count: n, held: k.held), app: app) != nil } }

    init() {}
    enum CodingKeys: CodingKey { case on, sensitivity, hold, model, layouts }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        on = try c.decodeIfPresent(Bool.self, forKey: .on) ?? on
        if let s = try c.decodeIfPresent(Double.self, forKey: .sensitivity), s.isFinite { sensitivity = min(1, max(0, s)) }
        hold = (try c.decodeIfPresent(String.self, forKey: .hold)).flatMap(Hold.init) ?? hold
        model = try c.decodeIfPresent(KnockModel.self, forKey: .model).flatMap { $0.isSound ? $0 : nil }
        layouts = try c.decodeIfPresent([KnockLayout].self, forKey: .layouts) ?? layouts
        if !layouts.contains(where: { $0.app.isEmpty }) { layouts.insert(.usual, at: 0) }
    }
}

/// One knock as heard: how hard, and its marks for telling the sides apart.
struct KnockHeard { var time: Double, force: Double, marks: [Double] }

/// Finds short, sharp bumps. Moving the laptop, music and trucks outside last longer or never rise above the usual shaking.
struct KnockEar {
    static let before = 4, after = 40, marks = 24
    var sensitivity = 0.5
    /// In g, above the usual shaking.
    var least: Double { 0.16 * pow(0.1, sensitivity) }  // 0.16 to 0.016
    private(set) var noise = 0.004
    private var slow = [Double](repeating: 0, count: 6), started = 0
    private var recent: [[Double]] = [], taking: [[Double]]?, at = 0.0, quietUntil = -1.0

    /// Accelerometer in g, gyroscope in degrees a second.
    mutating func hear(_ a: [Double], _ g: [Double], at t: Double) -> KnockHeard? {
        let v = a + g
        guard v.count == 6, v.allSatisfy(\.isFinite) else { return nil }
        if started == 0 { slow = v }
        started += 1
        var h = [Double](repeating: 0, count: 6)
        let catching = taking != nil ? 0.004 : 0.06  // the resting value hardly follows during a bump, so its direction stays readable
        for i in 0..<6 { h[i] = v[i] - slow[i]; slow[i] += h[i] * catching }
        let e = (h[0] * h[0] + h[1] * h[1] + h[2] * h[2]).squareRoot()
        if var take = taking {
            take.append(h)
            guard take.count >= Self.before + Self.after else { taking = take; return nil }
            taking = nil; recent = []; slow = v
            let k = judge(take)
            quietUntil = t + (k == nil ? 0.3 : 0.045)  // the laptop is being moved: its swings are no knocks either
            return k
        }
        recent.append(h); if recent.count > Self.before { recent.removeFirst() }
        defer { noise += (min(e, noise * 4) - noise) * 0.0025 }
        if started > 200, t > quietUntil, e > max(least, noise * 7) { taking = recent; at = t }
        return nil
    }
    private func judge(_ s: [[Double]]) -> KnockHeard? {
        func size(_ r: [Double]) -> Double { (r[0] * r[0] + r[1] * r[1] + r[2] * r[2]).squareRoot() }
        let e = s.map(size), top = e.max() ?? 0, when = e.firstIndex(of: top) ?? 0
        let tail = e.suffix(12).reduce(0, +) / 12
        guard when < Self.before + 18, tail < top * 0.4 else { return nil }  // still shaking 40 ms later: a push, not a knock
        var m: [Double] = []
        for part in [0..<3, 3..<6] {
            let all = s.map { r in part.reduce(0) { $0 + r[$1] * r[$1] } }.reduce(0, +).squareRoot()
            for c in part { for w in [2..<8, 8..<14, 14..<26, 26..<44] { m.append(all > 0 ? w.reduce(0) { $0 + s[$1][c] } / (all * Double(w.count).squareRoot()) : 0) } }
        }
        return KnockHeard(time: at, force: top, marks: m)
    }
}

/// Learnt from a few knocks on each side. Every MacBook, desk and hand sounds a little different, so nothing is built in.
struct KnockModel: Codable, Equatable {
    var middle: [Double], weight: [Double], reach: Double  // reach: how far an ordinary knock is from the middle
    var isSound: Bool { middle.count == KnockEar.marks && weight.count == KnockEar.marks && (middle + weight).allSatisfy(\.isFinite) && reach.isFinite && reach > 0 }

    init?(left: [[Double]], right: [[Double]]) {
        guard left.count >= 3, right.count >= 3, (left + right).allSatisfy({ $0.count == KnockEar.marks }) else { return nil }
        func mean(_ r: [[Double]], _ i: Int) -> Double { r.reduce(0) { $0 + $1[i] } / Double(r.count) }
        var mid: [Double] = [], w: [Double] = [], far = 0.0
        for i in 0..<KnockEar.marks {
            let l = mean(left, i), r = mean(right, i)
            let spread = (left.reduce(0) { $0 + pow($1[i] - l, 2) } + right.reduce(0) { $0 + pow($1[i] - r, 2) }) / Double(left.count + right.count - 2)
            mid.append((l + r) / 2); w.append((r - l) / (spread + 0.004)); far += (r - l) / 2 * w[i]
        }
        guard far > 0 else { return nil }
        middle = mid; weight = w; reach = far
    }
    /// -1 is an ordinary left knock, 1 an ordinary right one.
    func lean(_ m: [Double]) -> Double { zip(m, zip(middle, weight)).reduce(0) { $0 + ($1.0 - $1.1.0) * $1.1.1 } / reach }
    static let sure = 0.25
    /// nil when it could be either: better nothing than the wrong thing.
    func side(_ m: [Double]) -> KnockSide? { let l = lean(m); return l > Self.sure ? .right : l < -Self.sure ? .left : nil }

    /// The share of examples that come out right when each is judged by a model that never saw it.
    static func trust(left: [[Double]], right: [[Double]]) -> Double {
        var good = 0
        for i in left.indices { var l = left; let x = l.remove(at: i); if KnockModel(left: l, right: right)?.side(x) == .left { good += 1 } }
        for i in right.indices { var r = right; let x = r.remove(at: i); if KnockModel(left: left, right: r)?.side(x) == .right { good += 1 } }
        return left.isEmpty && right.isEmpty ? 0 : Double(good) / Double(left.count + right.count)
    }
}

/// Knocks close together are one message.
struct KnockCount {
    static let gap = 0.42
    private var sides: [KnockSide] = [], held = false, last = 0.0
    var waiting: Bool { !sides.isEmpty }
    /// `more`: would one more knock mean something? If not there is nothing to wait for.
    mutating func add(_ s: KnockSide, held h: Bool, at t: Double, more: (KnockKey) -> Bool) -> KnockKey? {
        if sides.isEmpty { held = h }
        sides.append(s); last = t
        guard let k = key else { return nil }
        return k.count >= 3 || !more(k) ? end() : nil
    }
    mutating func quiet(at t: Double) -> KnockKey? { waiting && t - last > Self.gap ? end() : nil }
    mutating func forget() { sides = [] }
    private mutating func end() -> KnockKey? { defer { sides = [] }; return key }
    private var key: KnockKey? {  // left and right mixed means nothing
        guard let f = sides.first, sides.allSatisfy({ $0 == f }) else { return nil }
        return KnockKey(side: f, count: min(3, sides.count), held: held)
    }
}
