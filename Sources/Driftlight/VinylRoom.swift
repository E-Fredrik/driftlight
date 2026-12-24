import AppKit
import CoreImage
import QuartzCore

// The vinyl room: a desk with a record player, in daylight and by lamplight. The room is a set of pictures made in Blender by
// scripts/vinyl-room.py. What belongs to the song is put into them once per song (cover, label, the last few sleeves), so while
// it plays only the label and the arm move. `RoomLayer` draws it, for the desktop and for the Vinyl look.

/// Where things are in the pictures, from Blender. Shares of the picture, y going up.
struct RoomPoints: Decodable {
    var cover: [[Double]], lip: [[Double]], pile: [[[Double]]], pileUnder: [[[Double]]], label: [[Double]], record: [[Double]], middle: [Double], pivot: [Double], pivotX: [Double], pivotY: [Double]
    var angles: [Double], needles: [[Double]], lamp: [[Double]], armBox: [Double], pileBox: [Double], deskEdge: Double, frame: [[Double]]
}

/// Which part of the picture a screen shows.
enum RoomFraming: String, CaseIterable {
    case wide, mid, close
    var title: String { rawValue.capitalized }
    var zoom: CGFloat { switch self { case .wide: 1; case .mid: 1.3; case .close: 1.7 } }
    var focus: CGPoint { switch self { case .wide: CGPoint(x: 0.5, y: 0.5); case .mid: CGPoint(x: 0.47, y: 0.43); case .close: CGPoint(x: 0.49, y: 0.41) } }
}

enum RoomArt {
    static let size = CGSize(width: 3840, height: 2400)
    static let folder: URL? = {
        var places = [Bundle.main.resourceURL].compactMap { $0 }
        var up = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath().deletingLastPathComponent()  // a bare build lies inside the project
        for _ in 0..<5 { places.append(up.appendingPathComponent("Resources")); up.deleteLastPathComponent() }
        return places.map { $0.appendingPathComponent("Vinyl") }.first { FileManager.default.fileExists(atPath: $0.appendingPathComponent("points.json").path) }
    }()
    static let points: RoomPoints? = folder.flatMap { try? JSONDecoder().decode(RoomPoints.self, from: Data(contentsOf: $0.appendingPathComponent("points.json"))) }

