import AVFoundation
import Foundation
import PlaycastCore
@preconcurrency import WebRTC

/// Native WebRTC peer connection wrapper using `stasel/WebRTC`.
/// Configures stereo playback-only audio (no microphone / voice-chat downgrade),
/// hardware VideoToolbox H.264 decoding, and unordered binary controller input.
final class WebRTCStreamClient: NSObject, @unchecked Sendable {
    enum ConnectionState: Equatable, Sendable {
        case idle
        case connecting
        case connected
        case disconnected
        case failed
    }

    private static let audioDevice = PlaybackOnlyAudioDevice()

    private static let factory: RTCPeerConnectionFactory = {
        RTCInitializeSSL()
        configurePlaybackAudioSession()
        let encoderFactory = RTCDefaultVideoEncoderFactory()
        let decoderFactory = RTCDefaultVideoDecoderFactory()
        return RTCPeerConnectionFactory(
            encoderFactory: encoderFactory,
            decoderFactory: decoderFactory,
            audioDevice: audioDevice
        )
    }()

    /// Switches WebRTC's audio session from `.playAndRecord`/`.voiceChat` to `.playback`/`.default`
    /// so game audio plays in full stereo without activating the microphone or degrading AirPods.
    static func configurePlaybackAudioSession() {
        let config = RTCAudioSessionConfiguration.webRTC()
        config.category = AVAudioSession.Category.playback.rawValue
        config.categoryOptions = []
        config.mode = AVAudioSession.Mode.default.rawValue
        RTCAudioSessionConfiguration.setWebRTC(config)

        let rtcAudio = RTCAudioSession.sharedInstance()
        rtcAudio.lockForConfiguration()
        defer { rtcAudio.unlockForConfiguration() }
        try? rtcAudio.setConfiguration(config, active: true)
    }

    private let lock = NSLock()
    private var peerConnection: RTCPeerConnection?
    private var inputChannel: RTCDataChannel?
    private var pendingCandidates: [RTCIceCandidate] = []
    private var hasRemoteDescription = false
    private var lastVideoSample: (timestampUs: Double, bytes: Double, jbDelay: Double, jbEmitted: Double)?

    var onLocalCandidate: (@Sendable (ICECandidatePayload) -> Void)?
    var onConnectionState: (@Sendable (ConnectionState) -> Void)?
    var onVideoTrack: (@Sendable (RTCVideoTrack?) -> Void)?
    var onInputChannelReady: (@Sendable (Bool) -> Void)?

    func start(iceServers: [ICEServerConfig]) {
        close()
        Self.configurePlaybackAudioSession()

        let rtcConfig = RTCConfiguration()
        rtcConfig.iceServers = iceServers.map { server in
            RTCIceServer(
                urlStrings: server.urls,
                username: server.username,
                credential: server.credential
            )
        }
        rtcConfig.bundlePolicy = .maxBundle
        rtcConfig.sdpSemantics = .unifiedPlan
        rtcConfig.continualGatheringPolicy = .gatherOnce
        rtcConfig.tcpCandidatePolicy = .enabled

        let constraints = RTCMediaConstraints(
            mandatoryConstraints: nil,
            optionalConstraints: ["DtlsSrtpKeyAgreement": kRTCMediaConstraintsValueTrue]
        )

        guard let pc = Self.factory.peerConnection(with: rtcConfig, constraints: constraints, delegate: self) else {
            onConnectionState?(.failed)
            return
        }
        lock.withLock {
            self.peerConnection = pc
            self.hasRemoteDescription = false
            self.pendingCandidates.removeAll()
            self.lastVideoSample = nil
        }
        onConnectionState?(.connecting)
    }

    func handleOffer(sdp: String) async throws -> String {
        guard let pc = lock.withLock({ peerConnection }) else {
            throw NSError(domain: "Playcast.WebRTC", code: 1, userInfo: [NSLocalizedDescriptionKey: "No peer connection"])
        }
        let offer = RTCSessionDescription(type: .offer, sdp: sdp)
        try await pc.setRemoteDescription(offer)

        let queued = lock.withLock { () -> [RTCIceCandidate] in
            hasRemoteDescription = true
            let items = pendingCandidates
            pendingCandidates.removeAll()
            return items
        }
        for candidate in queued {
            try? await pc.add(candidate)
        }

        let constraints = RTCMediaConstraints(
            mandatoryConstraints: [
                kRTCMediaConstraintsOfferToReceiveVideo: kRTCMediaConstraintsValueTrue,
                kRTCMediaConstraintsOfferToReceiveAudio: kRTCMediaConstraintsValueTrue,
            ],
            optionalConstraints: nil
        )
        let answer = try await pc.answer(for: constraints)
        let stereoSDP = SDPHelper.enableOpusStereo(in: answer.sdp)
        let localDesc = RTCSessionDescription(type: .answer, sdp: stereoSDP)
        try await pc.setLocalDescription(localDesc)
        return stereoSDP
    }

    func addRemoteCandidate(_ payload: ICECandidatePayload) async {
        let candidate = RTCIceCandidate(
            sdp: payload.candidate,
            sdpMLineIndex: payload.sdpMLineIndex ?? 0,
            sdpMid: payload.sdpMid
        )
        let pc: RTCPeerConnection? = lock.withLock {
            guard let pc = peerConnection else { return nil }
            if !hasRemoteDescription {
                if pendingCandidates.count < 64 {
                    pendingCandidates.append(candidate)
                }
                return nil
            }
            return pc
        }
        if let pc {
            try? await pc.add(candidate)
        }
    }

