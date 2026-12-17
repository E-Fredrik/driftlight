// Vocal reduction: Apple's on-device voice isolator (AUSoundIsolation) finds the voice, which is subtracted from the song.
// The isolator is built for speech, so it takes out less of a sung voice than of a spoken one.
import Accelerate
import AudioToolbox
import AVFoundation

/// Stereo in, stereo out with the voice reduced, `latency` seconds later. Not thread safe: one audio queue.
final class Karaoke {
    static let maxFrames = 4096
    private(set) var latency = 0.0
    private var unit: AudioUnit?
    // fixed buffers, because the isolator reads and writes them through pointers while we hold them
    private let input = (0..<2).map { _ in UnsafeMutablePointer<Float>.allocate(capacity: Karaoke.maxFrames) }
    private let voice = (0..<2).map { _ in UnsafeMutablePointer<Float>.allocate(capacity: Karaoke.maxFrames) }
    private var held: [[Float]] = []  // the original, delayed to line up with the isolated voice
    private var at = 0
    private var time = 0.0
    private var cleaner: VocalMask?  // the second pass of the strong setting

    init?(rate: Double, strong: Bool = false) {
        var d = AudioComponentDescription(componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_AUSoundIsolation,
                                          componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
        guard let c = AudioComponentFindNext(nil, &d), AudioComponentInstanceNew(c, &unit) == noErr, let u = unit else { return nil }
        var format = AudioStreamBasicDescription(mSampleRate: rate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved,
            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        let size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var frames = UInt32(Karaoke.maxFrames)
        var callback = AURenderCallbackStruct(inputProc: { ref, _, _, _, count, buffers in
            let me = Unmanaged<Karaoke>.fromOpaque(ref).takeUnretainedValue()
            guard let out = buffers else { return noErr }
            for (ch, b) in UnsafeMutableAudioBufferListPointer(out).enumerated() where ch < 2 {
                if let to = b.mData { memcpy(to, me.input[ch], Int(count) * 4) }
            }
            return noErr
        }, inputProcRefCon: Unmanaged.passUnretained(self).toOpaque())
        guard AudioUnitSetProperty(u, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &format, size) == noErr,
              AudioUnitSetProperty(u, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 0, &format, size) == noErr,
              AudioUnitSetProperty(u, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &frames, 4) == noErr,
              AudioUnitSetProperty(u, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &callback, UInt32(MemoryLayout<AURenderCallbackStruct>.size)) == noErr else { return nil }
        var kind = kAUSoundIsolationSoundType_Voice
        if #available(macOS 15.0, *) { kind = kAUSoundIsolationSoundType_HighQualityVoice }  // clearly better, 0.13 s instead of 0.08; set before initialize, or the latency is wrong
        AudioUnitSetParameter(u, kAUSoundIsolationParam_SoundToIsolate, kAudioUnitScope_Global, 0, AudioUnitParameterValue(kind), 0)
        AudioUnitSetParameter(u, kAUSoundIsolationParam_WetDryMixPercent, kAudioUnitScope_Global, 0, 100, 0)
        guard AudioUnitInitialize(u) == noErr else { return nil }
        var seconds = 0.0, n = UInt32(8)
        guard AudioUnitGetProperty(u, kAudioUnitProperty_Latency, kAudioUnitScope_Global, 0, &seconds, &n) == noErr, seconds > 0 else { return nil }
        latency = seconds
        held = [[Float]](repeating: [Float](repeating: 0, count: Int((seconds * rate).rounded())), count: 2)
        if strong {
            cleaner = VocalMask(rate: rate)
            latency += Double(VocalMask.size) / rate
        }
    }

    deinit {
        if let u = unit { AudioUnitUninitialize(u); AudioComponentInstanceDispose(u) }
        (input + voice).forEach { $0.deallocate() }
    }

    /// Replaces `left` and `right` with the reduced-voice version of earlier samples. A render error gives the delayed original.
    func process(_ left: inout [Float], _ right: inout [Float]) {
        var start = 0
        while start < left.count {
            let n = min(Karaoke.maxFrames, left.count - start)
            for i in 0..<n { input[0][i] = left[start + i]; input[1][i] = right[start + i] }
            render(n)
            var p = at
            for i in 0..<n {
                let l = held[0][p], r = held[1][p]
                held[0][p] = input[0][i]; held[1][p] = input[1][i]
                left[start + i] = l - voice[0][i]; right[start + i] = r - voice[1][i]
                p += 1; if p == held[0].count { p = 0 }
            }
            at = p
            cleaner?.process(&left, &right, voice[0], voice[1], start: start, count: n)
            start += n
        }
    }

    private func render(_ n: Int) {
        guard let u = unit else { return }
        var flags = AudioUnitRenderActionFlags()
        var stamp = AudioTimeStamp()
        stamp.mSampleTime = time; stamp.mFlags = .sampleTimeValid
        time += Double(n)
        let list = AudioBufferList.allocate(maximumBuffers: 2)
        defer { free(list.unsafeMutablePointer) }
        for ch in 0..<2 { list[ch] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(n * 4), mData: voice[ch]) }
        let ok = AudioUnitRender(u, &flags, &stamp, 0, UInt32(n), list.unsafeMutablePointer) == noErr
        for ch in 0..<2 {
            if !ok { voice[ch].update(repeating: 0, count: n) }  // subtract nothing: the original plays
            else if let p = list[ch].mData, p != UnsafeMutableRawPointer(voice[ch]) { memcpy(voice[ch], p, n * 4) }  // it may hand back its own buffer
        }
    }
}

/// What subtracting the voice leaves behind, turned down frequency by frequency. Two clues: how much of that frequency
/// the isolator called voice, and (only while someone is singing) whether it sits in the middle of the stereo picture,
/// where lead vocals are mixed. Bass is left alone. Output is `size` samples late.
final class VocalMask {
    static let size = 4096
    private static let hop = 1024, half = 2048
    private let fft = vDSP.FFT(log2n: 12, radix: .radix2, ofType: DSPSplitComplex.self)!
    private let window = (0..<VocalMask.size).map { Float(sin(Double.pi * Double($0) / Double(VocalMask.size))) }  // applied twice: overlaps add to 2
    private let low: Int, high: Int
    private var recent = [[Float]](repeating: [Float](repeating: 0, count: VocalMask.size), count: 4)  // left, right, voice left, voice right
    private var sum = [[Float]](repeating: [Float](repeating: 0, count: VocalMask.size), count: 2)
    private var ready = [[Float]](repeating: [Float](repeating: 0, count: VocalMask.hop), count: 2)
    private var filled = 0
    private var singing: Float = 0

