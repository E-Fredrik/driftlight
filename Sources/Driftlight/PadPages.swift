import AppKit
import SwiftUI
import UniformTypeIdentifiers

// The Control pad and Knock pages. They only write pad.json; Driftlight Tools reads it and does the work.

@MainActor final class PadStore: ObservableObject {
    @Published var config: PadConfig { didSet { if config != oldValue { later() } } }
    @Published var trouble: String?
    /// What Tools reports while a shape or a side is being taught.
    @Published var drawn: [CGPoint] = []
    @Published var heard: (mode: String, force: Double, side: String, marks: [Double], at: Date)?
    private let file: URL
    private var saving: DispatchWorkItem?, ear: NSObjectProtocol?

    /// A bare build is a check, which must not touch the user's own settings.
    init(_ file: URL = Bundle.main.bundleIdentifier == nil ? FileManager.default.temporaryDirectory.appendingPathComponent("pad-check-\(getpid()).json") : PadConfig.file) {
        self.file = file; config = PadConfig.load(file)
        ear = DistributedNotificationCenter.default().addObserver(forName: Notification.Name("dev.driftlight.pad"), object: nil, queue: .main) { [weak self] n in
            MainActor.assumeIsolated { self?.take(n.object as? String ?? "") }
        }
    }
    deinit { if let ear { DistributedNotificationCenter.default().removeObserver(ear) } }

    private func later() {
        saving?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.save() }
        saving = w; DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: w)
    }
    /// Now, if anything is waiting to be written.
    func save() {
        guard let w = saving else { return }
        w.cancel(); saving = nil
        do { try config.save(file); trouble = nil; ToolsApp.tell("pad") } catch { trouble = "Could not save: \(error.localizedDescription)" }
    }
    func teach(_ what: String) { Handoff("teach", what).send(Handoff.toTools) }

    /// Any app could post one of these, so only numbers in the right amount count.
    func take(_ s: String) {
        guard let bar = s.firstIndex(of: "|") else { return }
        let words = s[s.index(after: bar)...].split(separator: " ")
        switch s[..<bar] {
        case "shape":
            let v = words.compactMap { Double($0) }
            guard v.count == words.count, v.count % 2 == 0, (6...4000).contains(v.count), v.allSatisfy({ (0...1).contains($0) }) else { return }
            drawn = stride(from: 0, to: v.count, by: 2).map { CGPoint(x: v[$0], y: v[$0 + 1]) }
        case "knock":
            guard words.count == 3 + KnockEar.marks, let f = Double(words[1]), f.isFinite else { return }
            let m = words.dropFirst(3).compactMap { Double($0) }.filter(\.isFinite)
            if m.count == KnockEar.marks { heard = (String(words[0]), f, String(words[2]), m, Date()) }
        default: break
        }
    }
}

/// Why nothing would happen, with the button that changes it.
private struct PadState: View {
    @ObservedObject var model: SettingsModel
    let on: Bool
    private struct Trouble { var text: String, button = "", fix: () -> Void = {} }

    private var trouble: Trouble? {
        guard on else { return nil }
        switch ToolsApp.state {
        case .missing: return Trouble(text: "This build has no tools. Run build.sh.")
        case .waiting: return Trouble(text: "Waiting for Vorssaint to close")
        case .off: return Trouble(text: "Driftlight Tools is off, and it does this work", button: "Turn on") { model.act { ToolsApp.set(true) } }
        case .stopped: return Trouble(text: "Driftlight Tools is starting")
        case .running: break
        }
        switch CFPreferencesCopyAppValue("driftlightPad" as CFString, ToolsApp.id as CFString) as? String {  // written by PadEngine.report
        case "needs permission": return Trouble(text: "Driftlight Tools needs Accessibility", button: "Open System Settings") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!) }
        case "needs keys": return Trouble(text: "Driftlight Tools needs Input Monitoring", button: "Open System Settings") { ToolsApp.tell("keys") }
        case "no trackpad": return Trouble(text: "No trackpad found")
        case "no sensor": return Trouble(text: "This Mac has no motion sensor that can be read")
        default: return nil
        }
    }
    var body: some View {
        if let t = trouble {
            LabeledContent(t.text) { if !t.button.isEmpty { Button(t.button, action: t.fix) } }.foregroundStyle(.orange)
        }
    }
}

