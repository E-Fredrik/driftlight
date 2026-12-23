import AppKit
import Observation
import SwiftUI

enum Stage: Equatable { case idle, live, strip, open, drop, ask }  // strip = live plus a line of text below, drop = files held over the notch
/// What the right half of the open notch shows. Music always has the left half.
enum Page: String, CaseIterable {
    case shelf = "Shelf", tasks = "Tasks", moods = "Moods", mac = "Mac"
    var symbol: String { switch self { case .shelf: "tray.fill"; case .tasks: "checklist"; case .moods: "paintpalette.fill"; case .mac: "gauge.with.needle" } }
}

@MainActor @Observable
final class NotchModel {
    var stage = Stage.idle
    var notch = CGSize(width: 200, height: 32)

    var stripHeight: CGFloat = 30
    var page = Page.shelf
    var draft = ""            // what is typed on the tasks page
    var drop = DropAction.keep
    // the question being answered
    var askID: UUID?
    var askIndex = 0
    var picked: Set<String> = []
    var answers: [String: String] = [:]
    var askText = ""
    var askHeight: CGFloat = 300
    @ObservationIgnored var startTyping: () -> Void = {}
    @ObservationIgnored var close: () -> Void = {}
    static let wing: CGFloat = 46
    func size(_ s: Stage) -> CGSize {
        switch s {
        case .idle: notch
        case .live: CGSize(width: notch.width + Self.wing * 2, height: notch.height)
        case .strip: CGSize(width: notch.width + Self.wing * 2, height: notch.height + stripHeight)
        case .open, .drop: CGSize(width: 720, height: notch.height + 172)
        case .ask: CGSize(width: AskView.width, height: notch.height + askHeight)
        }
    }
    /// One row of text, or two when it does not fit beside the menu bar's own items.
    func height(for strip: Strip) -> CGFloat {
        if strip.model != nil { return StripView.big }
        guard strip.detail.isEmpty else { return 30 }
        let wide = (strip.text as NSString).size(withAttributes: [.font: StripView.font]).width
        return wide > size(.live).width - StripView.inset * 2 - 4 ? 46 : 30
    }
    /// How far the top corners flare out into the screen edge.
    func ear(_ s: Stage) -> CGFloat { switch s { case .idle: 0; case .live, .strip: 6; case .open, .drop, .ask: 14 } }
    func radius(_ s: Stage) -> CGFloat { switch s { case .idle: 12; case .live: 13; case .strip: 18; case .open, .drop, .ask: 30 } }
}

/// Black shape that grows out of the top edge: corners curve outwards at the top and are rounded below.
struct NotchShape: Shape {
    var ear: CGFloat, radius: CGFloat
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(ear, radius) }
        set { ear = newValue.first; radius = newValue.second }
    }

    func path(in r: CGRect) -> Path {
        let e = max(0, min(ear, r.width / 4)), c = max(0, min(radius, (r.height - e), r.width / 2 - e))
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.minX + e, y: r.minY + e), control: CGPoint(x: r.minX + e, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX + e, y: r.maxY - c))
        p.addQuadCurve(to: CGPoint(x: r.minX + e + c, y: r.maxY), control: CGPoint(x: r.minX + e, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - e - c, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.maxX - e, y: r.maxY - c), control: CGPoint(x: r.maxX - e, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - e, y: r.minY + e))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: r.maxX - e, y: r.minY))
        p.closeSubpath()
        return p
    }
}

private struct Haze: ViewModifier {  // content comes into focus instead of only fading
    let on: Bool
    func body(content: Content) -> some View { content.blur(radius: on ? 10 : 0).opacity(on ? 0 : 1).scaleEffect(on ? 0.94 : 1, anchor: .top) }
}

