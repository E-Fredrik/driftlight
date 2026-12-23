import AppKit
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @Bindable var store: Store
    @State private var city = Store.shared.city
    @State private var login = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?
    private let wallpapers = Moods.wallpapers()

    var body: some View {
        Form {
            Section("Show") {
                Toggle("Living notch", isOn: $store.notchOn)
                if store.notchOn {
                    Toggle("Widen the notch while music plays", isOn: $store.musicOn)
                    if store.musicOn {
                        Toggle("Show the song name when it changes", isOn: $store.peekOn)
                        Toggle("Show lyrics under the notch when no window is there (needs Driftlight)", isOn: $store.lyricsOn)
                    }
                    Toggle("Show finished downloads", isOn: $store.downloadsOn)
                    Toggle("Hide the notch in screenshots and recordings", isOn: $store.hideInCaptures)
                    Toggle("Trackpad haptics", isOn: $store.hapticsOn)
                }
                Toggle("Edge glow while music plays", isOn: $store.glowOn)
                if store.glowOn { Slider(value: $store.glowStrength, in: 0.2...1) { Text("Glow strength") } }
                Toggle("Desktop widget", isOn: $store.widgetsOn)
                Toggle("CPU, GPU, memory and heat in the menu bar", isOn: $store.statsOn)
            }
            if store.statsOn { Section { BarEditor(layout: $store.barLayout, labels: $store.barLabels) } header: { Text("Menu bar numbers") } footer: { Text("Each line is one column: what is on top, and what is below it. Clicking the numbers in the menu bar opens this too.") } }
            if store.widgetsOn {
                Section {
                    TextField("City for weather", text: $city, prompt: Text("Leave empty to hide weather"))
                        .onSubmit { store.city = city.trimmingCharacters(in: .whitespaces) }
                    Toggle("Next calendar event, with a reminder 10 minutes before", isOn: $store.eventsOn)
                } header: { Text("Widget") } footer: { Text("Press Return to save the city. It is sent to open-meteo.com to get the weather. Drag the widget to move it.") }
            }
            Section {
                Toggle("Show what is due on eLearn", isOn: $store.elearnOn)
                if store.elearnOn, !store.elearnStatus.isEmpty { LabeledContent(store.elearnStatus) { Button("Check now") { Elearn.load() } } }
            } header: { Text("eLearn") } footer: { Text("Uses the eLearn server set up in the Claude app, every 30 minutes. It only reads your deadlines. A reminder drops down a day and an hour before.") }
            Section {
                ForEach(Mood.all) { MoodRow(mood: $0, wallpapers: wallpapers) }
                Button("Restore my original look") { Moods.restore() }.disabled(store.mood == nil)
            } header: { Text("Moods") } footer: { Text("A mood changes the Driftlight wallpaper, dark or light mode and the accent color. Some apps only pick up a new accent color after they reopen.") }
            Section {
                Toggle("Open at login", isOn: $login).onChange(of: login) { _, on in
                    do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }; loginError = nil }
                    catch { loginError = error.localizedDescription }
                }
                if let loginError { Text(loginError).foregroundStyle(.red) }
                Button("Quit Halo") { NSApp.terminate(nil) }
            } footer: { Text("Halo has no Dock or menu bar icon. Point at the notch and click the gear, or open Halo again, to get back here.") }
        }
        .formStyle(.grouped).frame(width: 480, height: 640)
    }
}

struct MoodRow: View {
    let mood: Mood, wallpapers: [Wallpaper]
    @State private var wallpaper = ""
    @State private var playlist = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(mood.name, systemImage: mood.symbol)
                Spacer()
                Picker("Wallpaper", selection: $wallpaper) {
                    if wallpaper.isEmpty { Text("None").tag("") }
                    ForEach(wallpapers) { Text($0.title).tag($0.id) }
                }.labelsHidden().frame(maxWidth: 190)
                Button("Use") { Moods.apply(mood) }
            }
            TextField("Playlist", text: $playlist, prompt: Text("Spotify playlist link (optional)")).labelsHidden()
                .foregroundStyle(playlist.isEmpty || Moods.playlist(playlist) != nil ? Color.primary : .red)
        }
        .onAppear {
            wallpaper = Moods.wallpaper(for: mood, from: wallpapers) ?? ""
            playlist = Store.shared.defaults.string(forKey: "playlist.\(mood.id)") ?? ""
        }
        .onChange(of: wallpaper) { _, new in Store.shared.defaults.set(new, forKey: "wallpaper.\(mood.id)") }
        .onChange(of: playlist) { _, new in Store.shared.defaults.set(new, forKey: "playlist.\(mood.id)") }
    }
}

@MainActor
final class SettingsWindow: NSObject, NSWindowDelegate {
    static let shared = SettingsWindow()
    private var window: NSWindow?

    func show() {
        guard !App.packed else { return Self.openDriftlight("Notch") }  // one settings window for everything
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(store: .shared)))
            w.title = "Halo"; w.styleMask = [.titled, .closable]; w.isReleasedWhenClosed = false; w.delegate = self
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    static func openDriftlight(_ page: String) {
        DistributedNotificationCenter.default().postNotificationName(Notification.Name("dev.driftlight.settings"), object: "page|\(page)|", userInfo: nil, deliverImmediately: true)
    }

    func windowWillClose(_ notification: Notification) { window = nil }
}