// MARK: - One action

struct ActionPicker: View {
    let name: String
    @Binding var action: PadAction
    var body: some View {
        HStack(spacing: 8) {
            Menu {
                Button(PadKind.nothing.title) { action = PadAction(.nothing) }
                ForEach(PadGroup.allCases, id: \.self) { g in
                    Menu(g.rawValue) {
                        ForEach(PadKind.allCases.filter { $0.group == g && $0 != .nothing }, id: \.self) { k in
                            Button { if k == .item { choose() } else { action = PadAction(k) } } label: { Label(k.title, systemImage: k.symbol) }
                        }
                    }
                }
            } label: { Label(action.kind == .keys || action.kind == .item ? action.title : action.kind.title, systemImage: action.symbol) }
                .fixedSize().accessibilityLabel(name).accessibilityValue(action.title)
            switch action.kind {
            case .keys: KeyField(combo: Binding(get: { action.value }, set: { action.value = $0; action.name = "" }))
            case .item: Button("Choose…", action: choose)
            case .link, .text, .shortcut, .script:
                TextField(name, text: $action.value, prompt: Text(action.kind.asks ?? "")).labelsHidden().textFieldStyle(.roundedBorder).frame(minWidth: 120)
                    .foregroundStyle(action.kind == .link && !action.value.isEmpty && !action.isReady ? .red : .primary)
            default: EmptyView()
            }
        }
    }
    private func choose() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.directoryURL = URL(fileURLWithPath: "/Applications"); p.message = "Choose an app, a file or a folder"
        if p.runModal() == .OK, let u = p.url { action = PadAction(.item, u.path) }
    }
}

/// Click, then press the keys.
struct KeyField: View {
    @Binding var combo: String
    @State private var listening: Any?
    var body: some View {
        Button(listening != nil ? "Press the keys…" : KeyCombo(combo)?.shown ?? "Set keys") { listening == nil ? listen() : stop() }
            .onDisappear(perform: stop).help("Click, then press the shortcut. Escape cancels.")
    }
    private func listen() {
        listening = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if e.keyCode == 53, e.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty { stop(); return nil }
            if let k = KeyCombo(code: e.keyCode, flags: CGEventFlags(rawValue: UInt64(e.modifierFlags.intersection([.command, .option, .control, .shift, .function]).rawValue))) { combo = k.text; stop() }
            return nil
        }
    }
    private func stop() { listening.map(NSEvent.removeMonitor); listening = nil }
}

/// Which app a layout is for. Both pages have the same row.
private struct AppRow: View {
    let layouts: [(id: String, name: String)]
    @Binding var app: String
    let add: (String, String) -> Void, remove: (String) -> Void
    var body: some View {
        HStack {
            Picker("Layout", selection: $app) { ForEach(layouts, id: \.id) { Text($0.name).tag($0.id) } }
            Button { pick() } label: { Image(systemName: "plus") }.help("Give an app its own layout").accessibilityLabel("Give an app its own layout")
            Button { remove(app) } label: { Image(systemName: "minus") }.disabled(app.isEmpty).help("Remove this app's layout").accessibilityLabel("Remove this app's layout")
        }
    }
    private func pick() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.application]; p.directoryURL = URL(fileURLWithPath: "/Applications"); p.message = "Choose the app that gets its own layout"
        guard p.runModal() == .OK, let u = p.url, let id = Bundle(url: u)?.bundleIdentifier else { return }
        add(id, FileManager.default.displayName(atPath: u.path).replacingOccurrences(of: ".app", with: ""))
    }
}

// MARK: - Control pad

struct PadPage: View {
    @ObservedObject var model: SettingsModel
    @StateObject private var store = PadStore()
    @State private var app = ""
    @State private var teaching = false
    private var at: Int { store.config.layouts.firstIndex { $0.app == app } ?? store.config.layouts.firstIndex { $0.app.isEmpty } ?? 0 }
    private var layout: Binding<PadLayout> { Binding(get: { store.config.layouts[at] }, set: { store.config.layouts[at] = $0 }) }

