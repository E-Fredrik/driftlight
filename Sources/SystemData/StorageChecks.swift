import Foundation

/// `--test-storage`: deleting is tried only inside a throwaway folder. `--scan` also runs the real scan, which only reads.
public func testStorage(scan: Bool) async -> Bool {
    var bad = 0
    func check(_ ok: Bool, _ what: String) { if !ok { bad += 1; print("storage check failed:", what) } }
    let fm = FileManager.default, box = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches/driftlight-storage-check-\(getpid())")
    defer { try? fm.removeItem(at: box) }
    func make(_ n: String) -> URL { let u = box.appendingPathComponent(n); try? fm.createDirectory(at: u, withIntermediateDirectories: true); try? Data(count: 9000).write(to: u.appendingPathComponent("a")); return u }
    func item(_ id: String, _ s: Safety, _ a: ReclaimAction, _ c: StorageCategory = .apps, _ b: Int64? = 10) -> StorageItem { StorageItem(id: id, category: c, name: id, detail: "", sizeBytes: b, safety: s, action: a) }

    // the four promises
    let own = DiskScanner.own[0], parent = own.deletingLastPathComponent()
    let judged = DiskScanner.judged([item("t", .safe, .emptyDirectories([box]), .trash), item("s", .safe, .privilegedScript("x"), .snapshots), item("c", .safe, .removePaths([box])),
                                 item("own", .review, .removePaths([own])), item("inside", .safe, .removePaths([own.appendingPathComponent("Library")])), item("above", .review, .removePaths([parent]))])
    check(judged.map(\.id) == ["t", "s", "c"] && judged.map { $0.safety == .safe } == [false, false, true], "Trash and snapshots need a decision, own folders are never listed")
    let docs = URL.home("Documents/Uni"), code = URL.home("Library/Application Support/Code"), frameworks = URL(fileURLWithPath: "/Library/Frameworks")
    let other = DiskScanner.judged([docs, code, frameworks].map { item($0.lastPathComponent, .review, .removePaths([$0]), .other) } + [item("node", .review, .removePaths([docs.appendingPathComponent("a/node_modules")]), .projects)])
    check(other.map(\.id) == ["Code", "Frameworks", "node"] && other[1].action.isManual && !other[0].action.isManual, "your documents are not System Data, system folders are only shown")
    let locked = make("locked/inner").deletingLastPathComponent()
    try? fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: locked.path)
    var refused = false; do { try await Reclaimer.perform(.removePaths([locked.appendingPathComponent("inner")]), preferTrash: true) } catch { refused = true }
    check(refused && fm.fileExists(atPath: locked.path + "/inner/a"), "what the Trash refuses stays where it is")
    try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked.path)
    let gone = make("gone"), emptied = make("emptied"); try? await Reclaimer.perform(.removePaths([gone])); try? await Reclaimer.perform(.emptyDirectories([emptied]))
    check(!gone.exists && emptied.exists && emptied.children().isEmpty, "delete and empty")
    let old = make("old"); try? fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -9 * 86_400)], ofItemAtPath: old.path + "/a"); try? Data(count: 5).write(to: old.appendingPathComponent("new"))
    try? await Reclaimer.perform(.pruneOlderThan(old, days: 3)); check(old.children().map(\.lastPathComponent) == ["new"], "only old files go")

    let every: [StorageItem] = [item("safe", .safe, .removePaths([box])), item("cmd", .safe, .command(executable: "/x", arguments: [])), item("root", .safe, .privilegedScript("x")), item("sim", .safe, .steps([.shutdownSimulators])),
                                item("rev", .review, .removePaths([box])), item("man", .manual, .manual("x")), judged[0]]
    check(StorageCenter.weeklyItems(every).map(\.id) == ["safe", "cmd"], "weekly takes only safe things without a password")
    check(every.filter { StorageCenter.goesToTrash($0, safeToo: false) }.map(\.id) == ["rev"] && every.filter { StorageCenter.goesToTrash($0, safeToo: true) }.map(\.id) == ["safe", "rev"], "what goes to the Trash")
    let w = StoragePage.warning(every.filter { !$0.action.isManual }, trash: { StorageCenter.goesToTrash($0, safeToo: false) })
    check(w.contains("cannot be undone: t.") && w.contains("Moved to the Trash: rev"), "the question says what cannot be undone: \(w)")
    let now = Date(); check(!StorageCenter.isDue(nil, now: now) && !StorageCenter.isDue(now - 6 * 86_400, now: now) && StorageCenter.isDue(now - 7 * 86_400, now: now), "once a week")

    var h = StorageHistory(); check(h.change == nil && h.change(of: "a") == nil, "no history yet")
    h.add([item("a", .safe, .manual(""), .apps, 100)], at: now - 100); h.deleted["a"] = now - 50; check(!h.cameBack("a"), "deleted after the scan")
    h.add([item("a", .safe, .manual(""), .apps, 150), item("b", .safe, .manual(""), .apps, nil)], at: now)
    check(h.change == 50 && h.change(of: "a") == 50 && h.cameBack("a") && !h.cameBack("b") && h.change(of: "b") == nil, "growth and return")
    for _ in 0..<99 { h.add([], at: now) }; let f = box.appendingPathComponent("h.json"); h.save(f); check(h.scans.count == StorageHistory.most && StorageHistory.load(f) == h && StorageHistory.load(box.appendingPathComponent("no")) == StorageHistory(), "history file")
    check(Shell.shellQuote("it's $(x)") == #"'it'\''s $(x)'"#, "quoting")

    if scan {
        let t = Date(), known = await DiskScanner.known(), t2 = Date(), large = await DiskScanner.large(besides: known), all = known + large
        print(String(format: "scan: %d items, %@, safe %@, known places %.0f s, the rest %.0f s", all.count, StorageCenter.sum(all).byteString, StorageCenter.sum(all.filter { $0.safety == .safe }).byteString, t2.timeIntervalSince(t), -t2.timeIntervalSinceNow))
        for i in all.sorted(by: { ($0.sizeBytes ?? 0) > ($1.sizeBytes ?? 0) }).prefix(12) { print("  ", (i.sizeBytes ?? 0).byteString, i.safety.label, i.name) }
        check(Set(all.map(\.id)).count == all.count, "every id once"); check(all.count > 5, "a scan finds things")
        check(!all.contains { i in i.category == .other && i.action.paths.contains { p in DiskScanner.personal.contains { p.path.hasPrefix($0) } } }, "no documents in the scan")
        check(!all.contains { $0.action.paths.contains { DiskScanner.own.contains($0) } }, "own folders are not in the scan")
    }
    print("storage checks, failures", bad)
    return bad == 0
}
