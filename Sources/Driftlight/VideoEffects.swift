import AppKit
import CoreImage
import CoreVideo
import Vision

/// One decoded picture of the music video, for looks that draw the video themselves.
struct VideoFrame {
    let contents: Any  // an IOSurface or CGImage, ready for `CALayer.contents`
    let image: CIImage
    private let held: CVPixelBuffer?  // keeps the decoder from reusing the memory while it is on screen

    init?(_ buffer: CVPixelBuffer) {
        guard let surface = CVPixelBufferGetIOSurface(buffer)?.takeUnretainedValue() else { return nil }
        contents = surface; image = CIImage(cvPixelBuffer: buffer); held = buffer
    }
    init(_ picture: CGImage) { contents = picture; image = CIImage(cgImage: picture); held = nil }
}

/// Picture work for the video looks. Everything here is slow enough to belong off the main thread.
final class VideoEffects {
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let person: VNGeneratePersonSegmentationRequest = {
        let r = VNGeneratePersonSegmentationRequest()
        r.qualityLevel = .balanced
        r.outputPixelFormat = kCVPixelFormatType_OneComponent8
        return r
    }()
    private let vision = VNSequenceRequestHandler()

    /// The people in the picture on a clear background. nil when Vision fails; fully clear when nobody is in the shot.
    func cutout(_ frame: VideoFrame) -> CGImage? {
        let full = frame.image
        guard (try? vision.perform([person], on: full)) != nil, let found = person.results?.first?.pixelBuffer else { return nil }
        let mask = CIImage(cvPixelBuffer: found)
        let fitted = mask.transformed(by: CGAffineTransform(scaleX: full.extent.width / mask.extent.width, y: full.extent.height / mask.extent.height))
        let cut = full.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: CIImage.empty(), kCIInputMaskImageKey: fitted])
        return context.createCGImage(cut, from: full.extent)
    }

    func grey(_ frame: VideoFrame) -> CGImage? {
        context.createCGImage(frame.image.applyingFilter("CIPhotoEffectNoir"), from: frame.image.extent)
    }

    /// Loads the person finder ahead of its first use, which otherwise takes about a second.
    func warmUp() {
        let blank = CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: 640, height: 360))
        if let picture = context.createCGImage(blank, from: blank.extent) { _ = cutout(VideoFrame(picture)) }
    }

    private var shot: [UInt8] = []  // a thumbnail of the picture the last colour came from

    /// The strongest colour of a new shot, light enough to read as text. nil while the shot is the same one: two colours of
    /// about equal weight would otherwise take turns and make the lyrics flicker between them.
    func colour(_ frame: VideoFrame) -> NSColor? {
        let e = frame.image.extent
        let small = frame.image.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY)).transformed(by: CGAffineTransform(scaleX: 32 / e.width, y: 32 / e.height))
        var now = [UInt8](repeating: 0, count: 32 * 32 * 4)
        context.render(small, toBitmap: &now, rowBytes: 32 * 4, bounds: CGRect(x: 0, y: 0, width: 32, height: 32), format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        if shot.count == now.count {
            let change = zip(shot, now).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
            if Double(change) / Double(32 * 32 * 3 * 255) < 0.12 { return nil }
        }
        shot = now
        guard let picture = context.createCGImage(small, from: CGRect(x: 0, y: 0, width: 32, height: 32)),
              let c = Lyrics.palette(of: picture)?.first?.usingColorSpace(.sRGB) else { return nil }
        return NSColor(hue: c.hueComponent, saturation: min(c.saturationComponent, 0.62), brightness: 1, alpha: 1)
    }
}
