import AudioToolbox
import AVFoundation
import Foundation
@preconcurrency import WebRTC

/// Playback-only `RTCAudioDevice` backed by `kAudioUnitSubType_RemoteIO`.
///
/// Unlike WebRTC's default `VoiceProcessingIO` audio device, this never opens
/// the microphone input bus (avoiding TCC microphone prompts/aborts, the orange
/// mic indicator, and AirPods HFP mono downgrade) and outputs true 48 kHz stereo
/// game audio under `AVAudioSession.Category.playback`.
final class PlaybackOnlyAudioDevice: NSObject, RTCAudioDevice, @unchecked Sendable {
    private static let sampleRate: Double = 48_000
    private static let channels: Int = 2
    private static let ioBufferDuration: TimeInterval = 0.005
    private static let outputBus: AudioUnitElement = 0
    private static let inputBus: AudioUnitElement = 1

    // MARK: - RTCAudioDevice Properties

    // Keep input parameters valid (> 0) for libwebrtc's AudioParameters checks,
    // even though recording is never initialized or started.
    let deviceInputSampleRate: Double = PlaybackOnlyAudioDevice.sampleRate
    let inputIOBufferDuration: TimeInterval = PlaybackOnlyAudioDevice.ioBufferDuration
    let inputNumberOfChannels: Int = 1
    let inputLatency: TimeInterval = 0

    let deviceOutputSampleRate: Double = PlaybackOnlyAudioDevice.sampleRate
    private(set) var outputIOBufferDuration: TimeInterval = PlaybackOnlyAudioDevice.ioBufferDuration
    let outputNumberOfChannels: Int = PlaybackOnlyAudioDevice.channels
    var outputLatency: TimeInterval {
        AVAudioSession.sharedInstance().outputLatency
    }

    private(set) var isInitialized = false
    private(set) var isPlayoutInitialized = false
    private(set) var isPlaying = false
    let isRecordingInitialized = false
    let isRecording = false

    // MARK: - Private State (mutated only on WebRTC's native ADM thread)

    private var delegate: (any RTCAudioDeviceDelegate)?
    private var playoutBlock: RTCAudioDeviceGetPlayoutDataBlock?
    private var audioUnit: AudioUnit?
    private var observers: [NSObjectProtocol] = []
    private var wasPlayingBeforeInterruption = false

    // MARK: - Lifecycle

    func initialize(with delegate: any RTCAudioDeviceDelegate) -> Bool {
        guard !isInitialized else { return true }
        self.delegate = delegate
        self.playoutBlock = delegate.getPlayoutData
        isInitialized = true
        registerNotifications()
        return true
    }

    func terminateDevice() -> Bool {
        _ = stopPlayout()
        teardownAudioUnit()
        unregisterNotifications()
        playoutBlock = nil
        delegate = nil
        isInitialized = false
        return true
    }

    // MARK: - Playout

