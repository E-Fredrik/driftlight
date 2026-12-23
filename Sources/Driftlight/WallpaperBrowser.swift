import SwiftUI
import WebKit

// MARK: - Filters, named the way the Workshop names them

enum TagGroup: String, CaseIterable, Identifiable {
    case type = "Type", genre = "Genre", age = "Age rating", resolution = "Resolution"
    var id: String { rawValue }
    /// Steam's own list (read from its Workshop page on 2026-12-23), in its order.
    var tags: [String] {
        switch self {
        case .type: Self.playable
        case .age: ["Everyone", "Questionable", "Mature"]
        case .resolution: ["Standard Definition", "1280 x 720", "1366 x 768", "1920 x 1080", "2560 x 1440", "3840 x 2160", "Ultrawide Standard Definition", "Ultrawide 2560 x 1080",
                           "Ultrawide 3440 x 1440", "Dual Standard Definition", "Dual 3840 x 1080", "Dual 5120 x 1440", "Dual 7680 x 2160", "Triple Standard Definition", "Triple 4096 x 768",
                           "Triple 5760 x 1080", "Triple 7680 x 1440", "Triple 11520 x 2160", "Portrait Standard Definition", "Portrait 720 x 1280", "Portrait 1080 x 1920",
                           "Portrait 1440 x 2560", "Portrait 2160 x 3840", "Other resolution", "Dynamic resolution"]
        case .genre: ["Abstract", "Animal", "Anime", "Cartoon", "CGI", "Cyberpunk", "Fantasy", "Game", "Girls", "Guys", "Landscape", "Medieval", "Memes", "MMD", "Music", "Nature",
                      "Pixel art", "Relaxing", "Retro", "Sci-Fi", "Sports", "Technology", "Television", "Vehicle", "Unspecified"]
        }
    }
    static let playable = ["Video", "Web"], windowsOnly = ["Scene", "Application"]
    static let showOnly = ["Approved", "Audio responsive", "3D", "Customizable", "Puppet Warp", "HDR", "Media Integration", "User Shortcut", "Video Texture"]

    private var missing: String? { switch self { case .type: nil; case .age: "Everyone"; case .resolution: "Other resolution"; case .genre: "Unspecified" } }
    /// Every wallpaper gets one tag of each group, so a filter never has to wonder about a missing one.
    static func complete(_ tags: [String]) -> [String] {
        tags + allCases.compactMap { g in tags.contains(where: g.tags.contains) ? nil : g.missing }
    }
    static func resolution(_ s: CGSize) -> String {
        let name = "\(Int(s.width)) x \(Int(s.height))", all = resolution.tags
        return all.first { $0 == name || $0.hasSuffix(" " + name) } ?? "Other resolution"
    }
}

/// What is unticked, and what must be there. Stored as text: "off,off|only".
struct WallFilter: Equatable, RawRepresentable {
    var off: Set<String> = ["Questionable", "Mature"], only: Set<String> = []
    init() {}
    init(off: Set<String>, only: Set<String>) { self.off = off; self.only = only }
    init?(rawValue: String) {
        let halves = rawValue.components(separatedBy: "|")
        guard halves.count == 2 else { return nil }
        off = Set(halves[0].components(separatedBy: ",")).intersection(TagGroup.allCases.flatMap(\.tags))
        only = Set(halves[1].components(separatedBy: ",")).intersection(TagGroup.showOnly)
    }
    var rawValue: String { off.sorted().joined(separator: ",") + "|" + only.sorted().joined(separator: ",") }

    func ticked(_ g: TagGroup) -> [String] { g.tags.filter { !off.contains($0) } }
    /// A group with no tick at all leaves nothing to show.
    var nothing: Bool { TagGroup.allCases.contains { ticked($0).isEmpty } }
    /// Steam joins required tags with "and", so several ticks in a group are asked for by leaving the others out.
    var asked: [URLQueryItem] {
        var out = only.sorted().map { URLQueryItem(name: "requiredtags[]", value: $0) }
        for g in TagGroup.allCases {
            let on = ticked(g)
            if on.count == 1 { out.append(.init(name: "requiredtags[]", value: on[0])) }
            else { out += g.tags.filter(off.contains).map { .init(name: "excludedtags[]", value: $0) } }
        }
        return out + (ticked(.type).count == 1 ? [] : TagGroup.windowsOnly.map { .init(name: "excludedtags[]", value: $0) })
    }
    func matches(_ tags: [String]) -> Bool {
        only.isSubset(of: tags) && TagGroup.allCases.allSatisfy { g in tags.contains { g.tags.contains($0) && !off.contains($0) } }
    }
}

