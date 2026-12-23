import SwiftUI

/// What fills the disk behind the name "System Data", and a way to clear it piece by piece.
public struct StoragePage: View {
    @ObservedObject private var c = StorageCenter.shared
    @State private var asking: [StorageItem]?
    @State private var open: Set<String> = []
    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            summary.padding(.horizontal, 28).padding(.vertical, 10)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let m = c.message { Text(m).font(.system(size: 12)).foregroundStyle(.secondary).textSelection(.enabled) }
                    if !c.fullAccess { access }
                    if c.items.isEmpty && c.phase == nil {
                        Text("Scan to see what is inside System Data. Scanning only reads, and nothing is deleted until you confirm it.").foregroundStyle(.secondary)
                    }
                    ForEach(groups, id: \.0) { g in group(g.0, g.1) }
                    if c.hiddenCount > 0 { Button("Show \(c.hiddenCount) hidden") { c.showAll() }.buttonStyle(.link) }
                    options
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 28).padding(.vertical, 14)
            }
            if !c.visible.isEmpty { Divider(); footer.padding(.horizontal, 28).padding(.vertical, 14) }
        }
        .alert("Delete \(asking?.count ?? 0) item\(asking?.count == 1 ? "" : "s")?", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), presenting: asking) { items in
            Button("Delete", role: .destructive) { Task { await c.delete(items) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text(Self.warning($0, trash: c.goesToTrash)) }
    }

    /// Says plainly what cannot be taken back.
    nonisolated static func warning(_ items: [StorageItem], trash: (StorageItem) -> Bool) -> String {
        func names(_ i: [StorageItem]) -> String { i.prefix(6).map(\.name).joined(separator: ", ") + (i.count > 6 ? " and \(i.count - 6) more" : "") }
        let kept = items.filter(trash), gone = items.filter { !trash($0) }, safe = gone.filter { $0.safety == .safe }, final = gone.filter { $0.safety != .safe }
        return [final.isEmpty ? nil : "Gone for good, this cannot be undone: \(names(final)).",
                safe.isEmpty ? nil : "Deleted now, comes back by itself: \(names(safe)) (\(StorageCenter.sum(safe).byteString)).",
                kept.isEmpty ? nil : "Moved to the Trash: \(names(kept)) (\(StorageCenter.sum(kept).byteString))."].compactMap { $0 }.joined(separator: "\n\n")
    }

    private var groups: [(StorageCategory, [StorageItem])] {
        Dictionary(grouping: c.visible, by: \.category).map { ($0.key, $0.value.sorted { ($0.sizeBytes ?? 0) > ($1.sizeBytes ?? 0) }) }.sorted { StorageCenter.sum($0.1) > StorageCenter.sum($1.1) }
    }

    private var summary: some View {
        HStack(alignment: .center, spacing: 26) {
            figure("System Data", c.items.isEmpty ? "-" : StorageCenter.sum(c.visible).byteString, c.history.change.map { ($0 >= 0 ? "+" : "-") + abs($0).byteString + " since the last scan" })
            figure("Safe to clear", c.items.isEmpty ? "-" : StorageCenter.sum(c.visible.filter { $0.safety == .safe }).byteString, nil)
            figure("Free", c.free.byteString, c.purgeable > 0 ? c.purgeable.byteString + " more if needed" : nil)
            if c.history.scans.count > 2 { trend.frame(width: 90, height: 30).accessibilityHidden(true) }
            Spacer(minLength: 0)
            if let p = c.phase { ProgressView().controlSize(.small); Text(p).font(.system(size: 11)).foregroundStyle(.secondary).frame(maxWidth: 130, alignment: .leading) }
            else { Button(c.items.isEmpty ? "Scan" : "Scan again") { Task { await c.scan() } } }
        }
    }
    private func figure(_ title: String, _ value: String, _ note: String?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.system(size: 11)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 19, weight: .bold, design: .rounded)).monospacedDigit()
            Text(note ?? " ").font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
        }.fixedSize()
    }
    private var trend: some View {
        GeometryReader { g in
            let v = c.history.scans.suffix(20).map { Double($0.total) }, low = v.min() ?? 0, span = max((v.max() ?? 1) - low, 1)
            Path { p in for (i, y) in v.enumerated() { let q = CGPoint(x: g.size.width * Double(i) / Double(max(v.count - 1, 1)), y: g.size.height * (1 - (y - low) / span)); i == 0 ? p.move(to: q) : p.addLine(to: q) } }
                .stroke(.tint, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
    }

    private var access: some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text("Some folders are hidden from this scan").font(.system(size: 13, weight: .semibold))
                Text("Turn on Driftlight under Full Disk Access to see Mail, Safari and other apps' data. macOS then asks to reopen Driftlight.").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Open settings…") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!) }
        }
    }

    private func group(_ g: StorageCategory, _ items: [StorageItem]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack { Text(g.title).font(.headline); Spacer(); Text(StorageCenter.sum(items).byteString).monospacedDigit().foregroundStyle(.secondary) }.padding(.bottom, 3)
            ForEach(items) { row($0) }
        }
    }

    private func row(_ i: StorageItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 9) {
                Toggle(i.name, isOn: Binding(get: { c.chosen.contains(i.id) }, set: { if $0 { c.chosen.insert(i.id) } else { c.chosen.remove(i.id) } })).toggleStyle(.checkbox).labelsHidden().disabled(i.action.isManual)
                Button { if open.contains(i.id) { open.remove(i.id) } else { open.insert(i.id) } } label: {
                    HStack(spacing: 9) {
                        Text(i.name).lineLimit(1).truncationMode(.middle)
                        if c.history.cameBack(i.id) { Text("came back").font(.system(size: 10)).foregroundStyle(.secondary) }
                        Spacer(minLength: 8)
                        if let d = c.history.change(of: i.id), abs(d) > 100_000_000 { Text((d > 0 ? "+" : "-") + abs(d).byteString).font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary) }
                        Text(i.safety.label).font(.system(size: 11, weight: .medium)).foregroundStyle(i.safety == .safe ? .green : i.safety == .review ? .orange : .secondary).frame(width: 52, alignment: .trailing)
                        Text(i.sizeBytes?.byteString ?? "unknown").monospacedDigit().frame(width: 74, alignment: .trailing)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityHint("Shows details")
                if c.busy.contains(i.id) { ProgressView().controlSize(.mini) }
            }
            if open.contains(i.id) { details(i).padding(.leading, 27).padding(.bottom, 6) }
        }.padding(.vertical, 3).font(.system(size: 13))
    }

    private func details(_ i: StorageItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(i.detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let m = i.action.manualInstructions { Text(m).font(.system(size: 11, design: .monospaced)).textSelection(.enabled) }
            else { Text(Self.plain(i.action, trash: c.goesToTrash(i))).font(.system(size: 11)).foregroundStyle(.secondary).textSelection(.enabled) }
            if let u = i.revealURL { Largest(url: u) }
            HStack {
                if let u = i.revealURL { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([u]) } }
                Button("Hide from scans") { c.hide(i) }
                if !i.action.isManual { Button("Delete…") { asking = [i] } }
            }.controlSize(.small)
        }.font(.system(size: 12))
    }

    /// What pressing Delete really does.
    static func plain(_ a: ReclaimAction, trash: Bool) -> String {
        switch a {
        case .removePaths(let u): (trash ? "Moves to the Trash: " : "Deletes: ") + u.map(\.abbreviatedPath).joined(separator: ", ")
        case .emptyDirectories(let u): (trash ? "Moves the contents to the Trash: " : "Empties: ") + u.prefix(4).map(\.abbreviatedPath).joined(separator: ", ") + (u.count > 4 ? " and \(u.count - 4) more" : "")
        case .pruneOlderThan(let u, let n): "Deletes files older than \(n) days in \(u.abbreviatedPath)"
        case .command(let e, let v): "Runs: " + ([e] + v).joined(separator: " ")
        case .privilegedScript(let s): "Runs as administrator, asks for your password: " + s
        case .shutdownSimulators: "Shuts every simulator down"
        case .steps(let s): s.map { plain($0, trash: trash) }.joined(separator: ". Then: ")
        case .manual(let m): m
        }
    }

    private var footer: some View {
        HStack {
            Button("Tick everything safe") { c.chooseSafe() }
            if !c.chosen.isEmpty { Button("Untick all") { c.chosen = [] } }
            Spacer()
            if c.freed > 0 { Text("Cleared \(c.freed.byteString)").foregroundStyle(.secondary) }
            Button("Delete \(c.chosenItems.count) selected (\(StorageCenter.sum(c.chosenItems).byteString))…") { asking = c.chosenItems }.disabled(c.chosenItems.isEmpty || c.phase != nil || !c.busy.isEmpty)
        }
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            option("Clean safe items once a week", "Only things that come back by themselves and need no password. Never the Trash or snapshots", $c.weeklyClean)
            option("Tell me when System Data grows", "One notification a week at most, when it grew by more than 1 GB", $c.weeklyAlert)
            option("Send safe items to the Trash too", "Slower to free space, but can be undone", $c.safeToTrash)
            option("Shut down iOS simulators first when the Mac turns off", "A running simulator can hold up the shutdown for half a minute", $c.stopsSimulators)
        }
    }
    private func option(_ t: String, _ note: String, _ on: Binding<Bool>) -> some View {
        Toggle(isOn: on) { VStack(alignment: .leading, spacing: 1) { Text(t); Text(note).font(.system(size: 11)).foregroundStyle(.secondary) }.frame(maxWidth: .infinity, alignment: .leading) }.toggleStyle(.switch)
    }
}

/// The five biggest things inside a folder, measured when the row is opened.
private struct Largest: View {
    let url: URL
    @State private var found: [(url: URL, bytes: Int64)]?
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let found { ForEach(found, id: \.url) { f in HStack { Text(f.url.lastPathComponent).lineLimit(1).truncationMode(.middle); Spacer(); Text(f.bytes.byteString).monospacedDigit() }.font(.system(size: 11)).foregroundStyle(.secondary) } }
            else { ProgressView().controlSize(.mini) }
        }.task { found = await DiskSize.largestChildren(of: url) }
    }
}
