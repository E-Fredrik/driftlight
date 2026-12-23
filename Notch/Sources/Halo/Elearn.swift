import AppKit
import SwiftUI

/// One thing to hand in.
struct Due: Codable, Equatable, Identifiable {
    var id: Int, name: String, course: String, due: Date, assignment: Int?

    /// The eLearn hub's address, kept in this app's settings: `defaults write dev.halo.notch elearnHub https://...`
    static var hub: URL? { UserDefaults.standard.string(forKey: "elearnHub").flatMap(URL.init(string:)).flatMap { $0.scheme == "https" && $0.host != nil ? $0 : nil } }
    /// Its page in the hub. Quizzes have none there, so they open the hub's calendar.
    var link: URL? { link(on: Self.hub) }
    func link(on hub: URL?) -> URL? {
        hub.flatMap { URL(string: $0.absoluteString.trimmingCharacters(in: ["/"]) + "/#/" + (assignment.map { "assignment/\($0)" } ?? "calendar")) }
    }

    /// "20261_Cloud Computing A" -> "Cloud Computing"
    static func course(_ s: String) -> String {
        s.replacing(#/^\d+_/#, with: "").replacing(#/\s+[A-Z]$/#, with: "").trimmingCharacters(in: .whitespaces)
    }
    static func away(_ due: Date, now: Date, calendar: Calendar = .current) -> String {
        let left = due.timeIntervalSince(now)
        if left <= 0 { return "now" }
        if left < 3600 { return "\(Int((left / 60).rounded(.up))) min" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: due)).day ?? 0
        return left < 86400 && days < 1 ? "\(Int(left / 3600)) h" : days == 1 ? "tomorrow" : "\(days) days"
    }

