import SwiftUI
import WebKit

// MARK: - The wallpapers this Steam account is subscribed to
// Steam shows that list only to its owner, on its own web page. So the user signs in on Steam's page, in a browser view with its own
// cookie store, and only the wallpaper numbers are read from the list. The password is typed into Steam's page and never read here.

@MainActor
final class SteamLibrary: NSObject, ObservableObject, WKNavigationDelegate {
    static let shared = SteamLibrary()
    enum State: Equatable { case idle, loading, signedOut, ready, failed(String) }
    enum Page: Equatable { case signIn, list, other }

    @Published private(set) var state = State.idle
    @Published private(set) var items: [WorkshopItem] = []
    @Published private(set) var unplayable = 0  // scenes and programs: Windows only
    @Published private(set) var address = ""
    private(set) var web: WKWebView?
    private var ids: [String] = [], page = 1, strays = 0

    nonisolated static func url(_ page: Int) -> URL {
        URL(string: "https://steamcommunity.com/my/myworkshopfiles/?appid=\(Workshop.app)&browsefilter=mysubscriptions&numperpage=30&p=\(page)")!
    }
    /// Steam's own sites only; anything else opens in the normal browser.
    nonisolated static func isSteam(_ u: URL?) -> Bool {
        guard let u, u.scheme == "https", let h = u.host?.lowercased() else { return false }
        return h == "steamcommunity.com" || h == "steampowered.com" || h.hasSuffix(".steampowered.com")
    }
    nonisolated static func page(at u: URL?) -> Page {
        guard isSteam(u), let u else { return .other }
        if u.path.contains("/login") { return .signIn }
        return u.host == "steamcommunity.com" && u.path.contains("/myworkshopfiles") && (u.query ?? "").contains("browsefilter=mysubscriptions") ? .list : .other
    }
    /// The subscribed items themselves, or, if Steam renames that box, every wallpaper link on the page.
    static let script = """
    (() => { const n = [...document.querySelectorAll('.workshopItemSubscription')].map(e => (e.id.match(/\\d{5,20}/) || [])[0]).filter(Boolean);
    return n.length ? n : [...document.querySelectorAll('a[href*="filedetails/?id="]')].map(a => (a.href.match(/[?&]id=(\\d{5,20})/) || [])[1]).filter(Boolean); })()
    """
    nonisolated static let store = UUID(uuidString: "5B0E6F0C-3C0B-4F0E-9C55-0D1F71164319")!

    func refresh() {
        ids = []; page = 1; strays = 0; state = .loading
        if web == nil {
            let c = WKWebViewConfiguration()
            c.websiteDataStore = WKWebsiteDataStore(forIdentifier: Self.store)
            web = WKWebView(frame: .init(x: 0, y: 0, width: 800, height: 560), configuration: c)
            web?.navigationDelegate = self
        }
        web?.load(URLRequest(url: Self.url(1), timeoutInterval: 30))
    }

    func signOut() {
        web?.stopLoading(); web = nil; items = []; unplayable = 0; state = .loading
        WKWebsiteDataStore(forIdentifier: Self.store).removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) { [weak self] in self?.refresh() }
    }

    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard a.targetFrame?.isMainFrame != false else { return .allow }
        if a.targetFrame != nil, Self.isSteam(a.request.url) { return .allow }
        if a.navigationType == .linkActivated, let u = a.request.url, u.scheme == "https" { NSWorkspace.shared.open(u) }
        return .cancel
    }
    func webView(_ w: WKWebView, didFinish n: WKNavigation!) {
        guard w === web else { return }
        address = w.url?.host ?? ""
        switch Self.page(at: w.url) {
        case .signIn: state = .signedOut
        case .list: state = .loading; Task { await read(w) }
        case .other:  // signing in can end on another page of Steam's
            strays += 1
            if strays > 2 { fail("Steam's page looks different than expected.") } else { w.load(URLRequest(url: Self.url(page), timeoutInterval: 30)) }
        }
    }
    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { failed(w, e) }
    func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { failed(w, e) }
    private func failed(_ w: WKWebView, _ e: Error) {
        guard w === web, (e as? URLError)?.code != .cancelled, state != .signedOut else { return }
        fail("Steam did not answer. Check the internet connection and try again.")
    }
    private func fail(_ why: String) { state = .failed(why); web = nil }

    private func read(_ w: WKWebView) async {
        let found = (try? await w.evaluateJavaScript(Self.script)) as? [String] ?? []
        guard w === web else { return }
        let new = Self.unseen(found, ids)
        ids += new
        if !new.isEmpty, page < 100 { page += 1; w.load(URLRequest(url: Self.url(page), timeoutInterval: 30)); return }
        do {
            var all: [WorkshopItem] = []
            for i in stride(from: 0, to: ids.count, by: 50) { all += try await Workshop.details(Array(ids[i..<min(i + 50, ids.count)])) }
            guard w === web else { return }
            items = all; unplayable = ids.count - all.count; state = .ready; web = nil
        } catch { if w === web { fail("Steam did not answer. Check the internet connection and try again.") } }
    }
    nonisolated static func unseen(_ found: [String], _ have: [String]) -> [String] {
        var seen = Set(have)
        return found.filter { seen.insert($0).inserted }
    }

    // MARK: checks

    nonisolated static func test() -> Int {
        func at(_ s: String) -> Page { page(at: URL(string: s)) }
        let good = at("https://steamcommunity.com/id/me/myworkshopfiles/?appid=431960&browsefilter=mysubscriptions&p=2") == .list
            && at("https://steamcommunity.com/login/home/?goto=%2Fmy%2Fmyworkshopfiles%2F%3Fbrowsefilter%3Dmysubscriptions") == .signIn
            && at("https://steamcommunity.com/id/me/myworkshopfiles/?appid=431960") == .other
            && at("https://steamcommunity.com.evil.example/id/me/myworkshopfiles/?browsefilter=mysubscriptions") == .other
            && !isSteam(URL(string: "http://steamcommunity.com/")) && !isSteam(URL(string: "https://notsteampowered.com/")) && isSteam(URL(string: "https://login.steampowered.com/"))
            && unseen(["1", "2", "2", "3"], ["1"]) == ["2", "3"] && page(at: url(1)) == .list
        return good ? 0 : 1
    }
    /// Reads made-up pages with the real script, then asks the real Steam, signed out, in a throwaway cookie store.
    static func signedOutCheck() async -> Bool {
        let c = WKWebViewConfiguration(); c.websiteDataStore = .nonPersistent()
        let w = WKWebView(frame: .init(x: 0, y: 0, width: 800, height: 560), configuration: c)
        func ids(_ html: String) async -> [String]? {
            w.loadHTMLString(html, baseURL: url(1)); try? await Task.sleep(for: .seconds(1.5))
            return (try? await w.evaluateJavaScript(script)) as? [String]
        }
        let link = "<a href='https://steamcommunity.com/sharedfiles/filedetails/?id=33333'>x</a>"
        let boxes = await ids("<div class=workshopItemSubscription id=Subscription11111></div><div class=workshopItemSubscription id=Subscription22222></div>" + link)
        let links = await ids(link), none = await ids("<p>nothing</p>")
        guard boxes == ["11111", "22222"], links == ["33333"], none == [] else { print("own library script:", boxes ?? [], links ?? [], none ?? ["nil"]); return false }
        w.load(URLRequest(url: url(1)))
        for _ in 0..<40 { try? await Task.sleep(for: .seconds(0.5)); if !w.isLoading, page(at: w.url) == .signIn { return true } }
        return false
    }
}
