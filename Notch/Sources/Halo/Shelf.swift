import AppKit
import PDFKit
import QuickLookThumbnailing
import SwiftUI
import Vision

/// What happens to files dropped on the notch, left to right.
enum DropAction: Int, CaseIterable {
    case keep, airdrop, text, shrink
    var title: String { switch self { case .keep: "Keep"; case .airdrop: "AirDrop"; case .text: "Copy text"; case .shrink: "Shrink" } }
    var symbol: String { switch self { case .keep: "tray.and.arrow.down.fill"; case .airdrop: "dot.radiowaves.up.forward"; case .text: "text.viewfinder"; case .shrink: "arrow.down.right.and.arrow.up.left" } }
    static func at(_ x: CGFloat, width: CGFloat) -> DropAction { DropAction(rawValue: min(3, max(0, Int(x / max(1, width) * 4)))) ?? .keep }
}

@MainActor
enum Shelf {
    /// Shrunk copies go here, never next to or over the original. ponytail: nothing empties this folder yet.
    static let folder = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support/Halo/Shrunk")

    static func add(_ urls: [URL]) {
        let store = Store.shared
        store.shelf = Array((urls + store.shelf.filter { !urls.contains($0) }).prefix(20))
    }

    static func run(_ action: DropAction, on urls: [URL]) {
        let store = Store.shared
        switch action {
        case .keep:
            add(urls)
        case .airdrop:
            guard let service = NSSharingService(named: .sendViaAirDrop), service.canPerform(withItems: urls) else { return store.flash("AirDrop can't send that", bad: true) }
            NSApp.activate(ignoringOtherApps: true)
            service.perform(withItems: urls)
        case .text:
            store.flash("Reading…", seconds: 20)
            Task {
                var parts: [String] = []
                for u in urls { if let t = await text(in: u), !t.isEmpty { parts.append(t) } }
                guard !parts.isEmpty else { return store.flash("No text found", bad: true) }
                let all = parts.joined(separator: "\n\n")
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(all, forType: .string)
                store.flash("Text copied", detail: "\(all.split(whereSeparator: \.isWhitespace).count) words")
            }
        case .shrink:
            store.flash("Shrinking…", seconds: 20)
            Task {
                var made: [URL] = [], before = 0, after = 0
                for u in urls { if let r = await shrink(u, into: folder) { made.append(r.url); before += r.before; after += r.after } }
                guard !made.isEmpty else { return store.flash("Only pictures can be shrunk", bad: true) }
                add(made)
                let f = ByteCountFormatStyle(style: .file)
                store.flash("On your shelf", detail: "\(f.format(Int64(before))) to \(f.format(Int64(after)))")
            }
        }
    }

    @concurrent nonisolated static func text(in url: URL) async -> String? {
        if url.pathExtension.lowercased() == "pdf" { return PDFDocument(url: url)?.string?.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) > 0 {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate; request.automaticallyDetectsLanguage = true
            try? VNImageRequestHandler(url: url).perform([request])
            return request.results?.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        }
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 5_000_000 else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    /// Longest side at most 2000 px. PNGs with see-through parts stay PNG, everything else becomes JPEG.
    @concurrent nonisolated static func shrink(_ url: URL, into folder: URL) async -> (url: URL, before: Int, after: Int)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                                          kCGImageSourceThumbnailMaxPixelSize: 2000] as CFDictionary) else { return nil }
        let clear = ![.none, .noneSkipLast, .noneSkipFirst].contains(image.alphaInfo) && url.pathExtension.lowercased() == "png"
        let base = url.deletingPathExtension().lastPathComponent + " small", ext = clear ? "png" : "jpg"
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var to = folder.appending(path: "\(base).\(ext)"), n = 2
        while FileManager.default.fileExists(atPath: to.path) { to = folder.appending(path: "\(base) \(n).\(ext)"); n += 1 }
        guard let out = CGImageDestinationCreateWithURL(to as CFURL, (clear ? "public.png" : "public.jpeg") as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(out, image, [kCGImageDestinationLossyCompressionQuality: 0.78] as CFDictionary)
        guard CGImageDestinationFinalize(out) else { return nil }
        func size(_ u: URL) -> Int { (try? FileManager.default.attributesOfItem(atPath: u.path)[.size] as? Int) ?? 0 }
        return (to, size(url), size(to))
    }
}

