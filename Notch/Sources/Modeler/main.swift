// Models Halo's 3D objects in code, then writes for each one a .usdz file and a sheet of animation frames.
// Halo only plays the sheets, so the app itself never loads a 3D engine.   swift run -c release Modeler Models [name ...]
// The app icon: swift run -c release Modeler --icon Resources/AppIcon.png
import AppKit
import ImageIO
import SceneKit

let side = 128, columns = 8, rows = 6, frames = columns * rows  // keep in step with ModelView in Halo

func rgb(_ hex: Int) -> NSColor { NSColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1) }

@discardableResult
func paint(_ g: SCNGeometry, _ hex: Int, rough: CGFloat = 0.32, metal: CGFloat = 0, glow: CGFloat = 0, alpha: CGFloat = 1) -> SCNGeometry {
    let m = SCNMaterial()
    m.lightingModel = .physicallyBased
    m.diffuse.contents = rgb(hex); m.roughness.contents = rough; m.metalness.contents = metal
    if glow > 0 { m.emission.contents = rgb(hex); m.emission.intensity = glow }
    m.isDoubleSided = true
    if alpha < 1 { m.lightingModel = .constant; m.diffuse.contents = rgb(hex).withAlphaComponent(alpha); m.blendMode = .alpha; m.writesToDepthBuffer = false }
    g.materials = [m]
    return g
}
func node(_ g: SCNGeometry? = nil, _ x: CGFloat = 0, _ y: CGFloat = 0, _ z: CGFloat = 0, turn: SCNVector3 = SCNVector3Zero, size: SCNVector3 = SCNVector3(1, 1, 1), _ children: [SCNNode] = []) -> SCNNode {
    let n = SCNNode(geometry: g)
    n.position = SCNVector3(x, y, z); n.eulerAngles = turn; n.scale = size
    children.forEach(n.addChildNode)
    return n
}
func node(_ none: SCNGeometry?, _ children: [SCNNode]) -> SCNNode { node(none, 0, 0, 0, children) }
func ball(_ r: CGFloat) -> SCNSphere { let s = SCNSphere(radius: r); s.segmentCount = 48; return s }
func rod(_ r: CGFloat, _ h: CGFloat) -> SCNCapsule { SCNCapsule(capRadius: r, height: h) }
func disc(_ r: CGFloat, _ h: CGFloat) -> SCNCylinder { let c = SCNCylinder(radius: r, height: h); c.radialSegmentCount = 72; return c }
func block(_ w: CGFloat, _ h: CGFloat, _ d: CGFloat, _ soft: CGFloat = 0.05) -> SCNBox { let b = SCNBox(width: w, height: h, length: d, chamferRadius: soft); b.chamferSegmentCount = 6; return b }

