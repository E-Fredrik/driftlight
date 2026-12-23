import AppKit
import UserNotifications

func L(_ s: String, _ arguments: CVarArg...) -> String { arguments.isEmpty ? s : String(format: s, arguments: arguments) }

enum DiskScanner {
    static let probes: [any StorageProbe] = [
        SnapshotProbe(), SimulatorProbe(), RuntimeProbe(), XcodeProbe(), PackageProbe(), DeveloperToolProbe(), LogProbe(), TempProbe(), DockerProbe(),
        VirtualMachineProbe(), TrashProbe(), BackupProbe(), SharedProbe(), AndroidProbe(), AppCacheProbe(), AppDataProbe(), ProjectProbe(), SystemProbe()]

    /// This family's own folders: never listed, not by a scanner and not by the pass over large folders.
    static let own = ["Library/Application Support/Driftlight", "Library/Application Support/Halo", "Library/Application Support/dev.driftlight.tools",
                      "Library/Caches/dev.driftlight.app", "Library/Caches/dev.driftlight.tools"].map { URL.home($0) }

    /// `Safe` means it comes back by itself. The Trash and the snapshots do not, so those need a decision.
    /// Large folders the scanner does not know: yours to keep out of here (documents), or only to look at (macOS and installers put them there).
    static let personal = ["Documents", "Desktop", "Downloads"].map { URL.home($0).path + "/" }
    static func judged(_ items: [StorageItem]) -> [StorageItem] {
        items.filter { i in i.category != .other || !i.action.paths.contains { p in personal.contains { (p.path + "/").hasPrefix($0) } } }
            .map { i in
                guard i.category == .other, let p = i.action.paths.first?.path, !p.hasPrefix(URL.home.path + "/"), !p.hasPrefix("/Users/Shared/") else { return i }
                return StorageItem(id: i.id, category: i.category, name: i.name, detail: "Outside your home folder, so an installer or macOS put it there.", sizeBytes: i.sizeBytes, safety: .manual, action: .manual("Uninstall the app it belongs to."), revealURL: i.revealURL)
            }
            .filter { i in !i.action.paths.contains { p in own.contains { o in (o.path + "/").hasPrefix(p.path + "/") || (p.path + "/").hasPrefix(o.path + "/") } } }
            .map { i in var i = i; if i.safety == .safe, i.category == .trash || i.category == .snapshots { i.safety = .review }; return i }
    }

    static func known() async -> [StorageItem] {
        await withTaskGroup(of: [StorageItem].self) { g in
            for p in probes { g.addTask { await p.probe() } }
            return judged(await g.reduce(into: []) { $0 += $1 })
        }
    }
    static func large(besides known: [StorageItem]) async -> [StorageItem] { judged(await LargeFolderProbe(claimed: known.flatMap(\.claimedURLs) + own).probe()) }
}

/// What earlier scans found and what was deleted, on this Mac only.
struct StorageHistory: Codable, Equatable {
    struct Scan: Codable, Equatable { var date: Date, sizes: [String: Int64]; var total: Int64 { sizes.values.reduce(0, +) } }
    var scans: [Scan] = [], deleted: [String: Date] = [:]
    static let most = 60

    mutating func add(_ items: [StorageItem], at date: Date) {
        scans.append(Scan(date: date, sizes: Dictionary(items.compactMap { i in i.sizeBytes.map { (i.id, $0) } }, uniquingKeysWith: +)))
        if scans.count > Self.most { scans.removeFirst(scans.count - Self.most) }
    }
    /// Against the scan before the newest one; nil until there are two.
    func change(of id: String) -> Int64? {
        guard scans.count > 1, let new = scans.last?.sizes[id] else { return nil }
        return new - (scans[scans.count - 2].sizes[id] ?? 0)
    }
    var change: Int64? { scans.count > 1 ? scans[scans.count - 1].total - scans[scans.count - 2].total : nil }
    /// Deleted here once, and found again by a later scan.
    func cameBack(_ id: String) -> Bool { deleted[id].map { d in scans.last.map { $0.date > d && $0.sizes[id] != nil } ?? false } ?? false }

    static let file = URL.home("Library/Application Support/Driftlight/storage-history.json")
    static func load(_ f: URL = file) -> StorageHistory { (try? JSONDecoder().decode(StorageHistory.self, from: Data(contentsOf: f))) ?? StorageHistory() }
    func save(_ f: URL = file) { try? FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true); try? JSONEncoder().encode(self).write(to: f, options: .atomic) }
}