    private static let kept = NSCache<NSString, CGImage>()
    static func picture(_ name: String, keep: Bool = true) -> CGImage? {
        if let i = kept.object(forKey: name as NSString) { return i }
        guard let u = folder?.appendingPathComponent(name + ".heic"), let s = CGImageSourceCreateWithURL(u as CFURL, nil), let i = CGImageSourceCreateImageAtIndex(s, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else { return nil }
        if keep { kept.setObject(i, forKey: name as NSString) }
        return i
    }
    static func forget() { kept.removeAllObjects() }

    static func at(_ p: [Double]) -> CGPoint { CGPoint(x: p[0] * size.width, y: p[1] * size.height) }
    static func box(_ b: [Double]) -> CGRect { CGRect(x: b[0] * size.width, y: b[1] * size.height, width: (b[2] - b[0]) * size.width, height: (b[3] - b[1]) * size.height) }
    static func around(_ q: [[Double]]) -> CGRect { let p = q.map(at), x = p.map(\.x), y = p.map(\.y); return CGRect(x: x.min()!, y: y.min()!, width: x.max()! - x.min()!, height: y.max()! - y.min()!).integral.insetBy(dx: -4, dy: -4) }

    private static let ci = CIContext(options: [.cacheIntermediates: false])
    private static func press(_ art: CIImage, on sheet: CGImage, gain: CGFloat) -> CGImage? {
        let under = CIImage(cgImage: sheet)
        let light = under.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: gain, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: gain, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: gain, w: 0)])
        let printed = art.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: light]).applyingFilter("CIBlendWithAlphaMask", parameters: [kCIInputBackgroundImageKey: under, kCIInputMaskImageKey: art])
        return ci.createCGImage(printed.cropped(to: under.extent), from: under.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
    }
    /// One sheet of paper: its printed face, the corners of its underside if its edge can be seen.
    struct Paper { var art: CGImage, face: [[Double]], under: [[Double]] = [] }
    /// The papers printed on a picture of blank ones, the lowest first, so each hides what it lies on. The light, shadow and grain of
    /// `sheet` stay. `front` is the outline of something that stands before them.
    static func print(_ papers: [Paper], on sheet: CGImage, box b: CGRect, front: [[Double]] = [], gain: CGFloat) -> CGImage? {
        guard let c = CGContext(data: nil, width: sheet.width, height: sheet.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let kx = CGFloat(sheet.width) / b.width, ky = CGFloat(sheet.height) / b.height
        func spot(_ q: [Double]) -> CGPoint { let a = at(q); return CGPoint(x: (a.x - b.minX) * kx, y: (a.y - b.minY) * ky) }
        func fill(_ p: [CGPoint]) { c.addLines(between: hull(p)); c.closePath(); c.fillPath() }
        c.setFillColor(CGColor(srgbRed: 0.97, green: 0.94, blue: 0.88, alpha: 1))
        for p in papers {
            let face = p.face.map(spot), v = face.map { CIVector(cgPoint: $0) }
            if !p.under.isEmpty { fill(face + p.under.map(spot)) }  // its edge
            let art = CIImage(cgImage: p.art).applyingFilter("CIPerspectiveTransform", parameters: ["inputTopLeft": v[0], "inputTopRight": v[1], "inputBottomRight": v[2], "inputBottomLeft": v[3]])
            if let flat = ci.createCGImage(art, from: art.extent) { c.draw(flat, in: art.extent) }
        }
        if !front.isEmpty { c.setBlendMode(.clear); fill(front.map(spot)) }
        return c.makeImage().flatMap { press(CIImage(cgImage: $0), on: sheet, gain: gain) }
    }
    /// The outline around some points.
    static func hull(_ points: [CGPoint]) -> [CGPoint] {
        let p = points.sorted { ($0.x, $0.y) < ($1.x, $1.y) }
        func half(_ q: [CGPoint]) -> [CGPoint] {
            var h: [CGPoint] = []
            for c in q { while h.count > 1, case let a = h[h.count - 2], case let b = h[h.count - 1], (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x) <= 0 { h.removeLast() }; h.append(c) }
            return Array(h.dropLast())
        }
        return half(p) + half(p.reversed())
    }
    /// Sleeves further down only show an edge, so they are kept small.
    static func small(_ i: CGImage) -> CGImage {
        guard max(i.width, i.height) > 480, let c = CGContext(data: nil, width: 480, height: 480, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return i }
        c.interpolationQuality = .high; c.draw(i, in: CGRect(x: 0, y: 0, width: 480, height: 480)); return c.makeImage() ?? i
    }
    static func cut(_ i: CGImage, _ r: CGRect) -> CGImage? { let k = CGFloat(i.width) / size.width; return i.cropping(to: CGRect(x: r.minX * k, y: (size.height - r.maxY) * k, width: r.width * k, height: r.height * k)) }

    /// The round label: the cover's middle, in the light that falls on the record there.
    static func label(_ cover: CGImage, plate: CGImage) -> CGImage? {
        guard let p = points, let here = cut(plate, around(p.label).insetBy(dx: 40, dy: 24)), let c = CGContext(data: nil, width: 480, height: 480, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let all = CGRect(x: 0, y: 0, width: 480, height: 480)
        c.addEllipse(in: all.insetBy(dx: 1, dy: 1)); c.clip(); c.interpolationQuality = .high
        let k = 480 / CGFloat(min(cover.width, cover.height)), s = CGSize(width: CGFloat(cover.width) * k, height: CGFloat(cover.height) * k)
        c.draw(cover, in: CGRect(x: 240 - s.width / 2, y: 240 - s.height / 2, width: s.width, height: s.height))
        c.setBlendMode(.multiply); c.setFillColor(average(here)); c.fill(all)
        c.setBlendMode(.normal); c.setStrokeColor(CGColor(gray: 0, alpha: 0.35)); c.setLineWidth(3); c.strokeEllipse(in: all.insetBy(dx: 66, dy: 66)); c.setLineWidth(5); c.strokeEllipse(in: all.insetBy(dx: 2, dy: 2))
        return c.makeImage()
    }
    static func average(_ i: CGImage) -> CGColor {
        var px = [UInt8](repeating: 255, count: 4)
        CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.draw(i, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return CGColor(srgbRed: CGFloat(px[0]) / 255, green: CGFloat(px[1]) / 255, blue: CGFloat(px[2]) / 255, alpha: 1)
    }
    /// A sleeve for a song whose cover is not known: its name on a plain colour.
    static func plain(_ title: String, _ artist: String, _ color: NSColor) -> CGImage? {
        guard let c = CGContext(data: nil, width: 640, height: 640, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let deep = (color.usingColorSpace(.sRGB) ?? .darkGray).blended(withFraction: 0.55, of: .black) ?? .black
        c.setFillColor(deep.cgColor); c.fill(CGRect(x: 0, y: 0, width: 640, height: 640))
        c.setStrokeColor(CGColor(gray: 1, alpha: 0.16)); c.setLineWidth(2); for r in stride(from: 60.0, to: 420, by: 26) { c.strokeEllipse(in: CGRect(x: 470 - r, y: 470 - r, width: 2 * r, height: 2 * r)) }
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        let f = NSFont.systemFont(ofSize: 54, weight: .bold), serif = f.fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: 54) } ?? f
        (title as NSString).draw(with: NSRect(x: 44, y: 110, width: 552, height: 260), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: [.font: serif, .foregroundColor: NSColor(white: 0.96, alpha: 1)])
        (artist as NSString).draw(with: NSRect(x: 46, y: 44, width: 548, height: 40), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: [.font: NSFont.systemFont(ofSize: 27, weight: .medium), .foregroundColor: NSColor(white: 0.9, alpha: 0.8)])
        NSGraphicsContext.restoreGraphicsState()
        return c.makeImage()
    }
    /// The same picture, whatever object holds it: 8 by 8 greys and colours.
    static func fingerprint(_ i: CGImage) -> [UInt8] {
        var px = [UInt8](repeating: 0, count: 256)
        let c = CGContext(data: &px, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        c?.interpolationQuality = .medium; c?.draw(i, in: CGRect(x: 0, y: 0, width: 8, height: 8))
        return px
    }
    static func same(_ a: CGImage, _ b: CGImage) -> Bool { a === b || zip(fingerprint(a), fingerprint(b)).allSatisfy { abs(Int($0) - Int($1)) < 6 } }

    /// Picture units to a view of this size, filled, never past the picture's edge.
    static func fit(_ view: CGSize, _ f: RoomFraming) -> CGAffineTransform {
        let k = max(view.width / size.width, view.height / size.height) * f.zoom, w = view.width / k, h = view.height / k
        let x = min(max(f.focus.x * size.width - w / 2, 0), size.width - w), y = min(max(f.focus.y * size.height - h / 2, 0), size.height - h)
        return CGAffineTransform(a: k, b: 0, c: 0, d: k, tx: -x * k, ty: -y * k)
    }
    /// The free wall between the sleeve, the print and the lamp, where the lyrics go.
    static func wall(_ view: CGSize, _ f: RoomFraming) -> CGRect {
        let free = CGRect(x: 0.315 * size.width, y: 0.445 * size.height, width: 0.47 * size.width, height: 0.36 * size.height).applying(fit(view, f))
        return free.intersection(CGRect(origin: .zero, size: view).insetBy(dx: view.width * 0.03, dy: view.height * 0.05))
    }
}

/// The arm: which of its pictures to show for an angle, and how far to turn that picture around the pivot.
struct RoomArm {
    let points: RoomPoints
    private var x: CGVector { let a = RoomArt.at(points.pivot), b = RoomArt.at(points.pivotX); return CGVector(dx: b.x - a.x, dy: b.y - a.y) }
    private var y: CGVector { let a = RoomArt.at(points.pivot), b = RoomArt.at(points.pivotY); return CGVector(dx: b.x - a.x, dy: b.y - a.y) }
    var rest: Double { points.angles[0] }
    var first: Double { points.angles[1] }
    var end: Double { points.angles[points.angles.count - 1] }
    func angle(_ progress: Double) -> Double { first + (end - first) * min(1, max(0, progress.isFinite ? progress : 0)) }
    func progress(_ angle: Double) -> Double { min(1, max(0, (angle - first) / (end - first))) }
    func picture(_ a: Double) -> Int { points.angles.indices.min { abs(points.angles[$0] - a) < abs(points.angles[$1] - a) } ?? 0 }
    /// The desk is seen at a slant, so a turn there is a turn squeezed by the view here.
    func turn(_ a: Double, from i: Int) -> CGAffineTransform {
        let d = a - points.angles[i], m = CGAffineTransform(a: x.dx, b: x.dy, c: y.dx, d: y.dy, tx: 0, ty: 0)
        return m.inverted().concatenating(CGAffineTransform(rotationAngle: d)).concatenating(m)
    }
    /// The place in the song where the arm would point at this spot of the picture.
    func angle(at p: CGPoint) -> Double {
        let o = RoomArt.at(points.pivot), want = atan2(p.y - o.y, p.x - o.x)
        func off(_ a: Double) -> Double { let n = needle(a); return abs(remainder(atan2(n.y - o.y, n.x - o.x) - want, 2 * Double.pi)) }
        return (0...400).map { angle(Double($0) / 400) }.min { off($0) < off($1) } ?? first
    }
    func needle(_ a: Double) -> CGPoint { let i = picture(a), o = RoomArt.at(points.pivot), n = RoomArt.at(points.needles[i]), q = CGPoint(x: n.x - o.x, y: n.y - o.y).applying(turn(a, from: i)); return CGPoint(x: o.x + q.x, y: o.y + q.y) }
}

// MARK: - What is on the player

/// One for the app: the song, its cover, the sleeves before it, and the light. Main thread.
final class VinylRoom {
    static let shared = VinylRoom()
    private(set) var title = "", artist = "", seconds = 0.0, playing = false
    private(set) var cover: CGImage?, stack: [CGImage] = []  // one sleeve for every song played, the newest last, on top
    static let most = 24  // then the lowest one goes
    private var played: CGImage?  // the song before this one; its sleeve goes on the pile when the record is changed
    private var base = Date(), stopped = 0.0, waiting: DispatchWorkItem?, timer: Timer?
    var always = false  // the room is the desktop, not only a look
    var night = false { didSet { if night != oldValue { each { $0.relight() } } } }
    var framing = RoomFraming.wide { didSet { if framing != oldValue { each { $0.setNeedsLayout() } } } }
    /// Off while the screen is locked or asleep; quiet with Reduce Motion or in Low Power Mode: the record turns, the light stands still.
    var awake = true { didSet { if awake != oldValue { each { $0.breathe() }; tick() } } }
    var still = false { didSet { if still != oldValue { each { $0.breathe() } } } }
    var onSeek: (Double) -> Void = { _ in }, onToggle: () -> Void = {}, onLamp: () -> Void = {}
    private let layers = NSHashTable<RoomLayer>.weakObjects()
    private func each(_ body: (RoomLayer) -> Void) { layers.allObjects.forEach(body) }
    func add(_ l: RoomLayer) { layers.add(l); tick() }
    /// No room is shown any more: its pictures are not needed either.
    var shown: Int { layers.allObjects.count }
    func tidy() { if layers.allObjects.isEmpty { RoomArt.forget() } }
    /// The old record is still on, the new one's cover is on its way.
    var changing: Bool { waiting != nil }

    var place: Double { playing ? Date().timeIntervalSince(base) : stopped }
    var progress: Double { seconds > 0 ? min(1, max(0, place / seconds)) : 0 }

    /// A song began, went on, or is somewhere else than thought.
    func play(_ t: String, _ a: String, seconds s: Double, at p: Double) {
        let new = t != title || a != artist, was = playing, jumped = abs(place - p) > 1.5
        base = Date().addingTimeInterval(-p); seconds = s.isFinite ? max(0, s) : 0; playing = true
        if new {
            if cover != nil, !changing { played = cover }  // a song skipped before its cover even came was not played
            title = t; artist = a
            each { $0.park() }
            waiting?.cancel()
            let w = DispatchWorkItem { [weak self] in guard let self else { return }; self.put(RoomArt.plain(t, a, LyricStage.palette.first ?? NSColor(srgbRed: 0.45, green: 0.3, blue: 0.2, alpha: 1))) }  // no cover came
            waiting = w; DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: w)
        } else if !was || jumped { each { $0.follow(quick: true) } }
        if !was { each { $0.spin(true) } }
        tick()
    }
    func pause() {
        guard playing else { return }
        stopped = place; playing = false
        each { $0.spin(false); $0.follow(quick: true) }
        tick()
    }
    /// The player was moved from here. Paused, it does not start again because of that.
    func moved(to p: Double) { if playing { base = Date().addingTimeInterval(-p) } else { stopped = p }; each { $0.follow(quick: true) } }
    /// The playing song's cover is here: it goes on the stand, and the song before it on the pile, also when both are from one album.
    func put(_ c: CGImage?) {
        guard let c else { return }
        waiting?.cancel(); waiting = nil
        let changed = played != nil || cover.map { !RoomArt.same($0, c) } ?? true
        if let p = played { stack.append(RoomArt.small(p)); if stack.count > Self.most { stack.removeFirst() }; played = nil }
        if changed { cover = c }
        each { l in if changed { l.redress() }; l.follow(quick: true) }
    }
    /// Only while something moves: the arm goes on for two more seconds each time.
    private func tick() {
        let want = playing && awake && !layers.allObjects.isEmpty
        if !want { timer?.invalidate(); timer = nil; return }
        guard timer == nil else { return }
        timer = .scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            guard let self else { return }
            each { $0.follow(quick: false) }; tick()
        }
        timer?.tolerance = 0.2
    }
}

