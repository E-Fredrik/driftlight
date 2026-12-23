import AppKit
import SwiftUI

/// One Claude Code session that is working right now.
struct Run: Equatable, Identifiable { var id: String, project: String, start: Date, pid: pid_t }

/// A question Claude is waiting on. `reply(nil)` hands it back to Claude, which then asks in its own window.
struct Ask: Identifiable {
    struct Question: Decodable, Equatable {
        struct Option: Decodable, Equatable { let label: String; let description: String? }
        let question: String, header: String?, options: [Option], multiSelect: Bool?
    }
    let id = UUID()
    let project: String, questions: [Question], input: [String: Any]
    let reply: ([String: Any]?) -> Void

    /// What Claude Code expects back from a PreToolUse hook: the same input with the answers added.
    static func output(input: [String: Any], answers: [String: String]) -> [String: Any] {
        var full = input
        full["answers"] = answers
        return ["hookSpecificOutput": ["hookEventName": "PreToolUse", "permissionDecision": "allow", "updatedInput": full] as [String: Any]]
    }
    static func questions(in input: [String: Any]) -> [Question]? {
        struct Input: Decodable { let questions: [Question] }
        guard let data = try? JSONSerialization.data(withJSONObject: input), let q = try? JSONDecoder().decode(Input.self, from: data).questions, !q.isEmpty else { return nil }
        return q
    }
}

/// Claude Code runs `Halo claude` as a hook. That short-lived process passes the event to the running app over a socket
/// only this user can open (questions and answers must not go through notifications, which any app can read and fake).
@MainActor
enum Claude {
    nonisolated static let wait: Double = 120  // seconds to answer in the notch before the question goes to Claude's own window
    private static var listener: DispatchSourceRead?
    private static var exits: [pid_t: DispatchSourceProcess] = [:]
    private static var files: [String: DispatchSourceFileSystemObject] = [:]
    private static var ended: [String: Date] = [:]  // start times of sessions that stopped, in case one carries on

    // MARK: in the app