struct NotchView: View {
    let model: NotchModel
    let store: Store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let stage = model.stage, size = model.size(stage), ear = model.ear(stage), open = stage == .open, big = open || stage == .drop || stage == .ask
        let shape = NotchShape(ear: ear, radius: model.radius(stage))
        ZStack(alignment: .top) {
            shape.fill(.black).shadow(color: .black.opacity(big ? 0.5 : 0), radius: 14, y: 6)
            // Each layout keeps its final size while the shape moves over it, so text never reflows mid-animation.
            ZStack(alignment: .top) {
                if open { OpenView(model: model, store: store, notchHeight: model.notch.height).frame(width: size.width, height: size.height).transition(focus(delay: 0.06)) }
                if stage == .ask, let ask = store.asks.first {
                    AskView(model: model, ask: ask, store: store).frame(width: size.width, height: size.height, alignment: .top).id(model.askIndex).transition(focus(delay: 0.06))
                }
                if stage == .drop {
                    DropZones(model: model, tint: store.accent).padding(.top, model.notch.height + 10).padding([.horizontal, .bottom], 18)
                        .frame(width: size.width, height: size.height).transition(focus(delay: 0.06))
                }
                if stage == .live || stage == .strip { LiveView(store: store, notch: model.notch).frame(width: model.size(.live).width).transition(focus(delay: 0.1)) }
                if stage == .strip, let strip = store.strip {
                    StripView(strip: strip, tint: strip.bad ? .red : store.accent).frame(width: size.width, height: model.stripHeight).padding(.top, model.notch.height)
                        .id(strip).transition(focus(delay: 0.05))
                }
            }
            .frame(width: size.width, height: size.height, alignment: .top)
            .overlay(alignment: .topLeading) { cover(open: open, live: stage == .live || stage == .strip) }
            .frame(width: size.width + ear * 2)
            .clipShape(shape)
        }
        .frame(width: size.width + ear * 2, height: size.height)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(motion(open: big), value: stage)
        .animation(.smooth(duration: 0.25), value: model.page)
        .animation(.smooth(duration: 0.3), value: model.askHeight)
        .animation(.smooth(duration: 0.3), value: store.strip)
        .animation(.smooth(duration: 0.3), value: model.stripHeight)
        .animation(.smooth(duration: 0.3), value: store.notice)
        .animation(.smooth(duration: 0.3), value: store.track?.id)
        .environment(\.colorScheme, .dark)
    }

    /// One cover that travels from the small spot beside the notch to its place in the open panel.
    @ViewBuilder private func cover(open: Bool, live: Bool) -> some View {
        if store.track != nil {
            let h = model.notch.height, side: CGFloat = open ? 92 : 24
            Cover(store: store, side: side, radius: open ? 14 : 6)
                .shadow(color: store.accent.opacity(open ? 0.45 : 0), radius: 14)
                .offset(x: open ? 20 : (NotchModel.wing - side) / 2, y: open ? h + 10 : (h - side) / 2)
                .opacity(open || (live && store.musicShown && store.notice == nil) ? 1 : 0)
        }
    }

    /// Springs start from wherever the shape is now, so leaving halfway just turns it around.
    private func motion(open: Bool) -> Animation {
        reduceMotion ? .easeOut(duration: 0.15) : open ? .spring(response: 0.42, dampingFraction: 0.8) : .spring(response: 0.36, dampingFraction: 1)
    }

    private func focus(delay: Double) -> AnyTransition {
        if reduceMotion { return .opacity }
        let t = AnyTransition.modifier(active: Haze(on: true), identity: Haze(on: false))
        return .asymmetric(insertion: t.animation(.smooth(duration: 0.3).delay(delay)), removal: t.animation(.smooth(duration: 0.14)))
    }
}

struct StripView: View {
    let strip: Strip, tint: Color
    static let inset: CGFloat = 16, big: CGFloat = 86
    static let font: NSFont = {
        let f = NSFont.systemFont(ofSize: 13, weight: .semibold)
        return f.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 13) } ?? f
    }()

    var body: some View {
        if let model = strip.model {
            HStack(spacing: 14) {
                ModelView(model: model).frame(width: 70, height: 70)
                VStack(alignment: .leading, spacing: 2) {
                    Text(strip.text).font(.system(size: 16, weight: .bold, design: .rounded)).foregroundStyle(.white).lineLimit(2).minimumScaleFactor(0.8)
                    if !strip.detail.isEmpty { Text(strip.detail).font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit()).foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.75) }
                }
                Spacer(minLength: 0)
            }.padding(.horizontal, Self.inset + 4).padding(.bottom, 10).accessibilityElement(children: .combine)
        } else { line }
    }

    private var line: some View {
        Text("\(Text(strip.text).foregroundStyle(.white))\(Text(strip.detail.isEmpty ? "" : "  " + strip.detail).foregroundStyle(tint))")
            .lineLimit(strip.detail.isEmpty ? 2 : 1).minimumScaleFactor(0.75).multilineTextAlignment(.center)
        .font(Font(Self.font)).padding(.horizontal, Self.inset).padding(.bottom, 5)
    }
}

struct LiveView: View {
    let store: Store, notch: CGSize

    var body: some View {
        HStack(spacing: 0) {
            left.frame(width: NotchModel.wing)
            Spacer(minLength: notch.width)
            right.frame(width: NotchModel.wing)
        }
        .opacity(store.strip?.model == nil ? 1 : 0)  // the big model below says it all
        .frame(height: notch.height)
        .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
    }

    @ViewBuilder private var left: some View {
        switch store.notice {
        case .charging: Image(systemName: "bolt.fill").foregroundStyle(.green)
        case .timerDone: Image(systemName: "bell.fill").foregroundStyle(store.accent)
        case .job(let ok): Image(systemName: ok ? "checkmark.circle.fill" : "xmark.octagon.fill").foregroundStyle(ok ? .green : .red)
        case nil:
            if store.musicShown { Color.clear }  // NotchView draws the cover
            else if store.timerEnd != nil { ModelView(model: .hourglass, play: .sometimes).frame(width: 26, height: 26) }
            else if store.jobs.isEmpty, !store.runsShown.isEmpty { ModelView(model: .sparkle, play: .sometimes).frame(width: 26, height: 26) }
            else { Image(systemName: store.jobs.isEmpty ? "info.circle" : "terminal.fill").foregroundStyle(store.accent) }
        }
    }