    var body: some View {
        SettingsForm {
            Section {
                Switch("Control pad", "Hold \(store.config.keys.isEmpty ? "a key" : names) and the trackpad's edges become sliders and buttons", $store.config.on)
                PadState(model: model, on: store.config.on)
                if let t = store.trouble { Text(t).foregroundStyle(.red) }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Key to hold")
                    LazyVGrid(columns: Array(repeating: GridItem(spacing: 6), count: 5), spacing: 6) {
                        ForEach(HoldKey.allCases, id: \.self) { k in
                            let on = store.config.keys.contains(k)
                            Button { if !on { store.config.keys.insert(k) } else if store.config.keys.count > 1 { store.config.keys.remove(k) } } label: { Text(k.title).frame(maxWidth: .infinity) }
                                .buttonStyle(.bordered).tint(on ? .accentColor : nil).fontWeight(on ? .bold : .regular).accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                }
                Picker("Show what I do", selection: $store.config.hint) { ForEach(PadHint.allCases, id: \.self) { Text($0.title).tag($0) } }
                Switch("Tick at each step", "A light tap in the trackpad", $store.config.ticks)
            } footer: { Text("Two fingers always scroll and swipe as usual. Let the key go and it is your normal trackpad.") }

            Section("Layout") {
                AppRow(layouts: store.config.layouts.map { ($0.app, $0.app.isEmpty ? "Every app" : $0.name) }, app: $app, add: { id, name in
                    if !store.config.layouts.contains(where: { $0.app == id }) { var l = PadTemplate.all.first { $0.apps.contains(id) }?.layout ?? store.config.layout(for: nil); l.app = id; l.name = name; if l.shapes.isEmpty { l.shapes = store.config.layout(for: nil).shapes }; store.config.layouts.append(l) }
                    app = id
                }, remove: { id in app = ""; store.config.layouts.removeAll { $0.app == id && !id.isEmpty } })
                HStack {
                    Menu("Use a template") {
                        ForEach([true, false], id: \.self) { forApps in
                            Menu(forApps ? "For an app" : "For everything") { ForEach(PadTemplate.all.filter { $0.apps.isEmpty != forApps }) { t in Button(t.name) { use(t) } } }
                        }
                    }.fixedSize()
                    Button("Save as file…", action: export); Button("Open file…", action: open)
                }
                PadPicture(model: { let m = PadHintModel(); m.layout = store.config.layouts[at]; m.state = .rest; return m }()).frame(maxWidth: .infinity).padding(.vertical, 4).accessibilityHidden(true)
            }
            Section("Edges") {
                SliderRow(name: "Left edge", zone: .left, slider: layout.left); SliderRow(name: "Right edge", zone: .right, slider: layout.right); SliderRow(name: "Bottom edge", zone: .bottom, slider: layout.bottom)
            }
            Section {
                Switch("Buttons along the top", nil, layout.top)
                ForEach(layout.buttons) { $b in
                    HStack {
                        ActionPicker(name: "Button", action: $b.action)
                        Spacer(minLength: 4)
                        if layout.wrappedValue.buttons.count <= 3 { Slider(value: $b.width, in: 0.5...3).frame(width: 80).help("Width").accessibilityLabel("Width") }
                        Button { move(b.id) } label: { Image(systemName: "arrow.up") }.disabled(b.id == layout.wrappedValue.buttons.first?.id).help("One place to the left").accessibilityLabel("One place to the left")
                        Button { layout.wrappedValue.buttons.removeAll { $0.id == b.id } } label: { Image(systemName: "trash") }.help("Remove").accessibilityLabel("Remove button")
                    }.buttonStyle(.borderless)
                }
                Button("Add a button") { layout.wrappedValue.buttons.append(PadButton(PadAction(.mute))); if layout.wrappedValue.buttons.count > 3 { for i in layout.wrappedValue.buttons.indices { layout.wrappedValue.buttons[i].width = 1 } } }
                    .disabled(layout.wrappedValue.buttons.count >= PadLayout.most)
            } header: { Text("Buttons") } footer: { Text("Up to eight. Slide along the row and lift on the one you want.") }
            Section {
                Switch("Drawn shapes", nil, layout.middle)
                ForEach(layout.shapes) { $s in
                    HStack(spacing: 10) {
                        PadLine(points: s.samples.first ?? [], color: .accentColor, fits: true).frame(width: 44, height: 28).accessibilityHidden(true)
                        Text(s.name).frame(width: 90, alignment: .leading).lineLimit(1)
                        ActionPicker(name: s.name, action: $s.action)
                        Spacer(minLength: 4)
                        Toggle(s.name, isOn: $s.on).labelsHidden()
                        Button { layout.wrappedValue.shapes.removeAll { $0.id == s.id } } label: { Image(systemName: "trash") }.buttonStyle(.borderless).help("Remove").accessibilityLabel("Remove \(s.name)")
                    }
                }
                Button("Teach a new shape…") { store.save(); teaching = true }.disabled(ToolsApp.state != .running)
            } header: { Text("Shapes") } footer: { Text("Which way round you draw counts. A drawing that is not clear does nothing.") }
        }
        .sheet(isPresented: $teaching) { TeachShape(store: store, others: layout.wrappedValue.shapes, key: names) { layout.wrappedValue.shapes.append($0) } }
        .onDisappear { store.save() }
    }
    private var names: String { HoldKey.allCases.filter(store.config.keys.contains).map(\.title).joined(separator: " and ") }
    private func move(_ id: UUID) { if let i = layout.wrappedValue.buttons.firstIndex(where: { $0.id == id }), i > 0 { layout.wrappedValue.buttons.swapAt(i, i - 1) } }
    /// A template changes the edges and buttons. The shapes are yours and stay.
    private func use(_ t: PadTemplate) {
        guard let a = t.apps.first else { let old = store.config.layouts[at]; var l = t.layout; l.app = old.app; l.name = old.name; l.shapes = old.shapes; store.config.layouts[at] = l; return }
        let id = t.apps.first { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil } ?? a
        var l = t.layout; l.app = id
        if let i = store.config.layouts.firstIndex(where: { $0.app == id }) { l.shapes = store.config.layouts[i].shapes; store.config.layouts[i] = l } else { l.shapes = store.config.layout(for: nil).shapes; store.config.layouts.append(l) }
        app = id
    }
    private func export() {
        let p = NSSavePanel(); p.allowedContentTypes = [.json]; p.nameFieldStringValue = "\(layout.wrappedValue.app.isEmpty ? "Every app" : layout.wrappedValue.name) pad.json"
        if p.runModal() == .OK, let u = p.url { do { try JSONEncoder().encode(layout.wrappedValue).write(to: u, options: .atomic) } catch { store.trouble = "Could not save: \(error.localizedDescription)" } }
    }
    private func open() {
        let p = NSOpenPanel(); p.allowedContentTypes = [.json]
        guard p.runModal() == .OK, let u = p.url else { return }
        guard let data = try? Data(contentsOf: u), data.count < 5_000_000, var l = try? JSONDecoder().decode(PadLayout.self, from: data) else { store.trouble = "That file is not a pad layout."; return }
        l = l.safe(); l.app = layout.wrappedValue.app; l.name = layout.wrappedValue.name
        store.config.layouts[at] = l; store.trouble = nil
    }
}

private struct SliderRow: View {
    let name: String, zone: PadTouch.Zone
    @Binding var slider: PadSlider
    var body: some View {
        Picker(selection: $slider.kind) { ForEach(PadSlide.allCases, id: \.self) { Label($0.title, systemImage: $0.symbol).tag($0) } } label: { Label { Text(name) } icon: { Circle().fill(zone.color).frame(width: 9, height: 9) } }
        if slider.kind == .own {
            LabeledContent(zone == .bottom ? "To the left" : "Down") { ActionPicker(name: "\(name), one way", action: $slider.less) }
            LabeledContent(zone == .bottom ? "To the right" : "Up") { ActionPicker(name: "\(name), other way", action: $slider.more) }
        }
    }
}

private struct TeachShape: View {
    @ObservedObject var store: PadStore
    let others: [PadShape], key: String, done: (PadShape) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var samples: [[CGPoint]] = []
    @State private var name = ""
    @State private var action = PadAction(.missionControl)
    @State private var note = ""
    var body: some View {
        VStack(spacing: 14) {
            Text(samples.count < 3 ? "Hold \(key) and draw your shape" : "Got it").font(.title2.bold())
            Text(samples.count < 3 ? "Use one finger, in one stroke. Three times, the same way each time." : "Give it a name and an action.").foregroundStyle(.secondary)
            HStack(spacing: 12) {
                ForEach(0..<3, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 12).fill(.quaternary).frame(width: 128, height: 82).overlay { if samples.indices.contains(i) { PadLine(points: samples[i], color: .accentColor, fits: true).padding(6) } else { Text("\(i + 1)").foregroundStyle(.secondary) } }
                }
            }.accessibilityElement().accessibilityLabel("\(samples.count) of 3 drawn")
            Text(note.isEmpty ? " " : note).foregroundStyle(.orange)
            if samples.count == 3 { TextField("Name", text: $name, prompt: Text("Name")).textFieldStyle(.roundedBorder).frame(width: 240); ActionPicker(name: "Action", action: $action) }
            HStack {
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                if !samples.isEmpty { Button("Start over") { samples = []; note = "" } }
                Button("Add shape") { done(PadShape(name: name.trimmingCharacters(in: .whitespaces), action: action, samples: samples)); dismiss() }
                    .keyboardShortcut(.defaultAction).disabled(samples.count < 3 || name.trimmingCharacters(in: .whitespaces).isEmpty || !action.isReady)
            }
        }
        .padding(24).frame(width: 480)
        .onAppear { store.drawn = []; store.teach("shape") }.onDisappear { store.teach("") }
        .onChange(of: store.drawn) { _, l in take(l) }
    }
    private func take(_ l: [CGPoint]) {
        guard samples.count < 3, !l.isEmpty else { return }
        guard let e = PadDrawing.even(l) else { note = "Too small. Draw it bigger."; return }
        if let f = samples.first.flatMap(PadDrawing.even), PadDrawing.difference(e, f) > 0.3 { note = "That one looks different from the first. Try again."; return }
        if let o = PadDrawing.tooClose([l], to: others) { note = "Too close to \(o.name). Draw something else."; samples = []; return }
        note = ""; samples.append(l)
    }
}

