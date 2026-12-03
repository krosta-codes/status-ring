import CoreAudio
import Foundation

/// Master output: one global process tap (everything except the excluded processes), muted at the
/// source and replayed to the master device through a private aggregate at unity gain.
/// IO always runs while the engine exists (a stopped IO releases the mute, so there is no pause).
/// The output gain starts at 0; `fadeIn()` / `fadeOut(completion:)` ramp it over 15 ms so two engines
/// can swap without a level jump (two muted global taps both pass the full signal while they overlap).
/// `excludedProcessObjects` must contain Status Ring's own process object, or the tap captures and
/// mutes Status Ring's own output. Private taps and aggregates disappear with the process.
@available(macOS 14.2, *)
final class MasterTapEngine {
    let targetUID: String
    let excludedProcessObjects: [AudioObjectID]

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var ioProc: AudioDeviceIOProcID?
    private(set) var isRunning = false

    /// Shared with the IO thread: [0] target gain, [1] current gain, [2] input peak, [3] output peak,
    /// [4] gain step per frame (set before IO starts).
    private let shared: UnsafeMutablePointer<Float>

    private static let bufferFrames: UInt32 = 512
    static let fadeSeconds: Double = 0.015

    init(targetUID: String, excludedProcessObjects: [AudioObjectID]) {
        self.targetUID = targetUID
        self.excludedProcessObjects = excludedProcessObjects
        shared = .allocate(capacity: 5)
        shared.initialize(repeating: 0, count: 5)
        shared[4] = Float(1.0 / (Self.fadeSeconds * 48_000))
    }

    deinit {
        stop()
        shared.deallocate()
    }

    /// Max input and output peak since the last read; reading resets both.
    var peaks: (input: Float, output: Float) {
        let result = (input: shared[2], output: shared[3])
        shared[2] = 0
        shared[3] = 0
        return result
    }

    /// Ramps the output gain to 1 over 15 ms. Only writes the shared pointer.
    func fadeIn() {
        shared[0] = 1
    }

