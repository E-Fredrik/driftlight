import AppKit

struct Wallpaper: Identifiable, Hashable { let id: String, title: String }

@MainActor
enum Moods {
    nonisolated static let support = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support/Driftlight")
    nonisolated static let driftlight = "dev.driftlight.app"

    static func wallpapers(in library: URL = support.appending(path: "Library")) -> [Wallpaper] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: library, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap { dir in
            guard let data = try? Data(contentsOf: dir.appending(path: "project.json")),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
            return Wallpaper(id: dir.lastPathComponent, title: json["title"] as? String ?? dir.lastPathComponent)
        }.sorted { $0.title < $1.title }
    }

    static func wallpaper(for mood: Mood, from all: [Wallpaper]) -> String? {
        if let saved = Store.shared.defaults.string(forKey: "wallpaper.\(mood.id)"), all.contains(where: { $0.id == saved }) { return saved }
        return all.first { $0.title.localizedCaseInsensitiveContains(mood.keyword) }?.id
    }

    static func apply(_ mood: Mood) {
        let store = Store.shared
        if store.defaults.dictionary(forKey: "before") == nil { store.defaults.set(currentLook(), forKey: "before") }
        store.mood = mood.id
        if let w = wallpaper(for: mood, from: wallpapers()) { select(w) }
        look(dark: mood.dark, accent: mood.accent)
        if let link = playlist(store.defaults.string(forKey: "playlist.\(mood.id)") ?? "") {
            Task { _ = await Music.osascript("tell application \"Spotify\" to play track \"\(link)\"") }
        }
    }

    /// Back to how the Mac looked before the first mood.
    static func restore() {
        guard let before = Store.shared.defaults.dictionary(forKey: "before") else { return }
        if let w = before["wallpaper"] as? String { select(w) }
        look(dark: before["dark"] as? Bool ?? false, accent: before["accent"] as? Int)
        Store.shared.defaults.removeObject(forKey: "before")
        Store.shared.mood = nil
    }

    private static func currentLook() -> [String: Any] {
        var now: [String: Any] = ["dark": UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"]
        now["accent"] = CFPreferencesCopyValue("AppleAccentColor" as CFString, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? Int
        now["wallpaper"] = currentWallpaper()
        return now
    }

    nonisolated static func currentWallpaper() -> String? { CFPreferencesCopyAppValue("current" as CFString, driftlight as CFString) as? String }

    private static func select(_ id: String) {
        DistributedNotificationCenter.default().postNotificationName(Notification.Name("dev.driftlight.select"), object: id, userInfo: nil, deliverImmediately: true)
        loadWallpaperColors(id)
    }

    private static func look(dark: Bool, accent: Int?) {
        CFPreferencesSetValue("AppleAccentColor" as CFString, accent as CFNumber?, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        for n in ["AppleColorPreferencesChangedNotification", "AppleAquaColorVariantChanged"] {
            DistributedNotificationCenter.default().postNotificationName(Notification.Name(n), object: nil, userInfo: nil, deliverImmediately: true)
        }
        Task { _ = await Music.osascript("tell application \"System Events\" to tell appearance preferences to set dark mode to \(dark)") }
    }

    nonisolated static func playlist(_ text: String) -> String? { Mood.playlist(text) }

    static func loadWallpaperColors(_ id: String? = currentWallpaper()) {
        guard let id, !id.contains("/") else { return }
        let folder = support.appending(path: "Library/\(id)")
        let files = [support.appending(path: "still-\(id).png")] + ["preview.jpg", "preview.png", "preview.jpeg"].map { folder.appending(path: $0) }
        guard let file = files.first(where: { FileManager.default.fileExists(atPath: $0.path) }),
              let image = Palette.thumbnail(CGImageSourceCreateWithURL(file as CFURL, nil)) else { return }
        Store.shared.wallpaperColors = Palette.from(image)
    }
}
