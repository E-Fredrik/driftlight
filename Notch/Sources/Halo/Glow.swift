import AppKit

/// Soft album-coloured light on the screen edges while music plays. The window server animates it; Halo sleeps.
@MainActor
final class GlowController {
    private var windows: [NSWindow] = []
    private let store = Store.shared

    func rebuild() {
        windows.forEach { $0.orderOut(nil) }
        windows = NSScreen.screens.map { screen in
            let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
            w.isOpaque = false; w.backgroundColor = .clear; w.hasShadow = false
            w.ignoresMouseEvents = true; w.isReleasedWhenClosed = false
            w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]  // not over full screen apps
            w.contentView = GlowView(frame: NSRect(origin: .zero, size: screen.frame.size))
            w.setFrame(screen.frame, display: false)
            return w
        }
        refresh()
    }

    func refresh() {
        for w in windows {
            guard let view = w.contentView as? GlowView else { continue }
            if store.glowing {
                view.show(store.colors, strength: store.glowStrength)
                if !w.isVisible { w.orderFrontRegardless() }
            } else if w.isVisible {
                view.fadeOut { [store] in if !store.glowing { w.orderOut(nil) } }
            }
        }
    }
}

final class GlowView: NSView {
    private let light = CALayer()
    private let edges = (0..<4).map { _ in CAGradientLayer() }
    static let depth: CGFloat = 46

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(light)
        light.frame = bounds; light.opacity = 0
        let w = bounds.width, h = bounds.height, d = Self.depth
        let rects = [CGRect(x: 0, y: 0, width: w, height: d), CGRect(x: 0, y: h - d, width: w, height: d),
                     CGRect(x: 0, y: 0, width: d, height: h), CGRect(x: w - d, y: 0, width: d, height: h)]
        let directions = [((0.5, 0.0), (0.5, 1.0)), ((0.5, 1.0), (0.5, 0.0)), ((0.0, 0.5), (1.0, 0.5)), ((1.0, 0.5), (0.0, 0.5))]
        for (i, e) in edges.enumerated() {
            e.frame = rects[i]
            e.startPoint = CGPoint(x: directions[i].0.0, y: directions[i].0.1)
            e.endPoint = CGPoint(x: directions[i].1.0, y: directions[i].1.1)
            e.locations = [0, 0.18, 0.5, 1]
            light.addSublayer(e)
        }
    }
    required init?(coder: NSCoder) { nil }

    func show(_ colors: [NSColor], strength: Double) {
        CATransaction.begin(); CATransaction.setAnimationDuration(1.2)
        for (i, e) in edges.enumerated() {
            let c = colors[i % colors.count]
            e.colors = [0.75, 0.38, 0.1, 0].map { c.withAlphaComponent($0).cgColor }
        }
        light.opacity = Float(strength)
        CATransaction.commit()
        guard light.animation(forKey: "breathe") == nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let a = CABasicAnimation(keyPath: "sublayerTransform.scale")
        a.fromValue = 1; a.toValue = 1.022; a.duration = 3.6  // pushes the light a little past the edge and back
        a.autoreverses = true; a.repeatCount = .infinity
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        a.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 24, preferred: 15)
        light.add(a, forKey: "breathe")
    }

    func fadeOut(_ done: @escaping () -> Void) {
        CATransaction.begin(); CATransaction.setAnimationDuration(0.6)
        CATransaction.setCompletionBlock { [light] in
            done()
            if light.opacity == 0 { light.removeAnimation(forKey: "breathe") }
        }
        light.opacity = 0
        CATransaction.commit()
    }
}
