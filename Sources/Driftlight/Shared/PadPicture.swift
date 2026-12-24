import AppKit
import SwiftUI

// What the control pad shows while a finger is on it. The settings page draws the same pad. Tools/build.sh copies this file.

enum PadHintState {
    case slider(PadTouch.Zone, PadSlider, Double?, Int)  // its level, or the way it just stepped
    case rest, buttons(Int?), line([CGPoint]), unknown([CGPoint])
    case ran(PadAction, (String, [CGPoint])?)
    /// Goes away by itself.
    var isBrief: Bool { switch self { case .ran, .unknown: true; default: false } }
}

final class PadHintModel: ObservableObject {
    @Published var state = PadHintState.buttons(nil)
    @Published var shown = false
    var layout = PadLayout(), place = PadHint.notch, notch = CGSize(width: 185, height: 32)
}

extension PadTouch.Zone {
    var color: Color {
        switch self {
        case .left: Color(red: 1, green: 0.79, blue: 0.16); case .right: Color(red: 0.16, green: 0.86, blue: 0.78); case .top: Color(red: 1, green: 0.47, blue: 0.24)
        case .bottom: Color(red: 0.24, green: 0.88, blue: 0.42); case .middle: Color(red: 0.45, green: 0.6, blue: 1)
        }
    }
}

struct PadHintView: View {
    @ObservedObject var model: PadHintModel
    var body: some View {
        ZStack(alignment: model.place == .notch ? .top : model.place == .pointer ? .center : .bottom) {
            Color.clear
            switch model.place {
            case .notch:
                content.padding(.horizontal, 20).padding(.top, model.notch.height + 4).padding(.bottom, 14).frame(minWidth: model.notch.width + 60)
                    .background(.black, in: UnevenRoundedRectangle(bottomLeadingRadius: 24, bottomTrailingRadius: 24, style: .continuous))
                    .scaleEffect(x: model.shown ? 1 : 0.6, y: model.shown ? 1 : 0.1, anchor: .top)
            case .pad: PadPicture(model: model).scaleEffect(model.shown ? 1 : 0.96)
            default:
                content.padding(.horizontal, 18).padding(.vertical, 12).background(Color(white: 0.09).opacity(0.94), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white.opacity(0.14)) }
                    .scaleEffect(model.shown ? 1 : 0.92)
            }
        }
        .opacity(model.shown ? 1 : 0).foregroundStyle(.white).environment(\.colorScheme, .dark)
    }
    @ViewBuilder private var content: some View {
        switch model.state {
        case .slider(let z, let s, let v, let way):
            HStack(spacing: 12) {
                Image(systemName: s.kind.symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(z.color).frame(width: 22)
                if let v {
                    Capsule().fill(.white.opacity(0.2)).frame(width: 170, height: 6).overlay(alignment: .leading) { Capsule().fill(z.color).frame(width: max(6, 170 * v), height: 6) }
                    Text("\(Int((v * 100).rounded()))").font(.system(size: 13, weight: .semibold).monospacedDigit()).frame(width: 30, alignment: .trailing)
                } else {
                    Text(s.kind == .track && way != 0 ? (way > 0 ? "Forward" : "Back") : s.kind.title).font(.system(size: 13, weight: .semibold)).fixedSize()
                    HStack(spacing: 4) { ForEach([-1, 1], id: \.self) { w in Image(systemName: z == .bottom ? (w < 0 ? "chevron.left" : "chevron.right") : (w < 0 ? "chevron.down" : "chevron.up")).foregroundStyle(way.signum() == w ? z.color : .white.opacity(0.35)) } }
                        .font(.system(size: 12, weight: .bold))
                }
            }.frame(height: 24)
        case .rest: EmptyView()
        case .buttons(let on): PadButtonRow(layout: model.layout, on: on).frame(width: min(470, CGFloat(model.layout.buttons.count) * 84))
        case .line(let l): PadLine(points: l, color: PadTouch.Zone.middle.color).frame(width: 150, height: 94)
        case .unknown(let l): VStack(spacing: 6) { PadLine(points: l, color: .white.opacity(0.4)).frame(width: 120, height: 75); Text("No match").font(.system(size: 12, weight: .medium)).opacity(0.75) }
        case .ran(let a, let shape):
            HStack(spacing: 10) {
                if let shape { PadLine(points: shape.1, color: PadTouch.Zone.middle.color, fits: true).frame(width: 34, height: 28); Text(shape.0).opacity(0.75); Image(systemName: "arrow.right").font(.system(size: 10, weight: .bold)).opacity(0.5) }
                PadGlyph(action: a, size: 14)
                Text(a.title).lineLimit(1).frame(maxWidth: 260).fixedSize()
            }.font(.system(size: 13, weight: .semibold)).frame(height: 28)
        }
    }
}

/// An action's symbol, or the app's own icon.
struct PadGlyph: View {
    let action: PadAction, size: CGFloat
    var body: some View {
        if action.kind == .item, FileManager.default.fileExists(atPath: action.value) { Image(nsImage: NSWorkspace.shared.icon(forFile: action.value)).resizable().frame(width: size * 1.5, height: size * 1.5).frame(height: size * 1.2) }
        else { Image(systemName: action.symbol).font(.system(size: size, weight: .semibold)).frame(height: size * 1.2) }
    }
}