    init(rate: Double) {
        low = Int(150 * Double(VocalMask.size) / rate)
        high = min(VocalMask.half - 1, Int(11000 * Double(VocalMask.size) / rate))
    }

    func process(_ left: inout [Float], _ right: inout [Float], _ voiceLeft: UnsafeMutablePointer<Float>, _ voiceRight: UnsafeMutablePointer<Float>, start: Int, count: Int) {
        for i in 0..<count {
            let at = VocalMask.size - VocalMask.hop + filled
            recent[0][at] = left[start + i]; recent[1][at] = right[start + i]; recent[2][at] = voiceLeft[i]; recent[3][at] = voiceRight[i]
            left[start + i] = ready[0][filled]; right[start + i] = ready[1][filled]
            filled += 1
            if filled == VocalMask.hop { block(); filled = 0 }
        }
    }

    private func spectrum(_ x: [Float]) -> (re: [Float], im: [Float]) {
        let w = vDSP.multiply(x, window)
        var re = [Float](repeating: 0, count: VocalMask.half), im = re
        re.withUnsafeMutableBufferPointer { r in
            im.withUnsafeMutableBufferPointer { i in
                var split = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                w.withUnsafeBytes { vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(VocalMask.half)) }
                fft.forward(input: split, output: &split)
            }
        }
        return (re, im)
    }

