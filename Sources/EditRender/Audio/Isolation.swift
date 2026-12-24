import AudioToolbox
import EditCore
import Foundation

/// The voice isolation of macOS, the one it uses in calls: it has learned what voices sound like and leaves out everything else.
/// Making one takes a tenth of a second, so they are kept and used again.
final class Isolator {
    /// Samples a voice comes out later than it went in. (It says one more: so late would be the sound that it leaves as it is.)
    static let delay = Isolator()?.late ?? 0
    private static let lock = NSLock()
    private static var idle: [Isolator] = []

    private let unit: AudioUnit
    private let list = AudioBufferList.allocate(maximumBuffers: 2)
    private var stamp = AudioTimeStamp()
    private var late = 0
    /// What goes in.
    private let input = Stereo(SoundUnit.size)

    static func take() -> Isolator? {
        lock.lock(); defer { lock.unlock() }
        return idle.popLast() ?? Isolator()
    }

    /// For the next one who needs it, as fresh as new.
    func giveBack() {
        AudioUnitReset(unit, kAudioUnitScope_Global, 0)
        stamp.mSampleTime = 0
        Isolator.lock.lock(); defer { Isolator.lock.unlock() }
        if Isolator.idle.count < 8 { Isolator.idle.append(self) }
    }

    /// nil on a Mac that doesn't have it.
    private init?() {
        var what = AudioComponentDescription(componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_AUSoundIsolation, componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0), made: AudioUnit?
        guard let c = AudioComponentFindNext(nil, &what), AudioComponentInstanceNew(c, &made) == 0, let made else { return nil }
        unit = made
        stamp.mFlags = .sampleTimeValid
        func set<T>(_ id: AudioUnitPropertyID, _ scope: AudioUnitScope, _ value: T) -> Bool {
            withUnsafeBytes(of: value) { AudioUnitSetProperty(unit, id, scope, 0, $0.baseAddress!, UInt32($0.count)) == 0 }
        }
        let format = AudioStreamBasicDescription(mSampleRate: Mixer.rate, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved,
                                                 mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        let feed = AURenderCallbackStruct(inputProc: { me, _, _, _, count, out in
            let input = Unmanaged<Stereo>.fromOpaque(me).takeUnretainedValue(), out = UnsafeMutableAudioBufferListPointer(out)
            for (i, x) in [input.l, input.r].enumerated() where i < out?.count ?? 0 { out?[i].mData?.assumingMemoryBound(to: Float.self).copy(x, min(Int(count), input.count)) }
            return 0
        }, inputProcRefCon: Unmanaged.passUnretained(input).toOpaque())
        var seconds = 0.0, size = UInt32(MemoryLayout<Double>.size)
        guard set(kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, format), set(kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, format),
              set(kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, UInt32(SoundUnit.size)), set(kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, feed),
              AudioUnitInitialize(unit) == 0,
              AudioUnitSetParameter(unit, kAUSoundIsolationParam_SoundToIsolate, kAudioUnitScope_Global, 0, Float(kAUSoundIsolationSoundType_Voice), 0) == 0,
              AudioUnitSetParameter(unit, kAUSoundIsolationParam_WetDryMixPercent, kAudioUnitScope_Global, 0, 100, 0) == 0,
              AudioUnitGetProperty(unit, kAudioUnitProperty_Latency, kAudioUnitScope_Global, 0, &seconds, &size) == 0 else { return nil }
        late = max(0, Int((seconds * Mixer.rate).rounded()) - 1)
    }
    deinit {
        AudioUnitUninitialize(unit)
        AudioComponentInstanceDispose(unit)
        free(list.unsafeMutablePointer)
    }

    /// Replaces 256 samples by the voice in those `delay` samples ago. False when it couldn't, and nothing was changed.
    func run(_ l: Samples, _ r: Samples) -> Bool {
        let n = SoundUnit.size
        input.l.copy(l, n); input.r.copy(r, n)
        for (i, x) in [l, r].enumerated() { list[i] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(n * 4), mData: x) }
        var flags = AudioUnitRenderActionFlags()
        let isDone = AudioUnitRender(unit, &flags, &stamp, 0, UInt32(n), list.unsafeMutablePointer) == 0
        stamp.mSampleTime += Double(n)
        return isDone
    }
}

final class IsolationUnit: SoundUnit {
    private let isolator = Isolator.take()
    /// The sound as it was, for what stays of it.
    private let past = Past(Isolator.delay)
    deinit { isolator?.giveBack() }

    override var delay: Int { isolator == nil ? 0 : Isolator.delay }
    /// It listens for a while before it is sure.
    override func memory(_ p: ParamValues) -> Double { 2 }

    override func run(_ l: Samples, _ r: Samples, _ m: Moment) -> Bool {
        guard let isolator else { return true }
        past.add(l, r)
        /// How much of the voice, and of all there was, makes up what is wanted.
        func parts(_ p: ParamValues) -> (voice: Double, all: Double) {
            let a = p["amount"] / 100, left = (1 - a) * (1 - a)
            return p.text("keep") == "voice" ? (1 - left, left) : (-a, 1)
        }
        let from = parts(m.from), to = parts(m.to), isDone = isolator.run(l, r)
        if isDone { SoundUnit.scale(l, r, from.voice, to.voice) } else { l.clear(SoundUnit.size); r.clear(SoundUnit.size) }
        for (x, y) in [(past.l, l), (past.r, r)] { SoundUnit.add(x - Isolator.delay, to: y, isDone ? from.all : 1, isDone ? to.all : 1) }
        return true
    }
}