    static func read(_ json: Data, now: Date = Date()) -> [Due]? {
        struct Item: Decodable { let name: String, course: String?, instance: Int?, assign_id: Int?, due: Double }
        guard let items = try? JSONDecoder().decode([Item].self, from: json) else { return nil }
        return items.map { i in
            Due(id: i.instance ?? i.name.hashValue, name: i.name.replacing(#/ is due$/#, with: ""), course: course(i.course ?? ""), due: Date(timeIntervalSince1970: i.due), assignment: i.assign_id)
        }.filter { $0.due > now }.sorted { $0.due < $1.due }
    }
}

/// Asks the eLearn MCP server that the Claude app already uses. Its command and sign-in token are read from Claude's own
/// config each time and handed only to that server: Halo never stores, shows or logs them.
@MainActor
enum Elearn {
    struct Server { let command: String, args: [String], env: [String: String] }
    private static var timer: Timer?, reminder: Task<Void, Never>?, busy = false, last = Date.distantPast

    static func set(_ on: Bool, away: Bool) {
        let store = Store.shared
        guard on else {
            timer?.invalidate(); timer = nil; reminder?.cancel(); last = .distantPast
            if !store.elearnStatus.isEmpty { store.elearnStatus = "" }
            if !store.dues.isEmpty { store.dues = [] }
            return
        }
        guard !away else { return }
        if timer == nil {
            let t = Timer(timeInterval: 1800, repeats: true) { _ in MainActor.assumeIsolated { if !Store.shared.away { load() } } }
            t.tolerance = 300
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
        if Date().timeIntervalSince(last) > 1800 { load() }
    }

    static func load() {
        guard !busy else { return }
        busy = true; last = Date()
        Task {
            let json = await Task.detached { server().flatMap { ask($0) } }.value
            busy = false
            let store = Store.shared
            guard store.elearnOn else { return }
            let new = json.flatMap { Due.read($0) }
            store.elearnFailed = new == nil
            if let new {
                store.elearnStatus = "Checked at \(Date().formatted(date: .omitted, time: .shortened))"
                if new != store.dues { store.dues = new }
                remind()
            } else { store.elearnStatus = "Could not reach eLearn. Trying again within 30 minutes." }  // what was known stays
        }
    }

    /// Under the notch a day before and an hour before.
    private static func remind() {
        reminder?.cancel()
        let all = Store.shared.dues.flatMap { d in [(86400.0, "due tomorrow"), (3600, "due in 1 hour")].map { (d, d.due.addingTimeInterval(-$0.0), $0.1) } }.filter { $0.1 > Date() }.sorted { $0.1 < $1.1 }
        reminder = Task {
            for (due, at, text) in all {
                try? await Task.sleep(for: .seconds(at.timeIntervalSinceNow), clock: .continuous)
                guard !Task.isCancelled else { return }
                Store.shared.flash(due.name, detail: text, seconds: 8, model: .cap)
            }
        }
    }

    /// In a Chrome app window like the "eLearn Hub" launcher, so both share one sign-in.
    static func open(_ link: URL) {
        guard let chrome = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome") else { NSWorkspace.shared.open(link); return }
        let how = NSWorkspace.OpenConfiguration()
        how.arguments = ["--app=\(link.absoluteString)"]; how.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: chrome, configuration: how)
    }

    nonisolated static func server(config: URL = .libraryDirectory.appending(path: "Application Support/Claude/claude_desktop_config.json")) -> Server? {
        guard let d = try? Data(contentsOf: config), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let all = j["mcpServers"] as? [String: Any],
              let s = all["uc-elearn"] as? [String: Any], let command = s["command"] as? String, command.hasPrefix("/") else { return nil }
        return Server(command: command, args: s["args"] as? [String] ?? [], env: s["env"] as? [String: String] ?? [:])
    }

    /// Starts the server, asks its one read-only question and ends it. nil when it does not answer properly in time.
    nonisolated static func ask(_ s: Server, seconds: Double = 40) -> Data? {
        signal(SIGPIPE, SIG_IGN)
        let p = Process(), input = Pipe(), output = Pipe()
        p.executableURL = URL(fileURLWithPath: s.command); p.arguments = s.args
        p.environment = ProcessInfo.processInfo.environment.merging(s.env) { $1 }
        p.standardInput = input; p.standardOutput = output; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let stop = DispatchWorkItem { if p.isRunning { kill(p.processIdentifier, SIGKILL) } }
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds, execute: stop)
        defer { stop.cancel(); if p.isRunning { p.terminate() }; p.waitUntilExit() }
        func send(_ m: [String: Any]) {
            guard let d = try? JSONSerialization.data(withJSONObject: m.merging(["jsonrpc": "2.0"]) { $1 }) else { return }
            try? input.fileHandleForWriting.write(contentsOf: d + [10])
        }
        send(["id": 1, "method": "initialize", "params": ["protocolVersion": "2025-06-18", "capabilities": [String: Any](), "clientInfo": ["name": "halo", "version": "1"]] as [String: Any]])
        var rest = Data()
        while case let part = output.fileHandleForReading.availableData, !part.isEmpty, rest.count < 4_000_000 {
            rest += part
            while let end = rest.firstIndex(of: 10) {
                let line = Data(rest[..<end]); rest = Data(rest[(end + 1)...])
                guard let m = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let id = m["id"] as? Int else { continue }
                if id == 1 {
                    send(["method": "notifications/initialized"])
                    send(["id": 2, "method": "tools/call", "params": ["name": "uc_upcoming_deadlines", "arguments": ["days": 30, "response_format": "json"] as [String: Any]] as [String: Any]])
                } else if id == 2 {
                    guard let r = m["result"] as? [String: Any], r["isError"] as? Bool != true, let c = r["content"] as? [[String: Any]] else { return nil }
                    return (c.first?["text"] as? String).map { Data($0.utf8) }
                }
            }
        }
        return nil
    }
}

struct DueRow: View {
    let due: Due, store: Store
    static let height: CGFloat = 32
    var body: some View {
        Button { if let link = due.link { Elearn.open(link) } } label: {
            TimelineView(.everyMinute) { now in
                let left = due.due.timeIntervalSince(now.date)
                HStack(spacing: 8) {
                    ModelView(model: .cap, play: .still).frame(width: 26, height: 26)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(due.name).font(.system(size: 12.5, weight: .semibold, design: .rounded)).lineLimit(1)
                        Text(due.course).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Text(Due.away(due.due, now: now.date)).font(.system(size: 11.5, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(left < 86400 ? Color(red: 1, green: 0.45, blue: 0.4) : left < 3 * 86400 ? .orange : .white.opacity(0.8)).fixedSize()
                }
            }.frame(height: Self.height).contentShape(Rectangle())
        }.buttonStyle(Press()).foregroundStyle(.white)
            .help("\(due.name)\n\(due.course)\n\(due.due.formatted(date: .complete, time: .shortened))")
            .accessibilityLabel("\(due.name), \(due.course), due \(due.due.formatted(date: .long, time: .shortened))")
    }
}
