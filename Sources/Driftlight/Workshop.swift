import AppKit
import AVFoundation
import SwiftUI

// MARK: - Wallpaper Engine Workshop
// Browsing reads Steam's public pages and needs no account. Downloading is done by Valve's own steamcmd, signed in by the user
// in Terminal: Steam only hands Workshop files to an account that owns Wallpaper Engine. The password never passes through here.

struct WorkshopItem: Identifiable, Equatable {
    let id: String, title: String, bytes: Int, preview: URL?
    var tags: [String]
    var subscribers = 0, stars = 0, votes = 0, updated: Date?, about = ""
    func tag(in g: TagGroup) -> String? { tags.first { g.tags.contains($0) } }
}

@MainActor
final class Workshop: ObservableObject {
    static let shared = Workshop()
    nonisolated static let app = "431960"

    enum Sort: String, CaseIterable {
        case trend, top = "toprated", new = "mostrecent", updated = "lastupdated", popular = "totaluniquesubscribers"
        var title: String { switch self { case .trend: "Trending"; case .top: "Top rated"; case .new: "Most recent"; case .updated: "Last updated"; case .popular: "Most subscribed" } }
    }
    static let periods: [(days: Int, title: String)] = [(1, "Today"), (7, "This week"), (30, "This month"), (90, "3 months"), (180, "6 months"), (365, "This year")]
    struct Query: Equatable { var text = "", filter = WallFilter(), sort = Sort.trend, days = 30 }
    enum Listing: Equatable { case loading, ready, failed(String) }
    enum Transfer: Equatable { case waiting, running, failed(String) }

    @Published var query = Query()
    @Published private(set) var items: [WorkshopItem] = []
    @Published private(set) var listing = Listing.loading
    @Published private(set) var more = false
    @Published private(set) var total = 0
    @Published private(set) var transfers: [String: Transfer] = [:]
    @Published private(set) var user = UserDefaults.standard.string(forKey: "steamUser") ?? ""
    var onAdded: () -> Void = {}
    private var page = 0, load: Task<Void, Never>?, soon: Task<Void, Never>?, queue: [String] = [], job: Job?
    private var asked = Query()  // what the list on screen answers; `query` also follows half-typed words

    // MARK: browsing

    func search() {
        asked = query; items = []; page = 0; total = 0; more = true
        if asked.filter.nothing { load?.cancel(); more = false; listing = .ready } else { next() }
    }
    func searchIfNew() { if items.isEmpty || query != asked { search() } }
    /// Ticking several boxes in a row should ask Steam once.
    func searchSoon() {
        soon?.cancel()
        soon = Task { try? await Task.sleep(for: .seconds(0.45)); if !Task.isCancelled, query != asked { search() } }
    }

    func next() {
        load?.cancel()
        listing = .loading
        let q = asked, wanted = page + 1
        load = Task {
            do {
                let found = try await Self.fetch(q, page: wanted)
                guard !Task.isCancelled else { return }
                let have = Set(items.map(\.id))
                items += found.items.filter { !have.contains($0.id) }
                page = wanted; more = !found.items.isEmpty; if found.total > 0 { total = found.total }; listing = .ready
            } catch {
                if !Task.isCancelled { listing = .failed("Steam did not answer. Check the internet connection and try again.") }
            }
        }
    }

    nonisolated static func address(_ q: Query, page: Int) -> URL {
        var c = URLComponents(string: "https://steamcommunity.com/workshop/browse/")!
        c.queryItems = [.init(name: "appid", value: app), .init(name: "section", value: "readytouseitems"), .init(name: "browsesort", value: q.sort.rawValue),
                        .init(name: "p", value: String(page))] + q.filter.asked
        if q.sort == .trend { c.queryItems!.append(.init(name: "days", value: String(q.days))) }
        if !q.text.isEmpty { c.queryItems!.append(.init(name: "searchtext", value: q.text)) }
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return c.url!
    }