    @ViewBuilder private var right: some View {
        switch store.notice {
        case .charging(let percent): Text("\(percent)%").foregroundStyle(.green)
        case .timerDone: Text("Done").foregroundStyle(.white)
        case .job(let ok): Text(ok ? "Done" : "Failed").foregroundStyle(ok ? .white : .red)
        case nil:
            if let end = store.timerEnd { Countdown(end: end).foregroundStyle(.white) }
            else if let job = store.jobs.last { Text(job.start, style: .timer).lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(.white) }
            else if let run = store.runsShown.first {
                VStack(spacing: 1) {  // stacked, so an hour still fits
                    if store.musicShown { Image(systemName: "sparkle").font(.system(size: 9, weight: .bold)) }  // the cover has the left side
                    Text(run.start, style: .timer).lineLimit(1).minimumScaleFactor(0.7)
                }.padding(.horizontal, 3).foregroundStyle(store.accent).accessibilityElement(children: .combine).accessibilityLabel("Claude has been thinking")
            }
            else if store.musicShown { Bars(color: store.colors[0]).frame(width: 18, height: 14) }
        }
    }
}

struct Countdown: View {
    let end: Date
    var body: some View { Text(timerInterval: min(Date(), end)...end, countsDown: true).lineLimit(1).minimumScaleFactor(0.7).multilineTextAlignment(.center) }
}

struct Cover: View {
    let store: Store, side: CGFloat, radius: CGFloat
    var body: some View {
        Group {
            if let art = store.art { Image(nsImage: art).resizable().scaledToFill() }
            else { ZStack { store.accent.opacity(0.3); ModelView(model: .note, play: side > 40 && store.playing ? .loop : .still).frame(width: side * 0.8, height: side * 0.8) } }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

struct OpenView: View {
    @Bindable var model: NotchModel
    let store: Store, notchHeight: CGFloat
    @FocusState private var typing: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(spacing: 10) {
                if let track = store.track { song(track) } else { empty }
                HStack(spacing: 6) {
                    timer
                    Spacer(minLength: 0)
                    Button { store.musicOn.toggle() } label: {
                        HStack(spacing: 5) { Image(systemName: store.musicOn ? "circle" : "checkmark.circle.fill"); Text("Stay small") }.modifier(Chip())
                    }.buttonStyle(Press()).help("Keep the closed notch small while music plays").accessibilityLabel("Keep the closed notch small while music plays").accessibilityValue(store.musicOn ? "off" : "on")
                }.frame(height: 28)
            }
            .frame(width: 292)
            Rectangle().fill(.white.opacity(0.12)).frame(width: 1)
            VStack(spacing: 10) {
                HStack(spacing: 4) {
                    ForEach(Page.allCases, id: \.self, content: tab)
                    Spacer(minLength: 0)
                    IconButton(symbol: "gearshape.fill", label: "Settings", tint: .white.opacity(0.75)) { SettingsWindow.shared.show() }
                }.frame(height: 28)
                Group {
                    switch model.page {
                    case .shelf: ShelfPage(store: store)
                    case .tasks: tasks
                    case .moods: moods
                    case .mac: StatsPage(store: store)
                    }
                }.frame(height: 96)
            }
        }
        .padding(.top, notchHeight + 10).padding(.horizontal, 20).padding(.bottom, 18)
        .frame(maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .topLeading) { thinking }
    }

    /// Left of the camera, in the row the open panel leaves empty.
    @ViewBuilder private var thinking: some View {
        if let run = store.runs.first {
            HStack(spacing: 5) {
                Image(systemName: "sparkle")
                Text("Claude thinking").fixedSize()
                Text(run.start, style: .timer).monospacedDigit().fixedSize()
                if store.runs.count > 1 { Text("+\(store.runs.count - 1)").foregroundStyle(.white.opacity(0.65)).fixedSize() }
            }
            .font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundStyle(store.accent)
            .frame(height: notchHeight).padding(.leading, 20).help(store.runs.map(\.project).joined(separator: ", "))
        }
    }

    private func tab(_ page: Page) -> some View {
        let on = model.page == page
        return Button {
            model.page = page
            if page == .tasks { model.startTyping(); typing = true }
        } label: {
            HStack(spacing: 5) { Image(systemName: page.symbol); Text(page == .tasks && !store.dues.isEmpty ? "Tasks \(store.dues.count)" : page.rawValue) }
                .font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundStyle(on ? store.accent : .white.opacity(0.75))
                .padding(.horizontal, 10).frame(height: 28).background(.white.opacity(on ? 0.15 : 0), in: .capsule).contentShape(.capsule)
        }.buttonStyle(Press()).accessibilityAddTraits(on ? .isSelected : [])
    }

    private var moods: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
            ForEach(Mood.all) { m in MoodTile(name: m.name, model: Model3D(rawValue: m.id) ?? .original, on: store.mood == m.id, tint: store.accent) { Moods.apply(m) } }
            MoodTile(name: "Original", model: .original, on: false, tint: store.accent) { Moods.restore() }.disabled(store.mood == nil).opacity(store.mood == nil ? 0.45 : 1)
        }
    }

    private var tasks: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                TextField("", text: $model.draft, prompt: Text("25m essay, 15% of 80, or a task").foregroundStyle(.white.opacity(0.45)))
                    .textFieldStyle(.plain).font(.system(size: 13, weight: .medium)).focused($typing)
                    .onSubmit(submit).onExitCommand { model.draft = ""; model.close() }
                if let s = Smart.read(model.draft) { Text(s.hint).font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundStyle(store.accent).fixedSize() }
            }
            .padding(.horizontal, 12).frame(height: 30).background(.white.opacity(0.1), in: Capsule())
            .simultaneousGesture(TapGesture().onEnded { model.startTyping(); typing = true })
            if store.todos.isEmpty, store.dues.isEmpty {
                HStack(spacing: 10) { ModelView(model: .cap, play: .sometimes).frame(width: 44, height: 44); Text(store.elearnStatus.isEmpty ? "Tasks also show on your desktop widget" : store.elearnFailed ? store.elearnStatus : "Nothing due on eLearn in the next 30 days").font(.system(size: 12)).foregroundStyle(.white.opacity(0.65)) }.frame(maxHeight: .infinity)
            } else {
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(store.dues) { DueRow(due: $0, store: store) }
                        ForEach(store.sortedTodos) { TodoRow(todo: $0, store: store) }
                    }
                }
            }
        }.foregroundStyle(.white)
    }

    private func submit() {
        switch Smart.read(model.draft) {
        case .timer(let minutes, let label): store.startTimer(minutes: minutes, label: label)
        case .answer(let n):
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(Smart.plain(n), forType: .string)
            store.flash(Smart.number(n), detail: "copied")
        case .todo(let text): store.add(todo: text)
        case nil: return
        }
        Haptic.play(.levelChange)
        model.draft = ""; typing = true
    }

    private func song(_ track: Track) -> some View {
        HStack(spacing: 14) {
            Color.clear.frame(width: 92)  // NotchView draws the cover
            VStack(alignment: .leading, spacing: 0) {
                Text(track.title).font(.system(size: 15, weight: .bold, design: .rounded)).lineLimit(1)
                Text(track.artist).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                Spacer(minLength: 4)
                Scrubber(track: track, tint: store.accent)
                HStack(spacing: 14) {
                    IconButton(symbol: "backward.fill", label: "Previous song") { Music.shared.command("previous track") }
                    IconButton(symbol: track.playing ? "pause.fill" : "play.fill", label: track.playing ? "Pause" : "Play", size: 18) { Music.shared.command("playpause") }
                    IconButton(symbol: "forward.fill", label: "Next song") { Music.shared.command("next track") }
                }.frame(maxWidth: .infinity)
            }
        }
        .frame(height: 96).foregroundStyle(.white)
    }

    private var empty: some View {
        HStack {
            TimelineView(.everyMinute) { now in
                VStack(alignment: .leading, spacing: 2) {
                    Text(now.date, format: .dateTime.hour().minute()).font(.system(size: 40, weight: .semibold, design: .rounded))
                    Text(now.date, format: .dateTime.weekday(.wide).day().month(.wide)).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.65))
                }
            }
            Spacer()
            if let b = store.battery { BatteryRing(battery: b, tint: store.accent).frame(width: 58, height: 58) }
        }
        .frame(height: 96).foregroundStyle(.white)
    }

    @ViewBuilder private var timer: some View {
        if let end = store.timerEnd {
            Button { store.stopTimer() } label: {
                HStack(spacing: 6) { Countdown(end: end).fixedSize(); Image(systemName: "xmark") }.modifier(Chip())
            }.buttonStyle(Press()).accessibilityLabel("Stop timer")
        } else {
            ForEach([5, 15, 25], id: \.self) { m in
                Button { store.startTimer(minutes: Double(m)) } label: { Text("\(m)m").modifier(Chip()) }
                    .buttonStyle(Press()).accessibilityLabel("Start a \(m) minute timer")
            }
        }
    }
}