    func initializePlayout() -> Bool {
        guard isInitialized else { return false }
        if isPlayoutInitialized { return true }

        configureAudioSession(active: true)

        var desc = AudioComponentDescription(
            componentType: kAudioUnitType_Output,
            componentSubType: kAudioUnitSubType_RemoteIO,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        guard let component = AudioComponentFindNext(nil, &desc) else {
            return false
        }
        var unit: AudioUnit?
        guard AudioComponentInstanceNew(component, &unit) == noErr, let unit else {
            return false
        }

        // Explicitly enable output and disable input (no microphone access).
        var enableOutput: UInt32 = 1
        var disableInput: UInt32 = 0
        guard AudioUnitSetProperty(
            unit,
            kAudioOutputUnitProperty_EnableIO,
            kAudioUnitScope_Output,
            Self.outputBus,
            &enableOutput,
            UInt32(MemoryLayout<UInt32>.size)
        ) == noErr else {
            AudioComponentInstanceDispose(unit)
            return false
        }
        _ = AudioUnitSetProperty(
            unit,
            kAudioOutputUnitProperty_EnableIO,
            kAudioUnitScope_Input,
            Self.inputBus,
            &disableInput,
            UInt32(MemoryLayout<UInt32>.size)
        )

        // Interleaved 16-bit signed integer PCM, 48 kHz stereo (matches RTCAudioDevice contract).
        let bytesPerSample = UInt32(MemoryLayout<Int16>.size)
        let channelCount = UInt32(Self.channels)
        var format = AudioStreamBasicDescription(
            mSampleRate: Self.sampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: bytesPerSample * channelCount,
            mFramesPerPacket: 1,
            mBytesPerFrame: bytesPerSample * channelCount,
            mChannelsPerFrame: channelCount,
            mBitsPerChannel: bytesPerSample * 8,
            mReserved: 0
        )
        guard AudioUnitSetProperty(
            unit,
            kAudioUnitProperty_StreamFormat,
            kAudioUnitScope_Input,
            Self.outputBus,
            &format,
            UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        ) == noErr else {
            AudioComponentInstanceDispose(unit)
            return false
        }

        var callback = AURenderCallbackStruct(
            inputProc: playbackRenderCallback,
            inputProcRefCon: Unmanaged.passUnretained(self).toOpaque()
        )
        guard AudioUnitSetProperty(
            unit,
            kAudioUnitProperty_SetRenderCallback,
            kAudioUnitScope_Input,
            Self.outputBus,
            &callback,
            UInt32(MemoryLayout<AURenderCallbackStruct>.size)
        ) == noErr else {
            AudioComponentInstanceDispose(unit)
            return false
        }

        guard AudioUnitInitialize(unit) == noErr else {
            AudioComponentInstanceDispose(unit)
            return false
        }

        audioUnit = unit
        let actualDuration = AVAudioSession.sharedInstance().ioBufferDuration
        if actualDuration > 0 {
            outputIOBufferDuration = actualDuration
        }
        isPlayoutInitialized = true
        delegate?.notifyAudioOutputParametersChange()
        return true
    }

    func startPlayout() -> Bool {
        guard isPlayoutInitialized, let unit = audioUnit else { return false }
        if isPlaying { return true }
        configureAudioSession(active: true)
        delegate?.notifyAudioOutputInterrupted()
        guard AudioOutputUnitStart(unit) == noErr else {
            return false
        }
        isPlaying = true
        return true
    }

    func stopPlayout() -> Bool {
        guard isPlaying else { return true }
        if let unit = audioUnit {
            _ = AudioOutputUnitStop(unit)
        }
        isPlaying = false
        delegate?.notifyAudioOutputInterrupted()
        return true
    }

    // MARK: - Recording (disabled)

    func initializeRecording() -> Bool { false }
    func startRecording() -> Bool { false }
    func stopRecording() -> Bool { true }

    // MARK: - Real-Time Render

    fileprivate func render(
        actionFlags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
        timestamp: UnsafePointer<AudioTimeStamp>,
        busNumber: UInt32,
        frameCount: UInt32,
        ioData: UnsafeMutablePointer<AudioBufferList>?
    ) -> OSStatus {
        guard let ioData else { return noErr }
        guard let block = playoutBlock else {
            zero(ioData)
            actionFlags.pointee.insert(.unitRenderAction_OutputIsSilence)
            return noErr
        }
        let status = block(actionFlags, timestamp, Int(busNumber), frameCount, ioData)
        if status != noErr {
            zero(ioData)
            actionFlags.pointee.insert(.unitRenderAction_OutputIsSilence)
        }
        return noErr
    }

    private func zero(_ bufferList: UnsafeMutablePointer<AudioBufferList>) {
        let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
        for buffer in buffers {
            if let data = buffer.mData, buffer.mDataByteSize > 0 {
                memset(data, 0, Int(buffer.mDataByteSize))
            }
        }
    }

    // MARK: - Audio Session & Notifications

    private func configureAudioSession(active: Bool) {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [])
        try? session.setPreferredSampleRate(Self.sampleRate)
        try? session.setPreferredIOBufferDuration(Self.ioBufferDuration)
        if active {
            try? session.setActive(true)
        }
    }

    private func teardownAudioUnit() {
        guard let unit = audioUnit else { return }
        _ = AudioUnitUninitialize(unit)
        _ = AudioComponentInstanceDispose(unit)
        audioUnit = nil
        isPlayoutInitialized = false
    }

    private func registerNotifications() {
        let center = NotificationCenter.default
        let interruption = center.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: nil
        ) { [weak self] note in
            let typeRaw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let type = typeRaw.flatMap(AVAudioSession.InterruptionType.init(rawValue:))
            self?.delegate?.dispatchAsync { [weak self] in
                guard let self, let type else { return }
                switch type {
                case .began:
                    self.wasPlayingBeforeInterruption = self.isPlaying
                    _ = self.stopPlayout()
                case .ended:
                    if self.wasPlayingBeforeInterruption {
                        self.wasPlayingBeforeInterruption = false
                        _ = self.startPlayout()
                    }
                @unknown default:
                    break
                }
            }
        }
        let route = center.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.delegate?.dispatchAsync { [weak self] in
                guard let self, self.isInitialized else { return }
                let actual = AVAudioSession.sharedInstance().ioBufferDuration
                if actual > 0 {
                    self.outputIOBufferDuration = actual
                }
                self.delegate?.notifyAudioOutputInterrupted()
                self.delegate?.notifyAudioOutputParametersChange()
            }
        }
        observers = [interruption, route]
    }

    private func unregisterNotifications() {
        let center = NotificationCenter.default
        for obs in observers {
            center.removeObserver(obs)
        }
        observers.removeAll()
    }
}

private func playbackRenderCallback(
    inRefCon: UnsafeMutableRawPointer,
    ioActionFlags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
    inTimeStamp: UnsafePointer<AudioTimeStamp>,
    inBusNumber: UInt32,
    inNumberFrames: UInt32,
    ioData: UnsafeMutablePointer<AudioBufferList>?
) -> OSStatus {
    let device = Unmanaged<PlaybackOnlyAudioDevice>.fromOpaque(inRefCon).takeUnretainedValue()
    return device.render(
        actionFlags: ioActionFlags,
        timestamp: inTimeStamp,
        busNumber: inBusNumber,
        frameCount: inNumberFrames,
        ioData: ioData
    )
}
