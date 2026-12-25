import AppKit
import Metal
import QuartzCore

private func sample(_ i: Int) -> CGImage { RoomArt.plain(["Paper boats", "Slow ferry", "Second sun", "Letters home", "Night bus", "Low tide", "Orange sky"][i % 7], "Artist \(i + 1)", NSColor(hue: CGFloat(i % 7) / 7, saturation: 0.75, brightness: 0.95, alpha: 1))! }

/// `--test-vinyl`: the pictures are there, the arm lands where it should, and the record changes at the right moments. No player needed.
func testVinyl() -> Bool {
    var bad = 0
    func check(_ ok: Bool, _ what: String) { if !ok { bad += 1 }; print(ok ? "ok  " : "BAD ", what) }
    func wait(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
    guard let p = RoomArt.points else { check(false, "Resources/Vinyl/points.json"); return false }
    let names = ["day0", "day1", "night"] + ["day", "night"].flatMap { m in p.angles.indices.map { "arm-\(m)-\($0)" } + (1...VinylRoom.most).map { "pile-\(m)-\($0)" } }
    let missing = names.filter { RoomArt.picture($0, keep: false) == nil }
    check(p.pile.count == VinylRoom.most && p.pileUnder.count == VinylRoom.most, "a place for each of \(VinylRoom.most) sleeves")
    check(missing.isEmpty, "all \(names.count) pictures open \(missing)")
    check(["arm-day-0", "pile-night-4"].allSatisfy { ![.none, .noneSkipLast, .noneSkipFirst].contains(RoomArt.picture($0)?.alphaInfo ?? .none) }, "arm and sleeves are see-through around the edges")
    // the arm
    let arm = RoomArm(points: p), r = p.record.map(RoomArt.at), mid = CGPoint(x: (r[0].x + r[2].x) / 2, y: (r[1].y + r[3].y) / 2)
    func share(_ q: CGPoint) -> Double { hypot((q.x - mid.x) / ((r[0].x - r[2].x) / 2), (q.y - mid.y) / ((r[1].y - r[3].y) / 2)) }  // 1 at the record's rim
    let way = (0...100).map { share(arm.needle(arm.angle(Double($0) / 100))) }
    check(way[0] > 0.9 && way[0] < 1.02 && way[100] > 0.34 && way[100] < 0.48, String(format: "the needle starts at the rim (%.2f) and ends at the label (%.2f)", way[0], way[100]))
    check(zip(way, way.dropFirst()).allSatisfy { $1 < $0 + 0.002 }, "and only ever goes inwards")
    check(share(arm.needle(arm.rest)) > 1.05, "at rest it is off the record")
    let jumps = zip(0..<400, 1...400).map { a, b -> CGFloat in let u = arm.needle(arm.angle(Double(a) / 400)), v = arm.needle(arm.angle(Double(b) / 400)); return hypot(u.x - v.x, u.y - v.y) }
    check((jumps.max() ?? 9) < 6, String(format: "changing from one picture to the next does not jump (at most %.1f of 3840)", jumps.max() ?? 9))
    let back = (0...20).map { i -> Double in let x = Double(i) / 20; return abs(arm.progress(arm.angle(at: arm.needle(arm.angle(x)))) - x) }.max() ?? 1
    check(back < 0.03, String(format: "pointing at the needle finds its place in the song again (%.3f off)", back))
    check(arm.angle(.nan) == arm.first && arm.angle(-4) == arm.first && arm.angle(9) == arm.end, "nonsense progress stays on the record")
    // the frame
    for size in [CGSize(width: 1512, height: 982), CGSize(width: 1920, height: 1080), CGSize(width: 1080, height: 1920), CGSize(width: 3440, height: 1440), CGSize(width: 500, height: 312)] {
        for f in RoomFraming.allCases {
            let shown = CGRect(origin: .zero, size: size).applying(RoomArt.fit(size, f).inverted()), wall = RoomArt.wall(size, f), all = CGRect(origin: .zero, size: RoomArt.size).insetBy(dx: -1, dy: -1)
            if !all.contains(shown) || !CGRect(origin: .zero, size: size).contains(wall) || wall.width < size.width * 0.25 || !shown.contains(mid) { check(false, "\(f) on \(Int(size.width))x\(Int(size.height)): shows \(shown), wall \(wall)") }
        }
    }
    check(true, "every screen shape is filled, shows the record and has room for words")
    // the record changes
    let room = VinylRoom(), layer = RoomLayer(room); layer.frame = CGRect(x: 0, y: 0, width: 1512, height: 982)
    func has(_ i: Int) -> Bool { room.cover.map { RoomArt.same($0, sample(i)) } ?? false }
    room.play("A", "X", seconds: 200, at: 0); check(room.cover == nil && room.changing, "a new song waits for its cover")
    room.put(sample(0)); check(has(0) && !room.changing && room.stack.isEmpty, "the cover comes, nothing on the pile yet")
    room.play("B", "X", seconds: 200, at: 0); check(has(0), "the old record stays until the next cover is there")
    room.put(sample(0)); check(room.stack.count == 1 && has(0), "another song of the same album counts too: one sleeve on the pile")
    room.put(sample(0)); check(room.stack.count == 1, "the same cover coming twice does not")
    for i in 1...6 { room.play("S\(i)", "X", seconds: 200, at: 0); room.put(sample(i)) }
    check(room.stack.count == 7 && RoomArt.same(room.stack[6], sample(5)) && RoomArt.same(room.stack[0], sample(0)) && has(6), "eight songs: seven on the pile, the last played on top, the playing one on the stand")
    let piled = room.stack.count
    room.play("Gone", "X", seconds: 200, at: 0); room.play("Too", "X", seconds: 200, at: 0); room.put(sample(6)); check(room.stack.count == piled + 1, "a song skipped before its cover came is not counted")
    room.play("S6", "X", seconds: 200, at: 0); room.put(sample(6)); let before = room.stack.count
    room.play("S6", "X", seconds: 200, at: 100); check(abs(room.progress - 0.5) < 0.01, "a seek is followed")
    room.pause(); let still = room.place; wait(0.3); check(!room.playing && room.place == still, "paused: the arm waits where it is")
    room.play("S6", "X", seconds: 200, at: still); check(room.stack.count == before, "going on after a pause is not a new record")
    room.pause(); room.moved(to: 150); check(!room.playing && abs(room.progress - 0.75) < 0.01, "moving the arm while paused does not start the record")
    let early = VinylRoom(); early.play("E", "X", seconds: 10, at: 0); early.put(sample(0)); let late = RoomLayer(early), arm0 = late.needleAngle; wait(2.6)
    check(late.needleAngle != arm0, "a room opened in the middle of a song follows it")
    room.play("Long", "X", seconds: 0, at: 5); check(room.progress == 0, "a song of unknown length does not move the arm")
    room.play("Z", "Y", seconds: 100, at: 3); let giveUp = Date().addingTimeInterval(8); while room.changing && Date() < giveUp { wait(0.1) }; check(!room.changing && room.stack.count == before + 1 && !has(6), "no cover after four seconds: a plain sleeve with its name")
    room.put(sample(3)); check(room.stack.count == before + 1 && has(3), "its real cover, coming late, takes that one's place")
    for i in 0..<40 { room.play("M\(i)", "X", seconds: 200, at: 0); room.put(sample(i)) }
    check(room.stack.count == VinylRoom.most && RoomArt.same(room.stack[VinylRoom.most - 1], sample(38)), "a long evening: the pile stops at \(VinylRoom.most), the newest still on top")
    // touching it
    let t = RoomArt.fit(layer.bounds.size, .wide)
    check(layer.part(at: mid.applying(t)) == .record && layer.part(at: RoomArt.at(p.pivot).applying(t)) == .arm && layer.part(at: CGPoint(x: 5, y: 5)) == nil, "record, arm and desk are told apart")
    check(layer.touchable.count == 2 && layer.touchable.allSatisfy { layer.bounds.contains($0) }, "the unseen buttons lie inside the screen")
    // light
    room.night = true; check(room.night, "lamp on"); wait(1.4); room.night = false; wait(0.2)
    weak var gone = layer; _ = gone; gone = nil
    print("vinyl room, failures", bad)
    return bad == 0
}

/// `--photo-vinyl <outdir> [WxH]`: the room at chosen moments, drawn offscreen as the screen would show it, with words on the wall.
func photoVinyl(_ a: [String]) -> Bool {
    let out = URL(fileURLWithPath: a[2]); try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let n = a.count > 3 ? a[3].split(separator: "x").compactMap { Double($0) } : [], size = n.count == 2 ? CGSize(width: n[0], height: n[1]) : CGSize(width: 1512, height: 982)
    guard let gpu = MTLCreateSystemDefaultDevice(), RoomArt.points != nil else { print("no pictures"); return false }
    let room = VinylRoom.shared, w = Int(size.width), h = Int(size.height)
    let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false); td.usage = [.renderTarget, .shaderRead]; td.storageMode = .shared
    guard let tex = gpu.makeTexture(descriptor: td) else { return false }
    let root = CALayer(); root.frame = CGRect(origin: .zero, size: size); root.backgroundColor = .black
    let scene = LookScene(); scene.host.frame = root.bounds; root.addSublayer(scene.host)
    let r = CARenderer(mtlTexture: tex, options: nil); r.layer = root; r.bounds = root.bounds
    func shot(_ name: String) {
        func display(_ l: CALayer) { l.displayIfNeeded(); l.sublayers?.forEach(display); l.mask.map(display) }
        display(root); CATransaction.flush()
        r.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil); r.addUpdate(r.bounds); r.render(); r.endFrame()
        if let b = gpu.makeCommandQueue()?.makeCommandBuffer() { b.commit(); b.waitUntilCompleted() }
        usleep(80_000)
        var px = [UInt8](repeating: 0, count: w * h * 4); tex.getBytes(&px, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        guard let img = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)?.makeImage(),
              let up = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
        up.translateBy(x: 0, y: size.height); up.scaleBy(x: 1, y: -1); up.draw(img, in: root.bounds)
        if let i = up.makeImage() { try? NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(name + ".png")); print(name) }
    }
    func wait(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
    func words(_ s: String) {
        let c = LookContext(size: size, insets: NSEdgeInsets(top: 38, left: 0, bottom: 70, right: 0), scale: 1, mode: .takeover, accent: .systemOrange, palette: [.systemOrange, .systemTeal], reduce: false, history: [], cover: nil)
        scene.show(.vinyl, c, s, "", (0...lyricTokens(s).count).map { Double($0) * 0.22 }, born: CACurrentMediaTime())
    }
    let own = ProcessInfo.processInfo.environment["HUSS_COVERS"]?.split(separator: ",").compactMap { NSImage(contentsOfFile: String($0))?.cgImage(forProposedRect: nil, context: nil, hints: nil) } ?? []
    func cover(_ i: Int) -> CGImage { own.isEmpty ? sample(i) : own[i % own.count] }
    room.night = false; room.play("First", "X", seconds: 200, at: 30); room.put(cover(0))
    words("Hello again, it is morning"); wait(1.6); shot("1-day")
    for i in 1...4 { room.play("S\(i)", "X", seconds: 200, at: 100); room.put(cover(i)) }
    words("And the light comes in through the leaves"); wait(1.7); shot("2-day-pile")
    room.play("S5", "X", seconds: 200, at: 196); wait(0.45); shot("3-changing"); room.put(cover(5)); wait(1.5); shot("4-end-of-song")
    room.pause(); wait(1.4); shot("5-paused")
    room.play("S5", "X", seconds: 200, at: 60); room.night = true; words("Somebody left the lamp on"); wait(1.9); shot("6-night")
    for i in 6...30 { room.play("N\(i)", "X", seconds: 200, at: 60); room.put(cover(i)) }; wait(2); shot("9-night-24-played"); room.night = false; wait(1.6); shot("9-day-24-played"); room.night = true; wait(1.2)
    room.framing = .mid; words("Somebody left the lamp on"); wait(1.3); shot("7-night-mid")
    room.framing = .close; room.night = false; words("Closer"); wait(1.7); shot("8-day-close")
    return true
}