    private func signal(_ re: inout [Float], _ im: inout [Float]) -> [Float] {
        var out = [Float](repeating: 0, count: VocalMask.size)
        re.withUnsafeMutableBufferPointer { r in
            im.withUnsafeMutableBufferPointer { i in
                var split = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                fft.inverse(input: split, output: &split)
                out.withUnsafeMutableBytes { vDSP_ztoc(&split, 1, $0.bindMemory(to: DSPComplex.self).baseAddress!, 2, vDSP_Length(VocalMask.half)) }
            }
        }
        return vDSP.multiply(1 / Float(4 * VocalMask.size), vDSP.multiply(out, window))  // vDSP's scaling, then the overlap
    }

    private func block() {
        var l = spectrum(recent[0]), r = spectrum(recent[1])
        let vl = spectrum(recent[2]), vr = spectrum(recent[3])
        var voice = [Float](repeating: 0, count: VocalMask.half), rest = voice
        var voiceSum: Float = 0, allSum: Float = 0
        for k in low...high {
            voice[k] = hypot(vl.re[k], vl.im[k]) + hypot(vr.re[k], vr.im[k])
            rest[k] = hypot(l.re[k], l.im[k]) + hypot(r.re[k], r.im[k])
            voiceSum += voice[k]; allSum += voice[k] + rest[k]
        }
        // is anyone singing right now? rises at once, falls over a few blocks so word endings are caught
        let now = min(1, max(0, (voiceSum / max(allSum, 1e-9) - 0.08) / 0.2))
        singing = max(now, singing * 0.8)
        for k in low...high {
            let power = l.re[k] * l.re[k] + l.im[k] * l.im[k] + r.re[k] * r.re[k] + r.im[k] * r.im[k]
            let middle = max(0, 2 * (l.re[k] * r.re[k] + l.im[k] * r.im[k]) / max(power, 1e-12))  // 1 = same in both ears
            let called = max(0, 1 - 1.5 * voice[k] / max(voice[k] + rest[k], 1e-9))
            let gain = max(0.03, called * (1 - 0.95 * singing * middle * middle * middle))
            l.re[k] *= gain; l.im[k] *= gain; r.re[k] *= gain; r.im[k] *= gain
        }
        let cleaned = [signal(&l.re, &l.im), signal(&r.re, &r.im)]
        for c in 0..<2 {
            for i in 0..<VocalMask.size { sum[c][i] += cleaned[c][i] }
            ready[c] = Array(sum[c][0..<VocalMask.hop])
            sum[c].removeFirst(VocalMask.hop); sum[c] += [Float](repeating: 0, count: VocalMask.hop)
        }
        for c in 0..<4 { recent[c].removeFirst(VocalMask.hop); recent[c] += [Float](repeating: 0, count: VocalMask.hop) }
    }
}

// MARK: - check (--test-karaoke)