// MARK: - Knock

struct KnockPage: View {
    @ObservedObject var model: SettingsModel
    @StateObject private var store = PadStore()
    @State private var app = ""
    @State private var teaching = false
    @State private var trying = false
    private var k: Binding<KnockConfig> { $store.config.knock }
    private var at: Int { store.config.knock.layouts.firstIndex { $0.app == app } ?? store.config.knock.layouts.firstIndex { $0.app.isEmpty } ?? 0 }

    var body: some View {
        SettingsForm {
            Section {
                Switch("Knock", "Knock on the palm rest beside the trackpad to run a shortcut", k.on)
                PadState(model: model, on: store.config.knock.on)
                if let t = store.trouble { Text(t).foregroundStyle(.red) }
                LabeledContent {
                    HStack {
                        Button(store.config.knock.model == nil ? "Teach left and right…" : "Teach again…") { store.save(); trying = false; teaching = true }.disabled(ToolsApp.state != .running)
                        if store.config.knock.model != nil { Button("Forget") { store.config.knock.model = nil } }
                    }
                } label: { Text("Left and right"); Text(store.config.knock.model == nil ? "Not taught yet, so every knock counts as \u{201C}Anywhere\u{201D}" : "Taught. Teach again if the laptop stands on something very different") }
                LabeledContent("Sensitivity") { Slider(value: k.sensitivity, in: 0...1) { Text("Sensitivity") } minimumValueLabel: { Text("Firm") } maximumValueLabel: { Text("Soft") }.labelsHidden().frame(width: 260) }
                LabeledContent {
                    Button(trying ? "Stop" : "Try it") { trying.toggle(); store.save(); store.heard = nil; store.teach(trying ? "try" : "") }.disabled(ToolsApp.state != .running)
                } label: { Text("Test"); Text(trying ? result : "Shows what it hears. Nothing runs") }
            } footer: { Text("Knocks are ignored while you type, click or touch the trackpad. Nothing is recorded.") }

            Section {
                AppRow(layouts: store.config.knock.layouts.map { ($0.app, $0.app.isEmpty ? "Every app" : $0.name) }, app: $app, add: { id, name in
                    if !store.config.knock.layouts.contains(where: { $0.app == id }) { store.config.knock.layouts.append(KnockLayout(app: id, name: name)) }
                    app = id
                }, remove: { id in app = ""; store.config.knock.layouts.removeAll { $0.app == id && !id.isEmpty } })
                Picker("Second set, while holding", selection: k.hold) { ForEach(KnockConfig.Hold.allCases, id: \.self) { Text($0.title).tag($0) } }
            } header: { Text("Actions") } footer: { if !app.isEmpty { Text("What you leave on Nothing here does the same as in every other app.") } }
            ForEach(sets, id: \.text) { set in
                Section(set.side.title + (set.held ? ", holding \(store.config.knock.hold.title)" : "")) {
                    ForEach(1...3, id: \.self) { n in
                        let key = KnockKey(side: set.side, count: n, held: set.held).text
                        LabeledContent(["One knock", "Two knocks", "Three knocks"][n - 1]) {
                            ActionPicker(name: "\(set.side.title), \(n)", action: Binding(get: { store.config.knock.layouts[at].actions[key] ?? PadAction(.nothing) }, set: { store.config.knock.layouts[at].actions[key] = $0.kind == .nothing ? nil : $0 }))
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $teaching) { TeachKnock(store: store) }
        .onDisappear { store.teach(""); store.save() }
    }
    private var sets: [KnockKey] { [false, true].flatMap { held in (store.config.knock.model == nil ? [KnockSide.any] : [.left, .right]).map { KnockKey(side: $0, count: 1, held: held) } } }
    private var result: String {
        guard let h = store.heard else { return "Knock on the palm rest…" }
        let side = h.side == "L" ? "Left" : h.side == "R" ? "Right" : h.side == "A" ? "A knock" : "A knock, side not clear"
        return "\(side), \(h.force < 0.08 ? "soft" : h.force < 0.3 ? "medium" : "hard")"
    }
}

private struct TeachKnock: View {
    @ObservedObject var store: PadStore
    @Environment(\.dismiss) private var dismiss
    @State private var left: [[Double]] = []
    @State private var right: [[Double]] = []
    private static let want = 10
    private var side: String? { left.count < Self.want ? "left" : right.count < Self.want ? "right" : nil }
    private var trust: Double { KnockModel.trust(left: left, right: right) }
    var body: some View {
        VStack(spacing: 14) {
            if let side {
                Text("Knock on the \(side) palm rest").font(.title2.bold())
                Text("With a fingertip or knuckle, the way you will do it later. About one a second, \(Self.want) times.").foregroundStyle(.secondary).multilineTextAlignment(.center)
            } else {
                Text(trust >= 0.8 ? "Left and right are clear" : "Left and right sound too alike").font(.title2.bold())
                Text(trust >= 0.8 ? "\(Int((trust * 100).rounded()))% of your practice knocks were told apart." : "Only \(Int((trust * 100).rounded()))% could be told apart. Knock closer to the outer corners, a little firmer, then try again.").foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            HStack(spacing: 26) { dots("Left", left.count, side == "left"); dots("Right", right.count, side == "right") }
            HStack {
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                if !left.isEmpty { Button("Start over") { left = []; right = [] } }
                Button("Use it") { store.config.knock.model = KnockModel(left: left, right: right); store.save(); dismiss() }.keyboardShortcut(.defaultAction).disabled(side != nil || trust < 0.8)
            }
        }
        .padding(24).frame(width: 460)
        .onAppear { store.heard = nil; store.teach("left") }.onDisappear { store.teach("") }
        .onChange(of: side) { _, s in if let s { store.teach(s) } }
        .onChange(of: store.heard?.at) { _, _ in
            guard let h = store.heard, h.mode == side else { return }  // a late one from the other side does not count
            if h.mode == "left" { left.append(h.marks) } else { right.append(h.marks) }
        }
    }
    private func dots(_ t: String, _ n: Int, _ now: Bool) -> some View {
        VStack(spacing: 6) {
            Text(t).fontWeight(now ? .bold : .regular)
            HStack(spacing: 5) { ForEach(0..<Self.want, id: \.self) { i in Circle().fill(i < n ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary)).frame(width: 11, height: 11) } }
        }.accessibilityElement().accessibilityLabel("\(t), \(n) of \(Self.want)")
    }
}
