import AppKit
import SwiftUI

// The one sidebar of the settings window. Driftlight's own pages live in Driftlight, the tools' pages in Driftlight Tools (another
// process, so a fault in one leaves the other running). Both draw this same sidebar, and picking a page of the other one hands the
// window over at the same place: it looks and works like a single window. ../Toolbox/build.sh copies this file into the tools.

struct SidePage: Codable, Equatable, Identifiable { var id: String, title: String, icon: String, keywords: [String] = [] }
struct SideSection: Codable, Equatable, Identifiable { var title: String, pages: [SidePage]; var id: String { title } }

enum SideList {
    static let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Driftlight")
    static let picture = folder.appendingPathComponent("sidebar.jpg")  // a slice of the wallpaper, written by Driftlight
    enum Owner: String { case driftlight = "pages-driftlight.json", tools = "pages-tools.json" }
    static func load(_ o: Owner) -> [SideSection] { (try? JSONDecoder().decode([SideSection].self, from: Data(contentsOf: folder.appendingPathComponent(o.rawValue)))) ?? [] }
    static func save(_ s: [SideSection], _ o: Owner) { try? JSONEncoder().encode(s).write(to: folder.appendingPathComponent(o.rawValue), options: .atomic) }

    /// Pages whose name or contents match, best first by keeping the order they are listed in.
    static func filter(_ all: [SideSection], _ text: String) -> [SideSection] {
        let words = text.split(separator: " ").map(String.init)
        guard !words.isEmpty else { return all }
        return all.compactMap { s in
            let hits = s.pages.filter { p in words.allSatisfy { w in ([p.title, s.title] + p.keywords).contains { $0.localizedStandardContains(w) } } }
            return hits.isEmpty ? nil : SideSection(title: s.title, pages: hits)
        }
    }
}

/// "what|page|x,y,w,h", the whole language the two halves of the window speak.
struct Handoff: Equatable {
    var what: String, page = "", frame: CGRect?
    var text: String { "\(what)|\(page)|" + (frame.map { "\($0.minX),\($0.minY),\($0.width),\($0.height)" } ?? "") }
    init(_ what: String, _ page: String = "", _ frame: CGRect? = nil) { self.what = what; self.page = page; self.frame = frame }
    /// Any app may post one, so a frame that no window could have is dropped.
    init?(message s: Any?) {
        guard let p = (s as? String)?.split(separator: "|", omittingEmptySubsequences: false).map(String.init), p.count == 3, !p[0].isEmpty else { return nil }
        what = p[0]; page = p[1]
        let n = p[2].split(separator: ",").compactMap { Double($0) }
        if n.count == 4, n.allSatisfy({ $0.isFinite && abs($0) < 40_000 }), n[2] > 0, n[3] > 0 { frame = CGRect(x: n[0], y: n[1], width: n[2], height: n[3]) }
    }
    static let toDriftlight = Notification.Name("dev.driftlight.settings"), toTools = Notification.Name("dev.driftlight.tools")
    func send(_ to: Notification.Name) { DistributedNotificationCenter.default().postNotificationName(to, object: text, userInfo: nil, deliverImmediately: true) }
}

/// The window both halves use: the same size, chrome and place.
enum UnifiedWindow {
    static let least = NSSize(width: 800, height: 540), usual = NSSize(width: 920, height: 640), side: CGFloat = 232
    static func dress(_ w: NSWindow) {
        w.styleMask = [.titled, .closable, .resizable, .fullSizeContentView]
        w.title = "Driftlight"; w.titleVisibility = .hidden; w.titlebarAppearsTransparent = true; w.toolbar = nil
        w.contentMinSize = least; w.minSize = w.frameRect(forContentRect: NSRect(origin: .zero, size: least)).size
        w.animationBehavior = .none  // one half replaces the other without a sign of it
    }
}

struct UnifiedSidebar: View {
    let sections: [SideSection], selected: String, picture: NSImage?, shortcut: String?
    let pick: (String) -> Void, hide: () -> Void
    @State private var search = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .semibold))
                TextField("", text: $search, prompt: Text("Search").foregroundStyle(.white.opacity(0.65))).textFieldStyle(.plain)
                    .onSubmit { if let p = shown.first?.pages.first { pick(p.id) } }.accessibilityLabel("Search settings")
                if !search.isEmpty { Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).accessibilityLabel("Clear search") }
            }
            .font(.system(size: 13)).padding(.horizontal, 10).frame(height: 28).background(.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 8)).padding(.horizontal, 12).padding(.top, 46).padding(.bottom, 8)
            ScrollViewReader { at in
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(shown) { s in
                            Text(s.title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.72)).padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 3).accessibilityAddTraits(.isHeader)
                            ForEach(s.pages) { row($0).id($0.id) }
                        }
                        if shown.isEmpty { Text("No setting has that name.").font(.system(size: 12)).foregroundStyle(.white.opacity(0.8)).padding(10) }
                    }.padding(.horizontal, 12).padding(.bottom, 10)
                }
                .onAppear { at.scrollTo(selected, anchor: .center) }
                .onChange(of: selected) { _, new in at.scrollTo(new) }
            }
            Button(action: hide) {
                HStack { Text("Hide window"); Spacer(); if let shortcut { Text(shortcut).opacity(0.8) } }
                    .font(.system(size: 13, weight: .medium)).padding(.horizontal, 12).padding(.vertical, 8).background(.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle())
            }.buttonStyle(.plain).padding(12)
        }
        .foregroundStyle(.white).frame(width: UnifiedWindow.side).frame(maxHeight: .infinity)
        .background {
            ZStack {
                Color(white: 0.13)
                if let picture { Color.clear.overlay { Image(nsImage: picture).resizable().scaledToFill() }.clipped() }
                LinearGradient(colors: [.black.opacity(0.66), .black.opacity(0.5), .black.opacity(0.74)], startPoint: .top, endPoint: .bottom)
            }
        }
        .clipped().environment(\.colorScheme, .dark)
    }

    private var shown: [SideSection] { SideList.filter(sections, search) }

    private func row(_ p: SidePage) -> some View {
        let on = p.id == selected
        return Button { pick(p.id) } label: {
            HStack(spacing: 9) {
                Image(systemName: p.icon).font(.system(size: 12, weight: .semibold)).frame(width: 18).opacity(on ? 1 : 0.8)
                Text(p.title).font(.system(size: 13, weight: on ? .bold : .medium, design: .rounded)).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
            }
            .foregroundStyle(.white.opacity(on ? 1 : 0.85)).padding(.horizontal, 10).frame(height: 27)
            .background(.white.opacity(on ? 0.22 : 0), in: RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle())
        }.buttonStyle(.plain).help(p.title).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The page's name above its settings, the same in both halves.
struct UnifiedTitle: View {
    let text: String
    var body: some View { Text(text).font(.system(size: 26, weight: .bold, design: .rounded)).padding(.horizontal, 28).padding(.top, 26).padding(.bottom, 6).frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader) }
}