/// A flat outline given thickness and a soft edge.
func extrude(_ path: CGPath, _ depth: CGFloat, soft: CGFloat) -> SCNShape {
    let p = NSBezierPath(cgPath: path); p.flatness = 0.004
    let s = SCNShape(path: p, extrusionDepth: depth)
    s.chamferRadius = soft
    let edge = NSBezierPath(); edge.move(to: NSPoint(x: 0, y: 1)); edge.curve(to: NSPoint(x: 1, y: 0), controlPoint1: NSPoint(x: 0.55, y: 1), controlPoint2: NSPoint(x: 1, y: 0.55)); edge.flatness = 0.02
    s.chamferProfile = edge
    return s
}
func polygon(_ p: [(CGFloat, CGFloat)]) -> CGPath { let c = CGMutablePath(); c.addLines(between: p.map { CGPoint(x: $0.0, y: $0.1) }); c.closeSubpath(); return c }
func stroke(_ p: [(CGFloat, CGFloat)], _ width: CGFloat) -> CGPath {
    let c = CGMutablePath(); c.addLines(between: p.map { CGPoint(x: $0.0, y: $0.1) })
    return c.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 1).normalized()
}
/// Spins an outline (radius, height) around the upright axis, like clay on a wheel.
func lathe(_ outline: [(CGFloat, CGFloat)], smooth: Bool = true) -> SCNGeometry {
    var pts = outline.map { CGPoint(x: $0.0, y: $0.1) }
    if smooth, pts.count > 2 {  // Catmull-Rom through the points
        let q = [pts[0]] + pts + [pts[pts.count - 1]]; var out: [CGPoint] = []
        for i in 1..<(q.count - 2) { for s in 0..<10 {
            let t = CGFloat(s) / 10, a = q[i - 1], b = q[i], c = q[i + 1], d = q[i + 2]
            func f(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat) -> CGFloat { 0.5 * (2 * b + (c - a) * t + (2 * a - 5 * b + 4 * c - d) * t * t + (3 * b - a - 3 * c + d) * t * t * t) }
            out.append(CGPoint(x: max(0, f(a.x, b.x, c.x, d.x)), y: f(a.y, b.y, c.y, d.y)))
        } }
        pts = out + [pts[pts.count - 1]]
    }
    let n = 72; var v: [SCNVector3] = [], normals: [SCNVector3] = [], index: [Int32] = []
    for (i, p) in pts.enumerated() {
        let a = pts[max(0, i - 1)], b = pts[min(pts.count - 1, i + 1)], len = max(0.0001, hypot(b.x - a.x, b.y - a.y)), nx = (b.y - a.y) / len, ny = -(b.x - a.x) / len
        for k in 0...n { let t = CGFloat(k) / CGFloat(n) * 2 * .pi; v.append(SCNVector3(p.x * cos(t), p.y, p.x * sin(t))); normals.append(SCNVector3(nx * cos(t), ny, nx * sin(t))) }
    }
    let w = Int32(n + 1)
    for i in 0..<Int32(pts.count - 1) { for k in 0..<Int32(n) { let a = i * w + k, b = a + 1, c = a + w, d = c + 1; index += [a, c, b, b, c, d] } }
    return SCNGeometry(sources: [SCNGeometrySource(vertices: v), SCNGeometrySource(normals: normals)], elements: [SCNGeometryElement(indices: index, primitiveType: .triangles)])
}

/// `pose` sets everything for a moment t in 0..<1. The last moment has to lead back into the first.
struct Model { let name: String, root: SCNNode, pose: (CGFloat) -> Void }
let turn = CGFloat.pi * 2
func wave(_ t: CGFloat, _ amount: CGFloat, _ shift: CGFloat = 0) -> CGFloat { sin((t + shift) * turn) * amount }
func ease(_ x: CGFloat) -> CGFloat { let c = min(1, max(0, x)); return c * c * (3 - 2 * c) }
func hop(_ t: CGFloat) -> CGFloat { (t + 0.6 * sin(t * turn) / turn * -1) * turn }  // a full spin that lingers on the front

func coin(_ name: String, _ color: Int, _ strokes: [[(CGFloat, CGFloat)]]) -> Model {
    let c = disc(0.95, 0.24), rim = SCNTorus(ringRadius: 0.93, pipeRadius: 0.13); rim.ringSegmentCount = 96; rim.pipeSegmentCount = 32
    func face(_ z: CGFloat) -> SCNNode {
        let marks: [SCNNode] = strokes.map { node(paint(extrude(stroke($0, 0.24), 0.14, soft: 0.05), 0xFFFFFF, rough: 0.25)) }
        return node(nil, 0, 0, z * 0.15, turn: SCNVector3(0, z < 0 ? CGFloat.pi : 0, 0), marks)
    }
    let root = node(nil, [node(paint(c, color, rough: 0.35), turn: SCNVector3(CGFloat.pi / 2, 0, 0)), node(paint(rim, color, rough: 0.22), turn: SCNVector3(CGFloat.pi / 2, 0, 0)), face(1), face(-1)])
    return Model(name: name, root: root) { t in root.eulerAngles = SCNVector3(0, hop(t), 0); root.position.y = wave(t, 0.05) }
}

func star(_ r: CGFloat, _ inner: CGFloat) -> CGPath {
    let p = CGMutablePath(); p.move(to: CGPoint(x: 0, y: r))
    for i in 1...4 { let a = .pi / 2 - CGFloat(i) * .pi / 2, m = a + .pi / 4; p.addQuadCurve(to: CGPoint(x: cos(a) * r, y: sin(a) * r), control: CGPoint(x: cos(m) * inner, y: sin(m) * inner)) }
    p.closeSubpath(); return p
}

