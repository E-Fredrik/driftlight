import Foundation

/// One file per playing track. The delegate and all cancellation calls run on the main queue.
/// A data task lets us reject bytes before they reach disk, including chunked responses.
final class TemporaryMovie: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    static let limit = 150_000_000
    static let reserve = 5_000_000_000
    static let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("dev.driftlight.app/PlayingMovie", isDirectory: true)
    private let folder: URL
    private let free: (URL) -> Int
    private var handle: FileHandle?
    private var session: URLSession?
    private var completion: ((URL?) -> Void)?
    private var expected: Int64 = -1
    private var header = Data()
    private var allowance = 0
    private(set) var count = 0
    private(set) var source: URL?
    private(set) var ready: URL?
    private var file: URL { folder.appendingPathComponent("current.mp4") }
    private var tool: Process?
    /// The downloader the user installed (Homebrew); nil when it is missing, and then YouTube links just stay links.
    static let ytdlp: URL? = ["/opt/homebrew/bin/yt-dlp", "/usr/local/bin/yt-dlp"].map { URL(fileURLWithPath: $0) }
        .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    var downloading: Bool { session != nil || tool != nil }

    init(folder: URL = TemporaryMovie.directory, free: @escaping (URL) -> Int = {
        (try? $0.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity) ?? 0
    }) {
        self.folder = folder
        self.free = free
        super.init()
    }

    func clear() {
        completion = nil
        tool?.terminationHandler = nil
        if tool?.isRunning == true { tool?.terminate() }
        tool = nil
        if let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) {  // yt-dlp's part and format files too
            for n in names where n.hasPrefix("current") { try? FileManager.default.removeItem(at: folder.appendingPathComponent(n)) }
        }
        session?.invalidateAndCancel()
        session = nil
        try? handle?.close()
        handle = nil
        if (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
            try? FileManager.default.removeItem(at: file)
        }
        count = 0
        allowance = 0
        header.removeAll()
        ready = nil
        source = nil
    }

    func start(_ url: URL, completion: @escaping (URL?) -> Void) {
        clear()
        guard url.scheme == "https", url.host == "archive.org", url.path.hasPrefix("/download/"),
              url.pathExtension.lowercased() == "mp4" else { completion(nil); return }
        source = url
        self.completion = completion
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 35
        let taskSession = URLSession(configuration: config, delegate: self, delegateQueue: .main)
        session = taskSession
        taskSession.dataTask(with: url).resume()
    }

    /// Personal use: fetches one YouTube video (720p at most, 150 MB at most) with yt-dlp into the same single temporary file.
    /// It is deleted on track change, on quit and at the next launch like the Internet Archive copy.
    func startYouTube(_ page: URL, completion: @escaping (URL?) -> Void) {
        clear()
        guard let id = YouTubeClip.id(page), id.range(of: "^[A-Za-z0-9_-]{6,20}$", options: .regularExpression) != nil,
              let ytdlp = Self.ytdlp, (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil,
              free(folder) >= Self.reserve + Self.limit else { completion(nil); return }
        source = page
        self.completion = completion
        let p = Process()
        p.executableURL = ytdlp
        p.arguments = ["--no-playlist", "--no-warnings", "--no-progress", "--socket-timeout", "10", "--max-filesize", "150M",
                       "-f", "bv[ext=mp4][vcodec^=avc1][height<=720]/b[ext=mp4][height<=720]",  // picture only: it plays muted, and needs no merging
                       "-o", folder.appendingPathComponent("current.%(ext)s").path, "--", "https://www.youtube.com/watch?v=" + id]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        p.terminationHandler = { [weak self] proc in
            DispatchQueue.main.async {
                guard let self, self.tool === proc else { return }
                self.tool = nil
                let size = (try? self.file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                let head = (try? Data(contentsOf: self.file, options: .mappedIfSafe).prefix(8)) ?? Data()
                if proc.terminationStatus == 0, size > 8, size <= Self.limit, head.suffix(4) == Data("ftyp".utf8) {
                    self.ready = self.file
                    let cb = self.completion; self.completion = nil; cb?(self.ready)
                } else {
                    let cb = self.completion
                    self.clear()
                    cb?(nil)
                }
            }
        }
        tool = p
        do { try p.run() } catch { tool = nil; clear(); completion(nil); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 180) { [weak self, weak p] in  // never let a slow download run on
            if let self, let p, self.tool === p, p.isRunning { p.terminate() }
        }
    }

    func begin(_ size: Int64) throws {
        guard size == -1 || (size > 0 && size <= Self.limit) else { throw URLError(.dataLengthExceedsMaximum) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard free(folder) >= Self.reserve + (size < 0 ? Self.limit : Int(size)) else { throw URLError(.cannotWriteToFile) }
        expected = size
        try Data().write(to: file, options: .withoutOverwriting)
        handle = try FileHandle(forWritingTo: file)
    }

    func append(_ data: Data) throws {
        guard let handle, data.count <= Self.limit - count,
              expected < 0 || count + data.count <= expected else { throw URLError(.dataLengthExceedsMaximum) }
        if data.count > allowance {
            let available = free(folder) - Self.reserve
            guard available >= data.count else { throw URLError(.cannotWriteToFile) }
            allowance = min(max(1_000_000, data.count), available)
        }
        if header.count < 8 { header.append(data.prefix(8 - header.count)) }
        try handle.write(contentsOf: data)
        allowance -= data.count
        count += data.count
    }

    func finish(_ success: Bool) {
        let callback = completion
        completion = nil
        session?.invalidateAndCancel()
        session = nil
        if success, count > 8, expected < 0 || count == expected,
           header.suffix(4) == Data("ftyp".utf8), let handle, (try? handle.close()) != nil {
            self.handle = nil
            ready = file
        } else { clear() }
        callback?(ready)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard session === self.session else { completionHandler(.cancel); return }
        let host = response.url?.host ?? ""
        guard response.url?.scheme == "https", host == "archive.org" || host.hasSuffix(".archive.org"),
              (response as? HTTPURLResponse)?.statusCode == 200,
              (try? begin(response.expectedContentLength)) != nil else {
            completionHandler(.cancel)
            finish(false)
            return
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard session === self.session else { return }
        do { try append(data) } catch { finish(false) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if session === self.session { finish(error == nil) }
    }
}