struct MoodTile: View {
    let name: String, model: Model3D, on: Bool, tint: Color, act: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: act) {
            HStack(spacing: 4) {
                HoverModel(model: model, size: 34, on: hover)
                Text(name).font(.system(size: 11, weight: .semibold, design: .rounded)).lineLimit(2).multilineTextAlignment(.leading).minimumScaleFactor(0.85)
                Spacer(minLength: 0)
            }
            .foregroundStyle(on ? tint : .white.opacity(0.92)).padding(.leading, 5).frame(maxWidth: .infinity).frame(height: 45)
            .background(.white.opacity(on ? 0.2 : hover ? 0.14 : 0.08), in: RoundedRectangle(cornerRadius: 11, style: .continuous)).contentShape(Rectangle())
        }.buttonStyle(Press()).onHover { hover = $0 }.accessibilityLabel("\(name) mood")
    }
}

struct TodoRow: View {
    let todo: Todo, store: Store
    var body: some View {
        let done = todo.doneAt != nil
        Button { store.toggle(todo) } label: {
            HStack(spacing: 8) {
                Image(systemName: done ? "checkmark.circle.fill" : "circle").foregroundStyle(done ? store.accent : .white.opacity(0.6))
                Text(todo.text).strikethrough(done).lineLimit(1).foregroundStyle(.white.opacity(done ? 0.5 : 0.92))
                Spacer(minLength: 0)
            }.font(.system(size: 13, weight: .medium, design: .rounded)).frame(height: 20).contentShape(Rectangle())
        }.buttonStyle(Press()).accessibilityLabel(todo.text).accessibilityValue(done ? "done" : "not done")
    }
}