let models: [() -> Model] = [
    {
        let g = extrude(polygon([(0.2, 1.1), (-0.68, -0.14), (-0.1, -0.14), (-0.24, -1.1), (0.68, 0.2), (0.1, 0.2)]), 0.42, soft: 0.1)
        let root = node(paint(g, 0xFFC81E, rough: 0.25, metal: 0.15, glow: 0.12))
        return Model(name: "bolt", root: root) { t in root.eulerAngles = SCNVector3(0, hop(t), 0.06); root.position.y = wave(t * 2, 0.05) }
    },
    {
        let gold = 0xFFB52E
        let body = paint(lathe([(0, 0.78), (0.2, 0.76), (0.42, 0.6), (0.52, 0.3), (0.56, -0.05), (0.66, -0.35), (0.88, -0.58), (0.9, -0.68), (0.8, -0.7), (0.5, -0.6), (0.44, 0)]), gold, rough: 0.2, metal: 0.55)
        let loop = SCNTorus(ringRadius: 0.15, pipeRadius: 0.055); loop.pipeSegmentCount = 24
        let clapper = node(nil, 0, 0.5, 0, [node(paint(ball(0.2), 0xD9822B, rough: 0.25, metal: 0.5), 0, -1.22, 0)])
        let root = node(nil, 0, 0.82, 0, size: SCNVector3(0.84, 0.84, 0.84), [node(body, 0, -0.92, 0), node(paint(loop, gold, rough: 0.2, metal: 0.55), turn: SCNVector3(CGFloat.pi / 2, 0, 0)), node(nil, 0, -0.92, 0, [clapper])])
        return Model(name: "bell", root: root) { t in root.eulerAngles = SCNVector3(0, 0.35, wave(t * 2, 0.36)); clapper.eulerAngles = SCNVector3(0, 0, wave(t * 2, -0.3, -0.24)) }
    },
    { coin("done", 0x2FC46B, [[(-0.42, 0.0), (-0.12, -0.32), (0.44, 0.32)]]) },
    { coin("failed", 0xF0453C, [[(-0.34, -0.34), (0.34, 0.34)], [(-0.34, 0.34), (0.34, -0.34)]]) },
    {
        let big = node(paint(extrude(star(1.0, 0.16), 0.34, soft: 0.13), 0xFF8A4C, rough: 0.22, glow: 0.1), -0.1, -0.08, 0), small = node(paint(extrude(star(0.36, 0.06), 0.14, soft: 0.05), 0xFFC49B, rough: 0.22, glow: 0.2))
        let root = node(nil, [big, small])
        return Model(name: "sparkle", root: root) { t in
            big.eulerAngles = SCNVector3(0, hop(t), 0); small.eulerAngles = SCNVector3(0, -t * turn, 0)
            small.position = SCNVector3(0.72, 0.72, 0); let s = 1 + wave(t * 2, 0.18); small.scale = SCNVector3(s, s, s)
        }
    },
    {
        func half(_ up: CGFloat, _ level: CGFloat) -> SCNNode { node(paint(lathe([(0, 0), (0.05, 0.02), (0.05 + 0.5 * level, 0.12 + 0.5 * level), (0, 0.12 + 0.5 * level)], smooth: false), 0xFFC46B, rough: 0.6), size: SCNVector3(1, up, 1)) }
        func pile(_ level: CGFloat) -> SCNGeometry { paint(lathe([(0, -0.8 + 0.62 * level), (0.2, -0.8 + 0.5 * level), (0.5 * min(1, 0.6 + level * 0.4), -0.8 + 0.18 * level), (0.5, -0.8), (0, -0.8)], smooth: false), 0xFFC46B, rough: 0.6) }
        let glass = paint(lathe([(0.56, -0.82), (0.58, -0.6), (0.48, -0.32), (0.09, 0), (0.48, 0.32), (0.58, 0.6), (0.56, 0.82)]), 0xCFE8FF, alpha: 0.13)
        let top = node(), low = node(), stream = node(paint(disc(0.022, 0.75), 0xFFC46B, rough: 0.6), 0, -0.38, 0)
        let caps = [0.9, -0.9].map { y in node(paint({ let c = SCNCylinder(radius: 0.74, height: 0.16); c.radialSegmentCount = 72; return c }(), 0xB0643A, rough: 0.35), 0, y, 0) }
        let posts = (0..<3).map { i in let a = CGFloat(i) / 3 * turn + 0.5; return node(paint(disc(0.05, 1.7), 0xC98050, rough: 0.35), cos(a) * 0.66, 0, sin(a) * 0.66) }
        let root = node(nil, caps + posts + [top, low, stream, node(glass)])
        return Model(name: "hourglass", root: root) { t in
            let run = min(1, t / 0.74), flip = ease((t - 0.76) / 0.24)
            top.childNodes.forEach { $0.removeFromParentNode() }; low.geometry = nil
            if run < 0.98 { top.addChildNode(half(1, (1 - run) * 0.92)) }
            if run > 0.02 { low.geometry = pile(run) }
            stream.isHidden = run >= 0.98
            root.eulerAngles = SCNVector3(0, 0.3, flip * .pi)
        }
    },
    {
        let c = 0x4C8DFF
        let sheet = node(paint(block(0.95, 0.72, 0.05, 0.02), 0xFFFFFF, rough: 0.6))
        for (y, w) in [(0.2, 0.6), (0.04, 0.6), (-0.12, 0.4)] as [(CGFloat, CGFloat)] { sheet.addChildNode(node(paint(block(w, 0.05, 0.03, 0.01), 0xB9C6DC, rough: 0.6), 0, y, 0.03)) }
        let root = node(nil, 0, -0.35, 0, [sheet])
        func wall(_ w: CGFloat, _ h: CGFloat, _ d: CGFloat, _ x: CGFloat, _ y: CGFloat, _ z: CGFloat, _ color: Int) { root.addChildNode(node(paint(block(w, h, d, 0.06), color), x, y, z)) }
        wall(1.8, 0.14, 1.2, 0, -0.36, 0, c); wall(1.8, 0.62, 0.14, 0, -0.1, -0.54, c); wall(1.8, 0.4, 0.14, 0, -0.22, 0.54, 0x6BA3FF)
        wall(0.14, 0.62, 1.2, -0.84, -0.1, 0, c); wall(0.14, 0.62, 1.2, 0.84, -0.1, 0, c)
        return Model(name: "tray", root: root) { t in root.eulerAngles = SCNVector3(0, -0.4 + wave(t, 0.12), 0); sheet.position = SCNVector3(0, 0.5 + wave(t, 0.24, 0.25), 0); sheet.eulerAngles = SCNVector3(-0.12, 0, wave(t, 0.06)) }
    },
    {
        let puffs: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [(0, 0.34, 0, 0.56), (-0.6, 0.12, 0.02, 0.4), (0.6, 0.14, 0, 0.44), (-0.28, 0.02, 0.24, 0.38), (0.26, 0.02, 0.26, 0.4), (0, 0.02, -0.2, 0.42)]
        let cloud = node(nil, puffs.map { node(paint(ball($0.3), 0xE9F0FB, rough: 0.55), $0.0, $0.1, $0.2) })
        let drops = [(-0.55, 0.0), (-0.18, 0.45), (0.2, 0.15), (0.56, 0.65)].map { (x: CGFloat, s: CGFloat) in (node(paint(rod(0.065, 0.3), 0x4AA3FF, rough: 0.12, glow: 0.15), x, 0, 0.05), s) }
        let root = node(nil, 0, 0.2, 0, [cloud] + drops.map(\.0))
        return Model(name: "rain", root: root) { t in
            cloud.position.y = wave(t, 0.04); root.eulerAngles = SCNVector3(0, wave(t, 0.3), 0)
            for (d, s) in drops { let k = (t * 2 + s).truncatingRemainder(dividingBy: 1), z = min(1, min(k, 1 - k) * 6); d.position.y = -0.3 - k * 0.85; d.scale = SCNVector3(z, z, z) }
        }
    },
    {
        let rays = node(nil, (0..<8).map { i in let a = CGFloat(i) / 8 * turn; return node(paint(rod(0.1, 0.38), 0xFF9A2E, rough: 0.3, glow: 0.12), cos(a) * 0.96, sin(a) * 0.96, 0, turn: SCNVector3(0, 0, a - .pi / 2)) })
        let root = node(nil, [node(paint(ball(0.62), 0xFFC52E, rough: 0.3, glow: 0.15)), rays])
        return Model(name: "sunset", root: root) { t in rays.eulerAngles = SCNVector3(0, 0, t * turn / 8); root.eulerAngles = SCNVector3(wave(t, 0.2, 0.25), wave(t, 0.5), 0) }
    },
    {
        let petals = (0..<5).map { i in let a = CGFloat(i) / 5 * turn + .pi / 2; return node(nil, turn: SCNVector3(0, 0, a - .pi / 2), [node(paint(ball(0.44), 0xFFA3C4, rough: 0.45), 0, 0.6, 0, turn: SCNVector3(-0.35, 0, 0), size: SCNVector3(0.86, 1, 0.3))]) }
        let seeds = (0..<7).map { i in let a = CGFloat(i) / 7 * turn; return node(paint(ball(0.06), 0xFFE08A, rough: 0.3), cos(a) * 0.3, sin(a) * 0.3, 0.24) }
        let spin = node(nil, petals + seeds + [node(paint(ball(0.24), 0xE85C8E, rough: 0.35), 0, 0, 0.08, size: SCNVector3(1, 1, 0.7))]), root = node(nil, [spin])
        return Model(name: "sakura", root: root) { t in spin.eulerAngles = SCNVector3(0, 0, t * turn / 5); root.eulerAngles = SCNVector3(-0.25 + wave(t, 0.12, 0.25), wave(t, 0.45), 0) }
    },
    {
        func tower(_ x: CGFloat, _ z: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: Int) -> SCNNode {
            var lights: [SCNNode] = []
            for floor in 0..<Int(h / 0.24) { for side in 0..<4 { for k in [-0.22, 0.22] as [CGFloat] where (floor * 7 + side * 3 + Int(k * 10)) % 5 != 0 {
                let a = CGFloat(side) * .pi / 2, y = -h / 2 + 0.17 + CGFloat(floor) * 0.24
                lights.append(node(nil, turn: SCNVector3(0, a, 0), [node(paint(block(w * 0.24, 0.11, 0.03, 0.005), 0xFFD27A, glow: 0.8), k * w, y, w / 2)]))
            } } }
            return node(paint(block(w, h, w, 0.04), color, rough: 0.4), x, -0.8 + h / 2, z, lights)
        }
        let root = node(nil, [node(paint(disc(1.05, 0.14), 0x3B4A78, rough: 0.4), 0, -0.86, 0), tower(-0.38, 0.12, 0.52, 1.3, 0x5C74C9), tower(0.26, -0.22, 0.56, 1.8, 0x7A5CD0), tower(0.34, 0.44, 0.44, 0.8, 0x3FA7C4)])
        return Model(name: "city", root: root) { t in root.eulerAngles = SCNVector3(0, t * turn, 0) }
    },
    {
        let mug = paint(lathe([(0, -0.62), (0.4, -0.62), (0.52, -0.52), (0.62, 0), (0.64, 0.46), (0.6, 0.5), (0.56, 0.46), (0.54, 0.0), (0.44, -0.46), (0, -0.5)]), 0xF26D5B, rough: 0.22)
        let handle = SCNTorus(ringRadius: 0.27, pipeRadius: 0.085); handle.pipeSegmentCount = 28; handle.ringSegmentCount = 64
        let plate = paint(lathe([(0, -0.74), (0.5, -0.74), (0.98, -0.62), (1.02, -0.58), (0.96, -0.58), (0.5, -0.68), (0, -0.68)]), 0xD9C6B4, rough: 0.45)
        let steam = (0..<5).map { i in (node(paint(ball(0.15), 0xFFFFFF, alpha: 0.2), i % 2 == 0 ? -0.14 : 0.14, 0, 0), CGFloat(i) / 5) }
        let cup = node(nil, [node(mug), node(paint(handle, 0xF26D5B, rough: 0.22), 0.74, -0.02, 0, turn: SCNVector3(CGFloat.pi / 2, 0, 0)), node(paint(disc(0.57, 0.02), 0x6B3A22, rough: 0.15), 0, 0.34, 0), node(plate)])
        let root = node(nil, 0, -0.2, 0, [cup] + steam.map(\.0))
        return Model(name: "cozy", root: root) { t in
            cup.eulerAngles = SCNVector3(0, -0.45 + wave(t, 0.5), 0)
            for (n, s) in steam { let k = (t + s).truncatingRemainder(dividingBy: 1), z = sin(k * .pi) * (0.7 + k * 0.6); n.position.y = 0.5 + k * 0.75; n.scale = SCNVector3(z, z, z) }
        }
    },
    {
        let ink = 0x3557C8, gold = 0xFFC247
        let tassel = node(nil, 0.72, 0.36, 0.72, [node(paint(disc(0.025, 0.55), gold, rough: 0.4), 0, -0.27, 0), node(paint(ball(0.07), gold, rough: 0.3), 0, -0.55, 0), node(paint({ let c = SCNCone(topRadius: 0.05, bottomRadius: 0.11, height: 0.3); return c }(), gold, rough: 0.5), 0, -0.72, 0)])
        let string = node(paint(disc(0.025, 1.02), gold, rough: 0.4), 0.36, 0.38, 0.36, turn: SCNVector3(CGFloat.pi / 2, CGFloat.pi / 4, 0))
        let head = paint(lathe([(0.56, 0.3), (0.58, -0.1), (0.62, -0.34), (0.58, -0.38), (0.5, -0.3)]), 0x2B47A8, rough: 0.45)
        let root = node(nil, 0, 0.05, 0, [node(paint(block(1.62, 0.1, 1.62, 0.04), ink, rough: 0.35), 0, 0.3, 0), node(head), node(paint(ball(0.08), gold, rough: 0.3), 0, 0.38, 0), string, tassel])
        return Model(name: "cap", root: root) { t in root.eulerAngles = SCNVector3(0.1, -0.1 + wave(t, 0.55), wave(t, 0.06, 0.25)); root.position.y = 0.05 + wave(t * 2, 0.04); tassel.eulerAngles = SCNVector3(0, 0, wave(t, 0.22, -0.2)) }
    },
    {
        let c = 0xFF4F7B
        let root = node(paint(extrude(polygon([(-0.31, 0.5), (0.85, 0.72), (0.85, 1.02), (-0.31, 0.8)]), 0.2, soft: 0.06), c, rough: 0.22))
        for x in [-0.5, 0.5] as [CGFloat] {
            root.addChildNode(node(paint(ball(0.32), c, rough: 0.22), x, -0.62, 0, turn: SCNVector3(0, 0, 0.35), size: SCNVector3(1.1, 0.82, 0.7)))
            root.addChildNode(node(paint(rod(0.085, 1.45), c, rough: 0.22), x + 0.27, 0.08, 0))
        }
        return Model(name: "note", root: root) { t in root.eulerAngles = SCNVector3(0, wave(t, 0.7), wave(t * 2, 0.1)); root.position.y = -0.05 + abs(wave(t, 0.12)) }
    },
    {
        let arc = CGMutablePath(); arc.addArc(center: .zero, radius: 0.68, startAngle: 2.5, endAngle: -2.2, clockwise: true)
        let ring = arc.copy(strokingWithWidth: 0.27, lineCap: .round, lineJoin: .round, miterLimit: 1).normalized()
        let root = node(nil, [node(paint(extrude(ring, 0.28, soft: 0.08), 0xB8C2D6, rough: 0.25)), node(paint(extrude(polygon([(-1.05, 0.72), (-0.98, -0.02), (-0.28, 0.32)]), 0.28, soft: 0.08), 0xB8C2D6, rough: 0.25))])
        return Model(name: "original", root: root) { t in root.eulerAngles = SCNVector3(0, wave(t, 0.5), ease(t) * turn) }
    },
]