    /// The page only gives the ids, in order. Titles, sizes and pictures come from Steam's details call, which has a fixed format.
    nonisolated static func ids(inPage html: String) -> [String] {
        var seen = Set<String>()
        return html.matches(of: #/filedetails\/\?id=(\d{5,20})/#).map { String($0.1) }.filter { seen.insert($0).inserted }
    }

    /// Stars, votes and the number of results are only in the data inside the page. Missing ones just do not show.
    nonisolated static func ratings(inPage html: String) -> (stars: [String: (Int, Int)], total: Int) {
        let t = html.replacingOccurrences(of: "\\", with: "").replacingOccurrences(of: "&quot;", with: "\"")
        var out: [String: (Int, Int)] = [:]
        for part in t.components(separatedBy: "\"publishedfileid\":\"").dropFirst() {
            let id = String(part.prefix { $0.isNumber })
            if let m = part.firstMatch(of: #/"star_rating":(\d),"total_votes":(\d{1,9})/#), out[id] == nil { out[id] = (min(5, Int(m.1) ?? 0), Int(m.2) ?? 0) }
        }
        return (out, t.firstMatch(of: #/"total_count":(\d{1,9})/#).flatMap { Int($0.1) } ?? 0)
    }

    nonisolated static func parse(_ json: Data) -> [WorkshopItem] {
        struct Reply: Decodable { struct List: Decodable { let publishedfiledetails: [File] }; let response: List }
        struct File: Decodable {
            struct Tag: Decodable { let tag: String }
            let publishedfileid: String, result: Int, consumer_app_id: Int?, title: String?, file_size: Size?, preview_url: String?, tags: [Tag]?, banned: Int?, lifetime_subscriptions: Int?, time_updated: Double?, description: String?
        }
        enum Size: Decodable {  // sent as text or as a number
            case bytes(Int)
            init(from d: Decoder) throws { let c = try d.singleValueContainer(); self = .bytes((try? c.decode(Int.self)) ?? Int((try? c.decode(String.self)) ?? "") ?? 0) }
        }
        guard let r = try? JSONDecoder().decode(Reply.self, from: json) else { return [] }
        return r.response.publishedfiledetails.compactMap { f in
            let tags = (f.tags ?? []).map(\.tag)
            guard f.result == 1, f.consumer_app_id == Int(app), (f.banned ?? 0) == 0, tags.contains(where: TagGroup.type.tags.contains) else { return nil }
            var size = 0; if case .bytes(let b)? = f.file_size { size = b }
            return WorkshopItem(id: f.publishedfileid, title: f.title ?? f.publishedfileid, bytes: size, preview: picture(f.preview_url), tags: TagGroup.complete(tags), subscribers: f.lifetime_subscriptions ?? 0,
                                updated: f.time_updated.map(Date.init(timeIntervalSince1970:)),
                                about: String((f.description ?? "").replacing(#/\[\/?[a-zA-Z0-9*]+(=[^\]]*)?\]/#, with: "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(1500)))
        }
    }

    /// Only pictures on Steam's own servers, shrunk there.
    nonisolated static func picture(_ s: String?) -> URL? {
        guard let s, var c = URLComponents(string: s), c.scheme == "https", let h = c.host, h.hasSuffix(".steamusercontent.com") || h.hasSuffix(".steamstatic.com") else { return nil }
        c.query = "imw=400&imh=400&ima=fit&impolicy=Letterbox&letterbox=false"
        return c.url
    }

    nonisolated private static func ok(_ r: URLRequest) async throws -> Data {
        let (d, a) = try await URLSession.shared.data(for: r)
        guard (a as? HTTPURLResponse)?.statusCode == 200, d.count < 8_000_000 else { throw URLError(.badServerResponse) }
        return d
    }
    nonisolated static func fetch(_ q: Query, page: Int) async throws -> (items: [WorkshopItem], total: Int) {
        let html = String(decoding: try await ok(URLRequest(url: address(q, page: page), timeoutInterval: 20)), as: UTF8.self), rated = ratings(inPage: html)
        // Steam puts a featured item on the page whatever was asked, so the filter is applied once more here
        let found = try await details(ids(inPage: html)).filter { q.filter.matches($0.tags) }
        return (found.map { var i = $0; if let r = rated.stars[i.id] { i.stars = r.0; i.votes = r.1 }; return i }, rated.total)
    }
    nonisolated static func details(_ list: [String]) async throws -> [WorkshopItem] {
        guard !list.isEmpty else { return [] }
        var r = URLRequest(url: URL(string: "https://api.steampowered.com/ISteamRemoteStorage/GetPublishedFileDetails/v1/")!, timeoutInterval: 20)
        r.httpMethod = "POST"; r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        r.httpBody = Data((["itemcount=\(list.count)"] + list.enumerated().map { "publishedfileids[\($0.offset)]=\($0.element)" }).joined(separator: "&").utf8)
        return parse(try await ok(r))
    }

    // MARK: Steam account

    nonisolated static var steamcmd: URL? {
        ["/opt/homebrew/bin/steamcmd", "/usr/local/bin/steamcmd"].first { FileManager.default.isExecutableFile(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    }
    /// The name goes into a command, so nothing but plain name characters, and never a leading + or - (those start a steamcmd command).
    nonisolated static func isName(_ s: String) -> Bool { s.range(of: #"^[A-Za-z0-9_][A-Za-z0-9_.@-]{1,63}$"#, options: .regularExpression) != nil }

    /// steamcmd gets a home of its own: on a Mac it otherwise shares its settings file with the Steam app, which drops steamcmd's sign-in.
    nonisolated static let home = Library.root.deletingLastPathComponent().appendingPathComponent("Steam", isDirectory: true)
    nonisolated static var environment: [String: String] { ProcessInfo.processInfo.environment.merging(["HOME": home.path, "CFFIXED_USER_HOME": home.path]) { $1 } }
    /// Written by the sign-in script only when steamcmd said yes; holds the account name.
    nonisolated static var mark: URL { home.appendingPathComponent("signed-in") }
    /// Every steamcmd run swaps the Steam app's cleanup helper (a launch agent) for one of its own. A plain file where it would write
    /// that agent stops it, and `helperBack` registers the Steam app's one again.
    nonisolated static func prepare(_ home: URL) throws {
        let fm = FileManager.default, lib = home.appendingPathComponent("Library"), block = lib.appendingPathComponent("LaunchAgents")
        try fm.createDirectory(at: lib, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if !fm.fileExists(atPath: block.path) { try Data().write(to: block) }
    }
    nonisolated static var helperBack: [String] { ["bootstrap", "gui/\(getuid())", NSHomeDirectory() + "/Library/LaunchAgents/com.valvesoftware.steamclean.plist"] }
    nonisolated static func putHelperBack() {
        guard FileManager.default.fileExists(atPath: helperBack[2]) else { return }
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/launchctl"); p.arguments = helperBack
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        if (try? p.run()) != nil { p.waitUntilExit() }
    }
    @Published private(set) var signedIn = false
    func checkSignIn() {
        let ok = !user.isEmpty && (try? String(contentsOf: Self.mark, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) == user
        if ok != signedIn { signedIn = ok }
    }
    nonisolated static func script(_ name: String, tool: String, home: String) -> String {
        func q(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        return """
        #!/bin/zsh
        clear
        echo 'Sign in to Steam. Your password goes to Steam only and is not shown while you type.'
        export HOME=\(q(home)) CFFIXED_USER_HOME=\(q(home))
        rm -f "$HOME/signed-in"
        trap "launchctl \(helperBack.map { q($0) }.joined(separator: " ")) 2>/dev/null" EXIT
        if \(q(tool)) +login \(q(name)) +quit; then
          echo \(q(name)) > "$HOME/signed-in"
          echo; echo 'Signed in. You can close this window and go back to Driftlight.'
        else
          echo; echo 'Not signed in. If Steam said "Rate Limit Exceeded", wait an hour before you try again.'
        fi

        """
    }

    /// Opens Terminal on steamcmd's own password and Steam Guard questions. steamcmd remembers the sign-in, this app only the name.
    func signIn(_ name: String) {
        guard Self.isName(name), let tool = Self.steamcmd else { return }
        let f = Self.cache.appendingPathComponent("Steam sign in.command")
        do {
            try FileManager.default.createDirectory(at: Self.cache, withIntermediateDirectories: true)
            try Self.prepare(Self.home)
            try Self.script(name, tool: tool.path, home: Self.home.path).write(to: f, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: f.path)
        } catch { return }
        user = name; UserDefaults.standard.set(name, forKey: "steamUser")
        for (id, t) in transfers { if case .failed = t { transfers[id] = nil } }
        NSWorkspace.shared.open(f)
    }
    func forgetUser() { try? FileManager.default.removeItem(at: Self.mark); signedIn = false; user = ""; UserDefaults.standard.removeObject(forKey: "steamUser") }

    // MARK: downloading, one at a time

    nonisolated static let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("dev.driftlight.app/Workshop", isDirectory: true)
    nonisolated static func has(_ id: String) -> Bool { FileManager.default.fileExists(atPath: Library.root.appendingPathComponent(id).path) }

    /// One run of steamcmd. Asking a Process that never started to stop, or why it stopped, crashes, so only this class touches it.
    final class Job: @unchecked Sendable {
        private let process = Process(), lock = NSLock()
        private var ended = false
        var cancelled: Bool { lock.withLock { ended } }
        func cancel() { lock.withLock { ended = true; if process.isRunning { process.terminate() } } }
        /// Everything the tool printed; nil when it did not start.
        func run(_ tool: URL, _ arguments: [String]) -> String? {
            let out = Pipe()
            process.executableURL = tool; process.arguments = arguments; process.environment = Workshop.environment
            process.standardInput = FileHandle.nullDevice  // it must fail, not wait, when it wants a password
            process.standardOutput = out; process.standardError = out
            guard lock.withLock({ !ended && (try? process.run()) != nil }) else { return nil }
            let d = out.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(decoding: d, as: UTF8.self)
        }
    }

    func add(_ it: WorkshopItem) {
        guard !Self.has(it.id), !queue.contains(it.id) else { return }
        let free = (try? Library.root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage) ?? 0
        guard free > Int64(it.bytes) * 2 + 5_000_000_000 else { transfers[it.id] = .failed("Not enough free disk space"); return }
        queue.append(it.id); transfers[it.id] = .waiting
        if queue.count == 1 { run() }
    }

    func cancel(_ id: String) {
        guard let i = queue.firstIndex(of: id) else { return }
        if i == 0 { job?.cancel() } else { queue.remove(at: i); transfers[id] = nil }
    }
    func stop() { queue = []; job?.cancel() }

    private func run() {
        guard let id = queue.first else { return }
        guard let steam = Self.steamcmd, Self.isName(user) else { queue = []; transfers = transfers.filter { $0.value != .waiting }; return }
        transfers[id] = .running
        let j = Job()
        job = j
        Task {
            let problem = await Self.download(id, with: steam, user: user, using: j, cache: Self.cache, library: Library.root)
            job = nil
            transfers[id] = j.cancelled ? nil : problem.map(Transfer.failed)
            if problem == Self.signInAgain { try? FileManager.default.removeItem(at: Self.mark); checkSignIn() }
            if !queue.isEmpty { queue.removeFirst() }
            if problem == nil { onAdded() }
            run()
        }
    }

    /// nil when the wallpaper is in the library, else what went wrong in plain words.
    nonisolated static func download(_ id: String, with steam: URL, user: String, using job: Job, cache: URL, library: URL) async -> String? {
        let fm = FileManager.default
        guard id.range(of: #"^\d{5,20}$"#, options: .regularExpression) != nil, isName(user) else { return "Steam did not accept this" }
        let staging = cache.appendingPathComponent("steamapps/workshop", isDirectory: true)
        try? fm.removeItem(at: staging)  // our own leftovers: steamcmd would think a moved item is still there
        guard (try? fm.createDirectory(at: cache, withIntermediateDirectories: true)) != nil else { return "Could not write to the disk" }
        defer { try? fm.removeItem(at: staging) }
        guard (try? prepare(home)) != nil else { return "Could not write to the disk" }
        let text: String? = await withCheckedContinuation { done in
            DispatchQueue.global(qos: .utility).async {
                defer { putHelperBack() }
                done.resume(returning: job.run(steam, ["+force_install_dir", cache.path, "+login", user, "+workshop_download_item", app, id, "+quit"]))
            }
        }
        guard let text else { return "Steam's download tool did not start" }
        let folder = staging.appendingPathComponent("content/\(app)/\(id)", isDirectory: true)
        guard text.contains("Success. Downloaded item \(id)"), fm.fileExists(atPath: folder.path) else { return reason(text) }
        guard let item = Library.parse(folder), Library.supported.contains(item.type) else { return "This type does not work on a Mac" }
        guard fm.fileExists(atPath: item.fileURL.path) else { return "The wallpaper is missing its main file" }
        if item.type == "video", (try? await AVURLAsset(url: item.fileURL).load(.isPlayable)) != true { return "macOS cannot play this video format" }
        let home = library.appendingPathComponent(id)
        if fm.fileExists(atPath: home.path) { return nil }
        do { try fm.moveItem(at: folder, to: home); return nil } catch { return "Could not move it into the library" }
    }

    nonisolated static let signInAgain = "Sign in to Steam again"
    nonisolated static func reason(_ output: String) -> String {
        let t = output.lowercased()
        if t.contains("access denied") || t.contains("no subscription") || t.contains("not subscribed") { return "This Steam account does not own Wallpaper Engine" }
        if t.contains("rate limit") { return "Steam wants a pause. Try again in an hour" }
        if t.contains("password") || t.contains("cached credentials") || t.contains("login failure") || t.contains("logon") || t.contains("two-factor") || t.contains("steam guard") { return signInAgain }
        if t.contains("no connection") || t.contains("timeout") || t.contains("timed out") { return "No connection to Steam" }
        return "Steam could not download it"
    }
}

// MARK: - Check (--test-workshop [--online])

/// Parsing, and the whole download path against a stand-in for steamcmd. `--online` also reads one real page from Steam.
func testWorkshop(online: Bool) async -> Bool {
    var bad = 0
    func check(_ ok: Bool, _ what: String) { if !ok { bad += 1; print("workshop check failed:", what) } }
    let page = #"<a href="https://steamcommunity.com/sharedfiles/filedetails/?id=3858751456"><a href="https://steamcommunity.com/sharedfiles/filedetails/?id=3858751456&x=1"><a href="/sharedfiles/filedetails/?id=3858652753"> filedetails/?id=1"#
    check(Workshop.ids(inPage: page) == ["3858751456", "3858652753"], "ids once each, in order")
    check(Workshop.ids(inPage: "") == [], "empty page")
    func file(_ id: String, app: Int = 431960, result: Int = 1, tag: String = "Video", size: String = "\"12\"") -> String {
        #"{"publishedfileid":"\#(id)","result":\#(result),"consumer_app_id":\#(app),"title":"T <b>","file_size":\#(size),"preview_url":"https://images.steamusercontent.com/ugc/1/","tags":[{"tag":"\#(tag)"},{"tag":"3840 x 2160"}]}"#
    }
    let json = #"{"response":{"publishedfiledetails":[\#([file("10000"), file("10001", app: 440), file("10002", result: 9), file("10003", tag: "Scene"), file("10004", tag: "Web", size: "7")].joined(separator: ","))]}}"#
    let items = Workshop.parse(Data(json.utf8))
    check(items.map(\.id) == ["10000", "10004"] && items.map(\.bytes) == [12, 7] && items.first?.tag(in: .resolution) == "3840 x 2160", "only playable Wallpaper Engine items")
    check(Workshop.parse(Data("x".utf8)).isEmpty, "broken reply")
    check(Workshop.picture("https://evil.example/a.png") == nil && Workshop.picture("http://images.steamusercontent.com/a") == nil && Workshop.picture("https://images.steamusercontent.com/a") != nil, "pictures only from Steam")
    let odd = Workshop.address(.init(text: "a&b=c + 雨", sort: .new), page: 2).absoluteString
    check(odd.contains("searchtext=a%26b%3Dc%20%2B%20%E9%9B%A8") && odd.contains("p=2") && odd.contains("requiredtags%5B%5D=Everyone"), "search text is escaped")
    check(["abc", "a.b-c@d.com", "User_1"].allSatisfy(Workshop.isName) && !["", "a", "+quit", "-x", "a b", "a'; rm", "a\nb", String(repeating: "a", count: 80)].contains(where: Workshop.isName), "account names")

    let r = Workshop.ratings(inPage: #"x\"total_count\":298,\"results\":[{\"publishedfileid\":\"11111\",\"title\":\"a\",\"star_rating\":4,\"total_votes\":1775},{\"publishedfileid\":\"22222\"}]"#)
    check(r.total == 298 && r.stars["11111"]?.0 == 4 && r.stars["11111"]?.1 == 1775 && r.stars["22222"] == nil, "stars, votes, results")
    var f = WallFilter(), all = Set(f.asked.map { "\($0.name)=\($0.value ?? "")" })
    check(all == ["excludedtags[]=Scene", "excludedtags[]=Application", "requiredtags[]=Everyone"], "first filter: \(all)")
    f.off.formUnion(TagGroup.genre.tags.filter { !["Anime", "Nature"].contains($0) }); all = Set(f.asked.map { "\($0.name)=\($0.value ?? "")" })
    check(all.contains("excludedtags[]=Game") && !all.contains("excludedtags[]=Anime") && !all.contains("requiredtags[]=Anime"), "two genres leave the others out")
    check(f.matches(TagGroup.complete(["Video", "Anime"])) && !f.matches(TagGroup.complete(["Video", "Game"])) && !f.matches(TagGroup.complete(["Video", "Anime", "Mature"])), "the same filter on this Mac")
    f.only = ["HDR"]; check(!f.matches(TagGroup.complete(["Video", "Anime"])) && f.matches(TagGroup.complete(["Video", "Anime", "HDR"])), "show only")
    check(WallFilter(rawValue: f.rawValue) == f && WallFilter(rawValue: "junk,Anime|x") == WallFilter(off: ["Anime"], only: []), "the filter is remembered")
    f.off.formUnion(TagGroup.genre.tags); check(f.nothing && !WallFilter().nothing, "nothing ticked")
    check(TagGroup.complete(["Web"]).sorted() == ["Everyone", "Other resolution", "Unspecified", "Web"], "missing tags are filled in")
    check(SteamLibrary.test() == 0, "own library: pages")
    let fm = FileManager.default, box = fm.temporaryDirectory.appendingPathComponent("workshop-check-\(getpid())"), tool = box.appendingPathComponent("steamcmd"), library = box.appendingPathComponent("Library")
    defer { try? fm.removeItem(at: box) }
    try? fm.createDirectory(at: library, withIntermediateDirectories: true)
    /// A stand-in that takes the same arguments: $2 folder, $4 name, $7 id.
    func steam(_ body: String) { try? "#!/bin/sh\nd=\"$2/steamapps/workshop/content/431960/$7\"\nmkdir -p \"$d\"\n\(body)\n".write(to: tool, atomically: true, encoding: .utf8); try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path) }
    func get(_ id: String, user: String = "someone") async -> String? { await Workshop.download(id, with: tool, user: user, using: Workshop.Job(), cache: box.appendingPathComponent("cache"), library: library) }
    func project(_ type: String, _ name: String) -> String { "echo '{\"title\":\"T\",\"type\":\"\(type)\",\"file\":\"\(name)\"}' > \"$d/project.json\"; echo hi > \"$d/index.html\"; echo \"Success. Downloaded item $7 to \\\"$d\\\" (9 bytes)\"" }
    steam(project("web", "index.html"))
    let first = await get("20000"), again = await get("20000")
    check(first == nil && again == nil && Library.parse(library.appendingPathComponent("20000"))?.type == "web", "a web wallpaper arrives in the library, twice is fine")
    check(!fm.fileExists(atPath: box.appendingPathComponent("cache/steamapps/workshop").path), "nothing left in the cache")
    steam(project("scene", "index.html")); let scene = await get("20001")
    steam(project("web", "../../../../../../x")); let escape = await get("20002")
    steam(project("video", "index.html")); let broken = await get("20003")
    check(scene != nil && escape != nil && broken != nil && (try? fm.contentsOfDirectory(atPath: library.path)) == ["20000"], "scene, outside path and unplayable video stay out")
    steam("echo '{\"title\":\"T\",\"type\":\"web\",\"file\":\"gone.html\"}' > \"$d/project.json\"; echo \"Success. Downloaded item $7 to x\"")
    let gone = await get("20007"); check(gone?.contains("missing") == true, "a wallpaper without its page stays out")
    // ends that never launch the tool, or stop it halfway: each once crashed or would hang
    let noTool = await Workshop.download("20008", with: box.appendingPathComponent("nothing"), user: "someone", using: Workshop.Job(), cache: box.appendingPathComponent("cache"), library: library)
    try? Data().write(to: box.appendingPathComponent("file")); let noFolder = await Workshop.download("20008", with: tool, user: "someone", using: Workshop.Job(), cache: box.appendingPathComponent("file/cache"), library: library)
    check(noTool?.contains("did not start") == true && noFolder?.contains("write") == true, "no tool, no folder: \(noTool ?? "nil"), \(noFolder ?? "nil")")
    let early = Workshop.Job(); early.cancel(); steam("touch '\(box.path)/ran'")
    let stopped = await Workshop.download("20009", with: tool, user: "someone", using: early, cache: box.appendingPathComponent("cache"), library: library)
    check(stopped != nil && early.cancelled && !fm.fileExists(atPath: box.appendingPathComponent("ran").path), "cancelled before the start never starts")
    let late = Workshop.Job(), began = Date(); steam("exec sleep 20")
    DispatchQueue.global().asyncAfter(deadline: .now() + 0.4) { late.cancel() }
    let halfway = await Workshop.download("20010", with: tool, user: "someone", using: late, cache: box.appendingPathComponent("cache"), library: library)
    check(halfway != nil && Date().timeIntervalSince(began) < 5, "cancelled halfway stops at once")
    late.cancel()  // again, after the end
    for (says, want) in [("ERROR! Download item 1 failed (Access Denied).", "own"), ("Cached credentials not found.\npassword:", "Sign in"), ("FAILED (Rate Limit Exceeded)", "pause"), ("ERROR! Timeout downloading item", "connection"), ("", "could not")] {
        steam("cat <<'X'\n\(says)\nX"); let why = await get("20004") ?? ""
        check(why.contains(want), "says why: \(want), got \(why)")
    }
    steam("read x && echo waited; echo 'password:'"); let asked = await get("20005"); check(asked?.contains("Sign in") == true, "never waits for a password")
    steam("echo \"$HOME\" > '\(box.path)/home'; exit 5"); _ = await get("20011")
    check((try? String(contentsOf: box.appendingPathComponent("home"), encoding: .utf8))?.contains("Driftlight/Steam") == true, "steamcmd runs in its own home")
    let own = box.appendingPathComponent("it's home"), mark = own.appendingPathComponent("signed-in"), sh = box.appendingPathComponent("in.command")
    try? fm.createDirectory(at: own, withIntermediateDirectories: true)
    for (code, want) in [("0", "User_1\n"), ("5", nil)] as [(String, String?)] {
        steam("exit \(code)"); try? Workshop.script("User_1", tool: tool.path, home: own.path).write(to: sh, atomically: true, encoding: .utf8)
        _ = Workshop.Job().run(URL(fileURLWithPath: "/bin/zsh"), [sh.path])
        check((try? String(contentsOf: mark, encoding: .utf8)) == want, "sign-in counts only when Steam says yes (\(code))")
    }
    let badName = await get("20006", user: "+quit"), badID = await get("1; x"); check(badName != nil && badID != nil, "bad name and id are refused")
    if online {
        let out = await SteamLibrary.signedOutCheck(); print("online: own library, signed out ->", out); check(out, "signed out leads to Steam's sign-in page")
        var two = WallFilter(); two.off.formUnion(TagGroup.genre.tags.filter { !["Anime", "Nature"].contains($0) })
        var web = WallFilter(); web.off.insert("Video")
        for q in [Workshop.Query(), .init(filter: two, sort: .top), .init(text: "rain", filter: web, sort: .popular)] {
            let one = (try? await Workshop.fetch(q, page: 1)) ?? ([], 0), a = one.0, b = ((try? await Workshop.fetch(q, page: 2)) ?? ([], 0)).0
            print("online:", q.sort.title, a.count, "then", b.count, "of", one.1, "rated", a.filter { $0.stars > 0 }.count, "genres", Set(a.compactMap { $0.tag(in: .genre) }).count)
            check(a.count > 5 && one.1 > 0 && a.contains { $0.stars > 0 } && Set(a.map(\.id)).intersection(b.map(\.id)).count <= b.count / 2, "online \(q.sort.title)")
            if let u = a.first?.preview, let (d, _) = try? await URLSession.shared.data(from: u) { check(NSImage(data: d) != nil, "preview picture"); print("        picture", d.count / 1000, "KB") } else { check(false, "preview picture") }
        }
    }
    print("workshop checks, failures", bad)
    return bad == 0
}