/// Progress bar you can drag. The song jumps when you let go.
struct Scrubber: View {
    let track: Track, tint: Color
    @State private var drag: Double?

    var body: some View {
        TimelineView(.periodic(from: .now, by: track.playing ? 1 : 3600)) { now in
            let at = drag.map { $0 * track.duration } ?? track.position(at: now.date)
            VStack(spacing: 3) {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.18))
                        Capsule().fill(tint).frame(width: g.size.width * (track.duration > 0 ? at / track.duration : 0))
                            .animation(drag == nil && track.playing ? .linear(duration: 1) : nil, value: at)
                    }
                    .frame(height: drag == nil ? 4 : 7).frame(height: 12)
                    .animation(.smooth(duration: 0.2), value: drag == nil)
                    .contentShape(.rect)
                    .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                        guard track.duration > 0 else { return }
                        let to = min(1, max(0, v.location.x / g.size.width))
                        if drag == nil || (to != drag && (to == 0 || to == 1)) { Haptic.play(.alignment) }  // a tick on grab and at each end
                        drag = to
                    }.onEnded { _ in
                        if let drag { Music.shared.seek(to: drag * track.duration); Haptic.play(.levelChange) }
                        drag = nil
                    })
                }.frame(height: 12)
                HStack { Text(clock(at)); Spacer(); if track.duration > 0 { Text(clock(track.duration)) } }
                    .font(.system(size: 10, weight: .medium).monospacedDigit()).foregroundStyle(.white.opacity(0.6))
            }
        }
        .accessibilityElement().accessibilityLabel("Song position")
        .accessibilityValue("\(clock(track.position(at: Date()))) of \(clock(track.duration))")
    }
}

@MainActor enum Haptic {
    /// Only felt while a finger rests on the trackpad.
    static func play(_ pattern: NSHapticFeedbackManager.FeedbackPattern) {
        if Store.shared.hapticsOn { NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now) }
    }
}

func clock(_ seconds: Double) -> String { String(format: "%d:%02d", Int(seconds) / 60, Int(seconds) % 60) }

struct Chip: ViewModifier {
    func body(content: Content) -> some View {
        content.font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit()).foregroundStyle(.white)
            .padding(.horizontal, 9).frame(height: 26).background(.white.opacity(0.13), in: .capsule).contentShape(.capsule)
    }
}

struct Press: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.9 : 1).opacity(configuration.isPressed ? 0.7 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, down in if down { Haptic.play(.generic) } }
    }
}

struct IconButton: View {
    let symbol: String, label: String
    var size: CGFloat = 13
    var tint: Color = .white
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size, weight: .semibold)).foregroundStyle(tint).frame(width: 28, height: 28).contentShape(.rect)
        }.buttonStyle(Press()).help(label).accessibilityLabel(label)
    }
}

/// Four small bars drawn and moved by the window server, so Halo itself does no work per frame.
struct Bars: NSViewRepresentable {
    let color: NSColor

    final class View: NSView {
        let bars = (0..<4).map { _ in CALayer() }
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            bars.forEach { layer?.addSublayer($0); $0.cornerRadius = 1.5; $0.anchorPoint = CGPoint(x: 0.5, y: 0.5) }
        }
        required init?(coder: NSCoder) { nil }
        override func layout() {
            super.layout()
            let gap = bounds.width / 4
            for (i, b) in bars.enumerated() {
                b.bounds = CGRect(x: 0, y: 0, width: 3, height: bounds.height)
                b.position = CGPoint(x: gap * (CGFloat(i) + 0.5), y: bounds.midY)
            }
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            for (i, b) in bars.enumerated() {
                b.transform = CATransform3DMakeScale(1, 0.5, 1)
                guard window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { continue }
                let a = CABasicAnimation(keyPath: "transform.scale.y")
                a.fromValue = 0.25; a.toValue = 1; a.duration = [0.42, 0.56, 0.36, 0.5][i]
                a.autoreverses = true; a.repeatCount = .infinity
                a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                a.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 24)
                b.add(a, forKey: "bounce")
            }
        }
    }

    func makeNSView(context: Context) -> View { View() }
    func updateNSView(_ v: View, context: Context) { v.bars.forEach { $0.backgroundColor = color.cgColor } }
}

// MARK: - Windows

/// Sideways two-finger swipe, one song per gesture.
struct Swipe {
    private var x: CGFloat = 0, y: CGFloat = 0, done = false
    /// 1 = next, -1 = previous, nil = nothing yet. `dx` follows the fingers: negative is left.
    mutating func add(dx: CGFloat, dy: CGFloat, began: Bool) -> Int? {
        if began { self = Swipe() }
        x += dx; y += dy
        guard !done, abs(x) > 50, abs(x) > abs(y) * 1.5 else { return nil }
        done = true
        return x < 0 ? 1 : -1
    }
}

/// Reports the pointer and swipes inside `zone`, even while another app is in front.
final class HoverView: NSView {
    var onHover: (Bool) -> Void = { _ in }
    var onSwipe: (Int) -> Void = { _ in }
    var onFiles: (Bool) -> Void = { _ in }  // files from another app are over this view, or left
    var onDropped: ([URL]) -> Void = { _ in }

