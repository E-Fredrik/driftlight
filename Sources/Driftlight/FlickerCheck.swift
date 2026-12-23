import AppKit
import ScreenCaptureKit

// MARK: - Black flicker check (--test-flicker <movie> [YouTube link])

/// Records only this process's desktop windows at 60 fps while the real wallpaper and lyric code goes through the moments
/// that can flash black, and fails when a frame is far darker than the picture around it. Needs Screen Recording permission.
final class FlickerCheck: NSObject, SCStreamOutput {
    private var frames: [(t: CFTimeInterval, luma: Double, alpha: Double)] = []
    private let lock = NSLock()
    private var stream: SCStream?
    private var hidden = false, wasHidden = false  // another app covers the desktop: macOS then records our window as empty
    private var began: CFTimeInterval = 0  // start of the running scenario

    func stream(_ s: SCStream, didOutputSampleBuffer b: CMSampleBuffer, of type: SCStreamOutputType) {
        let info = (CMSampleBufferGetSampleAttachmentsArray(b, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first
        guard info?[.status] as? Int == SCFrameStatus.complete.rawValue, let px = CMSampleBufferGetImageBuffer(b) else { return }
        CVPixelBufferLockBaseAddress(px, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(px, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(px)?.assumingMemoryBound(to: UInt8.self) else { return }
        let w = CVPixelBufferGetWidth(px), h = CVPixelBufferGetHeight(px), row = CVPixelBufferGetBytesPerRow(px)
        var sum = 0, a = 0
        for y in 0..<h { for x in 0..<w { let p = base + y * row + x * 4; sum += Int(p[0]) + Int(p[1]) + Int(p[2]); a += Int(p[3]) } }
        lock.lock(); frames.append((CACurrentMediaTime(), Double(sum) / Double(w * h * 3), Double(a) / Double(w * h * 255))); lock.unlock()
    }

    private func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }

    private func taken(_ from: CFTimeInterval, _ to: CFTimeInterval) -> [(t: CFTimeInterval, luma: Double, alpha: Double)] {
        lock.withLock { frames.filter { $0.t >= from && $0.t < to } }
    }

    /// Runs `body` and watches for `seconds`. A frame is dark when it is under 60% of both the picture before and the one it settles on.
    @MainActor private func scenario(_ name: String, _ seconds: Double, _ body: () async -> Void) async -> Bool {
        await wait(0.8)
        let t0 = CACurrentMediaTime()
        began = t0; wasHidden = hidden
        await body()
        await wait(seconds)
        let t1 = CACurrentMediaTime()
        func middle(_ f: [(t: CFTimeInterval, luma: Double, alpha: Double)]) -> Double { f.isEmpty ? 0 : f.map(\.luma).sorted()[f.count / 2] }
        let before = middle(taken(t0 - 0.6, t0)), after = middle(taken(t1 - 0.5, t1)), seen = taken(t0, t1)
        let dark = seen.filter { $0.luma < min(before, after) * 0.6 }
        let low = seen.min { $0.luma < $1.luma }
        let covered = wasHidden && (low?.alpha ?? 0) < 0.5  // not judged: neither a flash nor a pass
        let ok = !seen.isEmpty && min(before, after) > 5 && dark.isEmpty
        print(String(format: "%@ %@: %.0f -> %.0f, darkest %.0f (alpha %.2f) at %.0f ms, %d of %d frames dark over %.0f ms", ok ? "ok  " : covered ? "HID " : "DARK", name, before, after,
                     low?.luma ?? -1, low?.alpha ?? -1, ((dark.first ?? low)?.t ?? t0) * 1000 - t0 * 1000, dark.count, seen.count, ((dark.last?.t ?? 0) - (dark.first?.t ?? 0)) * 1000))
        fflush(stdout)
        return ok
    }

    @MainActor func run(_ app: App, movie: URL, page: URL? = nil) async -> Bool {
        LyricStage.calm = false
        LyricStage.title = "flicker"
        LyricStage.backdrop = .wallpaper
        app.current = Library.items().first { $0.type == "video" }
        app.rebuild()
        await wait(2)
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let me = content.applications.first(where: { $0.processID == getpid() }), let display = content.displays.first else { print("no windows to record"); return false }
            let c = SCStreamConfiguration()
            c.width = 160; c.height = 104; c.minimumFrameInterval = CMTime(value: 1, timescale: 60); c.pixelFormat = kCVPixelFormatType_32BGRA; c.showsCursor = false
            let s = SCStream(filter: SCContentFilter(display: display, including: [me], exceptingWindows: []), configuration: c, delegate: nil)
            try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: DispatchQueue(label: "flicker"))
            try await s.startCapture()
            stream = s
        } catch { print("cannot record the screen:", error); return false }
        var state = ""
        let watch = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in  // why a window may be missing from the recording
            let w = app.windows.first
            let now = "on active space \(w?.isOnActiveSpace ?? false), visible \(w?.occlusionState.contains(.visible) ?? false), front app \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "none")"
            self.hidden = w?.occlusionState.contains(.visible) == false
            if self.hidden { self.wasHidden = true }
            if now != state { state = now; print(String(format: "     window at %.0f ms:", (CACurrentMediaTime() - self.began) * 1000), now); fflush(stdout) }
        }
        defer { watch.invalidate() }
        let library = VideoLibrary.shared, song = VideoSong(artist: "Driftlight", title: "Flicker check")
        library.online = false
        func line(_ look: Look, _ text: String) {
            LyricStage.lookChoice = look.rawValue
            app.windows.forEach { $0.setLyric(text, "") ; $0.stage.scene.syncVideo(3, offset: 0) }
        }
        var ok = true
        ok = await scenario("wallpaper alone", 2) {} && ok
        ok = await scenario("HDR brightness ramp (60 screen events in 0.5 s)", 2.5) {
            for _ in 0..<60 { app.screensChanged(); await self.wait(0.008) }
        } && ok
        library.select(song)
        ok = await scenario("plain look", 1.5) { line(.billboard, "falling asleep") } && ok
        library.link(movie, to: song)
        for n in 1...2 {
            ok = await scenario("into a local music video \(n)", 3) { line(.film, "under the lights") } && ok
            ok = await scenario("music video to plain look \(n)", 3) { line(.billboard, "falling asleep") } && ok
        }
        ok = await scenario("music video again", 1.5) { line(.film, "under the lights") } && ok
        ok = await scenario("music video to classic", 1.5) { line(.classic, "falling asleep") } && ok
        ok = await scenario("music video once more", 1.5) { line(.film, "under the lights") } && ok
        for look in Look.allCases where look.needsCopy {
            ok = await scenario("film to \(look.title)", 1.3) { line(look, "under the lights") } && ok
            ok = await scenario("\(look.title), next line", 1) { line(look, "RUDE!") } && ok
            ok = await scenario("\(look.title) to film", 1) { line(.film, "under the lights") } && ok
        }
        ok = await scenario("letters to panels", 1) { line(.videoLetters, "under the lights"); await self.wait(0.8); line(.videoPanels, "falling asleep") } && ok
        ok = await scenario("panels to a plain look", 1.5) { line(.billboard, "falling asleep") } && ok
        ok = await scenario("plain look to the singer", 1.5) { line(.videoBehind, "under the lights") } && ok
        ok = await scenario("clock past the end of the video", 1.5) { app.windows.forEach { $0.stage.scene.syncVideo(500, offset: 0) } } && ok
        ok = await scenario("song ends", 1.5) { app.windows.forEach { $0.stage.scene.hide() } } && ok
        library.link(nil, to: song)
        if let page {  // real network: the copy comes first, YouTube's player only when there can be no copy
            func expect(_ good: Bool, _ what: String) { print(good ? "ok  " : "BAD ", what); fflush(stdout); ok = good && ok }
            LyricStage.lookChoice = "musicVideo"
            library.online = true
            library.link(page, to: song)
            var sawYouTube = false, waited = 0.0
            while library.nativeSource == nil, waited < 25 {
                if library.url != nil { sawYouTube = true }
                await wait(0.1); waited += 0.1
            }
            expect(library.nativeSource != nil && !sawYouTube, String(format: "local copy after %.1f s, YouTube never offered meanwhile", waited))
            library.temporaryEnabled = false
            expect(library.url.flatMap(YouTubeClip.id) != nil, "without copies YouTube is the source")
            ok = await scenario("into YouTube's own player", 9) {
                line(.film, "under the lights")
                for _ in 0..<5 { await self.wait(0.7); app.windows.forEach { $0.stage.scene.syncVideo(3, offset: 0) } }
            } && ok
            expect(app.windows.first?.stage.scene.youTubePlaying == true, "YouTube started")
            ok = await scenario("YouTube ends", 1.5) { app.windows.forEach { $0.stage.scene.hide() } } && ok
            library.youTubeDesktop = false
            expect(library.url == nil, "switched off: no YouTube on the desktop")
            library.link(nil, to: song); library.select(nil)
            for k in ["mvYouTubeDesktop", "mvTemporary", "mvOnline"] { UserDefaults.standard.removeObject(forKey: k) }
        }
        try? await stream?.stopCapture()
        return ok
    }
}
