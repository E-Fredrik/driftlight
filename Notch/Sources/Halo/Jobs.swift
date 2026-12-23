import AppKit

struct Job: Equatable { var pid: pid_t, name: String, start: Date }

/// `Halo run <command>` shows a terminal command in the notch while it runs. `Halo say <text>` shows a message.
/// The command line side only tells the running app the first two words, never the full command.
@MainActor
enum Jobs {
    private static let started = Notification.Name("dev.halo.job.start"), ended = Notification.Name("dev.halo.job.end"), said = Notification.Name("dev.halo.say")
    private static var exits: [pid_t: DispatchSourceProcess] = [:]

    static func listen() {
        let c = DistributedNotificationCenter.default(), store = Store.shared
        func on(_ name: Notification.Name, _ act: @escaping @MainActor ([AnyHashable: Any]) -> Void) {
            c.addObserver(forName: name, object: nil, queue: .main) { n in let info = n.userInfo ?? [:]; MainActor.assumeIsolated { act(info) } }
        }
        on(started) { i in
            guard let pid = (i["pid"] as? NSNumber)?.int32Value, pid > 0, let name = i["name"] as? String else { return }
            store.jobs.append(Job(pid: pid, name: String(name.prefix(40)), start: Date()))
            let s = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)  // covers a killed terminal
            s.setEventHandler { MainActor.assumeIsolated { exits[pid]?.cancel(); exits[pid] = nil; store.jobs.removeAll { $0.pid == pid } } }
            exits[pid] = s
            s.resume()
        }
        on(ended) { i in
            guard let pid = (i["pid"] as? NSNumber)?.int32Value, let job = store.jobs.first(where: { $0.pid == pid }) else { return }
            store.jobs.removeAll { $0.pid == pid }
            let code = (i["code"] as? NSNumber)?.intValue ?? 0
            store.show(.job(ok: code == 0), seconds: 5)
            store.flash(job.name, detail: (code == 0 ? "done in " : "failed after ") + clock(Date().timeIntervalSince(job.start)), bad: code != 0, seconds: 5, model: code == 0 ? .done : .failed)
        }
        on(said) { i in if let t = i["text"] as? String, !t.isEmpty { store.flash(String(t.prefix(120)), seconds: 5) } }
    }

    nonisolated static func title(_ command: [String]) -> String {
        ([(command[0] as NSString).lastPathComponent] + command.dropFirst().prefix(1).filter { !$0.hasPrefix("-") }).joined(separator: " ")
    }

    nonisolated private static func post(_ name: String, _ info: [String: Any]) {
        DistributedNotificationCenter.default().postNotificationName(Notification.Name(name), object: nil, userInfo: info, deliverImmediately: true)
    }

    nonisolated static func say(_ words: [String]) -> Never {
        post("dev.halo.say", ["text": words.joined(separator: " ")])
        exit(0)
    }

    /// Runs the command in this terminal exactly as typed: same input, output, Ctrl-C and exit code.
    nonisolated static func run(_ command: [String]) -> Never {
        guard !command.isEmpty else { print("usage: Halo run <command> [arguments]"); exit(64) }
        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        var reset = sigset_t()
        sigemptyset(&reset); sigaddset(&reset, SIGINT); sigaddset(&reset, SIGQUIT)
        posix_spawnattr_setsigdefault(&attr, &reset)
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETSIGDEF))
        signal(SIGINT, SIG_IGN); signal(SIGQUIT, SIG_IGN)  // Ctrl-C is for the command; this waits to report how it ended
        var argv = command.map { strdup($0) } + [nil], pid: pid_t = 0
        let failed = posix_spawnp(&pid, command[0], nil, &attr, &argv, environ)
        guard failed == 0 else { FileHandle.standardError.write(Data("Halo: \(command[0]): \(String(cString: strerror(failed)))\n".utf8)); exit(127) }
        post("dev.halo.job.start", ["pid": Int(getpid()), "name": title(command)])
        var status: Int32 = 0
        while waitpid(pid, &status, 0) < 0 && errno == EINTR {}
        let signal = status & 0x7f, code = signal == 0 ? (status >> 8) & 0xff : 128 + signal
        post("dev.halo.job.end", ["pid": Int(getpid()), "code": Int(code)])
        exit(code)
    }
}
