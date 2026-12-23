import AppKit
import SwiftUI

/// The 3D objects. They are modelled in Sources/Modeler and rendered to sheets of frames in Models/, so nothing 3D runs here.
enum Model3D: String, CaseIterable {
    case bolt, bell, done, failed, sparkle, hourglass, tray, rain, sunset, sakura, city, cozy, cap, note, original

    static let side = 128, columns = 8, rows = 6, seconds = 2.0
    private var url: URL {
        Bundle.main.resourceURL?.appending(path: "Models/\(rawValue).png").nilIfMissing ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appending(path: "Models/\(rawValue).png")
    }

    /// Every frame, about 3 MB while in use. Kept only by the layer that plays them.
    func frames() -> [CGImage] {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let sheet = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary),
              sheet.width == Self.side * Self.columns, sheet.height == Self.side * Self.rows else { return [] }
        return (0..<Self.columns * Self.rows).compactMap { sheet.cropping(to: CGRect(x: $0 % Self.columns * Self.side, y: $0 / Self.columns * Self.side, width: Self.side, height: Self.side)).flatMap(Self.copy) }
    }

    @MainActor private static var stills: [Model3D: CGImage] = [:]
    @MainActor var still: CGImage? {
        if let s = Self.stills[self] { return s }
        let s = frames().first
        Self.stills[self] = s
        return s
    }

    /// A drawn copy, so one frame does not hold on to the whole sheet.
    private static func copy(_ i: CGImage) -> CGImage? {
        let c = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        c?.draw(i, in: CGRect(x: 0, y: 0, width: side, height: side))
        return c?.makeImage()
    }
}

private extension URL { var nilIfMissing: URL? { FileManager.default.fileExists(atPath: path) ? self : nil } }

/// Plays a model. The window server steps through the frames, Halo does no work per frame.
struct ModelView: NSViewRepresentable {
    enum Play { case still, loop, sometimes }  // sometimes = one round, then a rest, for things that stay on screen
    let model: Model3D
    var play = Play.loop
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    final class View: NSView {
        private var shown: (Model3D, Play)?
        override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true; layer?.contentsGravity = .resizeAspect; layer?.minificationFilter = .trilinear }
        required init?(coder: NSCoder) { nil }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func show(_ model: Model3D, _ play: Play) {
            guard shown?.0 != model || shown?.1 != play else { return }
            shown = (model, play)
            layer?.removeAnimation(forKey: "play")
            layer?.contents = model.still
            guard play != .still, case let frames = model.frames(), !frames.isEmpty else { return }
            let a = CAKeyframeAnimation(keyPath: "contents")
            a.values = frames; a.calculationMode = .discrete; a.duration = Model3D.seconds
            a.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 30, preferred: 24)
            let g = CAAnimationGroup()
            g.animations = [a]; g.duration = Model3D.seconds * (play == .loop ? 1 : 4); g.repeatCount = .infinity; g.isRemovedOnCompletion = false
            layer?.add(g, forKey: "play")
        }
    }

    func makeNSView(context: Context) -> View { View() }
    func updateNSView(_ v: View, context: Context) { v.show(model, reduceMotion ? .still : play) }
}

/// Still until the pointer is over it.
struct HoverModel: View {
    let model: Model3D, size: CGFloat, on: Bool
    var body: some View { ModelView(model: model, play: on ? .loop : .still).frame(width: size, height: size).scaleEffect(on ? 1.12 : 1).animation(.spring(response: 0.3, dampingFraction: 0.6), value: on).accessibilityHidden(true) }
}