// MARK: - The picture

final class RoomLayer: CALayer {
    private let room: VinylRoom, canvas = CALayer(), day = CALayer(), breeze = CALayer(), dark = CALayer(), sleeve = CALayer(), rig = CALayer(), label = CALayer(), dust = CALayer(), pin = CAShapeLayer(), arm = CALayer(), pile = CALayer()
    private var angle = 0.0, lifted = true, turning = false, job = 0
    private let held: RoomArm?
    private static let work = DispatchQueue(label: "vinyl room", qos: .userInitiated)

    init(_ room: VinylRoom = .shared) {
        self.room = room; held = RoomArt.points.map(RoomArm.init)
        super.init()
        masksToBounds = true; backgroundColor = NSColor(srgbRed: 0.2, green: 0.13, blue: 0.08, alpha: 1).cgColor
        guard let p = RoomArt.points, let held else { return }
        let all = CGRect(origin: .zero, size: RoomArt.size)
        canvas.anchorPoint = .zero; canvas.bounds = all; addSublayer(canvas)
        for l in [day, breeze, dark] { l.frame = all; canvas.addSublayer(l) }
        breeze.opacity = 0
        sleeve.frame = RoomArt.around(p.cover)
        pile.frame = RoomArt.box(p.pileBox)
        // the record seen at a slant: a square of 300 units turns inside this
        let q = p.label.map(RoomArt.at), mid = CGPoint(x: (q[0].x + q[2].x) / 2, y: (q[1].y + q[3].y) / 2)
        rig.position = mid
        rig.setAffineTransform(CGAffineTransform(a: (q[0].x - q[2].x) / 100, b: (q[0].y - q[2].y) / 100, c: (q[1].x - q[3].x) / 100, d: (q[1].y - q[3].y) / 100, tx: 0, ty: 0))
        dust.bounds = CGRect(x: 0, y: 0, width: 292, height: 292); dust.contents = Self.specks; label.bounds = CGRect(x: 0, y: 0, width: 100, height: 100); label.minificationFilter = .trilinear
        rig.addSublayer(dust); rig.addSublayer(label)
        pin.path = CGPath(ellipseIn: CGRect(x: -9, y: -6, width: 18, height: 13), transform: nil); pin.position = CGPoint(x: mid.x, y: mid.y + 4); pin.fillColor = CGColor(gray: 0.72, alpha: 1); pin.shadowOpacity = 0.6; pin.shadowRadius = 5; pin.shadowOffset = CGSize(width: 6, height: -4)
        let b = RoomArt.box(p.armBox), o = RoomArt.at(p.pivot)
        arm.bounds = CGRect(origin: .zero, size: b.size); arm.anchorPoint = CGPoint(x: (o.x - b.minX) / b.width, y: (o.y - b.minY) / b.height); arm.position = o
        for l in [sleeve, rig, pin, arm, pile] { canvas.addSublayer(l) }  // the arm's shadow falls under the sleeves
        angle = held.rest
        relight(first: true); room.add(self)
        if room.cover != nil { redress(first: true) }
        if room.playing { spin(true) }
        follow(quick: true, first: true)
    }
    deinit { DispatchQueue.main.async { VinylRoom.shared.tidy() } }
    override init(layer: Any) { let o = layer as? RoomLayer; room = o?.room ?? .shared; held = o?.held; super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSublayers() {
        super.layoutSublayers()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        canvas.setAffineTransform(RoomArt.fit(bounds.size, room.framing))
        CATransaction.commit()
    }

    /// Faint dust and scratches, so the turning shows on the black as well.
    private static let specks: CGImage? = {
        guard let c = CGContext(data: nil, width: 876, height: 876, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.translateBy(x: 438, y: 438); c.setLineCap(.round)
        for i in 0..<46 {
            let r = CGFloat(166 + (i * 53) % 262), a = CGFloat(i) * 2.399, l = 0.02 + CGFloat(i % 5) * 0.022
            c.setStrokeColor(CGColor(gray: 1, alpha: 0.05 + CGFloat(i % 4) * 0.025)); c.setLineWidth(i % 6 == 0 ? 2.4 : 1.2)
            c.addArc(center: .zero, radius: r, startAngle: a, endAngle: a + l, clockwise: false); c.strokePath()
        }
        return c.makeImage()
    }()

    private var mood: String { room.night ? "night" : "day" }
    private func fade(_ l: CALayer, _ image: CGImage?, _ s: Double) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if s > 0 { let t = CATransition(); t.type = .fade; t.duration = s; l.add(t, forKey: "swap") }
        l.contents = image
        CATransaction.commit()
    }

    // MARK: light

    func relight(first: Bool = false) {
        let night = room.night
        func set(_ l: CALayer, _ n: String) { if l.contents == nil { l.contents = RoomArt.picture(n) } }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if night { set(dark, "night") } else { set(day, "day0"); set(breeze, "day1") }
        CATransaction.commit()
        CATransaction.begin(); CATransaction.setAnimationDuration(first ? 0 : 0.9)
        dark.opacity = night ? 1 : 0
        CATransaction.commit()
        fade(arm, RoomArt.picture("arm-\(mood)-\(held?.picture(angle) ?? 0)"), first ? 0 : 0.9)
        pin.fillColor = night ? CGColor(srgbRed: 0.55, green: 0.38, blue: 0.24, alpha: 1) : CGColor(gray: 0.74, alpha: 1)
        breathe()
        if !first { redress(slow: true) }
        // the other light's pictures are 37 MB each, so they go once they are out of sight
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self, room.night == night else { return }
            if night { day.contents = nil; breeze.contents = nil } else { dark.contents = nil }
        }
    }