/// `--test-room <outdir>`: the room in real desktop windows for about 40 seconds: the switch, the mouse, the cost. Leaves the music player alone.
func testRoom(_ out: URL) -> Never {
    guard Bundle.main.bundleIdentifier == nil else { print("run .build/release/Driftlight --test-room, not the app"); exit(2) }
    try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let ns = NSApplication.shared, app = App(), room = VinylRoom.shared
    ns.setActivationPolicy(.accessory)
    var bad = 0
    func check(_ ok: Bool, _ what: String) { if !ok { bad += 1 }; print(ok ? "ok  " : "BAD ", what); fflush(stdout) }
    func wait(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
    func used() -> Double { var r = rusage(); getrusage(RUSAGE_SELF, &r); return Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) + Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1e6 }
    func megabytes() -> Double { var i = task_vm_info_data_t(), n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / 4); _ = withUnsafeMutablePointer(to: &i) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }; return Double(i.phys_footprint) / 1_048_576 }
    func cost(_ what: String, _ most: Double) { wait(1); let u = used(); wait(5); let c = (used() - u) / 5 * 100; check(c < most, String(format: "%@: %.1f%% of a core, %.0f MB", what, c, megabytes())) }
    for k in ["lockStill", "vinylRoom", "vinylLight", "vinylFraming", "lyrics", "wallpaper"] { app.d.removeObject(forKey: k) }
    app.d.set(false, forKey: "lockStill"); app.d.set("day", forKey: "vinylLight"); app.d.set(false, forKey: "karaoke"); app.d.set(false, forKey: "wave")
    app.current = Library.items().first { $0.type == "video" }
    app.rebuild(); app.refresh(); wait(2); let before = megabytes()  // with the wallpaper playing
    let screens = NSScreen.screens.count
    autoreleasepool {  // what a run of the app's event loop would let go of
    app.startRoom(); app.set("vinylRoom", true); app.lyrics.stop(); wait(0.5)
    check(app.windows.count == screens && app.windows.allSatisfy { $0.room != nil && !$0.playing }, "\(screens) screens: each has the room, the wallpaper behind it is not played")
    room.play("One", "X", seconds: 200, at: 0); room.put(sample(1)); wait(0.3); room.play("Two", "X", seconds: 200, at: 100); room.put(sample(2))
    cost("daylight, playing", 25)
    func photo(_ n: String) { for (i, w) in app.windows.enumerated() { let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", "-o", "-l\(w.windowNumber)", out.appendingPathComponent("\(n)-\(i).png").path]; try? p.run(); p.waitUntilExit() } }
    app.windows.forEach { $0.setLyric("The needle finds the groove again", "", (0...6).map { Double($0) * 0.2 }) }; wait(1.6); photo("day")

    // the mouse, through the unseen windows over the deck and the lamp
    guard let view = app.windows.first?.room, view.pads.count == 2, let p = RoomArt.points else { check(false, "two places to touch"); exit(1) }
    check(view.pads.allSatisfy { $0.level.rawValue > Int(CGWindowLevelForKey(.desktopIconWindow)) && $0.level.rawValue < 0 }, "they lie above the desktop icons and below every app")
    var toggles = 0, sought: [Double] = [], lamps = 0
    let lamp = room.onLamp
    room.onToggle = { toggles += 1 }; room.onSeek = { sought.append($0) }; room.onLamp = { lamps += 1; lamp() }
    let t = RoomArt.fit(view.room.bounds.size, room.framing), arm = RoomArm(points: p)
    func mouse(_ type: NSEvent.EventType, _ pad: RoomPad, _ q: CGPoint) {
        let s = view.window!.convertPoint(toScreen: view.convert(q.applying(t), to: nil))
        if let e = NSEvent.mouseEvent(with: type, location: pad.convertPoint(fromScreen: s), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: pad.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { pad.sendEvent(e) }
        wait(0.05)
    }
    let r = p.record.map(RoomArt.at), left = CGPoint(x: r[2].x + 60, y: r[2].y)
    mouse(.leftMouseDown, view.pads[0], left); mouse(.leftMouseUp, view.pads[0], left)
    check(toggles == 1 && sought.isEmpty, "clicking the record plays or pauses")
    mouse(.leftMouseDown, view.pads[0], left); mouse(.leftMouseUp, view.pads[0], CGPoint(x: r[2].x - 200, y: r[2].y))
    check(toggles == 1, "sliding off it first does not")
    let from = arm.needle(arm.angle(room.progress)), to = arm.needle(arm.angle(0.8))
    mouse(.leftMouseDown, view.pads[0], from); for i in 1...5 { mouse(.leftMouseDragged, view.pads[0], CGPoint(x: from.x + (to.x - from.x) * Double(i) / 5, y: from.y + (to.y - from.y) * Double(i) / 5)) }
    check(view.room.dragging, "the arm comes along"); mouse(.leftMouseUp, view.pads[0], to)
    check(sought.count == 1 && abs(sought[0] - 160) < 8, "dragging it to four fifths asks for \(sought.map { Int($0) }) of 200 s")
    room.play("Two", "X", seconds: 200, at: 160); wait(0.4); check(!view.room.dragging, "and lets it go")
    let l = p.lamp.map(RoomArt.at), shade = CGPoint(x: (l[0].x + l[1].x) / 2, y: l[0].y + (l[1].y - l[0].y) * 0.8)
    mouse(.leftMouseDown, view.pads[1], shade); mouse(.leftMouseUp, view.pads[1], shade)
    check(lamps == 1 && room.night && app.vinylLight == "night", "clicking the lamp turns day into night")
    app.windows.forEach { $0.setLyric("Somebody left the lamp on", "", (0...5).map { Double($0) * 0.2 }) }; wait(1.8); photo("night")
    cost("lamplight, playing", 25)
    room.pause(); wait(1.5); cost("paused", 4)
    room.awake = false; cost("screen locked", 2); room.awake = true
    app.setVinylFraming(.close); wait(0.4); check(view.pads.count >= 1 && view.pads[0].frame.width > 300, "closer: the places to touch grow with it")
    app.setVinylFraming(.wide)
    app.set("vinylTouch", false); check(view.pads.isEmpty, "touching switched off: no windows in the way"); app.set("vinylTouch", true)
    app.set("lyrics", false); app.lyrics.stop(); check(app.windows.count == screens && app.windows.allSatisfy { $0.room != nil }, "without lyrics the room stays")
    app.set("wallpaper", false); app.lyrics.stop(); check(app.windows.count == screens && app.windows.allSatisfy { $0.room != nil }, "without the live wallpaper too")
    app.set("vinylRoom", false); wait(1.5); check(app.windows.isEmpty, "all three off: no windows at all")
    }
    app.set("wallpaper", true)
    func flip(_ n: Int) { for _ in 0..<n { autoreleasepool { app.set("vinylRoom", true); app.lyrics.stop(); wait(0.3) }; autoreleasepool { app.set("vinylRoom", false); wait(0.3) } }; wait(2) }
    flip(3); let early = megabytes(), over = room.shown; flip(9); let late = megabytes()
    check(over == 0 && room.shown == 0, "no room is left behind (\(over), \(room.shown))")
    check(late < early + 30, String(format: "switching it over and over does not pile up memory: %.0f MB with the wallpaper alone, %.0f after 4 times, %.0f after 13", before, early, late))
    check(app.windows.allSatisfy { $0.room == nil && $0.playing }, "the wallpaper plays again")
    app.windows.forEach { $0.retire() }
    for k in ["lockStill", "vinylRoom", "vinylLight", "vinylFraming", "vinylTouch", "lyrics", "wallpaper", "karaoke", "wave", "current"] { app.d.removeObject(forKey: k) }
    print("room on the desktop, failures", bad); fflush(stdout); exit(bad == 0 ? 0 : 1)
}

/// `--live-room <picture.png> [seconds]`: the room with the song that is really playing now, in a real desktop window. Only reads from the player.
func liveRoom(_ a: [String]) -> Never {
    guard Bundle.main.bundleIdentifier == nil else { print("run .build/release/Driftlight --live-room, not the app"); exit(2) }
    let ns = NSApplication.shared, app = App(), room = VinylRoom.shared
    ns.setActivationPolicy(.accessory)
    app.d.set(false, forKey: "lockStill"); app.d.set(false, forKey: "wave"); app.d.set("day", forKey: "vinylLight")
    app.lyrics.onPalette = { LyricStage.palette = $0; if !$0.isEmpty { room.put(LyricStage.cover) } }
    app.lyrics.onSong = { room.play($0, $1, seconds: $2, at: $3) }
    app.lyrics.onPlaying = { if !$0 { room.pause() } }
    app.lyrics.onLine = { c, n, d, r, t in app.windows.forEach { $0.setLyric(c, n, d, r, t) } }
    app.startRoom(); app.set("vinylRoom", true)
    RunLoop.main.run(until: Date().addingTimeInterval(a.count > 3 ? Double(a[3]) ?? 8 : 8))
    print("playing: \(room.title) by \(room.artist), \(Int(room.place)) of \(Int(room.seconds)) s; cover \(room.cover.map { "\($0.width)x\($0.height)" } ?? "none"); \(room.stack.count) on the pile")
    if let w = app.windows.first { let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", "-o", "-l\(w.windowNumber)", a[2]]; try? p.run(); p.waitUntilExit() }
    app.windows.forEach { $0.retire() }
    for k in ["lockStill", "wave", "vinylLight", "vinylRoom"] { app.d.removeObject(forKey: k) }
    exit(room.playing && room.cover != nil ? 0 : 1)
}