    private func outside(_ s: NSDraggingInfo) -> Bool { s.draggingSource == nil && s.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) }
    override func draggingEntered(_ s: NSDraggingInfo) -> NSDragOperation { guard outside(s) else { return [] }; onFiles(true); return .copy }
    override func draggingUpdated(_ s: NSDraggingInfo) -> NSDragOperation { guard outside(s) else { return [] }; onFiles(true); return .copy }
    override func draggingExited(_ s: NSDraggingInfo?) { onFiles(false) }
    override func performDragOperation(_ s: NSDraggingInfo) -> Bool {
        let urls = s.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        onDropped(urls)
        return !urls.isEmpty
    }
    var zone: NSRect? { didSet { updateTrackingAreas() } }  // nil = the whole view
    private var swipe = Swipe()

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        var options: NSTrackingArea.Options = [.mouseEnteredAndExited, .activeAlways]
        if zone == nil { options.insert(.inVisibleRect) } else { options.insert(.assumeInside) }  // the pointer is already here when the panel opens
        addTrackingArea(NSTrackingArea(rect: zone ?? .zero, options: options, owner: self))
    }
    override func mouseEntered(with event: NSEvent) { onHover(true) }
    override func mouseExited(with event: NSEvent) { onHover(false) }
    override func scrollWheel(with event: NSEvent) {
        guard event.phase != [], event.momentumPhase == [] else { return }
        let sign: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
        if let way = swipe.add(dx: event.scrollingDeltaX * sign, dy: event.scrollingDeltaY, began: event.phase == .began) { onSwipe(way) }
    }
}

final class FirstClickHost<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Can take typing without bringing Halo in front of the app being used.
final class TypingPanel: NSPanel {
    var typing = false
    override var canBecomeKey: Bool { typing }
    /// A text field swallows the click, so SwiftUI never hears of it: take the keyboard here, before the field sees it.
    override func sendEvent(_ e: NSEvent) {
        if e.type == .leftMouseDown, !typing, let c = contentView, var v = c.hitTest(c.superview?.convert(e.locationInWindow, from: nil) ?? e.locationInWindow) as NSView? {
            while !(v is NSTextField), let up = v.superview { v = up }
            if v is NSTextField { typing = true; makeKey(); makeFirstResponder(v) }
        }
        super.sendEvent(e)
    }
}

/// Two windows. `stage` draws and never changes size, so the spring has nothing to fight. `sensor` is an invisible
/// strip over the notch that notices the pointer; `stage` ignores the mouse until it is open.
@MainActor
final class NotchController {
    let model = NotchModel()
    private let store = Store.shared
    private let stage = NotchController.panel(level: 3), sensor = NotchController.panel(level: 4)
    private let stageView = HoverView(), sensorView = HoverView()
    private var screen: NSScreen?
    private var hovering = false, dragging = false
    private var hoverTask: Task<Void, Never>?, movedTask: Task<Void, Never>?
    private static let margin: CGFloat = 40  // room for the shadow

