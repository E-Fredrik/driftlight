import AppKit
import QuartzCore

/// Only used for local movies when AVFoundation reports a decoder failure.
/// A bounded pipe provides backpressure. Never enqueue a backlog of frames on the main thread.
final class VideoFallback {
    let layer = CALayer()
    var onPicture: () -> Void = {}  // the layer got its first frame, or was hidden
    var onFrame: ((CGImage) -> Void)?
    var hasPicture: Bool { layer.contents != nil && !layer.isHidden }
    private var process: Process?
    private var start: CFTimeInterval?
    private(set) var lastFrame: Double?
    private var exhausted = false
    private var duration: Double?
    private let executable: URL
    private let file: URL
    var running: Bool { process?.isRunning == true }

    init?(_ source: URL) {
        guard source.isFileURL,
              let path = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"].first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { return nil }
        file = source
        executable = URL(fileURLWithPath: path)
        layer.contentsGravity = .resizeAspectFill
        layer.masksToBounds = true
    }

    func pause() {
        if let process, process.isRunning { process.terminate() }
        process = nil; start = nil
    }

    deinit { pause() }

    func sync(_ seconds: Double) {
        guard seconds >= 0, seconds.isFinite else { pause(); layer.isHidden = true; onPicture(); return }
        if let duration, seconds >= duration { pause(); layer.isHidden = true; onPicture(); return }
        if let start, abs(CACurrentMediaTime()-start-seconds) < 0.45 { return }
        guard !exhausted else { return }
        pause()
        let task = Process(), pipe = Pipe()
        task.executableURL = executable
        task.arguments = ["-nostdin", "-v", "error", "-protocol_whitelist", "file,pipe", "-ss", String(seconds),
                          "-i", file.path, "-an", "-sn", "-dn", "-vf",
                          "fps=24,scale=960:540:force_original_aspect_ratio=increase,crop=960:540", "-pix_fmt", "bgra", "-f", "rawvideo", "pipe:1"]
        task.standardOutput = pipe; task.standardError = FileHandle.nullDevice
        do { try task.run() } catch { exhausted = true; VideoLibrary.shared.failed(file); return }
        process = task
        let origin = CACurrentMediaTime()
        start = origin - seconds
        let handle = pipe.fileHandleForReading
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let bytes = 960*540*4
            var index = 0
            defer { try? handle.close() }
            func next() -> Bool {  // false = the movie ended or broke
                let data = handle.readData(ofLength: bytes)
                guard data.count == bytes else { return false }
                let elapsed = Double(index)/24
                index += 1
                let wait = origin + elapsed - CACurrentMediaTime()
                if wait > 0 { Thread.sleep(forTimeInterval: wait) }
                if wait < -0.10 { return true }
                let bitmap = CGBitmapInfo.byteOrder32Little.union(CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue))
                guard let provider = CGDataProvider(data: data as CFData),
                      let image = CGImage(width: 960, height: 540, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 3840,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: bitmap, provider: provider,
                                          decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return false }
                DispatchQueue.main.sync {
                    guard let self, self.process === task else { return }
                    CATransaction.begin(); CATransaction.setDisableActions(true)
                    self.layer.contents = image; self.layer.isHidden = false
                    self.lastFrame = seconds + elapsed
                    CATransaction.commit()
                    self.onPicture()
                    self.onFrame?(image)
                }
                return true
            }
            while task.isRunning, autoreleasepool(invoking: next) {}  // without the pool every 2 MB frame stays until the movie stops
            let count = index
            DispatchQueue.main.async {
                guard let self, self.process === task else { return }
                self.pause(); self.layer.isHidden = true; self.onPicture()
                if count > 0 { self.duration = seconds + Double(count)/24 }
                else if seconds > 0 { self.duration = seconds }
                else { self.exhausted = true; VideoLibrary.shared.failed(self.file) }
            }
        }
    }
}
