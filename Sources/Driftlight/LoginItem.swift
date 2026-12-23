import Foundation

/// "Open at login" as a LaunchAgent file. SMAppService refused it ("Operation not permitted"): macOS kept the fingerprint of an older ad-hoc build.
enum LoginItem {
    static let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/dev.driftlight.app.plist")
    static var isOn: Bool { FileManager.default.fileExists(atPath: file.path) }

    static func set(_ on: Bool) throws {
        guard on else { if isOn { try FileManager.default.removeItem(at: file) }; return }
        guard Bundle.main.bundlePath.hasSuffix(".app") else { throw CocoaError(.fileNoSuchFile) }  // a bare build has no app to open
        let job: [String: Any] = ["Label": "dev.driftlight.app", "RunAtLoad": true, "AssociatedBundleIdentifiers": ["dev.driftlight.app"],
                                  "ProgramArguments": ["/usr/bin/open", "-g", Bundle.main.bundlePath, "--args", "--at-login"]]
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: job, format: .xml, options: 0).write(to: file, options: .atomic)
    }
}