    /// The leaves outside the window move a little. At 12 pictures a second: the whole screen is drawn for it.
    func breathe() {
        let lively = room.awake && !room.still && !room.night
        if lively, breeze.animation(forKey: "breeze") == nil {
            let a = CAKeyframeAnimation(keyPath: "opacity"); a.values = [0, 1, 0.25, 0.85, 0]; a.keyTimes = [0, 0.3, 0.52, 0.78, 1]; a.duration = 17; a.repeatCount = .infinity; a.calculationMode = .cubic
            a.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 15, preferred: 12)
            breeze.add(a, forKey: "breeze")
        } else if !lively { breeze.removeAnimation(forKey: "breeze") }
        let stop = !room.awake && speed != 0
        if stop { timeOffset = convertTime(CACurrentMediaTime(), from: nil); speed = 0 }
        else if room.awake, speed == 0 { let at = timeOffset; speed = 1; timeOffset = 0; beginTime = 0; beginTime = convertTime(CACurrentMediaTime(), from: nil) - at }
    }

    // MARK: record

    /// Cover, label and sleeves for what is on the player now. Made off the main thread, once.
    func redress(first: Bool = false, slow: Bool = false) {
        guard let p = RoomArt.points, let cover = room.cover else { return }
        job += 1
        let mine = job, mood = mood, stack = room.stack, night = room.night, seconds = first ? 0 : slow ? 0.9 : 0.6
        let make = { () -> (CGImage?, CGImage?, CGImage?) in
            guard let plate = RoomArt.picture(night ? "night" : "day0") else { return (nil, nil, nil) }
            let gain: CGFloat = night ? 1.7 : 1.12, b = RoomArt.around(p.cover)
            let s = RoomArt.cut(plate, b).flatMap { RoomArt.print([.init(art: cover, face: p.cover)], on: $0, box: b, front: p.lip, gain: gain) }
            let pile = stack.isEmpty ? nil : RoomArt.picture("pile-\(mood)-\(stack.count)", keep: false).flatMap { RoomArt.print(zip(stack.indices, stack).map { .init(art: $1, face: p.pile[$0], under: p.pileUnder[$0]) }, on: $0, box: RoomArt.box(p.pileBox), gain: gain) }
            return (s, RoomArt.label(cover, plate: plate), pile)
        }
        let show = { [weak self] (r: (CGImage?, CGImage?, CGImage?)) in
            guard let self, mine == job else { return }  // a newer song is already being made
            fade(sleeve, r.0, seconds); fade(label, r.1, seconds); fade(pile, r.2, seconds)
        }
        if first { show(make()) } else { Self.work.async { let r = make(); DispatchQueue.main.async { show(r) } } }
    }

    /// 33 and a third turns a minute, with a moment to get going and to run out.
    func spin(_ on: Bool) {
        guard on != turning else { return }
        turning = on
        for l in [label, dust] {
            let from = (l.presentation() ?? l).value(forKeyPath: "transform.rotation.z") as? Double ?? 0
            l.removeAnimation(forKey: "spin"); l.removeAnimation(forKey: "slow")
            CATransaction.begin(); CATransaction.setDisableActions(true)
            let now = l.convertTime(CACurrentMediaTime(), from: nil), way = -Double.pi / 1.8  // a turn in 1.8 s, clockwise
            let e = CABasicAnimation(keyPath: "transform.rotation.z"); e.duration = 1.4; e.fromValue = from; e.toValue = from + way * 1.4; e.timingFunction = CAMediaTimingFunction(controlPoints: on ? 0.5 : 0.33, on ? 0 : 0.67, on ? 0.67 : 0.5, on ? 0.33 : 1)
            l.setValue(from + way * 1.4, forKeyPath: "transform.rotation.z"); l.add(e, forKey: "slow")
            if on {
                let a = CABasicAnimation(keyPath: "transform.rotation.z"); a.fromValue = from + way * 1.4; a.toValue = from + way * 1.4 - 2 * .pi; a.duration = 1.8; a.repeatCount = .infinity; a.beginTime = now + 1.4
                a.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 60, preferred: 30)
                l.add(a, forKey: "spin")
            }
            CATransaction.commit()
        }
    }

    // MARK: arm

    /// To where the song is; `quick` lifts it over there, otherwise it goes along with the song for two seconds.
    func follow(quick: Bool, first: Bool = false) {
        guard let held, !dragging else { return }
        let known = !room.changing && room.cover != nil
        guard known else { return move(held.rest, up: true, 0) }
        if first { return move(held.angle(room.progress), up: !room.playing, 0) }
        if quick { move(held.angle(room.progress), up: !room.playing, 1.1) }
        else if room.playing { move(held.angle(room.seconds > 0 ? (room.place + 2) / room.seconds : 0), up: false, 2) }
    }
    /// Back to its rest while the record is changed.
    func park() { if let held, !dragging { move(held.rest, up: true, 0.9) } }

    private(set) var dragging = false
    var needleAngle: Double { angle }
    func drag(to a: Double?) {
        guard let held else { return }
        dragging = a != nil
        if let a { move(min(max(held.first, held.end), max(min(held.first, held.end), a)), up: true, 0) } else { follow(quick: true) }
    }

    private func pose(_ a: Double, _ i: Int, height: Double) -> CATransform3D {
        CATransform3DMakeAffineTransform(held!.turn(a, from: i).concatenating(CGAffineTransform(translationX: 0, y: 9 * height)))
    }
    /// Turns the arm. Going along with a song (2 s or more) it stays on the record; any other way it is lifted first and let down last.
    private func move(_ to: Double, up: Bool, _ seconds: Double) {
        guard let held else { return }
        let from = angle, wasUp = lifted, last = held.picture(to), along = seconds >= 2
        angle = to; lifted = up
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        arm.removeAnimation(forKey: "turn"); arm.removeAnimation(forKey: "picture")
        arm.contents = armPicture(last); arm.transform = pose(to, last, height: up ? 1 : 0)
        guard seconds > 0 else { return }

        let steps = along ? 24 : Int(seconds * 60)
        var turns: [NSValue] = [], shown: [CGImage] = []
        for k in 0...steps {
            let time = Double(k) / Double(steps), way = along ? time : time * time * (3 - 2 * time)
            let a = from + (to - from) * way, i = held.picture(a)
            let rising = wasUp ? 1 : min(1, time * 6), sinking = up ? 1 : min(1, (1 - time) * 6)
            turns.append(NSValue(caTransform3D: pose(a, i, height: along ? 0 : min(rising, sinking))))
            if let c = armPicture(i) { shown.append(c) }
        }
        let turn = CAKeyframeAnimation(keyPath: "transform")
        turn.values = turns; turn.duration = seconds
        if held.picture(from) != last {  // the picture and its turn have to change at the same moment
            let picture = CAKeyframeAnimation(keyPath: "contents")
            picture.values = shown; picture.duration = seconds; picture.calculationMode = .discrete
            turn.calculationMode = .discrete
            arm.add(picture, forKey: "picture")
        }
        arm.add(turn, forKey: "turn")
    }
    private func armPicture(_ i: Int) -> CGImage? { RoomArt.picture("arm-\(mood)-\(i)") }

    /// What is at a point of this layer.
    enum Part: Equatable { case arm, record, lamp }
    func part(at q: CGPoint) -> Part? {
        guard let p = RoomArt.points, let held else { return nil }
        let c = q.applying(RoomArt.fit(bounds.size, room.framing).inverted()), a = RoomArt.at(p.pivot), n = held.needle(angle), v = CGVector(dx: n.x - a.x, dy: n.y - a.y)
        let u = min(1, max(0, ((c.x - a.x) * v.dx + (c.y - a.y) * v.dy) / max(1, v.dx * v.dx + v.dy * v.dy)))
        if hypot(c.x - a.x - u * v.dx, c.y - a.y - u * v.dy) < 42 { return .arm }
        let r = p.record.map(RoomArt.at), m = CGPoint(x: (r[0].x + r[2].x) / 2, y: (r[1].y + r[3].y) / 2)
        if pow((c.x - m.x) / ((r[0].x - r[2].x) / 2), 2) + pow((c.y - m.y) / ((r[1].y - r[3].y) / 2), 2) <= 1 { return .record }
        let l = p.lamp.map(RoomArt.at)
        return CGRect(x: l[0].x, y: l[0].y, width: l[1].x - l[0].x, height: l[1].y - l[0].y).contains(c) ? .lamp : nil
    }
    func angle(at q: CGPoint) -> Double? { held?.angle(at: q.applying(RoomArt.fit(bounds.size, room.framing).inverted())) }
    func progress(_ a: Double) -> Double { held?.progress(a) ?? 0 }
    /// The deck and the lamp, in this layer's points.
    var touchable: [CGRect] {
        guard let p = RoomArt.points else { return [] }
        let t = RoomArt.fit(bounds.size, room.framing), l = p.lamp.map(RoomArt.at)
        return [RoomArt.around(p.record).union(RoomArt.box(p.armBox).insetBy(dx: 60, dy: 40)), CGRect(x: l[0].x, y: l[0].y, width: l[1].x - l[0].x, height: l[1].y - l[0].y)].map { $0.applying(t).intersection(bounds) }.filter { !$0.isEmpty }
    }
}