@MainActor
public final class StorageCenter: ObservableObject {
    public static let shared = StorageCenter()
    @Published private(set) var items: [StorageItem] = []
    @Published private(set) var phase: String?         // what a running scan does
    @Published private(set) var busy: Set<String> = []
    @Published var chosen: Set<String> = []
    @Published var message: String?
    @Published private(set) var history = StorageHistory.load()
    @Published private(set) var free = DiskSize.freeSpace()
    @Published private(set) var purgeable = DiskSize.purgeableSpace()
    @Published private(set) var freed: Int64 = 0
    @Published private(set) var fullAccess = StorageCenter.hasFullAccess
    private let d = UserDefaults.standard
    private var daily: Timer?, simulators: Task<Void, Never>?

    private func flag(_ k: String, _ def: Bool) -> Bool { d.object(forKey: k) as? Bool ?? def }
    private func set(_ k: String, _ on: Bool) { objectWillChange.send(); d.set(on, forKey: k) }
    var weeklyClean: Bool { get { flag("storageWeeklyClean", false) } set { set("storageWeeklyClean", newValue); plan() } }
    var weeklyAlert: Bool { get { flag("storageWeeklyAlert", false) } set { set("storageWeeklyAlert", newValue); if newValue { askToNotify() }; plan() } }
    var safeToTrash: Bool { get { flag("storageSafeToTrash", false) } set { set("storageSafeToTrash", newValue) } }
    var stopsSimulators: Bool { get { flag("storageStopSimulators", true) } set { set("storageStopSimulators", newValue) } }
    private var hidden: Set<String> { get { Set(d.stringArray(forKey: "storageHidden") ?? []) } set { objectWillChange.send(); d.set(newValue.sorted(), forKey: "storageHidden") } }

    static var hasFullAccess: Bool { (try? FileManager.default.contentsOfDirectory(atPath: URL.home("Library/Safari").path)) != nil }

    var visible: [StorageItem] { let h = hidden; return items.filter { !h.contains($0.id) } }
    var hiddenCount: Int { items.count - visible.count }
    func hide(_ i: StorageItem) { hidden.insert(i.id); chosen.remove(i.id) }
    func showAll() { hidden = [] }
    nonisolated static func sum(_ i: [StorageItem]) -> Int64 { i.reduce(0) { $0 + ($1.sizeBytes ?? 0) } }
    var chosenItems: [StorageItem] { visible.filter { chosen.contains($0.id) } }
    func chooseSafe() { chosen = Set(visible.filter { $0.safety == .safe }.map(\.id)) }

    // MARK: scanning

    func scan() async {
        guard phase == nil else { return }
        phase = "Measuring known places"; message = nil; chosen = []; fullAccess = Self.hasFullAccess
        let known = await DiskScanner.known()
        items = known
        phase = "Looking for anything else over 500 MB"
        items = known + (await DiskScanner.large(besides: known))
        history.add(items, at: Date()); history.save()
        measure(); phase = nil
    }
    private func measure() { free = DiskSize.freeSpace(); purgeable = DiskSize.purgeableSpace() }

    // MARK: deleting

    /// Does this item land in the Trash, where it can be taken back?
    func goesToTrash(_ i: StorageItem) -> Bool { Self.goesToTrash(i, safeToo: safeToTrash) }
    nonisolated static func goesToTrash(_ i: StorageItem, safeToo: Bool) -> Bool {
        guard i.category != .trash, i.safety == .review || safeToo else { return false }
        switch i.action { case .removePaths, .emptyDirectories: return true; default: return false }  // commands and scripts delete by themselves
    }