// MARK: - The browser: tabs and search on top, filters left, wallpapers in the middle, details right

struct WallpaperBrowser: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject private var shop = Workshop.shared
    @ObservedObject private var mine = SteamLibrary.shared
    enum Tab: String, CaseIterable {
        case installed = "mine", workshop, steam
        var title: String { switch self { case .installed: "Installed"; case .workshop: "Workshop"; case .steam: "My Steam library" } }
        var icon: String { switch self { case .installed: "square.grid.2x2.fill"; case .workshop: "globe"; case .steam: "person.crop.square" } }
    }
    enum Order: String, CaseIterable { case name = "Name", date = "Last updated", size = "File size" }

    @AppStorage("wallpaperTab") private var tab = Tab.installed
    @AppStorage("wallpaperFilter") private var filter = WallFilter()
    @AppStorage("wallpaperFilterShown") private var filterShown = true
    @AppStorage("wallpaperOrder") private var order = Order.name
    @AppStorage("wallpaperFolded") private var folded = "Resolution"
    @State private var text = ""
    @State private var picked: WorkshopItem?
    @State private var name = ""

    static let back = Color(red: 0.105, green: 0.115, blue: 0.14), panel = Color(red: 0.14, green: 0.152, blue: 0.182), blue = Color(red: 0.16, green: 0.52, blue: 0.93)

    var body: some View {
        GeometryReader { g in
            let both = g.size.width > 800  // room for filters and details at once
            VStack(spacing: 0) {
                top
                HStack(spacing: 0) {
                    if filterShown, both || picked == nil { filters.frame(width: 186).background(Self.panel) }
                    middle.frame(maxWidth: .infinity, maxHeight: .infinity)
                    if let it = picked { details(it).frame(width: 236).background(Self.panel) }
                }
                foot.padding(.horizontal, 20).padding(.vertical, 10).frame(maxWidth: .infinity).background(Self.panel)
            }
        }
        .background(Self.back)
        .foregroundStyle(.white)
        .tint(Self.blue)
        .environment(\.colorScheme, .dark)
        .onAppear {
            shop.onAdded = { [weak model] in model?.reload() }
            shop.checkSignIn(); if name.isEmpty { name = shop.user }
            text = shop.query.text; shop.query.filter = filter
            opened()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in shop.checkSignIn() }
        .onChange(of: tab) { _, _ in picked = nil; opened() }
        .onChange(of: filter) { _, f in shop.query.filter = f; if tab == .workshop { shop.searchSoon() } }
        .onChange(of: text) { _, t in shop.query.text = t.trimmingCharacters(in: .whitespaces); if tab == .workshop { shop.searchSoon() } }
        .onChange(of: shop.query.sort) { _, _ in shop.search() }
        .onChange(of: shop.query.days) { _, _ in shop.search() }
    }

    private func opened() {
        if tab == .workshop { shop.searchIfNew() }
        if tab == .steam, mine.state == .idle { mine.refresh() }
    }

    // MARK: top

    private var top: some View {
        VStack(spacing: 10) {
            HStack(spacing: 4) {
                ForEach(Tab.allCases, id: \.self) { t in
                    Button { tab = t } label: {
                        Label(t.title, systemImage: t.icon).font(.system(size: 13, weight: .semibold)).lineLimit(1).fixedSize()
                            .padding(.horizontal, 12).frame(height: 30)
                            .background(tab == t ? Self.blue : .clear, in: .rect(cornerRadius: 5)).contentShape(.rect)
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(tab == t ? .isSelected : [])
                }
                Spacer(minLength: 8)
                Text("Live wallpaper").font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).accessibilityHidden(true)
                Toggle("Live wallpaper", isOn: model.flag("wallpaper")).labelsHidden().controlSize(.small).help("Off shows your normal desktop picture")
            }
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search", text: $text).textFieldStyle(.plain).onSubmit { if tab == .workshop { shop.search() } }
                    if !text.isEmpty { Button { text = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Clear the search") }
                }
                .font(.system(size: 13)).padding(.horizontal, 9).frame(height: 28).background(.white.opacity(0.08), in: .rect(cornerRadius: 5))
                Button { if !filterShown || picked == nil { filterShown.toggle() }; picked = nil } label: {
                    Label("Filter results", systemImage: "line.3.horizontal.decrease").font(.system(size: 12, weight: .medium)).lineLimit(1).fixedSize()
                        .padding(.horizontal, 10).frame(height: 28).background(filterShown ? Self.blue : .white.opacity(0.08), in: .rect(cornerRadius: 5)).contentShape(.rect)
                }
                .buttonStyle(.plain)
                if tab == .workshop {
                    Picker("Order", selection: $shop.query.sort) { ForEach(Workshop.Sort.allCases, id: \.self) { Text($0.title).tag($0) } }.labelsHidden().fixedSize()
                    if shop.query.sort == .trend { Picker("Period", selection: $shop.query.days) { ForEach(Workshop.periods, id: \.days) { Text($0.title).tag($0.days) } }.labelsHidden().fixedSize() }
                } else {
                    Picker("Order", selection: $order) { ForEach(Order.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.labelsHidden().fixedSize()
                }
            }
        }
        .padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 12)
    }

    // MARK: filters

    private var filters: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                Button { filter = WallFilter() } label: {
                    Label("Reset filters", systemImage: "arrow.counterclockwise").font(.system(size: 12, weight: .medium)).frame(maxWidth: .infinity).frame(height: 26)
                        .background(.white.opacity(filter == WallFilter() ? 0.05 : 0.14), in: .rect(cornerRadius: 5)).contentShape(.rect)
                }
                .buttonStyle(.plain).disabled(filter == WallFilter())
                section("Show only", all: nil) { ForEach(TagGroup.showOnly, id: \.self) { t in box(t, $filter.only, inverted: false) } }
                ForEach(TagGroup.allCases) { g in
                    section(g.rawValue, all: g) {
                        ForEach(g.tags, id: \.self) { t in box(t, $filter.off, inverted: true) }
                        if g == .type { ForEach(TagGroup.windowsOnly, id: \.self) { t in row(t, on: false).opacity(0.4).help("Needs Windows, so it cannot play on a Mac") } }
                    }
                }
            }
            .padding(12)
        }
    }

    private func section(_ title: String, all g: TagGroup?, @ViewBuilder _ rows: () -> some View) -> some View {
        let names = folded.components(separatedBy: ","), open = !names.contains(title)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Button { folded = (open ? names + [title] : names.filter { $0 != title }).filter { !$0.isEmpty }.joined(separator: ",") } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).rotationEffect(.degrees(open ? 90 : 0)).frame(width: 10)
                        Text(title).font(.system(size: 12, weight: .bold))
                        Spacer(minLength: 0)
                    }
                    .frame(height: 28).contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityLabel(title).accessibilityValue(open ? "open" : "closed")
                if let g, open, g != .type {
                    Button("All") { filter.off.subtract(g.tags) }.help("Tick all")
                    Button("None") { filter.off.formUnion(g.tags) }.help("Untick all, then pick the ones you want")
                }
            }
            .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(.secondary)
            if open { rows() }
        }
    }

    private func box(_ tag: String, _ set: Binding<Set<String>>, inverted: Bool) -> some View {
        let on = set.wrappedValue.contains(tag) != inverted
        return Button { if set.wrappedValue.contains(tag) { set.wrappedValue.remove(tag) } else { set.wrappedValue.insert(tag) } } label: { row(tag, on: on) }
            .buttonStyle(.plain).accessibilityLabel(tag).accessibilityValue(on ? "on" : "off").accessibilityAddTraits(.isToggle)
    }
    private func row(_ tag: String, on: Bool) -> some View {
        HStack(spacing: 7) {
            Image(systemName: on ? "checkmark.square.fill" : "square").font(.system(size: 13)).foregroundStyle(on ? Self.blue : Color.white.opacity(0.5))
            Text(tag).font(.system(size: 12)).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
        }
        .padding(.leading, 4).frame(height: 22).contentShape(.rect)
    }

    // MARK: wallpapers

    /// The tabs that live on this Mac are filtered and sorted here; Steam does it for the Workshop.
    private var shown: [WorkshopItem] {
        if tab == .workshop { return shop.items }
        let words = text.trimmingCharacters(in: .whitespaces)
        let found = (tab == .installed ? model.shelf : mine.items).filter { filter.matches($0.tags) && (words.isEmpty || $0.title.localizedCaseInsensitiveContains(words)) }
        switch order {
        case .name: return found.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .date: return found.sorted { ($0.updated ?? .distantPast) > ($1.updated ?? .distantPast) }
        case .size: return found.sorted { $0.bytes > $1.bytes }
        }
    }

    @ViewBuilder private var middle: some View {
        if tab == .steam, mine.state != .ready { steamDoor }
        else {
            let list = shown
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 128, maximum: 190), spacing: 8)], spacing: 8) {
                    ForEach(list) { it in tile(it).onAppear { if tab == .workshop, it.id == shop.items.last?.id, shop.more, shop.listing == .ready { shop.next() } } }
                }
                .padding(12)
                if tab == .workshop {
                    switch shop.listing {
                    case .loading: ProgressView().controlSize(.small).padding(20)
                    case .failed(let why): VStack(spacing: 8) { Text(why).foregroundStyle(.secondary); Button("Try again") { shop.next() } }.padding(20)
                    case .ready: if list.isEmpty { empty }
                    }
                } else if list.isEmpty { empty }
            }
        }
    }

    private var empty: some View {
        VStack(spacing: 10) {
            if tab == .installed, model.items.isEmpty { Text("No wallpapers yet. Add some from the Workshop.") }
            else if filter.nothing { Text("A filter group has nothing ticked, so nothing can match.") }
            else { Text("No wallpaper matches this search and these filters.") }
            if filter != WallFilter() { Button("Reset filters") { filter = WallFilter() } }
        }
        .foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.top, 50).padding(.horizontal, 20)
    }

    @ViewBuilder private func picture(_ it: WorkshopItem) -> some View {
        if let i = item(it.id), let s = model.stills[i.dir.path] { Image(nsImage: s).resizable().scaledToFill() }
        else { AsyncImage(url: it.preview) { $0.resizable().scaledToFill() } placeholder: { Color.clear } }
    }
    private func item(_ id: String) -> Item? { model.items.first { $0.dir.lastPathComponent == id } }
    private func isOn(_ id: String) -> Bool { model.app.current?.dir.lastPathComponent == id }
    private func use(_ id: String) { if let i = item(id) { model.act { model.app.select(i); model.app.set("wallpaper", true) } } }

    private func tile(_ it: WorkshopItem) -> some View {
        let chosen = picked?.id == it.id, on = isOn(it.id)
        return Button { picked = it; if tab == .installed { use(it.id) } } label: {
            Color.white.opacity(0.06).aspectRatio(1, contentMode: .fit)
                .overlay { picture(it) }
                .overlay(alignment: .bottom) {
                    Text(it.title).font(.system(size: 11, weight: .medium)).lineLimit(2).multilineTextAlignment(.center)
                        .padding(.horizontal, 6).padding(.vertical, 5).frame(maxWidth: .infinity).background(.black.opacity(0.62))
                }
                .clipShape(.rect(cornerRadius: 3))
                .overlay { RoundedRectangle(cornerRadius: 3).strokeBorder(chosen || on ? Self.blue : .white.opacity(0.08), lineWidth: chosen || on ? 3 : 1) }
                .contentShape(.rect)
        }
        .buttonStyle(.plain).help(it.title).accessibilityLabel(it.title).accessibilityAddTraits(on ? .isSelected : [])
        .overlay(alignment: .topTrailing) { if tab != .installed { badge(it).padding(5) } }
        .contextMenu {
            if item(it.id) != nil { Button("Use this wallpaper") { use(it.id) }; Button("Move to Trash") { bin(it.id) } }
            if tab != .installed || it.isSteam { Button("Open on Steam") { it.openOnSteam() } }
        }
    }
    private func bin(_ id: String) { if let i = item(id) { model.act { model.app.trash(i); model.reload() }; if tab == .installed { picked = nil } } }

    private var ready: Bool { Workshop.steamcmd != nil && shop.signedIn }

    @ViewBuilder private func badge(_ it: WorkshopItem) -> some View {
        if Workshop.has(it.id) { mark("checkmark", "In your wallpapers") }
        else {
            switch shop.transfers[it.id] {
            case .waiting: Button { shop.cancel(it.id) } label: { mark("clock", "Waiting. Click to cancel") }.buttonStyle(.plain)
            case .running: Button { shop.cancel(it.id) } label: { ProgressView().controlSize(.mini).frame(width: 24, height: 24).background(.black.opacity(0.7), in: .circle) }.buttonStyle(.plain).help("Downloading. Click to cancel")
            case .failed: mark("exclamationmark", "The download failed. Click the wallpaper to see why")
            case nil: if ready { Button { shop.add(it) } label: { mark("plus", "Add to my wallpapers") }.buttonStyle(.plain) }
            }
        }
    }
    private func mark(_ icon: String, _ what: String) -> some View {
        Image(systemName: icon).font(.system(size: 11, weight: .bold)).frame(width: 24, height: 24).background(.black.opacity(0.7), in: .circle).contentShape(.circle).help(what).accessibilityLabel(what)
    }

    // MARK: details

    private func details(_ it: WorkshopItem) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Color.white.opacity(0.06).aspectRatio(1, contentMode: .fit).overlay { picture(it) }.clipShape(.rect(cornerRadius: 4))
                    .overlay(alignment: .topTrailing) {
                        Button { picked = nil } label: { mark("xmark", "Close the details") }.buttonStyle(.plain).padding(6)
                    }
                Text(it.title).font(.system(size: 14, weight: .bold)).lineLimit(3).textSelection(.enabled)
                if it.stars > 0 {
                    HStack(spacing: 2) {
                        ForEach(1...5, id: \.self) { Image(systemName: $0 <= it.stars ? "star.fill" : "star").foregroundStyle(Self.blue) }
                        Text("\(it.votes.formatted()) ratings").foregroundStyle(.secondary).padding(.leading, 4)
                    }
                    .font(.system(size: 11)).accessibilityElement(children: .ignore).accessibilityLabel("\(it.stars) of 5 stars, \(it.votes) ratings")
                }
                action(it)
                VStack(spacing: 5) {
                    fact("Type", it.tag(in: .type)); fact("Genre", it.tag(in: .genre)); fact("Resolution", it.tag(in: .resolution)); fact("Age rating", it.tag(in: .age))
                    if it.bytes > 0 { fact("Size", ByteCountFormatter.string(fromByteCount: Int64(it.bytes), countStyle: .file)) }
                    if it.subscribers > 0 { fact("Subscribers", it.subscribers.formatted()) }
                    if let d = it.updated { fact(tab == .installed ? "Added" : "Updated", d.formatted(date: .abbreviated, time: .omitted)) }
                }
                let extra = it.tags.filter(TagGroup.showOnly.contains)
                if !extra.isEmpty { Text(extra.joined(separator: ", ")).font(.system(size: 11)).foregroundStyle(.secondary) }
                if it.isSteam { Button("Open on Steam") { it.openOnSteam() }.controlSize(.small) }
                if tab == .installed { Button("Move to Trash") { bin(it.id) }.controlSize(.small) }
                if !it.about.isEmpty { Text(it.about).font(.system(size: 11)).foregroundStyle(.secondary).textSelection(.enabled) }
            }
            .padding(12)
        }
    }
    private func fact(_ name: String, _ value: String?) -> some View {
        HStack(alignment: .firstTextBaseline) { Text(name).foregroundStyle(.secondary); Spacer(minLength: 6); Text(value ?? "").multilineTextAlignment(.trailing) }.font(.system(size: 11)).accessibilityElement(children: .combine)
    }

    @ViewBuilder private func action(_ it: WorkshopItem) -> some View {
        if item(it.id) != nil {
            if isOn(it.id), model.app.isOn("wallpaper") { Label("On your desktop", systemImage: "checkmark").font(.system(size: 12, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 30) }
            else { wide("Use this wallpaper") { use(it.id) } }
        } else {
            switch shop.transfers[it.id] {
            case .waiting: wide("Waiting. Click to cancel", quiet: true) { shop.cancel(it.id) }
            case .running: wide("Downloading. Click to cancel", quiet: true) { shop.cancel(it.id) }
            case .failed(let why):
                Text(why).font(.system(size: 11)).foregroundStyle(.red)
                if ready { wide("Try again") { shop.add(it) } }
            case nil:
                if ready { wide("Add to my wallpapers") { shop.add(it) } }
                else { Text("Sign in for downloads below to add it.").font(.system(size: 11)).foregroundStyle(.secondary) }
            }
        }
    }
    private func wide(_ title: String, quiet: Bool = false, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Text(title).font(.system(size: 12, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 30).background(quiet ? .white.opacity(0.12) : Self.blue, in: .rect(cornerRadius: 5)).contentShape(.rect) }.buttonStyle(.plain)
    }

    // MARK: Steam's sign-in page, and the bar at the foot

    private var steamDoor: some View {
        VStack(spacing: 0) {
            switch mine.state {
            case .idle, .loading, .ready:
                Spacer(); ProgressView().controlSize(.small); Text("Reading your Steam library").foregroundStyle(.secondary).padding(.top, 8); Spacer()
            case .failed(let why):
                Spacer(); Text(why).foregroundStyle(.secondary).multilineTextAlignment(.center); Button("Try again") { mine.refresh() }.padding(.top, 8); Spacer()
            case .signedOut:
                Text("Sign in on Steam's own page to see your wallpapers. This is separate from the sign-in for downloads below. Page: \(mine.address)")
                    .font(.system(size: 12)).foregroundStyle(.secondary).padding(.horizontal, 16).padding(.vertical, 10)
                if let w = mine.web { WebBox(web: w) }
            }
        }
        .frame(maxWidth: .infinity)
    }
    private struct WebBox: NSViewRepresentable {
        let web: WKWebView
        func makeNSView(context: Context) -> WKWebView { web }
        func updateNSView(_ v: WKWebView, context: Context) {}
    }

    private var count: String {
        switch tab {
        case .workshop: return shop.total > 0 ? "\(shop.total.formatted()) wallpaper\(shop.total == 1 ? "" : "s")" : ""
        case .installed: return "\(shown.count) of \(model.shelf.count) wallpapers"
        case .steam: return mine.state == .ready ? "\(shown.count) of \(mine.items.count)" + (mine.unplayable > 0 ? ", \(mine.unplayable) more need Windows or are gone" : "") : ""
        }
    }

    private var foot: some View {
        HStack(spacing: 10) {
            Text(count).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 0)
            if tab == .installed {
                Button("Import folder…") { model.act { model.app.importWE(); model.reload() } }.help("Copy wallpapers from a Wallpaper Engine folder")
                Button("Open library folder") { model.app.openLib() }
                Button("Refresh") { model.reload() }
            } else {
                if tab == .steam, mine.state == .ready { Button("Refresh") { mine.refresh() }; Button("Sign out of library") { mine.signOut() } }
                account
            }
        }
        .controlSize(.small)
    }

    @ViewBuilder private var account: some View {
        if Workshop.steamcmd == nil {
            Text("Downloads need steamcmd. In Terminal:").font(.system(size: 11)).foregroundStyle(.secondary)
            Text("brew install --cask steamcmd").font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
        } else if !shop.signedIn {
            TextField("Steam account name", text: $name).textFieldStyle(.roundedBorder).frame(width: 150).onSubmit { shop.signIn(name) }
            Button("Sign in for downloads…") { shop.signIn(name) }.disabled(!Workshop.isName(name)).help("Terminal asks for the password. The account must own Wallpaper Engine.")
        } else {
            Menu("Downloads as \(shop.user)") { Button("Sign in again…") { shop.signIn(shop.user) }; Button("Use another account") { shop.forgetUser(); name = "" } }.fixedSize()
        }
    }
}

extension WorkshopItem {
    /// Workshop wallpapers sit in the library under their Steam number.
    var isSteam: Bool { id.count >= 5 && id.allSatisfy(\.isNumber) }
    func openOnSteam() { if isSteam { NSWorkspace.shared.open(URL(string: "https://steamcommunity.com/sharedfiles/filedetails/?id=\(id)")!) } }
}