/// Soft studio light: bright above, a warm and a cool side.
let studio: CGImage = {
    let w = 512, h = 256, c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let g = CGGradient(colorsSpace: nil, colors: [rgb(0x30343F).cgColor, rgb(0x8890A2).cgColor, rgb(0xFFFFFF).cgColor] as CFArray, locations: [0, 0.5, 1])!
    c.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: h), options: [])
    for (x, y, bw, bh, color) in [(60, 130, 90, 80, 0xFFF3E0), (330, 120, 110, 100, 0xFFFFFF), (450, 60, 40, 70, 0xBBD4FF)] { c.setFillColor(rgb(color).cgColor); c.fill(CGRect(x: x, y: y, width: bw, height: bh)) }
    return c.makeImage()!
}()

func write(_ image: CGImage, _ url: URL) { let d = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!; CGImageDestinationAddImage(d, image, nil); CGImageDestinationFinalize(d) }

/// A black notch with a glowing ring around it, in Driftlight's dusk colours turned upside down.
func icon() -> CGImage {
    let px = 1024, box = CGRect(x: 100, y: 100, width: 824, height: 824), space = CGColorSpace(name: CGColorSpace.sRGB)!
    let ring = SCNTorus(ringRadius: 0.585, pipeRadius: 0.075); ring.ringSegmentCount = 200; ring.pipeSegmentCount = 64
    let halo = node(paint(ring, 0xFFE2B4, rough: 0.3, glow: 0.45), 0, 0.2, 0, turn: SCNVector3(0.38, 0, -0.14))
    let notch = node(paint(extrude(CGPath(roundedRect: CGRect(x: -0.41, y: -0.27, width: 0.82, height: 1.6), cornerWidth: 0.2, cornerHeight: 0.2, transform: nil), 0.3, soft: 0.02), 0))
    notch.geometry?.firstMaterial?.lightingModel = .constant  // as black as the real one
    let scene = SCNScene(); scene.background.contents = NSColor.clear
    scene.lightingEnvironment.contents = studio; scene.lightingEnvironment.intensity = 1.2
    let cam = SCNCamera(); cam.usesOrthographicProjection = true; cam.orthographicScale = 1; cam.zNear = 0.1
    let eye = node(nil, 0, 0, 5); eye.camera = cam
    [halo, notch, eye].forEach(scene.rootNode.addChildNode)
    let r = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil); r.scene = scene; r.pointOfView = eye
    func shot() -> CGImage { SCNTransaction.flush(); return r.snapshot(atTime: 0, with: CGSize(width: px, height: px), antialiasingMode: .multisampling4X).cgImage(forProposedRect: nil, context: nil, hints: nil)! }
    let all = shot(); notch.isHidden = true; let light = shot()

    let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!, full = CGRect(x: 0, y: 0, width: px, height: px)
    let shape = NSBezierPath(roundedRect: box, xRadius: 185, yRadius: 185).cgPath
    c.addPath(shape); c.clip()
    c.drawLinearGradient(CGGradient(colorsSpace: space, colors: [0xFFBE82, 0xE58A72, 0x7A4F7C, 0x262C5E].map { rgb($0).cgColor } as CFArray, locations: [0, 0.3, 0.62, 1])!, start: CGPoint(x: 400, y: 924), end: CGPoint(x: 620, y: 100), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    for blur in [150, 60] as [CGFloat] { c.setShadow(offset: CGSize(width: 2000, height: 0), blur: blur, color: rgb(0xFFD9A0).withAlphaComponent(0.9).cgColor); c.draw(light, in: full.offsetBy(dx: -2000, dy: 0)) }  // only the glow lands on the icon
    c.setShadow(offset: .zero, blur: 0, color: nil)
    c.draw(all, in: full)
    c.addPath(shape); c.setStrokeColor(NSColor.white.withAlphaComponent(0.28).cgColor); c.setLineWidth(5); c.strokePath()
    return c.makeImage()!
}