    /// Everything that needs the administrator goes into one script, so the password is asked once. Closing that dialog stops the whole batch.
    func delete(_ batch: [StorageItem]) async {
        let todo = batch.filter { !$0.action.isManual && !busy.contains($0.id) }
        guard !todo.isEmpty else { return }
        message = nil; chosen = []
        busy.formUnion(todo.map(\.id)); defer { busy.subtract(todo.map(\.id)); measure(); history.save() }
        var scripts: [(StorageItem, String)] = [], rest: [StorageItem] = [], problems: [String] = [], trashed = false, done = 0
        for i in todo { if case .privilegedScript(let s) = i.action { scripts.append((i, s)) } else { rest.append(i) } }
        func finished(_ i: StorageItem) { items.removeAll { $0.id == i.id }; history.deleted[i.id] = Date(); done += 1; if goesToTrash(i) { trashed = true } else { freed += i.sizeBytes ?? 0 } }
        do {
            if !scripts.isEmpty { try await Reclaimer.perform(.privilegedScript(scripts.map(\.1).joined(separator: " ; "))); scripts.forEach { finished($0.0) } }
        } catch let e as CommandError where e.wasCancelled {
            chosen = Set(todo.map(\.id)); message = "Stopped. Nothing was deleted."; return
        } catch { problems.append(scripts.map(\.0.name).joined(separator: ", ") + ": " + error.localizedDescription) }
        for i in rest {
            do { try await Reclaimer.perform(i.action, preferTrash: goesToTrash(i)); finished(i) }
            catch let e as CommandError where e.wasCancelled { message = done == 0 ? "Stopped. Nothing was deleted." : "Stopped after \(done). The rest is untouched."; return }
            catch { problems.append("\(i.name): \(error.localizedDescription)") }
        }
        message = !problems.isEmpty ? problems.joined(separator: "\n") : trashed ? "Moved to the Trash. Empty the Trash to get the space back." : nil
    }

    // MARK: weekly

    /// Called at launch. Nothing is scanned unless one of the weekly switches is on.
    public func start() {
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.stopsSimulators, self.simulators == nil, URL.home("Library/Developer/CoreSimulator/Devices").exists else { return }
                self.simulators = Task { _ = try? await Shell.run("/usr/bin/xcrun", ["simctl", "shutdown", "all"]) }
            }
        }
        plan()
    }

    private func plan() {
        daily?.invalidate(); daily = nil
        guard weeklyClean || weeklyAlert else { return }
        let t = Timer(timeInterval: 6 * 3600, repeats: true) { [weak self] _ in Task { @MainActor in await self?.weekly() } }
        t.tolerance = 1800; RunLoop.main.add(t, forMode: .common); daily = t
        if d.object(forKey: "storageLastWeekly") == nil { d.set(Date(), forKey: "storageLastWeekly") }  // the first run is a week after switching it on
        Task { await weekly() }
    }

    nonisolated static func isDue(_ last: Date?, now: Date) -> Bool { last.map { now.timeIntervalSince($0) >= 7 * 86_400 } ?? false }
    /// Only what comes back by itself, needs no password and stops no running simulator.
    nonisolated static func weeklyItems(_ all: [StorageItem]) -> [StorageItem] {
        all.filter { i in
            guard i.safety == .safe else { return false }
            switch i.action { case .removePaths, .emptyDirectories, .pruneOlderThan, .command: return true; default: return false }
        }
    }

    private func weekly() async {
        guard phase == nil, busy.isEmpty, chosen.isEmpty, Self.isDue(d.object(forKey: "storageLastWeekly") as? Date, now: Date()) else { return }
        d.set(Date(), forKey: "storageLastWeekly")
        let before = history.scans.last?.total
        await scan()
        let grown = before.flatMap { b in history.scans.last.map { $0.total - b } } ?? 0
        let biggest = visible.compactMap { i in history.change(of: i.id).map { (i.name, $0) } }.max { $0.1 < $1.1 }
        var lines: [String] = []
        if weeklyAlert, grown > 1_000_000_000 { lines.append("System Data grew \(grown.byteString) this week." + (biggest.map { $0.1 > 0 ? " Most: \($0.0), \($0.1.byteString)." : "" } ?? "")) }
        if weeklyClean { let was = freed; await delete(Self.weeklyItems(visible)); if freed > was { lines.append("Cleaned \((freed - was).byteString) that comes back by itself.") } }
        if !lines.isEmpty { notify(lines.joined(separator: " ")) }
    }

    private func askToNotify() { guard Bundle.main.bundleIdentifier != nil else { return }; UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in } }
    private func notify(_ text: String) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let c = UNMutableNotificationContent(); c.title = "Storage"; c.body = text
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "storage", content: c, trigger: nil))
    }

    /// A booted simulator ignores the quit request and holds the shutdown for 33 s. Returns true when quitting has to wait for `reply`.
    public func holdsQuit(_ reply: @escaping () -> Void) -> Bool {
        guard let simulators else { return false }
        Task {
            await withTaskGroup(of: Void.self) { g in g.addTask { await simulators.value }; g.addTask { try? await Task.sleep(for: .seconds(25)) }; await g.next(); g.cancelAll() }
            reply()
        }
        return true
    }
}