    private static func panel(level: Int) -> TypingPanel {
        let p = TypingPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + level)
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        p.hidesOnDeactivate = false; p.animationBehavior = .none
        return p
    }

    init() {
        let host = FirstClickHost(rootView: NotchView(model: model, store: store))
        host.sizingOptions = []; host.autoresizingMask = [.width, .height]
        stageView.addSubview(host)
        stage.contentView = stageView; stage.ignoresMouseEvents = true
        sensor.contentView = sensorView
        sensor.backgroundColor = NSColor(white: 0, alpha: 0.01)  // fully clear windows let the pointer through
        sensorView.onHover = { [weak self] in self?.sensed($0) }
        stageView.onHover = { [weak self] in if !$0 { self?.left() } }
        for v in [stageView, sensorView] {
            v.onSwipe = { [weak self] in self?.skip($0) }
            v.registerForDraggedTypes([.fileURL])
            v.onFiles = { [weak self] in self?.files($0) }
            v.onDropped = { [weak self] in self?.dropped($0) }
        }
        model.startTyping = { [weak self] in self?.stage.typing = true; self?.stage.makeKey() }
        model.close = { [weak self] in self?.hovering = false; self?.refresh() }
        NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: stage, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.left() }
        }
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification, NSWorkspace.didHideApplicationNotification, NSWorkspace.didUnhideApplicationNotification] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    if name == NSWorkspace.activeSpaceDidChangeNotification { self?.left(); self?.checkFullScreen() }
                    self?.windowsMoved()
                }
            }
        }
        // A click is how windows get dragged, closed and zoomed. Watching clicks needs no permission.
        NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in MainActor.assumeIsolated { self?.windowsMoved() } }
    }

    /// Going in or out of full screen always changes the Space, so that is the only time to look.
    private func checkFullScreen() {
        let id = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        let now = id.map(Pinned.isFullScreen) ?? false
        if now != store.fullScreen { store.fullScreen = now }
    }

    private func windowsMoved() {
        guard store.musicShown, store.lyricsOn, !store.line.isEmpty else { return }  // also checked again on every new line
        movedTask?.cancel()
        movedTask = Task {
            try? await Task.sleep(for: .milliseconds(400))  // let the window finish moving
            if !Task.isCancelled { refresh() }
        }
    }

    /// Is an ordinary window of another app under the lyric strip? Bounds need no permission; nothing else is read.
    private func isWindowBelow() -> Bool {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let live = model.size(.live), area = top(CGSize(width: live.width, height: live.height + 46)), primary = NSScreen.screens.first?.frame.maxY ?? 0
        return Self.covers(CGRect(x: area.minX, y: primary - area.maxY + live.height, width: live.width, height: 46), windows: list, me: getpid())
    }

    /// `strip` and the window bounds are measured from the top left of the main screen.
    static func covers(_ strip: CGRect, windows: [[String: Any]], me: pid_t) -> Bool {
        windows.contains { w in
            guard w[kCGWindowLayer as String] as? Int == 0, (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.1, w[kCGWindowOwnerPID as String] as? pid_t != me,
                  let b = w[kCGWindowBounds as String] as? NSDictionary, let bounds = CGRect(dictionaryRepresentation: b) else { return false }
            return bounds.intersects(strip)
        }
    }

    /// The MacBook's own screen only. With the lid closed there is no notch, so nothing is drawn.
    func placeOnScreen() {
        screen = NSScreen.screens.first {
            let id = $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
            return $0.safeAreaInsets.top > 0 && id.map { CGDisplayIsBuiltin($0) != 0 } == true
        }
        if let s = screen, let l = s.auxiliaryTopLeftArea, let r = s.auxiliaryTopRightArea {
            model.notch = CGSize(width: r.minX - l.maxX, height: s.safeAreaInsets.top)
            let most = CGSize(width: max(model.size(.open).width, AskView.width), height: model.notch.height + 460)  // the largest question
            stage.setFrame(top(CGSize(width: most.width + Self.margin * 2, height: most.height + Self.margin)), display: true)
            stageView.subviews.first?.frame = stageView.bounds
        }
        checkFullScreen()
        refresh()
    }

    func refresh() {
        let hidden = store.hideInCaptures
        stage.sharingType = hidden ? .none : .readOnly; sensor.sharingType = stage.sharingType
        store.canAsk = store.notchOn && !store.away && !store.fullScreen && screen != nil && !(hidden && store.recorded)
        guard store.canAsk else {
            store.asks.forEach { $0.reply(nil) }  // nobody can see it here, so Claude asks in its own window
            hoverTask?.cancel(); hovering = false; dragging = false; stage.typing = false
            model.stage = .idle; stage.ignoresMouseEvents = true
            stage.orderOut(nil); sensor.orderOut(nil)
            return
        }
        if store.musicShown, store.lyricsOn, !store.line.isEmpty, case let below = isWindowBelow(), below != store.windowBelow { store.windowBelow = below }
        let strip = store.strip
        if let strip, case let h = model.height(for: strip), h != model.stripHeight { model.stripHeight = h }
        let ask = store.asks.first
        if let ask {
            if model.askID != ask.id { model.askID = ask.id; model.askIndex = 0; model.picked = []; model.answers = [:]; model.askText = ""; hovering = false; Haptic.play(.levelChange) }
            let h = AskView.height(ask.questions[min(model.askIndex, ask.questions.count - 1)])
            if h != model.askHeight { model.askHeight = h }
        }
        let active = hovering || dragging || ask != nil
        let wanted: Stage = dragging ? .drop : ask != nil ? .ask : hovering ? .open : strip != nil ? .strip : store.musicShown || store.timerEnd != nil || store.notice != nil || !store.jobs.isEmpty || !store.runsShown.isEmpty ? .live : .idle
        if wanted != model.stage { model.stage = wanted }
        let rest = model.size(wanted == .idle ? .idle : .live)  // the strip lets clicks through to the app below
        sensor.setFrame(top(rest), display: true)
        if stage.ignoresMouseEvents == active { stage.ignoresMouseEvents = !active }
        let shown = model.size(wanted), zone = active ? NSRect(x: (stageView.bounds.width - shown.width) / 2, y: stageView.bounds.height - shown.height, width: shown.width, height: shown.height) : .zero
        if stageView.zone != zone { stageView.zone = zone }
        if !active, stage.typing { stage.typing = false; stage.orderOut(nil) }  // hands the keyboard back to the app in front
        if !stage.isVisible { stage.orderFrontRegardless(); sensor.orderFrontRegardless(); Pinned.add([stage, sensor]) }
    }

    private func top(_ size: CGSize) -> NSRect {
        let f = screen?.frame ?? .zero
        return NSRect(x: f.midX - size.width / 2, y: f.maxY - size.height, width: size.width, height: size.height)
    }

    private func sensed(_ inside: Bool) {
        guard !hovering, !dragging, store.asks.isEmpty else { return }
        hoverTask?.cancel()
        guard inside else { return }
        hoverTask = Task {
            try? await Task.sleep(for: .milliseconds(70))  // passing by on the way to the menu bar does not open it
            guard !Task.isCancelled else { return }
            if store.flash?.model == .cap { model.page = .tasks }  // an eLearn reminder: open on the list it is in
            hovering = true
            Haptic.play(.alignment)
            refresh()
            await Music.shared.syncPosition()
        }
    }

    private func left() {
        guard hovering else { return }
        hoverTask?.cancel()
        hoverTask = Task {
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled, !(stage.isKeyWindow && !model.draft.isEmpty), !top(model.size(.open)).insetBy(dx: -2, dy: -2).contains(NSEvent.mouseLocation) else { return }
            hovering = false
            refresh()
        }
    }

    private func files(_ over: Bool) {
        hoverTask?.cancel()
        if over {
            let area = top(model.size(.drop)), action = DropAction.at(NSEvent.mouseLocation.x - area.minX, width: area.width)
            if action != model.drop || !dragging { model.drop = action; Haptic.play(.alignment) }
            if !dragging { dragging = true; hovering = false; refresh() }
        } else {
            hoverTask = Task {  // also fires when the drag moves from one of the two windows to the other
                try? await Task.sleep(for: .milliseconds(160))
                if !Task.isCancelled { dragging = false; refresh() }
            }
        }
    }

    private func dropped(_ urls: [URL]) {
        hoverTask?.cancel()
        dragging = false
        if !urls.isEmpty {
            Haptic.play(.levelChange)
            if model.drop == .keep { model.page = .shelf; hovering = true }
            Shelf.run(model.drop, on: urls)
        }
        refresh()
    }

    private func skip(_ way: Int) {
        guard store.track != nil, !hovering || NSEvent.mouseLocation.x < (screen?.frame.midX ?? 0) else { return }  // the right half scrolls its own list
        Haptic.play(.levelChange)
        Music.shared.command(way > 0 ? "next track" : "previous track")
    }
}