/// Tells when a download has finished. Woken by the file system, never by a clock.
@MainActor
enum Downloads {
    private static var source: DispatchSourceFileSystemObject?
    private static var known: Set<String> = []
    private static var check: Task<Void, Never>?
    private static let folder = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Downloads")

    static func set(_ on: Bool) {
        guard on != (source != nil) else { return }
        guard on else { source?.cancel(); source = nil; return }
        let fd = open(folder.path, O_EVTONLY)
        guard fd >= 0 else { return }
        known = Set(finished().map(\.lastPathComponent))
        let s = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
        s.setEventHandler { MainActor.assumeIsolated { changed() } }
        s.setCancelHandler { close(fd) }
        s.resume()
        source = s
    }

    private static func changed() {
        check?.cancel()
        check = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            let now = finished(), new = now.filter { !known.contains($0.lastPathComponent) }
            known = Set(now.map(\.lastPathComponent))
            guard let one = new.first else { return }
            Store.shared.landed = Array((new + Store.shared.landed).prefix(3))
            Store.shared.flash(one.lastPathComponent, detail: new.count > 1 ? "+\(new.count - 1)" : "", seconds: 4)
        }
    }

    private static func finished() -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []).filter { isFinished($0.lastPathComponent) }
    }
    nonisolated static func isFinished(_ name: String) -> Bool {
        !name.hasPrefix(".") && !["crdownload", "download", "part", "partial", "tmp", "aria2", "opdownload"].contains((name as NSString).pathExtension.lowercased())
    }
}

struct ShelfPage: View {
    let store: Store

    var body: some View {
        let new = store.landed.filter { !store.shelf.contains($0) }, all = new + store.shelf
        if all.isEmpty {
            VStack(spacing: 6) {
                ModelView(model: .tray, play: .sometimes).frame(width: 58, height: 58)
                Text("Drag files onto the notch").font(.system(size: 12, weight: .medium))
            }.foregroundStyle(.white.opacity(0.6)).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) { ForEach(all, id: \.self) { ShelfItem(url: $0, new: new.contains($0), store: store) } }
            }
        }
    }
}

struct ShelfItem: View {
    let url: URL, new: Bool, store: Store
    @State private var picture: NSImage?
    @State private var hover = false

    var body: some View {
        VStack(spacing: 4) {
            Image(nsImage: picture ?? NSWorkspace.shared.icon(forFile: url.path)).resizable().scaledToFit().frame(width: 58, height: 58)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            Text(url.lastPathComponent).font(.system(size: 10, weight: .medium)).lineLimit(1).truncationMode(.middle).foregroundStyle(new ? store.accent : .white.opacity(0.8))
        }
        .frame(width: 76, height: 92)
        .background(.white.opacity(hover ? 0.14 : 0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(alignment: .topTrailing) {
            if hover {
                Button { store.shelf.removeAll { $0 == url }; store.landed.removeAll { $0 == url } } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 14)).foregroundStyle(.white, .black.opacity(0.7)) }
                    .buttonStyle(Press()).padding(3).accessibilityLabel("Take \(url.lastPathComponent) off the shelf. The file stays where it is.")
            }
        }
        .onHover { hover = $0 }
        .onTapGesture { NSWorkspace.shared.open(url) }
        .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
        .help(url.lastPathComponent)
        .task(id: url) {
            let r = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 58, height: 58), scale: 2, representationTypes: .thumbnail)
            picture = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: r).nsImage
        }
    }
}

struct DropZones: View {
    let model: NotchModel, tint: Color
    var body: some View {
        HStack(spacing: 8) {
            ForEach(DropAction.allCases, id: \.self) { a in
                let on = model.drop == a
                VStack(spacing: 8) {
                    Image(systemName: a.symbol).font(.system(size: 24, weight: .medium)).frame(height: 30)
                    Text(a.title).font(.system(size: 12, weight: .semibold, design: .rounded))
                }
                .foregroundStyle(on ? .black : .white).frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(on ? AnyShapeStyle(tint) : AnyShapeStyle(.white.opacity(0.09)), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .scaleEffect(on ? 1.03 : 1)
            }
        }.animation(.smooth(duration: 0.18), value: model.drop)
    }
}
