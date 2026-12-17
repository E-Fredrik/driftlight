// Listens to Spotify / Music only (a Core Audio process tap, macOS 14.2+) to draw the frequency wave and measure the tempo,
// and in karaoke mode mutes the player and plays its sound back with the voice reduced.
// Samples are handled in memory and dropped; nothing is recorded or sent. macOS asks for "System Audio Recording" once;
// if that is refused the tap just delivers silence and the wave stays flat.
import Accelerate
import CoreAudio
import Foundation

/// Turns mono samples into 32 log-spaced levels (0...1) per hop, beat flags and a tempo estimate.
final class Analyzer {
    static let bands = 32
    private let n = 1024
    private let rate: Double
    private let fft = vDSP.FFT(log2n: 10, radix: .radix2, ofType: DSPSplitComplex.self)!
    private let window: [Float]
    private var pending: [Float] = []
    private var last = [Float](repeating: 0, count: Analyzer.bands)
    private var flux: [Float] = []  // rise in spectral energy per hop: the onset signal
    private var peak: Float = 1e-3
    private var sinceTempo = 0, sinceBeat = 100
    private(set) var bpm: Double?
    var hopsPerSecond: Double { rate / Double(n) }

    init(rate: Double) {
        self.rate = rate
        window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: 1024, isHalfWindow: false)
    }

    func feed(_ samples: [Float], _ out: (_ levels: [Float], _ beat: Bool) -> Void) {
        pending += samples
        while pending.count >= n {
            let frame = vDSP.multiply(Array(pending[0..<n]), window)
            pending.removeFirst(n)
            var re = [Float](repeating: 0, count: n / 2), im = re, mag = re
            re.withUnsafeMutableBufferPointer { r in
                im.withUnsafeMutableBufferPointer { i in
                    var split = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                    frame.withUnsafeBytes { vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(n / 2)) }
                    fft.forward(input: split, output: &split)
                    vDSP.absolute(split, result: &mag)
                }
            }
            var levels = [Float](repeating: 0, count: Analyzer.bands)
            let lo = 40.0, hi = min(14000.0, rate / 2)
            for b in 0..<Analyzer.bands {
                let f0 = lo * pow(hi / lo, Double(b) / Double(Analyzer.bands)), f1 = lo * pow(hi / lo, Double(b + 1) / Double(Analyzer.bands))
                let i0 = max(1, Int(f0 * Double(n) / rate)), i1 = min(n / 2 - 1, max(i0, Int(f1 * Double(n) / rate)))
                levels[b] = mag[i0...i1].max() ?? 0
            }
            var rise: Float = 0
            for b in 0..<Analyzer.bands {
                let v = log1p(levels[b])
                rise += max(0, v - last[b]); last[b] = v
            }
            flux.append(rise)
            if flux.count > Int(hopsPerSecond * 8) { flux.removeFirst() }
            let recent = flux.suffix(Int(hopsPerSecond))
            let mean = vDSP.mean(Array(recent))
            sinceBeat += 1
            let beat = rise > mean * 1.8 && rise > 1 && sinceBeat > Int(hopsPerSecond * 0.28)
            if beat { sinceBeat = 0 }
            peak = max(peak * 0.995, levels.max() ?? 0, 1e-3)  // slow automatic gain, so quiet songs still move
            out(levels.map { sqrt($0 / peak) }, beat)
            sinceTempo += 1
            if sinceTempo > Int(hopsPerSecond * 2), flux.count >= Int(hopsPerSecond * 6) { sinceTempo = 0; estimate() }
        }
    }

    /// Autocorrelation of the onset signal over the lags of 70 to 170 BPM (slower or faster songs fold into that range).
    private func estimate() {
        let m = vDSP.mean(flux)
        let x = flux.map { $0 - m }
        let energy = vDSP.dot(x, x)
        guard energy > 1 else { return }  // silence
        func corr(_ lag: Int) -> Float { vDSP.dot(Array(x[0..<x.count - lag]), Array(x[lag...])) / Float(x.count - lag) }
        let lags = Int(hopsPerSecond * 60 / 170)...Int((hopsPerSecond * 60 / 70).rounded(.up))
        let scores = lags.map { corr($0) }
        guard let best = scores.indices.max(by: { scores[$0] < scores[$1] }), scores[best] > 0 else { return }
        var lag = Double(lags.lowerBound + best)
        if best > 0, best < scores.count - 1 {  // parabolic peak: a whole hop is ~3 BPM
            let a = scores[best - 1], b = scores[best], c = scores[best + 1]
            if a - 2 * b + c < 0 { lag += Double(0.5 * (a - c) / (a - 2 * b + c)) }
        }
        let now = 60 * hopsPerSecond / lag
        bpm = bpm.map { abs($0 - now) < 8 ? $0 * 0.6 + now * 0.4 : now } ?? now
    }
}