/// A layer of its own above every desktop. Windows that merely join all desktops still slide along with the swipe between
/// them; windows here stay put, like the real notch. Private SkyLight calls: if they go away, the old sliding is back.
@MainActor
enum Pinned {
    private static let lib = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW)
    private static func call<T>(_ name: String, as: T.Type) -> T? { dlsym(lib, name).map { unsafeBitCast($0, to: T.self) } }
    private static let connection = call("SLSMainConnectionID", as: (@convention(c) () -> Int32).self)?() ?? 0
    private static let space: UInt64 = {
        guard connection != 0,
              let create = call("SLSSpaceCreate", as: (@convention(c) (Int32, Int32, CFDictionary?) -> UInt64).self),
              let level = call("SLSSpaceSetAbsoluteLevel", as: (@convention(c) (Int32, UInt64, Int32) -> Int32).self),
              let show = call("SLSShowSpaces", as: (@convention(c) (Int32, CFArray) -> Int32).self) else { return 0 }
        let id = create(connection, 1, nil)
        guard id != 0 else { return 0 }
        _ = level(connection, id, 100)  // above the desktops (0), below the lock screen (300)
        _ = show(connection, [NSNumber(value: id)] as CFArray)
        return id
    }()

    static func add(_ windows: [NSWindow]) {
        guard space != 0, let move = call("SLSSpaceAddWindowsAndRemoveFromSpaces", as: (@convention(c) (Int32, UInt64, CFArray, Int32) -> Int32).self) else { return }
        _ = move(connection, space, windows.map { NSNumber(value: $0.windowNumber) } as CFArray, 7)
    }

    static func isFullScreen(_ display: CGDirectDisplayID) -> Bool {
        guard let copy = call("SLSCopyManagedDisplaySpaces", as: (@convention(c) (Int32) -> Unmanaged<CFArray>?).self),
              let all = copy(connection)?.takeRetainedValue() as? [[String: Any]] else { return false }
        let uuid = CGDisplayCreateUUIDFromDisplayID(display).map { CFUUIDCreateString(nil, $0.takeRetainedValue()) as String }
        return isFullScreen(uuid, in: all)
    }

    /// Space type 4 is a full screen app. With "Displays have separate Spaces" off there is one entry, for all displays.
    static func isFullScreen(_ uuid: String?, in displays: [[String: Any]]) -> Bool {
        let mine = displays.first { $0["Display Identifier"] as? String == uuid } ?? (displays.count == 1 ? displays[0] : nil)
        return (mine?["Current Space"] as? [String: Any])?["type"] as? Int == 4
    }
}

/// Knows when any app starts or stops recording or sharing the screen. macOS has no public call for this, so it uses
/// SkyLight; if a macOS update removes it, only this extra hiding is lost.
@MainActor
enum ScreenWatch {
    private typealias Callback = @convention(c) (UInt32, UnsafeMutableRawPointer?, UInt32, UnsafeMutableRawPointer?) -> Void
    private static let lib = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW)

    static func start() {
        guard let p = dlsym(lib, "SLSRegisterNotifyProc") else { return }
        let register = unsafeBitCast(p, to: (@convention(c) (Callback, UInt32, UnsafeMutableRawPointer?) -> Int32).self)
        for event: UInt32 in [1502, 1503] { _ = register({ _, _, _, _ in DispatchQueue.main.async { ScreenWatch.update() } }, event, nil) }  // started, stopped
        update()
    }

    static func update() {
        guard let p = dlsym(lib, "SLSIsScreenWatcherPresent") else { return }
        let now = unsafeBitCast(p, to: (@convention(c) () -> Bool).self)()
        if now != Store.shared.recorded { Store.shared.recorded = now }
    }
}
