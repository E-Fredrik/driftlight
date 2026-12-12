# Driftlight

A menu bar live wallpaper app for macOS. It plays a looping video (or a web page) under your desktop icons, pauses itself when it should, and can show animated, time-synced lyrics of the song you are playing.

Built and tested on macOS 27.2 (Apple silicon) only. It is a personal project, not a polished release.

## What it does

- **Live desktop wallpaper.** Hardware-decoded video loops, one window per display. Measured at roughly 1 to 3% CPU while playing on one machine; your numbers will differ.
- **Power aware.** Pauses when the screen is locked or asleep and in Low Power Mode. An optional setting also pauses on battery.
- **Lock screen.** macOS gives apps no way to play video there, so Driftlight sets a still frame of the wallpaper as the desktop picture, and the lock screen shows it. This replaces your desktop picture and is not restored on quit; the menu has a toggle.
- **Loop converter.** Turn an image, GIF or video into a seamless loop (`scripts/make-loop.sh`).
- **Libraries.** Reads the Wallpaper Engine folder format (video and web types only) and can copy wallpapers out of the Wallspace app's local cache.
- **Lyrics** for Spotify and Music.app, synced through [lrclib.net](https://lrclib.net):
  - animated words in changing screen zones and on curves, with a left-to-right fill as each word is sung and a highlighter on a few key words
  - pinyin, romaji, Hangul and other romanization under lines in scripts without an alphabet
  - an English translation line, translated on your Mac with Apple's Translation framework
  - accent colors taken from the album cover (Spotify only)
  - a frequency wave under the lyrics, and animation styles that follow the tempo (hype, balanced, chill); in hype, words snap in as they are sung and shout lines slam. Lyric shaking is optional and off by default

## Requirements

- macOS 14 or later (translation needs macOS 26 or later)
- Swift toolchain (Xcode) to build
- `ffmpeg` for the loop converter
- Python 3 for the Wallspace importer

## Build and run

```bash
./build.sh
open build/Driftlight.app
```

The app is ad-hoc signed and lives in the menu bar. Pick a wallpaper from its menu.

## Add wallpapers

The library is `~/Library/Application Support/Driftlight/Library/`. Each wallpaper is a folder with a `project.json` (`{"title": "...", "type": "video", "file": "loop.mp4"}`) and the file.

```bash
scripts/make-loop.sh path/to/clip.mp4 "My Clip"      # video, GIF or image to a seamless loop
python3 scripts/import-wallspace.py                  # copy from the Wallspace app's cache
build/Driftlight.app/Contents/MacOS/Driftlight --import path/to/folder   # Wallpaper Engine items
```

Wallspace clears its cache daily, and only wallpapers you have downloaded there are on disk. `import-wallspace.py` remembers what it has seen, so wallpapers you delete are not re-imported (`--all` ignores that). Wallpaper Engine files must come from your own copy; scene and application wallpapers are not supported.

## Privacy

- Lyrics: the track name, artist and length are sent to lrclib.net to find lyrics.
- Frequency wave and tempo: the app taps the audio of Spotify or Music only (macOS asks for System Audio Recording permission). It is analysed in memory and never stored or sent. Turn it off in the menu.
- Album colors: the cover image is fetched from Spotify's image host (`scdn.co`) only.
- Translation and romanization run on your Mac.
- Web wallpapers run the page's own code in a web view. Only import ones you trust.
- Reading the current track uses AppleScript, so macOS asks for Automation permission for Spotify or Music the first time.

## Known limits

- No live video and no lyrics on the lock screen. A private SkyLight overlay (the approach the Atoll notch app uses) is in the code but macOS 27.2 refuses it; it shows nothing there. Wallspace-style wallpaper extensions use private Apple interfaces and were not built.
- No WidgetKit or lock screen widgets.
- Translation needs each language downloaded once. The menu shows "Download translation language: ..." when a song needs one. Inside the app, languages reported as not downloaded on the test Mac; the download step was not verified.
- Music.app: lyrics are written for it but I never tested them with a real Music.app song, and album colors are not supported.
- Not tested on a second display or on older macOS versions.

## Notes

Not affiliated with Wallspace, Wallpaper Engine, Spotify, Apple or lrclib.net. Lyrics belong to their rightsholders and are fetched at runtime, never stored in this repo.

## License

[MIT](LICENSE)