    static func listen() {
        signal(SIGPIPE, SIG_IGN)
        let path = Socket.path
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        unlink(path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0), old = umask(0o177)
        let ok = Socket.withAddress(path) { bind(fd, $0, $1) } == 0 && Darwin.listen(fd, 8) == 0
        umask(old)
        guard ok else { close(fd); return }
        let s = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        s.setEventHandler {
            let c = accept(fd, nil, nil)
            guard c >= 0 else { return }
            DispatchQueue.global().async {
                Socket.limit(c, seconds: 5)
                let line = Socket.readLine(c)
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        if let line, let m = try? JSONSerialization.jsonObject(with: line) as? [String: Any] { handle(m, c) } else { close(c) }
                    }
                }
            }
        }
        s.resume()
        listener = s
    }

    private static func handle(_ m: [String: Any], _ c: Int32) {
        let store = Store.shared, session = m["session"] as? String ?? "", project = m["project"] as? String ?? "Claude"
        if let input = m["input"] as? [String: Any], let questions = Ask.questions(in: input) { return ask(project, questions, input, c) }
        close(c)
        guard !session.isEmpty else { return }
        let pid = (m["pid"] as? NSNumber)?.int32Value ?? 0
        switch m["event"] as? String {
        case "UserPromptSubmit": begin(Run(id: session, project: project, start: Date(), pid: pid)); watch(session, m["file"] as? String)
        case "PostToolBatch":  // still working: seen when Halo opened halfway, or another hook kept Claude from stopping
            if !store.runs.contains(where: { $0.id == session }) { begin(Run(id: session, project: project, start: ended[session] ?? Date(), pid: pid)); watch(session, m["file"] as? String) }
        case "Stop", "StopFailure", "Interrupt", "SessionEnd": end(session, finished: m["event"] as? String == "Stop")
        default: break
        }
    }

    private static func begin(_ run: Run) {
        let store = Store.shared
        store.runs = store.runs.filter { $0.id != run.id } + [run]
        ended[run.id] = nil
        guard run.pid > 0, exits[run.pid] == nil else { return }
        let s = DispatchSource.makeProcessSource(identifier: run.pid, eventMask: .exit, queue: .main)  // closed or crashed: no event comes
        s.setEventHandler { MainActor.assumeIsolated { exits[run.pid]?.cancel(); exits[run.pid] = nil; store.runs.filter { $0.pid == run.pid }.forEach { end($0.id, finished: false) } } }
        exits[run.pid] = s
        s.resume()
    }

    private static func end(_ session: String, finished: Bool) {
        let store = Store.shared
        files.removeValue(forKey: session)?.cancel()
        guard let run = store.runs.first(where: { $0.id == session }) else { return }
        store.runs.removeAll { $0.id == session }
        if ended.count > 50 { ended = [:] }
        ended[session] = run.start
        let took = Date().timeIntervalSince(run.start)
        if finished, took >= 10, !store.claudeSmall { store.flash("Claude finished", detail: "\(run.project) \(clock(took))", seconds: 5, model: .sparkle) }
    }

    /// Pressing Esc fires no hook, but Claude notes it in the session file. The end of that file is read when it grows.
    private static func watch(_ session: String, _ path: String?) {
        files.removeValue(forKey: session)?.cancel()
        guard let path, case let fd = open(path, O_RDONLY | O_NONBLOCK), fd >= 0 else { return }
        let s = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.extend, .write], queue: .main)
        s.setEventHandler {
            MainActor.assumeIsolated {
                guard let run = Store.shared.runs.first(where: { $0.id == session }) else { return }
                var tail = [UInt8](repeating: 0, count: 8192)
                let size = lseek(fd, 0, SEEK_END), n = pread(fd, &tail, tail.count, max(0, size - off_t(tail.count)))
                if n > 0, stopped(Data(tail[..<n]), since: run.start) { end(session, finished: false) }
            }
        }
        s.setCancelHandler { close(fd) }
        files[session] = s
        s.resume()
    }

    nonisolated static func stopped(_ tail: Data, since: Date) -> Bool {
        struct Line: Decodable {
            struct Message: Decodable { struct Part: Decodable { let text: String? }; let content: [Part] }
            let type: String, isSidechain: Bool?, timestamp: String, message: Message
        }
        return tail.split(separator: 10).contains { line in
            guard let l = try? JSONDecoder().decode(Line.self, from: Data(line)), l.type == "user", l.isSidechain != true, l.message.content.first?.text?.hasPrefix("[Request interrupted by user") == true,
                  let at = try? Date(l.timestamp, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) else { return false }
            return at > since
        }
    }

    private static func ask(_ project: String, _ questions: [Ask.Question], _ input: [String: Any], _ c: Int32) {
        let store = Store.shared
        guard store.canAsk else { close(c); return }
        let gone = DispatchSource.makeReadSource(fileDescriptor: c, queue: .main)
        var open = true
        var id: UUID?
        func finish(_ output: [String: Any]?) {
            guard open else { return }
            open = false
            if let output, let data = try? JSONSerialization.data(withJSONObject: output) { Socket.write(c, data) }
            store.asks.removeAll { $0.id == id }
            gone.cancel()
        }
        let ask = Ask(project: project, questions: questions, input: input, reply: finish)
        id = ask.id
        gone.setEventHandler { MainActor.assumeIsolated { finish(nil) } }  // the hook sends nothing more, so this means it was stopped
        gone.setCancelHandler { close(c) }
        gone.resume()
        store.asks.append(ask)
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { MainActor.assumeIsolated { finish(nil) } }
    }

    // MARK: in the hook

    /// Never fails loudly and never holds Claude up: without a running Halo it ends at once and Claude carries on.
    nonisolated static func hook() -> Never {
        signal(SIGPIPE, SIG_IGN)
        guard let m = message(FileHandle.standardInput.readDataToEndOfFile(), pid: Socket.claudeProcess()) else { exit(0) }
        let c = socket(AF_UNIX, SOCK_STREAM, 0)
        guard Socket.withAddress(Socket.path, { connect(c, $0, $1) }) == 0, let data = try? JSONSerialization.data(withJSONObject: m) else { exit(0) }
        Socket.write(c, data)
        guard m["input"] != nil else { exit(0) }
        Socket.limit(c, seconds: Int(wait) + 5)
        if let line = Socket.readLine(c), !line.isEmpty { FileHandle.standardOutput.write(line) }
        exit(0)
    }

    /// Only what Halo shows is passed on. The prompt and tool results never leave the hook.
    nonisolated static func message(_ stdin: Data, pid: pid_t) -> [String: Any]? {
        guard let j = try? JSONSerialization.jsonObject(with: stdin) as? [String: Any], let event = j["hook_event_name"] as? String else { return nil }
        let cwd = j["cwd"] as? String ?? ""
        guard !cwd.contains("/.claude-mem") else { return nil }  // its background sessions are not the user's
        var m: [String: Any] = ["event": event, "session": j["session_id"] as? String ?? "", "project": cwd.isEmpty ? "Claude" : (cwd as NSString).lastPathComponent, "pid": Int(pid)]
        if let file = j["transcript_path"] as? String { m["file"] = file }
        if event == "PreToolUse" {
            guard j["tool_name"] as? String == "AskUserQuestion", let input = j["tool_input"] as? [String: Any] else { return nil }
            m["input"] = input
        }
        return m
    }
}