let args = Array(CommandLine.arguments.dropFirst())
if args.count == 2, args[0] == "--icon" { write(icon(), URL(fileURLWithPath: args[1])); exit(0) }
let out = URL(fileURLWithPath: args.first ?? "Models"), only = Set(args.dropFirst())
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
let renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
for make in models {
    let m = make()
    if !only.isEmpty, !only.contains(m.name) { continue }
    let scene = SCNScene(); scene.background.contents = NSColor.clear
    scene.rootNode.addChildNode(m.root); m.pose(0)
    if !scene.write(to: out.appending(path: m.name + ".usdz"), options: nil, delegate: nil, progressHandler: nil) { print("could not write", m.name + ".usdz") }
    scene.lightingEnvironment.contents = studio; scene.lightingEnvironment.intensity = 1.5
    let sun = SCNLight(); sun.type = .directional; sun.intensity = 700
    scene.rootNode.addChildNode({ let n = node(nil, turn: SCNVector3(-0.8, -0.6, 0)); n.light = sun; return n }())
    let cam = SCNCamera(); cam.fieldOfView = 26; cam.zNear = 0.1
    let eye = node(nil, 0, 1.5, 5.6); eye.camera = cam; eye.look(at: SCNVector3(0, 0, 0)); scene.rootNode.addChildNode(eye)
    renderer.scene = scene; renderer.pointOfView = eye
    let sheet = CGContext(data: nil, width: side * columns, height: side * rows, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    sheet.interpolationQuality = .high
    for f in 0..<frames {
        autoreleasepool {
            m.pose(CGFloat(f) / CGFloat(frames)); SCNTransaction.flush()
            let shot = renderer.snapshot(atTime: 0, with: CGSize(width: side * 2, height: side * 2), antialiasingMode: .multisampling4X)
            sheet.draw(shot.cgImage(forProposedRect: nil, context: nil, hints: nil)!, in: CGRect(x: f % columns * side, y: (rows - 1 - f / columns) * side, width: side, height: side))
        }
    }
    write(sheet.makeImage()!, out.appending(path: m.name + ".png"))
    print(m.name)
}
