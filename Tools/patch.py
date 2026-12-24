#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Turns a copy of Vorssaint's source into "Driftlight Tools", the helper packed inside Driftlight.

usage: patch.py <copy of the source> <Apple team id, or "none">
Every edit must match exactly the number of times stated here, so a new Vorssaint version that moved something stops the
build instead of shipping half a change. Copyright and licence lines are left alone: the code stays GPL-3.0-or-later.
"""
import pathlib, re, sys

root, team = pathlib.Path(sys.argv[1]), sys.argv[2]
NAME, ID = "Driftlight Tools", "dev.driftlight.tools"
src = root / "Sources/Vorssaint"

def edit(path, *pairs):
    p = root / path
    s = p.read_text(encoding="utf8")
    for old, new in pairs:
        if s.count(old) != 1: sys.exit(f"patch: {path}: found {s.count(old)} times, want 1: {old[:90]!r}")
        s = s.replace(old, new)
    p.write_text(s, encoding="utf8")

# 1. behaviour: Driftlight starts it, ends it and updates it
edit("Sources/Vorssaint/main.swift", ("SuperKeyMappingGuard.runIfRequestedAndExit()\n", "SuperKeyMappingGuard.runIfRequestedAndExit()\nDriftlightHost.prepare()\n"))
edit("Sources/Vorssaint/App/AppDelegate.swift",
     ("        if BundleMigration.run() { return }\n", "        DriftlightHost.follow(openSettings: { [weak self] in self?.openSettingsWindow() }, closeSettings: { [weak self] in self?.settingsWindow?.close() }, togglePanel: { [weak self] in self?.togglePanel(under: $0) })\n"),
     ("    func isOverStatusItem(_ point: NSPoint) -> Bool {\n", "    /// The full panel, under Driftlight's numbers.\n    private func togglePanel(under r: NSRect) {\n        if popoverIsOpen { closePopover(reason: .statusItem); return }\n        activeMetricReading = nil\n        MenuPanelFocus.shared.showNormalPanel()\n        showPopover(anchor: DriftlightHost.button(at: r))\n    }\n\n    func isOverStatusItem(_ point: NSPoint) -> Bool {\n"),
     ("        window.contentView?.layoutSubtreeIfNeeded()\n        let popoverWindow = popover.isShown", "        if DriftlightHost.place(window) { closePopover(); return }\n        window.contentView?.layoutSubtreeIfNeeded()\n        let popoverWindow = popover.isShown"),
     ("        SettingsWindowVisibility.shared.set(true)\n", "        SettingsWindowVisibility.shared.set(true)\n        DriftlightHost.shown()\n"),
     ("            SettingsWindowVisibility.shared.set(false)\n            return\n", "            SettingsWindowVisibility.shared.set(false)\n            DriftlightHost.closed()\n            return\n"))
edit("Sources/Vorssaint/App/StatusItemController.swift", ("    func containsStatusItem(at screenPoint: NSPoint) -> Bool {\n", "    func containsStatusItem(at screenPoint: NSPoint) -> Bool {\n        if DriftlightHost.isOverNumbers(screenPoint) { return true }\n"))
edit("Sources/Vorssaint/UI/MenuPanel/MenuPanelView.swift", ("                NSApp.terminate(nil)\n", "                DriftlightHost.quit()\n"))
# the Disks tab leads to Driftlight's Storage page, where System Data is taken apart
edit("Sources/Vorssaint/UI/MenuPanel/DiskSection.swift", ("""                Button {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Storage-Settings.extension") {
""", """                if DriftlightHost.isPacked {
                    Button { DriftlightHost.openStorage() } label: {
                        Label("Clear out System Data…", systemImage: "sparkles").font(.system(size: 10.5, weight: .medium))
                    }
                    .buttonStyle(.borderedProminent).controlSize(.small)
                }
                Button {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Storage-Settings.extension") {
"""))
# Cleaning Mode only starts when its hook really gets the keys
edit("Sources/Vorssaint/Services/CleaningMode/CleaningModeManager.swift", ("""        CGEvent.tapEnable(tap: tap, enable: true)
        return true
""", """        CGEvent.tapEnable(tap: tap, enable: true)
        guard DriftlightHost.receivesKeys() else {
            removeTap()
            DriftlightHost.explainKeys()
            return false
        }
        return true
"""))
# no second Dock icon while the window is open: both halves are one app to the eye
edit("Sources/Vorssaint/UI/Settings/SettingsSearchSupport.swift", ("        !overFullScreenApp\n", "        !overFullScreenApp && !DriftlightHost.isPacked\n"))
# one settings window: Driftlight's sidebar instead of the split view
p = src / "UI/Settings/SettingsView.swift"; s = p.read_text(encoding="utf8")
a = s.index("        NavigationSplitView(columnVisibility: $columnVisibility) {"); b = s.index("        .frame(minWidth: 772, maxWidth: .infinity, minHeight: 528, maxHeight: .infinity)", a)
s = s[:a] + """        DriftlightFrame(selected: sidebarItems.first { $0.id == selectedSidebarItem }.map(DriftlightHost.pageID) ?? "") {
            GeometryReader { geometry in
                detail
                    .settingsSectionFocus(for: router.page)
                    .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
            }
        }
""" + s[b:]
old = ".onChange(of: features.revision) { _, _ in ensureVisiblePage() }"
if s.count(old) != 1: sys.exit("patch: SettingsView revision")
p.write_text(s.replace(old, ".onChange(of: features.revision) { _, _ in DriftlightHost.publish(); ensureVisiblePage() }"), encoding="utf8")
edit("Sources/Vorssaint/Core/AppInfo.swift",
     ('(Bundle.main.bundleIdentifier ?? "").hasSuffix(".dev")', "true  // never updates itself: the official app would replace this one"),
     ('static let name = "Vorssaint"', f'static let name = "{NAME}"'))
edit("Sources/Vorssaint/Services/LaunchAtLogin.swift",
     ("        switch SMAppService.mainApp.status {\n        case .enabled: return .enabled\n        case .requiresApproval: return .needsApproval\n        default: return .off\n        }",
      "        DriftlightHost.opensAtLogin ? .enabled : .off"),
     ("        if enabled, locationIsUnstable { throw UnstableLocationError() }\n", "        throw DriftlightHost.LoginError()\n    }\n\n    private static func unusedSetEnabled(_ enabled: Bool) throws {\n"),
     ("        operationQueue.async { repairNow() }\n", ""))
edit("Sources/Vorssaint/Services/SelfUninstall.swift",
     ("    static func uninstallCompletely(onFailure: @escaping (String) -> Void) {\n",
      "    static func uninstallCompletely(onFailure: @escaping (String) -> Void) {\n        if DriftlightHost.isPacked { return onFailure(\"This is part of Driftlight. Turn it off on Driftlight's Tools page, or remove Driftlight.\") }\n"))
edit("Sources/Vorssaint/App/StatusItemController.swift",
     ("        let hidden = islandHides || MenuBar", "        let hidden = DriftlightHost.hidesIcon || islandHides || MenuBar"),
     ("        let mainItemHidden = (islandHides &&", "        let mainItemHidden = DriftlightHost.hidesIcon || (islandHides &&"))
# its cleaners must never offer this family's own files
edit("Sources/Vorssaint/Services/Uninstall/UninstallerSupport.swift",
     ('return lowered == "com.vorssaint" ||', 'return lowered.hasPrefix("dev.driftlight") || lowered.hasPrefix("dev.halo.") || lowered == "com.vorssaint" ||'))
edit("Sources/Vorssaint/Services/Cleaner/CleanerPolicy.swift", ('        "com.vorssaint",\n', '        "com.vorssaint", "dev.driftlight", "dev.halo",\n'))
edit("Sources/Vorssaint/Services/Cleaner/CleanerSupport.swift",
     ('|| wrapped.contains(".com.vorssaint.")', '|| wrapped.contains(".com.vorssaint.") || wrapped.contains(".dev.driftlight.") || wrapped.contains(".dev.halo.")'))
# the fan helper runs as root and only answers an app signed by the same team
edit("Sources/Vorssaint/Services/FanControl/FanControlXPC.swift", ('static let teamID = "3D485NHW29"', f'static let teamID = "{team}"'))

for name in ("DriftlightHost.swift", "PadEngine.swift", "PadRunner.swift", *(f"../Sources/Driftlight/Shared/{n}.swift" for n in ("UnifiedSidebar", "Pad", "PadPicture", "PadTemplates", "Knock"))):
    f = pathlib.Path(__file__).parent / name; (src / "App" / f.name).write_text(f.read_text())

# 2. build script: our name everywhere, the official one's identity block used for ours
edit("build.sh",
     ('    APP_NAME="Vorssaint"\n    EXECUTABLE="Vorssaint"\n    APP_BUNDLE_ID="com.vorssaint.utils"\n', f'    APP_NAME="{NAME}"\n    EXECUTABLE="DriftlightTools"\n    APP_BUNDLE_ID="{ID}"\n'),
     ("if (( DEV )); then\n    # A distinct identity", "if true; then\n    # A distinct identity"),
     ("CFBundleURLSchemes:0 vorssaint-dev-new-file", "CFBundleURLSchemes:0 vorssaint-new-file"))

# 3. identifiers and names
for p in list((root / "Sources").rglob("*.swift")) + list((root / "Resources").rglob("*.plist")) + list((root / "Resources").rglob("*.strings")):
    if p.name in ("DriftlightHost.swift", "UnifiedSidebar.swift", "PadEngine.swift", "PadRunner.swift", "BundleMigration.swift", "UpdateInstallerSupport.swift"): continue
    s = old = p.read_text(encoding="utf8")
    s = s.replace("com.vorssaint.utils", ID).replace("vorssaint-new-file\"", "driftlight-new-file\"").replace("vorssaint-new-file<", "driftlight-new-file<")
    name = lambda t: re.sub(r"(?<![A-Za-z0-9_./\-©])(?<!© 2026 )Vorssaint(?![A-Za-z0-9_])(?!\.(?:app|Pasteboard|launch))", NAME, t)
    if p.suffix == ".swift":  # only inside string literals, never in code or in the licence header
        s = re.sub(r'"(?:[^"\\\n]|\\.)*"', lambda m: name(m.group()), s)
    else: s = name(s)
    if s != old: p.write_text(s, encoding="utf8")
s = (root / "build.sh").read_text().replace("CFBundleURLSchemes:0 vorssaint-new-file", "CFBundleURLSchemes:0 driftlight-new-file").replace("Resources/com.vorssaint.utils.fan-control.plist", "Resources/com.vorssaint.utils.fan-control.plist")
s = s.replace("Delete :MachServices:com.vorssaint.utils.fan-control", f"Delete :MachServices:{ID}.fan-control")
(root / "build.sh").write_text(s)
left = [str(p) for p in (root / "Sources").rglob("*.swift") if "com.vorssaint.utils" in p.read_text() and p.name not in ("DriftlightHost.swift", "BundleMigration.swift", "UpdateInstallerSupport.swift")]
if left: sys.exit(f"patch: old id left in {left}")
print("patched")
