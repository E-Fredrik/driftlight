import AppKit
import SwiftUI

/// `Halo --test`: logic checks, run by build.sh. `Halo --snap <dir>`: pictures of every state with made-up data.
@MainActor
enum Checks {
    static func run() -> Never {
        var failed = 0
        func check(_ name: String, _ ok: Bool) { if !ok { failed += 1; print("FAILED", name) } }
        let t0 = Date(timeIntervalSince1970: 1000)
        let info: [AnyHashable: Any] = ["Player State": "Playing", "Name": "Song \"é\"", "Artist": "A", "Duration": 200_000, "Playback Position": 10.5, "Track ID": "x"]

        let t = Track(app: "Spotify", info: info, now: t0)
        check("spotify track", t?.duration == 200 && t?.playing == true && t?.position == 10.5)
        check("position moves", t?.position(at: t0 + 5) == 15.5)
        check("position stops at the end", t?.position(at: t0 + 9999) == 200)
        var paused = t; paused?.playing = false
        check("paused stands still", paused?.position(at: t0 + 60) == 10.5)
        check("stopped is nil", Track(app: "Spotify", info: ["Player State": "Stopped", "Name": "x"]) == nil)
        check("empty is nil", Track(app: "Music", info: [:]) == nil)
        check("music length", Track(app: "Music", info: ["Player State": "Paused", "Name": "x", "Total Time": 90_000])?.duration == 90)
        check("comma decimals", Music.number("12,5") == 12.5)

        let id = "37i9dQZF1DXcBWIGoYBM5M"
        check("playlist link", Moods.playlist("https://open.spotify.com/playlist/\(id)?si=abc") == "spotify:playlist:\(id)")
        check("playlist uri", Moods.playlist("spotify:playlist:\(id)") == "spotify:playlist:\(id)")
        check("script injection", Moods.playlist("spotify:playlist:x\" & do shell script \"id") == nil)
        check("long id", Moods.playlist("spotify:playlist:\(id)AAAA") == nil)
        check("empty playlist", Moods.playlist("") == nil)

        let w = Weather(json: Data(#"{"current":{"temperature_2m":28.6,"weather_code":61,"is_day":1}}"#.utf8))
        check("weather", w?.temperature == 29 && w?.symbol == "cloud.rain.fill")
        let wet = Weather(json: Data(#"{"current":{"temperature_2m":28.6,"weather_code":2,"is_day":1},"hourly":{"time":[1000,4600,8200],"precipitation_probability":[90,null,70]},"daily":{"temperature_2m_max":[31.4],"temperature_2m_min":[24.6]}}"#.utf8), now: Date(timeIntervalSince1970: 2000))
        check("rain hint", wet?.rain == Date(timeIntervalSince1970: 8200) && wet?.high == 31 && wet?.low == 25)
        let nine = Calendar.current.date(from: DateComponents(year: 2026, month: 1, day: 5, hour: 9))!
        func smart(_ t: String) -> Smart? { Smart.read(t, now: nine, dots: false) }
        check("timers", smart("25 min tea") == .timer(minutes: 25, label: "tea") && smart("1h30m Essay") == .timer(minutes: 90, label: "Essay") && smart("90s") == .timer(minutes: 1.5, label: ""))
        check("times", smart("3:30pm Call") == .timer(minutes: 390, label: "Call") && smart("8:00") == .timer(minutes: 1380, label: "") && smart("9:75 x") == .todo("9:75 x") && smart("13pm x") == .todo("13pm x"))
        check("sums", smart("15% of 240000") == .answer(36000) && smart("2+3*4") == .answer(14) && smart("-2^2") == .answer(-4) && smart("1,250 x 2") == .answer(2500) && smart("(1+2") == .todo("(1+2") && smart("1/0") == .todo("1/0"))
        check("Indonesian numbers", Sum.solve("15% of 240.000", dots: true) == 36000 && Sum.solve("1.250.000/2", dots: true) == 625000 && Sum.solve("2,5*2", dots: true) == 5)
        check("tasks", smart("buy 2 eggs") == .todo("buy 2 eggs") && smart("5 eggs") == .todo("5 eggs") && smart("3 meetings") == .todo("3 meetings") && smart("  ") == nil && smart("0m") == .todo("0m"))
        check("call links", NextEvent.call(in: [nil, "Room 4", "Join https://us02web.zoom.us/j/1?pwd=a now"])?.host() == "us02web.zoom.us" && NextEvent.call(in: ["https://zoom.us.evil.com/x https://evilzoom.us/j"]) == nil)
        check("event wording", NextEvent.away(nine.addingTimeInterval(590), now: nine) == "in 10 min" && NextEvent.away(nine, now: nine) == "now")
        let old = Todo(text: "a", doneAt: nine.addingTimeInterval(-86400)), today = Todo(text: "b", doneAt: nine), left = Todo(text: "c", doneAt: nil)
        check("done tasks leave the next day", Store.fresh([old, today, left], now: nine) == [today, left])
        check("downloads in progress", Downloads.isFinished("a.pdf") && !Downloads.isFinished("a.pdf.crdownload") && !Downloads.isFinished(".DS_Store") && !Downloads.isFinished("b.download"))
        check("drop zones", DropAction.at(-5, width: 400) == .keep && DropAction.at(150, width: 400) == .airdrop && DropAction.at(999, width: 400) == .shrink)
        func hook(_ t: String) -> [String: Any]? { Claude.message(Data(t.utf8), pid: 7) }
        let q = #"{"question":"Which one?","header":"Pick","multiSelect":true,"options":[{"label":"A","description":"first","preview":"p"},{"label":"B","description":""}]}"#
        let asked = hook(#"{"hook_event_name":"PreToolUse","session_id":"s","cwd":"/x/My App","tool_name":"AskUserQuestion","tool_input":{"questions":["# + q + "]}}")
        check("question from Claude", (asked?["input"] as? [String: Any]).flatMap(Ask.questions)?.first?.options.map(\.label) == ["A", "B"] && asked?["project"] as? String == "My App")
        check("other tools are ignored", hook(#"{"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{}}"#) == nil && hook("junk") == nil)
        check("the prompt stays private", hook(#"{"hook_event_name":"UserPromptSubmit","session_id":"s","cwd":"/x","prompt":"secret"}"#)?.keys.sorted() == ["event", "pid", "project", "session"])
        func line(_ text: String, side: Bool = false) -> Data { Data(#"cut off"}\n{"type":"user","isSidechain":\#(side),"timestamp":"2026-12-22T10:00:00.500Z","message":{"role":"user","content":[{"type":"text","text":"\#(text)"}]}}\n{"type":"x"}"#.replacingOccurrences(of: "\\n", with: "\n").utf8) }
        let ten = Date(timeIntervalSince1970: 1_797_933_600)
        check("Esc stops the timer", Claude.stopped(line("[Request interrupted by user]"), since: ten) && Claude.stopped(line("[Request interrupted by user for tool use]"), since: ten))
        check("only a new, real stop counts", !Claude.stopped(line("[Request interrupted by user]"), since: ten.addingTimeInterval(5)) && !Claude.stopped(line("what is [Request interrupted by user]"), since: ten) && !Claude.stopped(line("[Request interrupted by user]", side: true), since: ten))
        check("claude-mem is ignored", hook(#"{"hook_event_name":"UserPromptSubmit","session_id":"s","cwd":"/u/.claude-mem/observer"}"#) == nil)
        if let input = asked?["input"] as? [String: Any], let one = Ask.questions(in: input)?.first {
            let out = (Ask.output(input: input, answers: ["Which one?": "A"])["hookSpecificOutput"] as? [String: Any])?["updatedInput"] as? [String: Any]
            check("answer keeps the question", (out?["answers"] as? [String: String]) == ["Which one?": "A"] && ((out?["questions"] as? [[String: Any]])?.first?["options"] as? [[String: Any]])?.first?["preview"] as? String == "p")
            check("answers join in order", AskView.answer(one, picked: ["B", "A"], text: " c ") == "A, B, c" && AskView.answer(one, picked: [], text: " ") == nil)
        }
        // A click in the answer box must take the keyboard. The window is never shown, so it cannot take it from the user's app.
        for onBox in [true, false] {
            _ = NSApplication.shared
            let m = NotchModel(), panel = TypingPanel(contentRect: NSRect(x: 0, y: 0, width: 560, height: 300), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            var sent: [String: Any]?
            let input: [String: Any] = ["questions": [["question": "Q", "options": [["label": "A"], ["label": "B"]]]]]
            let a = Ask(project: "p", questions: Ask.questions(in: input)!, input: input) { sent = $0 }
            panel.contentView = NSHostingView(rootView: AskView(model: m, ask: a, store: Store.shared).frame(width: 560, height: 300))
            panel.contentView?.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            func press(_ t: NSEvent.EventType) { panel.sendEvent(NSEvent.mouseEvent(with: t, location: NSPoint(x: 150, y: onBox ? 30 : 295), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!) }
            NSApp.postEvent(NSEvent.mouseEvent(with: .leftMouseUp, location: NSPoint(x: 150, y: onBox ? 30 : 295), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)!, atStart: false)
            press(.leftMouseDown)
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            check(onBox ? "click in the answer box takes the keyboard" : "click elsewhere leaves the keyboard", panel.typing == onBox)
            guard onBox else { continue }
            (panel.firstResponder as? NSTextView)?.insertText("dark green", replacementRange: NSRange(location: NSNotFound, length: 0))
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            check("typing reaches the answer", m.askText == "dark green")
            (panel.firstResponder as? NSTextView)?.insertNewline(nil)
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            check("Return sends the typed answer", (((sent?["hookSpecificOutput"] as? [String: Any])?["updatedInput"] as? [String: Any])?["answers"] as? [String: String]) == ["Q": "dark green"])
        }
        if CommandLine.arguments.contains("--real-panel") {  // takes the keyboard for a moment, so only on request
            let panel = TypingPanel(contentRect: NSRect(x: -4000, y: -4000, width: 200, height: 60), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.contentView = NSHostingView(rootView: TextField("", text: .constant("")).textFieldStyle(.plain).frame(width: 200, height: 60))
            panel.orderFrontRegardless()
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            let before = panel.isKeyWindow, front = NSWorkspace.shared.frontmostApplication?.processIdentifier
            for t in [NSEvent.EventType.leftMouseUp, .leftMouseDown] {
                let e = NSEvent.mouseEvent(with: t, location: NSPoint(x: 50, y: 30), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
                if t == .leftMouseUp { NSApp.postEvent(e, atStart: false) } else { panel.sendEvent(e) }
            }
            let after = panel.isKeyWindow
            panel.orderOut(nil)
            check("a real panel gets the keyboard", !before && after && NSWorkspace.shared.frontmostApplication?.processIdentifier == front)
            print("real panel: key before", before, "after", after)
        }
        // Real clicks on the menu of the open notch, in a window far off the visible screen that never takes the keyboard.
        let m2 = NotchModel(), menu = TypingPanel(contentRect: NSRect(x: -9000, y: -9000, width: 720, height: 210), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let had = Store.shared.musicOn
        menu.contentView = FirstClickHost(rootView: OpenView(model: m2, store: Store.shared, notchHeight: 38).frame(width: 720, height: 210))
        menu.orderFrontRegardless()
        func tap(_ x: CGFloat, _ y: CGFloat) -> Page {
            menu.contentView?.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
                NSApp.sendEvent(NSEvent.mouseEvent(with: t, location: NSPoint(x: x, y: 210 - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: menu.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            if CommandLine.arguments.contains("--verbose") { print("tap", x, y, m2.page, menu.frame, menu.isKeyWindow) }
            return m2.page
        }
        check("menu buttons switch the right side", tap(460, 62) == .tasks && tap(545, 62) == .moods && tap(622, 62) == .mac && tap(381, 62) == .shelf)
        _ = tap(270, 168)
        check("the small-notch button works", Store.shared.musicOn == !had)
        Store.shared.musicOn = had
        menu.orderOut(nil)
        do {
            let s = Store.shared, on = s.musicOn, lyrics = s.lyricsOn
            s.track = Track(app: "Spotify", id: "1", title: "a", artist: "b", duration: 9, playing: true, position: 0, asOf: Date()); s.line = "la la"; s.lyricsOn = true
            s.musicOn = false; check("music stays out of the closed notch", s.strip == nil && !s.musicShown && s.playing)
            s.musicOn = true; check("music shows when wanted", s.strip != nil && s.musicShown)
            let small = s.claudeSmall, runs = s.runs
            s.runs = [Run(id: "c", project: "p", start: Date(), pid: 0)]
            s.claudeSmall = true; check("Claude at work leaves the closed notch small", s.runsShown.isEmpty && s.runs.count == 1)
            s.claudeSmall = false; check("Claude shows when wanted", s.runsShown.count == 1)
            s.runs = runs; s.claudeSmall = small
            s.track = nil; s.line = ""; s.musicOn = on; s.lyricsOn = lyrics
        }
        for m in Model3D.allCases { let f = m.frames(); check("model \(m.rawValue)", f.count == 48 && f[0].width == 128 && f[0].dataProvider?.data != f[17].dataProvider?.data) }
        let at = Date(timeIntervalSince1970: 1_797_933_600), item = #"{"name":"Quiz 1 is due","course":"20261_Some Course  A","instance":5,"assign_id":7,"due":1798000000}"#
        let list = "[" + item.replacingOccurrences(of: "1798000000", with: "1798100000") + "," + item + "," + item.replacingOccurrences(of: "1798000000", with: "1797000000") + "," + item.replacingOccurrences(of: "7,", with: "null,") + "]"
        let dues = Due.read(Data(list.utf8), now: at) ?? []
        check("deadlines", dues.count == 3 && dues[0].name == "Quiz 1" && dues[0].course == "Some Course" && dues[2].due > dues[0].due && dues.filter { $0.link(on: URL(string: "https://hub.example/"))?.fragment() == "/assignment/7" }.count == 2 && dues.filter { $0.link(on: URL(string: "https://hub.example/"))?.fragment() == "/calendar" }.count == 1 && Due.read(Data("oops".utf8)) == nil && Due.read(Data("[]".utf8)) == [])
        var utc = Calendar(identifier: .gregorian); utc.timeZone = .gmt  // `at` is 10:00
        check("time left", [600.0, 7200, 86400, 5 * 86400, -1].map { Due.away(at.addingTimeInterval($0), now: at, calendar: utc) } == ["10 min", "2 h", "tomorrow", "5 days", "now"])
        let reply = #"echo '{"jsonrpc":"2.0","method":"note"}'; read a; echo '{"id":1,"result":{}}'; read b; read c; case "$c" in *uc_upcoming_deadlines*) echo '{"id":2,"result":{"content":[{"type":"text","text":"[]"}]}}';; esac; sleep 5"#
        func served(_ sh: String, _ s: Double = 3) -> Data? { Elearn.ask(.init(command: "/bin/sh", args: ["-c", sh], env: [:]), seconds: s) }
        check("eLearn server answers", served(reply) == Data("[]".utf8))
        check("eLearn server fails safely", served("exit 1") == nil && served("sleep 9", 0.4) == nil && served(reply.replacingOccurrences(of: #""content""#, with: #""isError":true,"content""#)) == nil && Elearn.ask(.init(command: "/no/such", args: [], env: [:])) == nil)
        if CommandLine.arguments.contains("--real-elearn") {  // asks the real server; prints counts only
            let start = Date(), found = Elearn.server().flatMap { Elearn.ask($0) }.flatMap { Due.read($0) }
            check("real eLearn", found != nil); print("real eLearn:", found?.count ?? -1, "due,", found?.filter { $0.assignment != nil }.count ?? 0, "with their own hub page,", String(format: "%.1f s", Date().timeIntervalSince(start)))
        }
        check("no hub address, no link", Due(id: 1, name: "a", course: "b", due: Date(), assignment: 1).link(on: nil) == nil)
        check("no eLearn set up", Elearn.server(config: URL(fileURLWithPath: "/no/such")) == nil)
        check("empty questions are refused", Ask.questions(in: ["questions": [Any]()]) == nil && Ask.questions(in: [:]) == nil)
        check("job names", Jobs.title(["/usr/bin/npm", "run", "secret"]) == "npm run" && Jobs.title(["curl", "-H", "token"]) == "curl")
        let tmp = FileManager.default.temporaryDirectory.appending(path: "halo-test-\(getpid())"), note = tmp.appending(path: "note.png")
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        let r = ImageRenderer(content: Text("Meet at the old library").font(.system(size: 60)).padding(40).background(.white).foregroundStyle(.black)); r.scale = 3
        if let cg = r.cgImage { try? NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])?.write(to: note) }
        try? Data("not a picture".utf8).write(to: tmp.appending(path: "a.txt"))
        func waitFor<T: Sendable>(_ work: @escaping @Sendable () async -> T) -> T {
            nonisolated(unsafe) var out: T?
            let done = DispatchSemaphore(value: 0)
            Task.detached { out = await work(); done.signal() }
            done.wait()
            return out!
        }
        check("text in a picture", waitFor { await Shelf.text(in: note) }?.contains("old library") == true)
        check("text in a text file", waitFor { await Shelf.text(in: tmp.appending(path: "a.txt")) } == "not a picture")
        let first = waitFor { await Shelf.shrink(note, into: tmp) }, second = waitFor { await Shelf.shrink(note, into: tmp) }
        check("shrink makes new files", first != nil && second != nil && first?.url != second?.url && first?.url != note && FileManager.default.fileExists(atPath: note.path))
        check("only pictures shrink", waitFor { await Shelf.shrink(tmp.appending(path: "a.txt"), into: tmp) }?.after == nil)
        try? FileManager.default.removeItem(at: tmp)
        check("bad weather", Weather(json: Data("oops".utf8)) == nil)
        check("city is escaped", WeatherService.url("a.b", "/c", ["name": "São Paulo&x=1"])?.query()?.contains("&x=1") == false)
        check("clock", clock(0) == "0:00" && clock(134.9) == "2:14")

        let red = solid(.init(srgbRed: 0.9, green: 0.1, blue: 0.1, alpha: 1)), grey = solid(.gray)
        let hue = Palette.from(red)[0].hueComponent
        check("red cover", hue < 0.08 || hue > 0.92)
        check("grey cover still has a colour", Palette.from(grey).count == 1)

        let m = NotchModel()
        m.notch = CGSize(width: 220, height: 38)
        check("stages grow", m.size(.idle).width < m.size(.live).width && m.size(.live).width < m.size(.open).width)
        let box = CGRect(x: 0, y: 0, width: 300, height: 38)
        check("shape stays in its box", box.contains(NotchShape(ear: 6, radius: 13).path(in: box).boundingRect))
        check("tiny shape is safe", !NotchShape(ear: 14, radius: 30).path(in: CGRect(x: 0, y: 0, width: 10, height: 4)).boundingRect.isInfinite)
        var s = Swipe()
        check("short swipe does nothing", s.add(dx: -30, dy: 0, began: true) == nil)
        check("left swipe is next, once", s.add(dx: -30, dy: 0, began: false) == 1 && s.add(dx: -90, dy: 0, began: false) == nil)
        check("right swipe is previous", s.add(dx: 60, dy: 5, began: true) == -1)
        check("vertical scroll does nothing", s.add(dx: 60, dy: 90, began: true) == nil)
        check("short lyric is one row", m.height(for: Strip(text: "Hello", detail: "")) == 30)
        check("long lyric is two rows", m.height(for: Strip(text: String(repeating: "long words ", count: 8), detail: "")) == 46)
        let st = Store.shared
        st.peekOn = true; st.lyricsOn = true
        st.line = "la la"; check("no strip without music", st.strip == nil)
        st.track = t; check("lyric shows", st.strip?.text == "la la")
        st.peek = t; check("song name goes first", st.strip?.detail == "A")
        st.peekOn = false; check("song name can be turned off", st.strip?.text == "la la" && st.strip?.detail == ""); st.peekOn = true
        st.peek = nil; st.line = "♪"; check("gaps show nothing", st.strip == nil)
        st.line = "la"; st.track = paused; check("paused shows nothing", st.strip == nil)
        st.flash = Strip(text: "x", detail: ""); check("messages show without music", st.strip?.text == "x"); st.flash = nil
        st.line = "la"; st.track = t; st.windowBelow = true
        check("window hides lyrics", st.strip == nil)
        st.peek = t; check("window does not hide the song name", st.strip?.detail == "A")
        let area = CGRect(x: 744, y: 38, width: 312, height: 46)
        func win(_ x: Int, _ y: Int, _ wd: Int, _ h: Int, layer: Int = 0, alpha: Double = 1, pid: pid_t = 5) -> [String: Any] {
            [kCGWindowLayer as String: layer, kCGWindowAlpha as String: alpha, kCGWindowOwnerPID as String: pid, kCGWindowBounds as String: ["X": x, "Y": y, "Width": wd, "Height": h]]
        }
        func covered(_ l: [String: Any]...) -> Bool { NotchController.covers(area, windows: l, me: 9) }
        check("maximized window covers", covered(win(0, 38, 1800, 1100)))
        check("low window does not", !covered(win(700, 300, 500, 400)))
        check("side window does not", !covered(win(0, 38, 700, 900)))
        check("other screen does not", !covered(win(1800, 0, 1920, 1080)))
        check("overlays, clear windows and Halo do not count", !covered(win(0, 0, 1800, 1169, layer: 25), win(0, 0, 1800, 1169, alpha: 0), win(0, 0, 1800, 1169, pid: 9)))
        check("no windows", !covered())

        func space(_ id: String, _ type: Int) -> [String: Any] { ["Display Identifier": id, "Current Space": ["type": type]] }
        check("full screen hides on its own display only", Pinned.isFullScreen("A", in: [space("A", 4), space("B", 0)]) && !Pinned.isFullScreen("B", in: [space("A", 4), space("B", 0)]))
        check("full screen with shared Spaces", Pinned.isFullScreen("A", in: [space("Main", 4)]) && !Pinned.isFullScreen("A", in: [space("Main", 0)]))
        check("no Space list means not full screen", !Pinned.isFullScreen("A", in: []) && !Pinned.isFullScreen(nil, in: [space("A", 4), space("B", 4)]))

        let bt = Data(#"{"SPBluetoothDataType":[{"device_connected":[{"Pat's AirPods Pro":{"device_minorType":"Headphones","device_batteryLevelLeft":"85%","device_batteryLevelRight":"9%","device_batteryLevelCase":"60%"}},{"MX Mouse":{"device_minorType":"Mouse","device_batteryLevelMain":"100%"}},{"Speaker":{"device_minorType":"Speaker"}},{"Odd":{"device_batteryLevelMain":"abc"}}],"device_not_connected":[{"Old":{"device_batteryLevelMain":"50%"}}]}]}"#.utf8)
        let g = Devices.parse(bt)
        check("airpods and mouse", g?.map(\.percent) == [85, 9, 60, 100] && g?.map(\.part) == ["left", "right", "case", ""])
        check("nothing connected", Devices.parse(Data(#"{"SPBluetoothDataType":[{}]}"#.utf8)) == [])
        check("broken output keeps the old list", Devices.parse(Data("x".utf8)) == nil)
        let kinds = ["Mouse", "Keyboard", "Gamepad", "Speaker", "Headphones", "Magic Trackpad", "AirPods", "AirPods Max", "iPhone", "?"].map { Devices.symbol($0, name: "") } + (g ?? []).map(\.symbol)
        check("device symbols exist", kinds.allSatisfy { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil })
        check("symbols exist", (Mood.all.map(\.symbol) + ["timer", "bolt.fill", "terminal.fill", "xmark.octagon.fill", "umbrella.fill", "tray.fill", "checklist", "gauge.with.needle", "fan.fill", "tray.and.arrow.down"] + DropAction.allCases.map(\.symbol)).allSatisfy { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil })
        check("hottest skips sleeping and broken sensors", Sensors.hottest([0, -9201, 71, 88.5, 300, .nan]) == 88.5 && Sensors.hottest([0, 3]) == nil && Sensors.hottest([]) == nil)
        check("temperature follows the trend", Sensors.smooth(nil, 80) == 80 && Sensors.smooth(80, 90) == 84 && Sensors.smooth(80, nil) == nil)
        check("helpers count for their app", Sensors.name(path: "/Applications/Google Chrome.app/Contents/Frameworks/X.framework/Helpers/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper") == "Google Chrome" && Sensors.name(path: "/usr/bin/python3") == "python3" && Sensors.name(path: "") == "Another app")
        check("percent text", Vitals.percent(0.345) == "35%" && Vitals.percent(7) == "100%" && Vitals.percent(nil) == "-" && Vitals.degrees(nil) == "")
        do {
            let s = Store.shared, was = (s.statsOn, s.away, s.statsOpen); defer { (s.statsOn, s.away, s.statsOpen) = was }
            s.away = false; s.statsOpen = false; s.statsOn = false
            check("stats rest when nothing shows them", s.statsNeed(page: false) == .nothing && s.statsNeed(page: true) == .page)
            s.statsOn = true; check("menu bar rate", s.statsNeed(page: false) == .menuBar)
            s.away = true; check("no stats while locked", s.statsNeed(page: true) == .nothing)
        }
        do {
            let two = [(frame: NSRect(x: 0, y: 0, width: 1800, height: 1169), visible: NSRect(x: 0, y: 0, width: 1800, height: 1131)), (frame: NSRect(x: 1800, y: 756, width: 1920, height: 1080), visible: NSRect(x: 1800, y: 756, width: 1920, height: 1050))]
            let item = NSRect(x: 1000, y: 1131, width: 66, height: 38)
            check("panel under the clicked numbers", StatsBar.place(item, mouse: NSPoint(x: 1010, y: 1150), screens: two) == item)
            check("panel on the other screen's menu bar", StatsBar.place(item, mouse: NSPoint(x: 2900, y: 1820), screens: two) == NSRect(x: 2867, y: 1806, width: 66, height: 30))
            let s = Store.shared, was = s.hapticsOn; s.defaults.set(!was, forKey: "haptics"); s.reload(); check("settings from Driftlight arrive", s.hapticsOn == !was); s.hapticsOn = was
        }
        check("bar layout survives saving", BarLayout(BarLayout.usual.text) == .usual && BarLayout.usual.text == "cpuHeat/gpuHeat,power/memory")
        check("bar layout ignores junk", BarLayout("cpu/x/gpu/fan,,?,up").columns == [[.cpu, .gpu], [.up]] && BarLayout("").columns.isEmpty && BarLayout(Array(repeating: "cpu", count: 40).joined(separator: ",")).columns.count == BarLayout.most)
        check("network speeds", [nil, 0, 17_400, 999_499, 1_200_000, 45_000_000, 9e12].map(Reading.speed) == ["-", "0K", "17K", "999K", "1.2M", "45M", "999M"])
        let calm = Vitals(cpu: 0.01, gpu: 0, cpuTemperature: 5, gpuTemperature: 9, fan: 0, watts: 1, down: 0, up: 0), wild = Vitals(cpu: 1, gpu: 1, memoryUsed: 137_438_953_472, cpuTemperature: 104, gpuTemperature: 104, fan: 7826, watts: 140, down: 9e12, up: 9e12)
        let every = BarLayout(columns: [[.cpuHeat, .cpu], [.gpuHeat, .gpu], [.memory, .memoryUsed], [.power, .fan], [.down, .up]])
        for labels in [true, false] { check("bar keeps its width, labels \(labels)", StatsBar.picture(calm, every, labels: labels).size == StatsBar.picture(wild, every, labels: labels).size) }
        check("hiding the names is narrower", StatsBar.picture(wild, .usual, labels: false).size.width < StatsBar.picture(wild, .usual, labels: true).size.width - 20)
        check("an empty bar can still be clicked", StatsBar.picture(wild, BarLayout(""), labels: true).size.width > 5)
        do {  // no number may be wider than the room its column keeps for it
            let f = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .bold)
            for r in Reading.allCases { for v in [calm, wild] { check("\(r) fits", (r.text(v) as NSString).size(withAttributes: [.font: f]).width <= (r.widest as NSString).size(withAttributes: [.font: f]).width + 0.5) } }
        }
        let sensors = Sensors()
        _ = sensors.read(apps: true)
        let until = Date().addingTimeInterval(0.5); var spin = 0.0; while Date() < until { spin += 1 }  // keep one core busy, so this process shows up
        let v = sensors.read(apps: true)
        check("live network speed", v.down != nil && v.up != nil && v.down! < 5e9)
        check("live load and memory", v.cpu > 0 && v.cpu <= 1 && v.memory > 0.05 && v.memory <= 1)
        check("live busiest app is near one core or more", (v.busiest?.cores ?? 0) > 0.5 && (v.busiest?.cores ?? 99) <= Double(ProcessInfo.processInfo.processorCount))
        print("  this Mac:", Vitals.percent(v.cpu), Vitals.degrees(v.cpuTemperature), "GPU", Vitals.percent(v.gpu), Vitals.degrees(v.gpuTemperature), Vitals.gigabytes(v.memoryUsed), "fan", v.fan ?? -1, "W", v.watts ?? -1, "busiest", v.busiest?.app ?? "-", v.busiest?.cores ?? 0, spin > 0 ? "" : "-")
        print(failed == 0 ? "all checks passed" : "\(failed) failed")
        exit(failed == 0 ? 0 : 1)
    }

    static func solid(_ c: NSColor) -> CGImage {
        let ctx = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 256, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(c.cgColor); ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        return ctx.makeImage()!
    }

    static func snap(to dir: String) -> Never {
        _ = NSApplication.shared
        let kept = Dictionary(uniqueKeysWithValues: ["todos", "shelf", "mood", "lyrics", "peek", "music"].map { ($0, UserDefaults.standard.object(forKey: $0)) })
        let store = Store.shared, model = NotchModel(), out = URL(fileURLWithPath: dir)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        model.notch = CGSize(width: 220, height: 38)
        Moods.loadWallpaperColors()
        store.battery = Battery(percent: 76, plugged: false)

        func shot(_ name: String, _ view: some View) {
            let r = ImageRenderer(content: view); r.scale = 2
            guard let cg = r.cgImage, let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) else { return print("no picture", name) }
            try? png.write(to: out.appending(path: name + ".png"))
        }
        func notch(_ name: String, _ stage: Stage) {
            model.stage = stage
            // A real window that is never shown: unlike ImageRenderer it also draws text fields and lists.
            let size = NSRect(x: 0, y: 0, width: 800, height: 240)
            let w = NSWindow(contentRect: size, styleMask: .borderless, backing: .buffered, defer: false), host = NSHostingView(rootView: NotchView(model: model, store: store).background(Color(white: 0.45)))
            w.contentView = host; host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
            guard let rep = host.bitmapImageRepForCachingDisplay(in: size) else { return print("no picture", name) }
            host.cacheDisplay(in: size, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: out.appending(path: name + ".png"))
        }
        store.musicOn = true; store.todos = []; store.shelf = []; store.dues = []; notch("open-empty", .open)
        model.page = .shelf; notch("shelf-empty", .open)
        store.shelf = ["Package.swift", "build.sh", "CLAUDE.md"].map { URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appending(path: $0) }; notch("shelf", .open)
        model.page = .tasks; notch("tasks-empty", .open)
        store.dues = [("Quiz 3", "Some Course", 5.5), ("Final project with a long name that will not fit", "Another Course", 60), ("Reading summary", "Third Course", 300)].enumerated().map { Due(id: $0, name: $1.0, course: $1.1, due: Date().addingTimeInterval($1.2 * 3600), assignment: nil) }
        store.todos = [Todo(text: "Finish the database report before Friday"), Todo(text: "Reply to Sam"), Todo(text: "Buy batteries", doneAt: Date())]
        model.draft = "15% of 240000"; notch("tasks", .open)
        model.page = .moods; notch("moods", .open)
        store.vitals = Vitals(cpu: 0.34, gpu: 0.52, memoryUsed: 12_884_901_888, cpuTemperature: 81, gpuTemperature: 72, fan: 2720, watts: 24, busiest: .init(app: "Some App With A Long Name", cores: 2.4)); model.page = .mac; notch("mac", .open)
        store.vitals = Vitals(cpu: 1, gpu: 1, memoryUsed: 17_179_869_184, cpuTemperature: 104, gpuTemperature: 99, fan: 6550, watts: 120, busiest: .init(app: "Blender", cores: 9.7)); notch("mac-hot", .open)
        for (name, look) in [("bar-light", NSAppearance.Name.aqua), ("bar-dark", .darkAqua)] {
            let bars: [(String, BarLayout, Bool)] = [("usual", .usual, false), ("names", .usual, true), ("mixed", BarLayout(columns: [[.down, .up], [.cpuHeat, .gpuHeat], [.cpu, .gpu], [.power, .memory], [.fan]]), false)]
            for (kind, layout, labels) in bars { NSAppearance(named: look)!.performAsCurrentDrawingAppearance {
                let v = Vitals(cpu: 0.34, gpu: 0.52, memoryUsed: 14_430_709_350, cpuTemperature: 78, gpuTemperature: 96, fan: 2720, watts: 18, down: 17_000, up: 1_200_000)
                let img = StatsBar.picture(v, layout, labels: labels), rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(img.size.width * 4), pixelsHigh: 88, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
                rep.size = img.size
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                (look == .aqua ? NSColor(white: 0.93, alpha: 1) : NSColor(white: 0.15, alpha: 1)).setFill(); NSRect(origin: .zero, size: img.size).fill()
                img.draw(in: NSRect(origin: .zero, size: img.size))
                try? rep.representation(using: .png, properties: [:])?.write(to: out.appending(path: name + "-" + kind + ".png"))
            } }
        }
        store.vitals = Vitals(cpu: 0.34, gpu: 0.52, memoryUsed: 12_884_901_888, cpuTemperature: 81, gpuTemperature: 72, fan: 2720, watts: 24)
        do {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 372, height: 340), styleMask: .borderless, backing: .buffered, defer: false), h = NSHostingView(rootView: StatsPopover(store: store, editing: true).background(.black))
            w.contentView = h; h.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.4))
            if let rep = h.bitmapImageRepForCachingDisplay(in: h.bounds) { h.cacheDisplay(in: h.bounds, to: rep); try? rep.representation(using: .png, properties: [:])?.write(to: out.appending(path: "popover.png")) }
        }
        model.page = .shelf; model.drop = .shrink; notch("drop", .drop)
        store.jobs = [Job(pid: 1, name: "npm test", start: Date().addingTimeInterval(-75))]; notch("live-job", .live); store.jobs = []
        store.runs = [Run(id: "1", project: "HussHuss", start: Date().addingTimeInterval(-252), pid: 0)]; notch("live-claude", .live)
        store.runs.append(Run(id: "2", project: "Other", start: Date(), pid: 0)); notch("open-claude", .open); let claude = store.runs; store.runs = []
        store.asks = [Ask(project: "HussHuss", questions: Ask.questions(in: ["questions": [["question": "How should the phone app get its answers, given that it cannot run the Mac's own tools?", "header": "Phone", "multiSelect": false, "options": [["label": "Through your Mac (Recommended)", "description": "Uses your plan, no extra cost. The Mac must be on and on the same Wi-Fi as the phone, otherwise nothing arrives."], ["label": "A separate key", "description": "Works anywhere, billed per question."], ["label": "Skip it", "description": ""]]]]])!, input: [:], reply: { _ in })]
        model.askHeight = AskView.height(store.asks[0].questions[0]); model.stage = .ask
        shot("ask", NotchView(model: model, store: store).frame(width: 640, height: 480).background(Color(white: 0.45))); store.asks = []
        store.notice = .job(ok: false); store.flash = Strip(text: "npm test", detail: "failed after 1:15", bad: true, model: .failed); model.stripHeight = StripView.big; notch("job-failed", .strip)
        store.flash = Strip(text: "Final project", detail: "due tomorrow", model: .cap); notch("due", .strip); store.notice = nil; store.flash = nil
        store.track = Track(app: "Spotify", id: "1", title: "A very long song title that cannot fit on one line at all", artist: "Some Artist", duration: 214, playing: true, position: 74, asOf: Date())
        store.albumColors = [.systemPink, .systemPurple]
        store.art = Moods.currentWallpaper().flatMap { NSImage(contentsOf: Moods.support.appending(path: "still-\($0).png")) }
        notch("live-music", .live); notch("open-music", .open)
        store.runs = claude; notch("live-music-claude", .live); store.runs[0].start = Date().addingTimeInterval(-4000); notch("live-music-claude-hour", .live); store.runs = []
        for (name, strip) in [("strip-song", Strip(text: "RUDE!", detail: "Hearts2Hearts")), ("strip-long-song", Strip(text: "A very long song title that cannot fit on one line", detail: "Some Artist")),
                              ("strip-short", Strip(text: "Walking home in the rain", detail: "")), ("strip-long", Strip(text: "A much longer line that keeps going until it needs a second row", detail: ""))] {
            store.line = strip.text; store.lyricsOn = true; store.peekOn = true
            store.peek = strip.detail.isEmpty ? nil : Track(app: "Spotify", id: "", title: strip.text, artist: strip.detail, duration: 1, playing: true, position: 0, asOf: Date())
            model.stripHeight = model.height(for: strip); notch(name, .strip)
        }
        store.peek = nil; store.line = ""
        store.timerEnd = Date().addingTimeInterval(1500); store.mood = "rain"
        notch("open-timer", .open)
        store.notice = .charging(100); model.stripHeight = StripView.big; notch("live-charging", .strip)
        store.weather = Weather(json: Data(#"{"current":{"temperature_2m":28.6,"weather_code":61,"is_day":1}}"#.utf8))
        store.weather?.rain = Date().addingTimeInterval(7200); store.timerLabel = "essay"
        store.nextEvent = NextEvent(title: "Something with a rather long name in the calendar", start: Date().addingTimeInterval(1500), link: URL(string: "https://zoom.us/j/1"))
        shot("widgets", WidgetsView(store: store).padding(20).background(Color(white: 0.45)))
        store.gadgets = [("left", "airpod.left", 85), ("right", "airpod.right", 9), ("case", "airpods.chargingcase.fill", 60), ("", "computermouse.fill", 100), ("k", "keyboard.fill", 42), ("g", "gamecontroller.fill", 20)]
            .map { Gadget(name: "Demo", part: $0.0, symbol: $0.1, percent: $0.2) }
        shot("widgets-devices", WidgetsView(store: store).padding(20).background(Color(white: 0.45)))
        let g = GlowView(frame: NSRect(x: 0, y: 0, width: 900, height: 560))
        g.show([.systemPink, .systemPurple], strength: 0.6)
        CATransaction.flush()
        let ctx = CGContext(data: nil, width: 900, height: 560, bitsPerComponent: 8, bytesPerRow: 3600, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(gray: 0.15, alpha: 1); ctx.fill(g.bounds)
        g.layer?.render(in: ctx)
        try? NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])?.write(to: out.appending(path: "glow.png"))
        for (k, v) in kept { store.defaults.set(v, forKey: k) }
        exit(0)
    }
}