// MARK: - On the desktop

/// The room as the desktop, under the lyrics.
final class RoomView: NSView {
    let room = RoomLayer()
    private(set) var pads: [RoomPad] = []
    override init(frame: NSRect) { super.init(frame: frame); layer = CALayer(); wantsLayer = true; room.frame = bounds; layer?.addSublayer(room) }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() { super.layout(); CATransaction.begin(); CATransaction.setDisableActions(true); room.frame = bounds; room.setNeedsLayout(); CATransaction.commit(); placePads() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window == nil { closePads() } else { placePads() } }

    /// Desktop windows never get the mouse, so the deck and the lamp have small unseen ones of their own, just above the desktop icons.
    var touch = false { didSet { if touch != oldValue { placePads() } } }
    func placePads() {
        closePads()
        guard touch, let w = window else { return }
        pads = room.touchable.map { r in RoomPad(w.convertToScreen(convert(r, to: nil)), self) }
    }
    private func closePads() { pads.forEach { $0.orderOut(nil); $0.close() }; pads = [] }
}

final class RoomPad: NSPanel {
    init(_ r: NSRect, _ v: RoomView) {
        super.init(contentRect: r, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        isOpaque = false; backgroundColor = NSColor(white: 0, alpha: 0.004); hasShadow = false; isReleasedWhenClosed = false; hidesOnDeactivate = false; animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        contentView = RoomPadView(v); orderFrontRegardless()
    }
}

final class RoomPadView: NSView {
    private weak var view: RoomView?
    private var going: RoomLayer.Part?
    init(_ v: RoomView) { view = v; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    private func spot(_ e: NSEvent) -> CGPoint? { guard let view, let w = window, let d = view.window else { return nil }; return view.convert(d.convertPoint(fromScreen: w.convertPoint(toScreen: e.locationInWindow)), from: nil) }
    private func part(_ e: NSEvent) -> RoomLayer.Part? { spot(e).flatMap { view?.room.part(at: $0) } }
    override func updateTrackingAreas() { super.updateTrackingAreas(); trackingAreas.forEach(removeTrackingArea); addTrackingArea(NSTrackingArea(rect: bounds, options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect], owner: self)) }
    override func mouseMoved(with e: NSEvent) { switch part(e) { case .arm: NSCursor.openHand.set(); case .record, .lamp: NSCursor.pointingHand.set(); case nil: NSCursor.arrow.set() } }
    override func mouseExited(with e: NSEvent) { NSCursor.arrow.set() }
    override func mouseDown(with e: NSEvent) { going = part(e); if going == .arm, VinylRoom.shared.seconds > 0 { NSCursor.closedHand.set() } }
    override func mouseDragged(with e: NSEvent) { if going == .arm, VinylRoom.shared.seconds > 0, let a = spot(e).flatMap({ view?.room.angle(at: $0) }) { view?.room.drag(to: a) } }
    override func mouseUp(with e: NSEvent) {
        defer { going = nil }
        guard let view else { return }
        switch going {
        case .arm where view.room.dragging:
            let p = spot(e).flatMap { view.room.angle(at: $0) }.map(view.room.progress) ?? VinylRoom.shared.progress
            VinylRoom.shared.onSeek(p * VinylRoom.shared.seconds)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { view.room.drag(to: nil) }
        case .record where part(e) == .record: VinylRoom.shared.onToggle()
        case .lamp where part(e) == .lamp: VinylRoom.shared.onLamp()
        default: break
        }
    }
}