    /// Ramps the output gain to 0 over 15 ms, then calls `completion` on the main queue
    /// (the caller then calls `stop()`). Without running IO the ramp cannot advance, so it completes at once.
    func fadeOut(completion: @escaping () -> Void) {
        shared[0] = 0
        let wait = isRunning ? Self.fadeSeconds + 0.010 : 0
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: completion)
    }

    /// Status Ring's own process object (D11): the entry of the audio process list for `getpid()`.
    /// Exists from the process's first CoreAudio call, so it is available before the first tap.
    static func ownProcessObject() -> AudioObjectID? {
        var pid = getpid()
        var addr = CAQuery.address(kAudioHardwarePropertyTranslatePIDToProcessObject)
        var object = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(CAQuery.system, &addr, UInt32(MemoryLayout<pid_t>.size), &pid, &size, &object)
        if status == noErr, object != kAudioObjectUnknown { return object }
        for candidate in CAQuery.objects(CAQuery.system, kAudioHardwarePropertyProcessObjectList) {
            if CAQuery.value(candidate, kAudioProcessPropertyPID, initial: Int32(-1)) == pid { return candidate }
        }
        return nil
    }

    func start() throws {
        guard !isRunning else { return }
        if UserDefaults.standard.bool(forKey: "appAudioDebug") && UserDefaults.standard.bool(forKey: "appAudioDebugFailMaster") {
            throw CAError(step: "debug fault injection", status: kAudioHardwareUnspecifiedError)
        }
        guard let device = Self.device(uid: targetUID) else {
            throw CAError(step: "find target device '\(targetUID)'", status: kAudioHardwareBadDeviceError)
        }

        let tap = CATapDescription(stereoGlobalTapButExcludeProcesses: excludedProcessObjects)
        tap.name = "Status Ring master"
        tap.isPrivate = true
        tap.muteBehavior = .mutedWhenTapped

        do {
            try check(AudioHardwareCreateProcessTap(tap, &tapID), "create master tap")

            let description: [String: Any] = [
                kAudioAggregateDeviceNameKey: "Status Ring master",
                kAudioAggregateDeviceUIDKey: "com.jurek.statusring.master.\(UUID().uuidString)",
                kAudioAggregateDeviceMainSubDeviceKey: targetUID,
                kAudioAggregateDeviceClockDeviceKey: targetUID,
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceIsStackedKey: false,
                kAudioAggregateDeviceTapAutoStartKey: true,
                kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: targetUID]],
                kAudioAggregateDeviceTapListKey: [[
                    kAudioSubTapUIDKey: tap.uuid.uuidString,
                    kAudioSubTapDriftCompensationKey: true,
                ]],
            ]
            try check(AudioHardwareCreateAggregateDevice(description as CFDictionary, &aggregateID), "create master aggregate")

            var frames = Self.bufferFrames
            var addr = CAQuery.address(kAudioDevicePropertyBufferFrameSize)
            AudioObjectSetPropertyData(aggregateID, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &frames)

            let rate = CAQuery.value(aggregateID, kAudioDevicePropertyNominalSampleRate, initial: Float64(48_000)) ?? 48_000
            shared[4] = Float(1.0 / (Self.fadeSeconds * max(rate, 8_000)))

            let s = shared
            try check(AudioDeviceCreateIOProcIDWithBlock(&ioProc, aggregateID, nil) { _, inData, _, outData, _ in
                MasterTapEngine.render(inData, outData, s)
            }, "create master IOProc")

            // The device's own input streams are not needed: switch them off so no mic data is read.
            let interfaceStreams = CAQuery.objects(device, kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput).count
            setInterfaceInputs(on: false, interfaceStreams: interfaceStreams)

            shared[1] = 0
            shared[2] = 0
            shared[3] = 0
            try check(AudioDeviceStart(aggregateID, ioProc), "start master IO")
            isRunning = true
        } catch {
            stop()
            throw error
        }
    }

    func stop() {
        if let ioProc, aggregateID != kAudioObjectUnknown {
            AudioDeviceStop(aggregateID, ioProc)
            AudioDeviceDestroyIOProcID(aggregateID, ioProc)
        }
        ioProc = nil
        if aggregateID != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggregateID) }
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        tapID = AudioObjectID(kAudioObjectUnknown)
        isRunning = false
    }

    private static func device(uid: String) -> AudioObjectID? {
        CAQuery.objects(CAQuery.system, kAudioHardwarePropertyDevices).first {
            CAQuery.string($0, kAudioDevicePropertyDeviceUID) == uid
        }
    }

    /// Switches the target device's own input streams off for our IOProc; the tap always stays on.
    private func setInterfaceInputs(on: Bool, interfaceStreams: Int) {
        guard let ioProc else { return }
        let streams = CAQuery.objects(aggregateID, kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput)
        guard streams.count > 1 else { return }
        let size = MemoryLayout<AudioHardwareIOProcStreamUsage>.size + MemoryLayout<UInt32>.size * (streams.count - 1)
        let raw = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: MemoryLayout<AudioHardwareIOProcStreamUsage>.alignment)
        defer { raw.deallocate() }
        let usage = raw.bindMemory(to: AudioHardwareIOProcStreamUsage.self, capacity: 1)
        usage.pointee.mIOProc = unsafeBitCast(ioProc, to: UnsafeMutableRawPointer.self)
        usage.pointee.mNumberStreams = UInt32(streams.count)
        let flags = raw.advanced(by: MemoryLayout<AudioHardwareIOProcStreamUsage>.offset(of: \.mStreamIsOn)!)
            .bindMemory(to: UInt32.self, capacity: streams.count)
        for i in 0..<streams.count { flags[i] = (i >= interfaceStreams || on) ? 1 : 0 }
        var addr = CAQuery.address(kAudioDevicePropertyIOProcStreamUsage, kAudioObjectPropertyScopeInput)
        AudioObjectSetPropertyData(aggregateID, &addr, 0, nil, UInt32(size), raw)
    }

    /// Real-time thread: no allocation, no locks, no logging. Copies the stereo tap to output
    /// channels 1/2 with a per-sample linear gain ramp toward the target (equal-gain crossfade).
    private static func render(_ inData: UnsafePointer<AudioBufferList>,
                               _ outData: UnsafeMutablePointer<AudioBufferList>,
                               _ s: UnsafeMutablePointer<Float>) {
        let outs = UnsafeMutableAudioBufferListPointer(outData)
        for buffer in outs { if let p = buffer.mData { memset(p, 0, Int(buffer.mDataByteSize)) } }

        let ins = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inData))
        // The single tap is always the last input buffer, whether or not the device streams are listed.
        guard ins.count > 0 else { return }
        let tapBuffer = ins[ins.count - 1]
        guard let src = tapBuffer.mData?.assumingMemoryBound(to: Float.self) else { return }
        let inChannels = Int(tapBuffer.mNumberChannels)
        guard inChannels > 0 else { return }
        let frames = Int(tapBuffer.mDataByteSize) / (MemoryLayout<Float>.size * inChannels)

        let target = s[0]
        let start = s[1]
        let step = s[4]
        var end = start
        var inPeak: Float = 0
        var outPeak: Float = 0

        // Walk output channels across buffers (works for interleaved and non-interleaved layouts).
        // Every channel replays the same gain ramp from `start`; `end` is the value after the buffer.
        var channel = 0
        for buffer in outs {
            let outChannels = Int(buffer.mNumberChannels)
            guard let dst = buffer.mData?.assumingMemoryBound(to: Float.self) else {
                channel += outChannels; continue
            }
            let outFrames = min(frames, Int(buffer.mDataByteSize) / (MemoryLayout<Float>.size * max(outChannels, 1)))
            for c in 0..<outChannels where channel + c < 2 {
                let srcChannel = min(channel + c, inChannels - 1)
                var g = start
                for f in 0..<outFrames {
                    if g < target { g = min(g + step, target) } else if g > target { g = max(g - step, target) }
                    let x = src[f * inChannels + srcChannel]
                    let y = x * g
                    dst[f * outChannels + c] = y
                    inPeak = max(inPeak, abs(x))
                    outPeak = max(outPeak, abs(y))
                }
                end = g
            }
            channel += outChannels
        }
        s[1] = end
        s[2] = max(s[2], inPeak)
        s[3] = max(s[3], outPeak)
    }
}