/// A synthetic stereo song with a sung `say` voice (with echo) that comes and goes, pushed through `Karaoke` in uneven
/// chunks. Kick and bass sit in the middle like the voice does; chords are spread left and right.
func testKaraoke() -> Bool {
    let file = NSTemporaryDirectory() + "driftlight-voice.aiff"
    defer { try? FileManager.default.removeItem(atPath: file) }
    let say = Process()
    say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
    say.arguments = ["-v", "Good News", "-o", file, "you are so soft nothing about you ever hurts me, I keep on singing all night long until the morning comes again"]
    guard (try? say.run()) != nil else { print("karaoke check: cannot run say"); return false }
    say.waitUntilExit()
    var bad = 0
    for (rate, strong) in [(44100.0, false), (48000.0, false), (44100.0, true), (48000.0, true)] {
        let n = Int(rate) * 16
        guard let f = try? AVAudioFile(forReading: URL(fileURLWithPath: file)),
              let inb = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length)), (try? f.read(into: inb)) != nil,
              let mono = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let conv = AVAudioConverter(from: f.processingFormat, to: mono),
              let out = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: AVAudioFrameCount(n * 2)),
              let k = Karaoke(rate: rate, strong: strong) else { print("karaoke check: setup failed at \(rate)"); return false }
        var fed = false
        conv.convert(to: out, error: nil) { _, status in
            if fed { status.pointee = .endOfStream; return nil }
            fed = true; status.pointee = .haveData; return inb
        }
        let sung = Array(UnsafeBufferPointer(start: out.floatChannelData![0], count: Int(out.frameLength)))
        guard !sung.isEmpty else { print("karaoke check: empty voice"); return false }
        let gain = 0.12 / sqrt(sung.reduce(0) { $0 + $1 * $1 } / Float(sung.count))
        // the voice sings for 3 s, then rests for 1 s
        func singing(_ i: Int) -> Bool { (Double(i) / rate).truncatingRemainder(dividingBy: 4) < 3 }
        let dry = (0..<n).map { singing($0) ? sung[$0 % sung.count] * gain : 0 }
        func echo(_ delay: Double, _ i: Int) -> Float { let j = i - Int(delay * rate); return j >= 0 ? dry[j] : 0 }
        let voice = [(0..<n).map { dry[$0] + 0.2 * echo(0.037, $0) + 0.1 * echo(0.11, $0) },
                     (0..<n).map { dry[$0] + 0.2 * echo(0.053, $0) + 0.1 * echo(0.13, $0) }]
        let music = [[220.0, 277.2, 1318.5], [329.6, 440.0, 1661.2]].map { chord in
            (0..<n).map { i -> Float in
                let t = Double(i) / rate, beat = t.truncatingRemainder(dividingBy: 0.5)
                var s = sin(2 * .pi * 55 * beat) * exp(-beat * 18) * 0.3
                for hz in chord { s += (sin(2 * .pi * hz * t) + 0.4 * sin(4 * .pi * hz * t)) * 0.05 }
                return Float(s)
            }
        }
        var audio = [0, 1].map { zip(music[$0], voice[$0]).map(+) }
        var from = 0, step = 0
        let sizes = [512, 1, 471, 9000, 256]
        let started = Date()
        while from < n {
            let to = min(n, from + sizes[step % sizes.count]); step += 1
            var l = Array(audio[0][from..<to]), r = Array(audio[1][from..<to])
            k.process(&l, &r)
            audio[0].replaceSubrange(from..<to, with: l); audio[1].replaceSubrange(from..<to, with: r)
            from = to
        }
        let speed = 16 / Date().timeIntervalSince(started)
        let lag = Int((k.latency * rate).rounded())
        var voiceEnergy: Float = 0, errorSinging: Float = 0, musicEnergy: Float = 0, errorResting: Float = 0
        for c in 0..<2 {
            for i in Int(rate / 2)..<(n - lag) {
                let e = audio[c][i + lag] - music[c][i]
                let second = (Double(i) / rate).truncatingRemainder(dividingBy: 4)
                if second < 3 { voiceEnergy += voice[c][i] * voice[c][i]; errorSinging += e * e }
                else if second > 3.4 { musicEnergy += music[c][i] * music[c][i]; errorResting += e * e }
            }
        }
        // while singing: everything that is not the backing track (leftover voice and damage), against the voice
        let leftDB = 10 * log10(errorSinging / voiceEnergy), restDB = 10 * log10(errorResting / musicEnergy)
        let ok = leftDB < (strong ? -8 : -4) && restDB < -12 && speed > 4 && audio[0].allSatisfy(\.isFinite)
        if !ok { bad += 1 }
        print(String(format: "karaoke %.0f Hz %@: delay %.3f s, unwanted while singing %.1f dB, change while resting %.1f dB, %.0fx real time %@",
                     rate, strong ? "strong" : "normal", k.latency, leftDB, restDB, speed, ok ? "ok" : "FAIL"))
    }
    return bad == 0
}