struct PadButtonRow: View {
    let layout: PadLayout, on: Int?
    var small = false
    var body: some View {
        GeometryReader { g in
            let all = layout.buttons.reduce(0) { $0 + $1.width }
            HStack(spacing: 0) {
                ForEach(Array(layout.buttons.enumerated()), id: \.element.id) { i, b in
                    VStack(spacing: 3) { PadGlyph(action: b.action, size: small ? 12 : 15); Text(b.action.short).font(.system(size: small ? 8.5 : 10, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8) }
                        .padding(.horizontal, 3).frame(width: g.size.width * b.width / max(all, 0.1), height: g.size.height)
                        .background { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(i == on ? PadTouch.Zone.top.color : .clear).padding(1.5) }
                        .foregroundStyle(i == on ? .black : .white)
                }
            }
        }.frame(height: small ? 34 : 46)
    }
}

struct PadLine: View {
    let points: [CGPoint], color: Color
    var fits = false  // as big as the space allows, for small pictures
    var body: some View {
        Canvas { c, s in
            guard let f = points.first else { return }
            let wide = PadDrawing.aspect, xs = points.map { $0.x * wide }, ys = points.map(\.y), x0 = xs.min()!, y0 = ys.min()!, w = xs.max()! - x0, h = ys.max()! - y0
            let k = min((s.width - 10) / max(w, 0.05), (s.height - 10) / max(h, 0.05))
            func at(_ p: CGPoint) -> CGPoint {
                fits ? CGPoint(x: s.width / 2 + (p.x * wide - x0 - w / 2) * k, y: s.height / 2 - (p.y - y0 - h / 2) * k) : CGPoint(x: 5 + p.x * (s.width - 10), y: 5 + (1 - p.y) * (s.height - 10))
            }
            var p = Path(); p.move(to: at(f)); points.dropFirst().forEach { p.addLine(to: at($0)) }
            c.addFilter(.shadow(color: color, radius: fits ? 2 : 5))
            c.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: fits ? 2.5 : 3.5, lineCap: .round, lineJoin: .round))
        }
    }
}

/// The whole pad, lit where the finger is.
struct PadPicture: View {
    @ObservedObject var model: PadHintModel
    private var zone: PadTouch.Zone? { switch model.state { case .rest: nil; case .slider(let z, _, _, _): z; case .buttons: .top; case .line, .unknown: .middle; case .ran(_, let s): s == nil ? .top : .middle } }
    private var hover: Int? { if case .buttons(let i) = model.state { return i }; return nil }
    var body: some View {
        let l = model.layout, w: CGFloat = 400, h: CGFloat = 250
        VStack(spacing: 8) {
            if case .slider(let z, let s, let v, _) = model.state { label(s.kind.title + (v.map { "  \(Int(($0 * 100).rounded()))" } ?? ""), z) }
            else if case .ran(let a, _) = model.state { label(a.title, zone ?? .top) }
            else if case .unknown = model.state { label("No match", .middle) } else if case .rest = model.state { EmptyView() } else { label(" ", .middle).hidden() }
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(white: 0.07).opacity(0.95))
                if l.top, !l.buttons.isEmpty { bar(.top, CGRect(x: 4, y: 4, width: w - 8, height: h * PadTouch.topHeight - 4)).overlay(alignment: .topLeading) { PadButtonRow(layout: l, on: hover, small: true).frame(width: w - 16).offset(x: 8, y: 10) } }
                let top = l.top && !l.buttons.isEmpty ? h * PadTouch.topHeight + 4 : 4
                if l.left.kind != .off { edge(.left, l.left, CGRect(x: 4, y: top, width: w * PadTouch.sideWidth, height: h - top - 4)) }
                if l.right.kind != .off { edge(.right, l.right, CGRect(x: w - w * PadTouch.sideWidth - 4, y: top, width: w * PadTouch.sideWidth, height: h - top - 4)) }
                if l.bottom.kind != .off { edge(.bottom, l.bottom, CGRect(x: w * PadTouch.sideWidth + 8, y: h - h * PadTouch.bottomHeight - 4, width: w * (1 - 2 * PadTouch.sideWidth) - 16, height: h * PadTouch.bottomHeight)) }
                switch model.state {
                case .line(let p), .unknown(let p): PadLine(points: p, color: PadTouch.Zone.middle.color)
                case .ran(_, let s?): PadLine(points: s.1, color: PadTouch.Zone.middle.color)
                default: EmptyView()
                }
            }.frame(width: w, height: h)
        }.foregroundStyle(.white)
    }
    private func label(_ t: String, _ z: PadTouch.Zone) -> some View { Text(t).font(.system(size: 13, weight: .semibold)).padding(.horizontal, 12).padding(.vertical, 5).background(Color(white: 0.07).opacity(0.95), in: Capsule()).overlay { Capsule().strokeBorder(z.color.opacity(0.8)) } }
    private func bar(_ z: PadTouch.Zone, _ r: CGRect) -> some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous).fill(z.color.opacity(zone == z ? 0.42 : 0.14)).overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(z.color.opacity(zone == z ? 1 : 0.55), lineWidth: 1.5) }
            .shadow(color: z.color.opacity(zone == z ? 0.7 : 0), radius: 10).frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY)
    }
    private func edge(_ z: PadTouch.Zone, _ s: PadSlider, _ r: CGRect) -> some View {
        bar(z, r).overlay(alignment: .topLeading) { Image(systemName: s.kind.symbol).font(.system(size: 13, weight: .semibold)).frame(width: r.width, height: r.height, alignment: z == .bottom ? .center : .bottom).padding(.bottom, z == .bottom ? 0 : 10).offset(x: r.minX, y: r.minY - (z == .bottom ? 0 : 10)) }
    }
}
