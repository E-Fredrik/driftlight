import Foundation

/// One click: wallpaper (through Driftlight), dark or light, accent colour, and an optional Spotify playlist.
struct Mood: Identifiable {
    let id: String, name: String, symbol: String
    let keyword: String   // picks the default wallpaper by its title
    let dark: Bool
    let accent: Int       // macOS accent: 0 red, 1 orange, 2 yellow, 3 green, 4 blue, 5 purple, 6 pink

    static let all = [
        Mood(id: "rain", name: "Rainy night", symbol: "cloud.rain.fill", keyword: "burger", dark: true, accent: 1),
        Mood(id: "sunset", name: "Sunset", symbol: "sun.horizon.fill", keyword: "sunset", dark: false, accent: 1),
        Mood(id: "sakura", name: "Sakura", symbol: "camera.macro", keyword: "cherry", dark: true, accent: 6),
        Mood(id: "city", name: "City", symbol: "building.2.fill", keyword: "city", dark: true, accent: 5),
        Mood(id: "cozy", name: "Cozy", symbol: "cup.and.saucer.fill", keyword: "lofi", dark: true, accent: 2)]

    /// "https://open.spotify.com/playlist/ID?si=..." or "spotify:playlist:ID" to a safe URI. Anything else is nil.
    static func playlist(_ text: String) -> String? {
        guard let m = text.firstMatch(of: #/(playlist|album|track)[\/:]([A-Za-z0-9]{22})(?![A-Za-z0-9])/#), text.contains("spotify") else { return nil }
        return "spotify:\(m.1):\(m.2)"
    }
}