@available(macOS 14.2, *)
final class AudioTap {
    /// (levels, beat, tempo) on the main thread, about 45 times a second.
    var onFrame: ([Float], Bool, Double?) -> Void = { _, _, _ in }
    private var tap = AudioObjectID(kAudioObjectUnknown), device = AudioObjectID(kAudioObjectUnknown)
    private var proc: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "driftlight.audio", qos: .userInitiated)
    var running: Bool { proc != nil }
    /// Mute the player and play its audio through `Karaoke`. Set before `start()`.
    var karaoke = false
    var strong = true  // the second, stronger removal pass; set before `start()`
    private(set) var delay = 0.0  // seconds the karaoke audio runs behind the player, 0 when not in karaoke mode
    /// The default output changed: a karaoke tap still plays to the old device until restarted.
    var onOutputChange: () -> Void = {}

    init() {
        var a = AudioTap.address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &a, .main) { [weak self] _, _ in self?.onOutputChange() }
    }

    private static func outputUID() -> String? {
        var a = address(kAudioHardwarePropertyDefaultOutputDevice), id = AudioObjectID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &id) == noErr else { return nil }
        var b = address(kAudioDevicePropertyDeviceUID), name: Unmanaged<CFString>?, len = UInt32(MemoryLayout<CFString?>.size)
        guard AudioObjectGetPropertyData(id, &b, 0, nil, &len, &name) == noErr else { return nil }
        return name?.takeRetainedValue() as String?
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    /// Core Audio's ids for the music players' processes (their helpers share the bundle id prefix).
    private static func players() -> [AudioObjectID] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var a = address(kAudioHardwarePropertyProcessObjectList), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &a, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.filter { id in
            var b = address(kAudioProcessPropertyBundleID), name: Unmanaged<CFString>?, len = UInt32(MemoryLayout<CFString?>.size)
            guard AudioObjectGetPropertyData(id, &b, 0, nil, &len, &name) == noErr, let s = name?.takeRetainedValue() as String? else { return false }
            return s.hasPrefix("com.spotify.client") || s.hasPrefix("com.apple.Music")
        }
    }

    @discardableResult func start() -> Bool {
        guard !running else { return true }
        let ids = AudioTap.players()
        guard !ids.isEmpty else { return false }
        let desc = CATapDescription(stereoMixdownOfProcesses: ids)
        desc.isPrivate = true
        // .mutedWhenTapped: silent only while we are reading it, so quitting or crashing gives the normal sound back
        desc.muteBehavior = karaoke ? .mutedWhenTapped : .unmuted
        guard AudioHardwareCreateProcessTap(desc, &tap) == noErr else { return false }
        var aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Driftlight tap",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: desc.uuid.uuidString]],
            kAudioAggregateDeviceTapAutoStartKey: true,
        ]
        if karaoke {  // the same device reads the tap and plays to the speakers, on one clock
            guard let out = AudioTap.outputUID() else { stop(); return false }
            aggregate[kAudioAggregateDeviceMainSubDeviceKey] = out
            aggregate[kAudioAggregateDeviceSubDeviceListKey] = [[kAudioSubDeviceUIDKey: out]]
            aggregate[kAudioAggregateDeviceTapListKey] = [[kAudioSubTapUIDKey: desc.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]]
        }
        guard AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &device) == noErr else { stop(); return false }
        var a = AudioTap.address(kAudioTapPropertyFormat), format = AudioStreamBasicDescription(), size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        guard AudioObjectGetPropertyData(tap, &a, 0, nil, &size, &format) == noErr, format.mSampleRate > 0 else { stop(); return false }
        var rate = format.mSampleRate
        if karaoke {
            var r = AudioTap.address(kAudioDevicePropertyNominalSampleRate), n = UInt32(8)
            AudioObjectGetPropertyData(device, &r, 0, nil, &n, &rate)
        }
        var voiceOff: Karaoke?
        if karaoke {
            guard let k = Karaoke(rate: rate, strong: strong) else { stop(); return false }
            voiceOff = k; delay = k.latency
        }
        let analyzer = Analyzer(rate: rate)
        let channels = max(1, Int(format.mChannelsPerFrame))
        let status = AudioDeviceCreateIOProcIDWithBlock(&proc, device, queue) { [weak self] _, input, _, output, _ in
            // with an output device in the aggregate, its own inputs (a headset mic) come first and the tap comes last
            guard let buf = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)).last, let data = buf.mData else { return }
            let all = UnsafeBufferPointer(start: data.assumingMemoryBound(to: Float.self), count: Int(buf.mDataByteSize) / 4)
            let step = buf.mNumberChannels > 1 ? channels : 1  // interleaved stereo: take the left channel
            let mono = stride(from: 0, to: all.count, by: step).map { all[$0] }
            if let k = voiceOff {
                var left = mono, right = step > 1 ? stride(from: 1, to: all.count, by: step).map { all[$0] } : mono
                k.process(&left, &right)
                var channel = 0  // first two output channels get the music, any others stay silent
                for o in UnsafeMutableAudioBufferListPointer(output) {
                    let width = Int(o.mNumberChannels)
                    guard let to = o.mData?.assumingMemoryBound(to: Float.self), width > 0 else { continue }
                    for c in 0..<width {
                        let source = channel == 0 ? left : channel == 1 ? right : []
                        for f in 0..<Int(o.mDataByteSize) / 4 / width { to[f * width + c] = f < source.count ? source[f] : 0 }
                        channel += 1
                    }
                }
            }
            analyzer.feed(mono) { levels, beat in
                let bpm = analyzer.bpm
                DispatchQueue.main.async { self?.onFrame(levels, beat, bpm) }
            }
        }
        guard status == noErr, AudioDeviceStart(device, proc) == noErr else { stop(); return false }
        return true
    }

    func stop() {
        delay = 0
        if let p = proc { AudioDeviceStop(device, p); AudioDeviceDestroyIOProcID(device, p); proc = nil }
        if device != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(device); device = AudioObjectID(kAudioObjectUnknown) }
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap); tap = AudioObjectID(kAudioObjectUnknown) }
    }
}