    /// Sends one 28-byte controller state packet if the unordered data channel is open and unbuffered.
    @discardableResult
    func sendInput(_ data: Data) -> Bool {
        guard let channel = lock.withLock({ inputChannel }),
              channel.readyState == .open,
              channel.bufferedAmount < 256 else {
            return false
        }
        let buffer = RTCDataBuffer(data: data, isBinary: true)
        return channel.sendData(buffer)
    }

    func fetchStats() async -> StreamStats? {
        guard let pc = lock.withLock({ peerConnection }) else { return nil }
        let report = await pc.statistics()
        var videoStat: RTCStatistics?
        var transportStat: RTCStatistics?
        var byID: [String: RTCStatistics] = [:]

        for (id, stat) in report.statistics {
            byID[id] = stat
            if stat.type == "inbound-rtp", (stat.values["kind"] as? String) == "video" {
                videoStat = stat
            } else if stat.type == "transport" {
                transportStat = stat
            }
        }
        guard let v = videoStat else { return nil }

        let width = (v.values["frameWidth"] as? NSNumber)?.intValue ?? 0
        let height = (v.values["frameHeight"] as? NSNumber)?.intValue ?? 0
        let fps = (v.values["framesPerSecond"] as? NSNumber)?.doubleValue ?? 0
        let bytes = (v.values["bytesReceived"] as? NSNumber)?.doubleValue ?? 0
        let lost = (v.values["packetsLost"] as? NSNumber)?.intValue ?? 0
        let jbDelay = (v.values["jitterBufferDelay"] as? NSNumber)?.doubleValue ?? 0
        let jbEmitted = (v.values["jitterBufferEmittedCount"] as? NSNumber)?.doubleValue ?? 0
        let tsUs = v.timestamp_us

        var mbps = 0.0
        var jbMs = 0
        let prev = lock.withLock { () -> (timestampUs: Double, bytes: Double, jbDelay: Double, jbEmitted: Double)? in
            let old = lastVideoSample
            lastVideoSample = (tsUs, bytes, jbDelay, jbEmitted)
            return old
        }
        if let prev {
            let seconds = (tsUs - prev.timestampUs) / 1_000_000.0
            if seconds > 0.05 {
                mbps = max(0, ((bytes - prev.bytes) * 8.0) / seconds / 1_000_000.0)
            }
            let emittedDelta = jbEmitted - prev.jbEmitted
            if emittedDelta > 0 {
                jbMs = Int(max(0, ((jbDelay - prev.jbDelay) / emittedDelta) * 1000.0).rounded())
            }
        }

        var rttMs = 0
        var isRelayed = false
        var proto = "?"
        if let pairID = transportStat?.values["selectedCandidatePairId"] as? String,
           let pair = byID[pairID] {
            let rtt = (pair.values["currentRoundTripTime"] as? NSNumber)?.doubleValue ?? 0
            rttMs = Int((rtt * 1000.0).rounded())
            if let localID = pair.values["localCandidateId"] as? String,
               let local = byID[localID] {
                isRelayed = (local.values["candidateType"] as? String) == "relay"
                proto = (local.values["protocol"] as? String) ?? "?"
            }
        }

        return StreamStats(
            width: width,
            height: height,
            fps: fps,
            megabitsPerSecond: mbps,
            packetsLost: lost,
            roundTripMs: rttMs,
            jitterBufferMs: jbMs,
            isRelayed: isRelayed,
            transportProtocol: proto
        )
    }

    func close() {
        let (pc, dc) = lock.withLock { () -> (RTCPeerConnection?, RTCDataChannel?) in
            let p = peerConnection
            let d = inputChannel
            peerConnection = nil
            inputChannel = nil
            hasRemoteDescription = false
            pendingCandidates.removeAll()
            lastVideoSample = nil
            return (p, d)
        }
        dc?.delegate = nil
        dc?.close()
        pc?.delegate = nil
        pc?.close()
        onInputChannelReady?(false)
        onVideoTrack?(nil)
        onConnectionState?(.idle)
    }
}

extension WebRTCStreamClient: RTCPeerConnectionDelegate {
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {
        if let video = stream.videoTracks.first {
            onVideoTrack?(video)
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}

    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCPeerConnectionState) {
        let mapped: ConnectionState
        switch newState {
        case .new, .connecting: mapped = .connecting
        case .connected: mapped = .connected
        case .disconnected: mapped = .disconnected
        case .failed: mapped = .failed
        case .closed: mapped = .idle
        @unknown default: mapped = .connecting
        }
        onConnectionState?(mapped)
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        let payload = ICECandidatePayload(
            candidate: candidate.sdp,
            sdpMid: candidate.sdpMid,
            sdpMLineIndex: candidate.sdpMLineIndex
        )
        onLocalCandidate?(payload)
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {
        guard dataChannel.label == "input" else { return }
        dataChannel.delegate = self
        lock.withLock { self.inputChannel = dataChannel }
        onInputChannelReady?(dataChannel.readyState == .open)
    }

    func peerConnection(
        _ peerConnection: RTCPeerConnection,
        didAdd rtpReceiver: RTCRtpReceiver,
        streams mediaStreams: [RTCMediaStream]
    ) {
        if let video = rtpReceiver.track as? RTCVideoTrack {
            onVideoTrack?(video)
        }
    }
}

extension WebRTCStreamClient: RTCDataChannelDelegate {
    func dataChannelDidChangeState(_ dataChannel: RTCDataChannel) {
        onInputChannelReady?(dataChannel.readyState == .open)
    }

    func dataChannel(_ dataChannel: RTCDataChannel, didReceiveMessageWith buffer: RTCDataBuffer) {}
}
