# Driftlight

A live wallpaper app for macOS with one settings window and no Dock icon. It plays a looping video (or a web page) under your desktop icons, pauses itself when it should, and can show animated, time-synced lyrics of the song you are playing.

Built and tested on macOS 27.2 (Apple silicon) only. It is a personal project, not a polished release.

## What it does

- **Live desktop wallpaper.** Hardware-decoded video loops, one window per display. Measured at roughly 1 to 3% CPU while playing on one machine; your numbers will differ.
- **Power aware.** Pauses when the screen is locked or asleep and in Low Power Mode. An optional setting also pauses on battery.
- **Lock screen.** macOS gives apps no way to play video there, so Driftlight sets a still frame of the wallpaper as the desktop picture, and the lock screen shows it. This replaces your desktop picture and is not restored on quit; the menu has a toggle.
- **Wallpaper browser.** Search Wallpaper Engine's Steam Workshop with Steam's own filters (genre, type, age rating, resolution), sort it, and see the wallpapers you are subscribed to. Downloading needs Valve's `steamcmd` and a Steam account that owns Wallpaper Engine. Only video and web wallpapers can play on a Mac.
- **Lyrics across screens.** With two or more touching displays, a line travels over the edge the screens share in its own look: words leap over one by one, sometimes letter by letter, and ribbons, highlighters and cards follow like cloth in the wind. Strips such as Marquee and Karaoke run on across both screens.
- **Vinyl room.** A desk with a record player in place of the wallpaper: the playing album stands beside it and lies on the platter, the arm follows the song, and every song played since Driftlight opened adds its sleeve to a pile, up to 24. Daylight or lamplight, three framings, lyrics on the wall. Click the record to play or pause, drag the arm to seek, click the lamp for day or night. The pictures are rendered by `scripts/vinyl-room.py` with Blender.
- **Control pad.** Hold a key (right Option to start with) and the trackpad's edges become sliders for volume, brightness and more, its top edge a row of up to eight buttons, and its middle a place to draw shapes that run actions. Layouts per app, 42 templates, and an indicator that grows out of the notch.
- **Knock.** Knock on the palm rest, left or right, one to three times, to run an action. Needs a MacBook whose motion sensor can be read (tried on an M5 MacBook Pro) and a short round of practice knocks to tell the sides apart.
- **Storage page.** Shows what fills "System Data" and lets you delete it piece by piece. Nothing is scanned or deleted until you ask.
- **Power hits.** Short shouted lines ("RUDE!", "Stop!") slam in at full size over whatever lyric look is on. Off with Reduce Motion or the Looks page switch.
- **Loop converter.** Turn an image, GIF or video into a seamless loop (`scripts/make-loop.sh`).
- **Libraries.** Reads the Wallpaper Engine folder format (video and web types only) and can copy wallpapers out of the Wallspace app's local cache.
- **Lyrics** for Spotify and Music.app, synced through [lrclib.net](https://lrclib.net):
  - animated words in changing screen zones and on curves, with a left-to-right fill as each word is sung and a highlighter on a few key words
  - pinyin, romaji, Hangul and other romanization under lines in scripts without an alphabet
  - an English translation line, translated on your Mac with Apple's Translation framework
  - accent colors taken from the album cover
  - a frequency wave and optional beat pulses. Automatic motion follows tempo and the spacing between sung words. Choose Chill, Balanced or Hype to set the pace manually.

## Lyric looks

Choose **Lyric look** to pin a design or use **Looks played by Auto** to select which designs rotate. Nocturne draws a moon above moving ridges. Silk tide lifts words over flowing lines. Hush settles gently into focus and Cadence gives each word a rhythmic lift. Photo strip uses the cover when available and illustrated frames otherwise. Photo strip, Polaroid, Collage and Stickers retain two previous phrases when motion is enabled.

Vinyl shows the vinyl room for a few lines, with the words on its wall. Last train follows a passing train across a layered skyline. Cherry blossom and Fireflies add gentle movement at the edges of the scene. Eclipse pairs curved lettering with a luminous rim. Soundcheck follows the frequency wave when audio levels are available and uses a gentle repeating animation otherwise. In wallpaper mode each of these looks uses a small ornament above the words.

Code editor types each line into a source file: the first words become a name, the rest a string, with sparks at the cursor, a suggestion list that shows the next line and a camera that follows the typing. It works full screen, on a card and over the wallpaper.

Full screen takeover keeps the artwork behind the menu bar while fitting lyrics inside the usable display. Text over the wallpaper uses a smaller moving area. Romanization and English appear with the current line when available and enabled. They take the place of the next line preview.

## Music videos

Play a song in Spotify or Music and open **Music videos** in the settings window. **Music video mode** keeps the video playing through instrumental passages and rotates between Cinematic film, Video pop and Director’s focus. You can pin one style in **Lyric look** or use the individual checkboxes in **Looks played by Auto**. Auto gives matching videos priority and mixes them with other looks. In Full screen takeover, direct streams and local movies fill the desktop behind the animated lyrics. The picture keeps its aspect ratio and may crop along the edges. Music video mode keeps the same movie running as Film, Video pop and Director’s focus alternate with Hush and Tide or Cadence and Prism. Text over wallpaper switches to full screen when a video look has a movie. The usual wallpaper returns when the look ends. Floating card remains available as an explicit choice.

Driftlight checks your manual selection first, then the top level of your chosen folder, then searches Internet Archive and YouTube links in parallel. TheAudioDB supplies YouTube links without setup. To search YouTube directly, open **Music videos** and enter a YouTube Data API v3 key under **YouTube search API key**. Saving an empty field removes the key from macOS Keychain. Use a filename such as `Artist - Title.mp4` with the same artist and title as the music player. MOV and M4V also work. For an alternate edit, use **Choose video for this song** or **Link YouTube or video URL**. Paste a YouTube watch or share link, a direct HTTPS movie, or a seekable HLS stream.

YouTube links use the official player on the primary display. Radio and playlist parameters are ignored. In Text over wallpaper and Full screen takeover, the full screen player requests YouTube captions when available. Turn off **Full screen YouTube with available captions** to see Driftlight lyrics below the player. For animated lyrics over a local copy of a linked video, put a single file named with its exact video ID (for example `HtWjEHbl0Q4.mp4`) in the selected music video folder. Choose **Refresh video matches**. Driftlight retains the YouTube link if the copy is removed. To put words over the picture, select **Choose local video for lyric overlay** or link a direct media stream. If the video cannot be embedded, choose **Open on YouTube**. Playback depends on an internet connection and the video owner’s embedding settings. Direct movies and local videos support lyrics over the picture.

**Prefer temporary movies for animated lyrics** is on by default. Driftlight prioritizes Internet Archive MP4 matches for the same song, including when a YouTube link is saved. The match may be a different edit. Your saved link remains available as a fallback. Turning off this option clears the temporary movie and keeps manual YouTube links on the embedded player.

Only one temporary movie is kept. Downloads stop at 150 MB and check for 5 GB of remaining free space. Incomplete copies are discarded. The current copy is removed on track change, normal quit or the next launch after a crash. If the movie cannot be saved, Driftlight tries streaming it. The storage limit applies to Driftlight’s temporary movie file. YouTube videos stay in the official player unless `yt-dlp` is installed, which Driftlight then uses for its one temporary copy.

With `yt-dlp` installed, Driftlight looks on YouTube first and only takes what looks like the official video: labelled as one or on the artist's own channel, never a lyric video, live cut, dance practice or re-upload. When there is none, it tries Internet Archive and TheAudioDB. Online matches check artist and title. Archive also checks runtime, as does TheAudioDB when track duration is available. Coverage varies and a match may be an unofficial edit. When no movie is available, lyrics continue over the regular artwork. The music player supplies all audio. If the video has an extra intro, use the positive timing controls to skip ahead in the video. Timing adjustments are saved for each song.

## Requirements

- macOS 14 or later (translation needs macOS 26 or later)
- Swift toolchain (Xcode) to build
- `ffmpeg` for the loop converter and optional local video fallback when the native decoder fails
- Python 3 for the Wallspace importer
- `steamcmd` (`brew install --cask steamcmd`) for Workshop downloads, optional
- `yt-dlp` for temporary copies of YouTube videos, optional

## Build and run

```bash
./build.sh
open build/Driftlight.app
```

The build signs with your Apple Development certificate if there is one, and ad-hoc otherwise. Open the settings window with Control+Option+D, or by opening the app again.

One build makes one app. Inside it run two helpers, so a crash in one never takes the wallpaper down:

- `Notch/`: the notch, edge glow, desktop widgets and the menu bar numbers (needs macOS 15).
- `Tools/`: [Vorssaint](https://github.com/vorssaint/vorssaint-utils) 3.4.7 under another name (window and scroll tools, Alt+Tab, volume mixer, cleaner and more). The folder holds only our changes. The first build downloads Vorssaint's source at a fixed commit and takes several minutes. It is not an official Vorssaint release.

To show university deadlines, the notch asks an MCP server named `uc-elearn` in Claude's own config, if you have one. Links open the hub set with `defaults write dev.halo.notch elearnHub https://...`.

## Add wallpapers

The library is `~/Library/Application Support/Driftlight/Library/`. Each wallpaper is a folder with a `project.json` (`{"title": "...", "type": "video", "file": "loop.mp4"}`) and the file.

```bash
scripts/make-loop.sh path/to/clip.mp4 "My Clip"      # video, GIF or image to a seamless loop
python3 scripts/import-wallspace.py                  # copy from the Wallspace app's cache
build/Driftlight.app/Contents/MacOS/Driftlight --import path/to/folder   # Wallpaper Engine items
```

Wallspace clears its cache daily, and only wallpapers you have downloaded there are on disk. `import-wallspace.py` remembers what it has seen, so wallpapers you delete are not re-imported (`--all` ignores that). Wallpaper Engine files must come from your own copy; scene and application wallpapers are not supported.

## Privacy

Music video discovery is on by default. When a video look is enabled and local matching fails, Driftlight queries Internet Archive and TheAudioDB with the artist and title. With a saved YouTube link and temporary movies enabled, Driftlight queries Internet Archive for the song even when the link is playable. If configured, automatic discovery also searches YouTube directly with your API key. Turn off **Find YouTube and Internet Archive videos automatically** under **Music videos** to stop those searches. Linked files, direct URLs and timing offsets are saved in local preferences. Choose **Forget manual selection** to remove a link. Remote playback contacts the video host. Linking a YouTube video loads the YouTube player and contacts Google even if automatic discovery is off.

- Workshop: browsing reads Steam's public pages. Your own list is read from Steam's page after you sign in there, and `steamcmd` asks for the password in Terminal. Driftlight never reads or stores the password, only the account name.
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

[MIT](LICENSE), except `Tools/`, which changes Vorssaint and is [GPL-3.0-or-later](Tools/LICENSE). An app built with the tools inside may only be passed on under the GPL's terms. `Sources/SystemData/Vendor` is from macos-sysdata 0.3.7, also MIT, with its own [licence file](Sources/SystemData/Vendor/LICENSE.txt).