/// One JSON message per line over a Unix socket.
enum Socket {
    static let path = FileManager.default.homeDirectoryForCurrentUser.path + "/Library/Application Support/Halo/claude.sock"

    static func withAddress(_ path: String, _ use: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
        var a = sockaddr_un()
        a.sun_family = sa_family_t(AF_UNIX)
        guard path.utf8.count < MemoryLayout.size(ofValue: a.sun_path) else { return -1 }
        withUnsafeMutableBytes(of: &a.sun_path) { $0.copyBytes(from: path.utf8) }
        return withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { use($0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
    }
    static func limit(_ fd: Int32, seconds: Int) {
        var t = timeval(tv_sec: seconds, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &t, socklen_t(MemoryLayout<timeval>.size))
    }
    static func readLine(_ fd: Int32) -> Data? {
        var all = Data(), part = [UInt8](repeating: 0, count: 16384)
        while all.count < 1_000_000 {
            let n = read(fd, &part, part.count)
            guard n > 0 else { return nil }
            all.append(contentsOf: part[..<n])
            if all.last == 10 { return all.dropLast() }
        }
        return nil
    }
    static func write(_ fd: Int32, _ data: Data) {
        let all = data + [10]
        all.withUnsafeBytes { b in
            var sent = 0
            while sent < b.count { let n = Darwin.write(fd, b.baseAddress! + sent, b.count - sent); if n <= 0 { return }; sent += n }
        }
    }
    /// The Claude process this hook belongs to, a few parents up. 0 when there is none.
    static func claudeProcess() -> pid_t {
        var pid = getppid()
        for _ in 0..<6 where pid > 1 {
            var path = [CChar](repeating: 0, count: 4096), info = proc_bsdinfo()
            if proc_pidpath(pid, &path, 4096) > 0, String(cString: path).lowercased().contains("claude") { return pid }
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 else { return 0 }
            pid = pid_t(info.pbi_ppid)
        }
        return 0
    }
}

// MARK: - The question in the notch

struct AskView: View {
    @Bindable var model: NotchModel
    let ask: Ask, store: Store
    @FocusState private var typing: Bool
    static let width: CGFloat = 560, inset: CGFloat = 22
    static let titleFont = NSFont.systemFont(ofSize: 15, weight: .bold), noteFont = NSFont.systemFont(ofSize: 11.5)

    static func height(_ q: Ask.Question) -> CGFloat {
        func tall(_ s: String, _ f: NSFont, _ width: CGFloat, _ lines: CGFloat) -> CGFloat {
            let one = ceil(f.ascender - f.descender + f.leading)
            return min(ceil((s as NSString).boundingRect(with: CGSize(width: width, height: 4000), options: .usesLineFragmentOrigin, attributes: [.font: f]).height), one * lines) + 2
        }
        let options = q.options.reduce(CGFloat(0)) { $0 + 34 + ($1.description.map { $0.isEmpty ? 0 : tall($0, noteFont, width - inset * 2 - 28, 2) } ?? 0) + 6 }
        return min(10 + 18 + 8 + tall(q.question, titleFont, width - inset * 2, 4) + 10 + options + 4 + 32 + 14, 460)
    }

    var body: some View {
        let q = ask.questions[min(model.askIndex, ask.questions.count - 1)], many = q.multiSelect == true
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "sparkle").foregroundStyle(store.accent)
                Text("Claude asks").foregroundStyle(store.accent)
                Text(ask.project).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                if ask.questions.count > 1 { Text("\(model.askIndex + 1) of \(ask.questions.count)").foregroundStyle(.white.opacity(0.55)).fixedSize() }
                Spacer()
                Button { ask.reply(nil) } label: { Text("Answer in Claude").foregroundStyle(.white.opacity(0.75)) }.buttonStyle(Press())
            }.font(.system(size: 12, weight: .semibold, design: .rounded)).frame(height: 18)
            Text(q.question).font(Font(Self.titleFont)).lineLimit(4).fixedSize(horizontal: false, vertical: true)
            ScrollView(showsIndicators: false) {
                VStack(spacing: 6) { ForEach(q.options, id: \.label) { option($0, many: many, q) } }
            }.scrollBounceBehavior(.basedOnSize)
            HStack(spacing: 8) {
                TextField("", text: $model.askText, prompt: Text("Or type your own answer").foregroundStyle(.white.opacity(0.45)))
                    .textFieldStyle(.plain).font(.system(size: 13, weight: .medium)).focused($typing).onSubmit { send(q) }
                    .padding(.horizontal, 12).frame(height: 32).background(.white.opacity(0.1), in: Capsule())
                    .simultaneousGesture(TapGesture().onEnded { model.startTyping(); typing = true })
                if many || !model.askText.isEmpty {
                    Button { send(q) } label: { Text(model.askIndex + 1 < ask.questions.count ? "Next" : "Send").modifier(Chip()) }.buttonStyle(Press()).disabled(answer(q) == nil)
                }
            }
        }
        .foregroundStyle(.white)
        .padding(.top, model.notch.height + 10).padding(.horizontal, Self.inset).padding(.bottom, 14)
    }

    private func option(_ o: Ask.Question.Option, many: Bool, _ q: Ask.Question) -> some View {
        let on = model.picked.contains(o.label)
        return Button {
            if many { if on { model.picked.remove(o.label) } else { model.picked.insert(o.label) }; Haptic.play(.alignment) }
            else { model.picked = [o.label]; model.askText = ""; send(q) }
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(o.label).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    if let d = o.description, !d.isEmpty { Text(d).font(Font(Self.noteFont)).foregroundStyle(.white.opacity(0.65)).lineLimit(2).multilineTextAlignment(.leading) }
                }
                Spacer(minLength: 0)
                if many { Image(systemName: on ? "checkmark.circle.fill" : "circle").foregroundStyle(on ? store.accent : .white.opacity(0.5)) }
            }
            .padding(.horizontal, 14).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
            .background(.white.opacity(on ? 0.2 : 0.09), in: RoundedRectangle(cornerRadius: 12, style: .continuous)).contentShape(Rectangle())
        }.buttonStyle(Press()).accessibilityLabel(o.label)
    }

    private func answer(_ q: Ask.Question) -> String? { Self.answer(q, picked: model.picked, text: model.askText) }
    /// Chosen labels in the order shown, then the typed text. nil when there is neither.
    static func answer(_ q: Ask.Question, picked: Set<String>, text: String) -> String? {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let all = q.options.map(\.label).filter(picked.contains) + (typed.isEmpty ? [] : [typed])
        return all.isEmpty ? nil : all.joined(separator: ", ")
    }

    private func send(_ q: Ask.Question) {
        guard let a = answer(q) else { return }
        Haptic.play(.levelChange)
        model.answers[q.question] = a
        model.picked = []; model.askText = ""
        if model.askIndex + 1 < ask.questions.count { model.askIndex += 1 }
        else { ask.reply(Ask.output(input: ask.input, answers: model.answers)) }
    }
}
