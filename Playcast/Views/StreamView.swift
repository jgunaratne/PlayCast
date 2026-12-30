import AVFoundation
import CoreMedia
import PlaycastCore
import SwiftUI
@preconcurrency import WebRTC

/// Full-screen landscape WebRTC streaming view with Metal video rendering,
/// Wii touch-to-aim, auto-fading HUD, optional stats, and fallback touch controls.
struct StreamView: View {
    @Environment(AppModel.self) private var model
    @Environment(BackboneControllerManager.self) private var controller

    @State private var isHUDVisible = true
    @State private var hideHUDTask: Task<Void, Never>?

    private var isWii: Bool { model.consoleState.system == .wii }
    private var shouldShowTouchPad: Bool {
        !controller.isConnected && model.showTouchWhenDisconnected && model.consoleState.canControl
    }

    private var loadingNote: String? {
        let st = model.consoleState
        if st.isUnpacking {
            return "Unpacking. The first time takes a minute, or a few for a large PS2 game."
        }
        if st.phase == .starting { return "Starting…" }
        if st.phase == .stopping { return "Quitting…" }
        if st.isRunning && model.rtcState != .connected { return "Connecting to video…" }
        return nil
    }

    var body: some View {
        @Bindable var model = model

        GeometryReader { geo in
            ZStack {
                Color.black.ignoresSafeArea()

                // Hardware-decoded H.264 Metal video surface.
                RTCVideoSurface(
                    track: model.videoTrack,
                    fill: model.fillVideo,
                    onVideoSize: { size in
                        if size.width > 0 && size.height > 0 {
                            model.videoSize = size
                        }
                    }
                )
                .ignoresSafeArea()

                // Touch-to-aim (Wii IR pointer) or tap-to-wake HUD layer.
                Color.clear
                    .contentShape(Rectangle())
                    .ignoresSafeArea()
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                if model.consoleState.canControl && isWii && controller.mode.usesPointer {
                                    let p = InputMath.pointerFromTouch(
                                        touchX: value.location.x,
                                        touchY: value.location.y,
                                        containerWidth: geo.size.width,
                                        containerHeight: geo.size.height,
                                        videoWidth: model.videoSize.width,
                                        videoHeight: model.videoSize.height,
                                        fill: model.fillVideo
                                    )
                                    controller.setTouchPointer(x: p.x, y: p.y, visible: p.visible)
                                }
                            }
                            .onEnded { value in
                                let moved = hypot(value.translation.width, value.translation.height)
                                if moved < 12 && (!isWii || !controller.mode.usesPointer || value.location.y < 80) {
                                    wakeHUD()
                                }
                            }
                    )

                // Fallback virtual gamepad when no Backbone One is docked.
                if shouldShowTouchPad {
                    TouchControlsOverlay()
                }

                // Loading / unpacking / reconnecting overlay.
                if let note = loadingNote {
                    VStack(spacing: 14) {
                        ProgressView()
                            .controlSize(.large)
                            .tint(.white)
                        if let title = model.consoleState.game, !title.isEmpty {
                            Text(title)
                                .font(.title3.bold())
                                .foregroundStyle(.white)
                        }
                        Text(note)
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.8))
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 360)
                        if model.consoleState.isUnpacking && model.consoleState.slot > 0 {
                            Button("Cancel") {
                                model.stopGame()
                            }
                            .buttonStyle(.bordered)
                            .tint(.white)
                            .buttonBorderShape(.capsule)
                            .padding(.top, 4)
                        }
                    }
                    .padding(28)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(model.consoleState.isRunning ? Color.black.opacity(0.45) : Color.black.opacity(0.88))
                    .ignoresSafeArea()
                }

                // Late-join notice.
                if model.consoleState.isRunning,
                   model.rtcState == .connected,
                   let startedPlayers = model.consoleState.players,
                   model.consoleState.slot > startedPlayers {
                    VStack {
                        Spacer()
                        Text("This game started with \(startedPlayers) \(startedPlayers == 1 ? "player" : "players"). You can join the next one.")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(.black.opacity(0.65), in: Capsule())
                            .padding(.bottom, 18)
                    }
                    .allowsHitTesting(false)
                }

                // Top HUD overlay (stats on left, subtle menu pill on right).
                VStack {
                    HStack(alignment: .top) {
                        if model.showStats, let stats = model.streamStats {
                            VStack(alignment: .leading, spacing: 2) {
                                ForEach(stats.summaryLines, id: \.self) { line in
                                    Text(line)
                                }
                            }
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.white.opacity(0.92))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .allowsHitTesting(false)
                        }

                        Spacer()

                        HStack(spacing: 8) {
                            Button {
                                wakeHUD()
                                model.isInGameMenuPresented = true
                            } label: {
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(model.rtcState == .connected ? .green : .orange)
                                        .frame(width: 7, height: 7)
                                    Text(model.shortRoleLabel)
                                        .font(.caption.weight(.semibold))
                                    if controller.isConnected {
                                        Image(systemName: "gamecontroller.fill")
                                            .font(.caption)
                                    }
                                    Image(systemName: "ellipsis")
                                        .font(.caption.weight(.bold))
                                }
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(.black.opacity(isHUDVisible ? 0.65 : 0.45), in: Capsule())
                                .overlay(Capsule().strokeBorder(.white.opacity(isHUDVisible ? 0.25 : 0.14), lineWidth: 0.5))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Open game menu")

                            if isHUDVisible && model.consoleState.canControl {
                                Button {
                                    model.isQuitConfirmPresented = true
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.white)
                                        .frame(width: 32, height: 32)
                                        .background(.black.opacity(0.58), in: Circle())
                                        .overlay(Circle().strokeBorder(.white.opacity(0.22), lineWidth: 0.5))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Quit game")
                            }
                        }
                        .opacity(isHUDVisible ? 1.0 : 0.35)
                        .animation(.easeInOut(duration: 0.25), value: isHUDVisible)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)

                    Spacer()
                }
            }
        }
        .onAppear { wakeHUD() }
        .onDisappear { hideHUDTask?.cancel() }
        .sheet(isPresented: $model.isInGameMenuPresented) {
            InGameMenuSheet()
        }
        .confirmationDialog(
            "Quit \(model.consoleState.game ?? "Game")?",
            isPresented: $model.isQuitConfirmPresented,
            titleVisibility: .visible
        ) {
            Button("Quit Game", role: .destructive) {
                model.stopGame()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Unsaved progress will be lost. Everyone watching will return to the library.")
        }
    }

    private func wakeHUD() {
        isHUDVisible = true
        hideHUDTask?.cancel()
        hideHUDTask = Task {
            try? await Task.sleep(for: .seconds(3.5))
            guard !Task.isCancelled else { return }
            isHUDVisible = false
        }
    }
}

/// `UIViewRepresentable` wrapping a zero-copy `AVSampleBufferDisplayLayer` renderer
/// that presents decoded VideoToolbox `CVPixelBuffer` frames immediately
/// (`kCMSampleAttachmentKey_DisplayImmediately`), bypassing `RTCMTLVideoView`'s
/// 60 Hz polling loop and shader copy. Falls back to `RTCMTLVideoView` if a
/// software-decoded or cropped frame ever arrives.
struct RTCVideoSurface: UIViewRepresentable {
    let track: RTCVideoTrack?
    let fill: Bool
    let onVideoSize: @MainActor @Sendable (CGSize) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> LowLatencyVideoView {
        let view = LowLatencyVideoView(onVideoSize: onVideoSize)
        view.setFill(fill)
        return view
    }

    func updateUIView(_ uiView: LowLatencyVideoView, context: Context) {
        uiView.setFill(fill)
        if context.coordinator.currentTrack !== track {
            context.coordinator.currentTrack?.remove(uiView)
            context.coordinator.currentTrack = track
            if track == nil {
                uiView.flush()
            } else {
                track?.add(uiView)
            }
        }
    }

    static func dismantleUIView(_ uiView: LowLatencyVideoView, coordinator: Coordinator) {
        coordinator.currentTrack?.remove(uiView)
        coordinator.currentTrack = nil
        uiView.flush()
    }

    final class Coordinator {
        var currentTrack: RTCVideoTrack?
    }
}

final class LowLatencyVideoView: UIView, RTCVideoRenderer {
    override class var layerClass: AnyClass {
        AVSampleBufferDisplayLayer.self
    }

    private var displayLayer: AVSampleBufferDisplayLayer {
        // swiftlint:disable:next force_cast
        layer as! AVSampleBufferDisplayLayer
    }

    private let onVideoSize: @MainActor @Sendable (CGSize) -> Void
    private let renderLock = NSLock()
    nonisolated(unsafe) private var sampleRenderer: AVSampleBufferVideoRenderer?
    nonisolated(unsafe) private var formatDescription: CMVideoFormatDescription?
    nonisolated(unsafe) private var cachedWidth = 0
    nonisolated(unsafe) private var cachedHeight = 0
    nonisolated(unsafe) private var cachedPixelFormat: OSType = 0
    nonisolated(unsafe) private var lastReportedSize: CGSize = .zero
    nonisolated(unsafe) private var fallbackView: RTCMTLVideoView?
    private var isFill = false
    nonisolated(unsafe) private var activeObserver: NSObjectProtocol?

    init(onVideoSize: @escaping @MainActor @Sendable (CGSize) -> Void) {
        self.onVideoSize = onVideoSize
        super.init(frame: .zero)
        backgroundColor = .black
        clipsToBounds = true
        displayLayer.videoGravity = .resizeAspect
        displayLayer.backgroundColor = UIColor.black.cgColor
        sampleRenderer = displayLayer.sampleBufferRenderer

        activeObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.displayLayer.sampleBufferRenderer.status == .failed else { return }
                self.displayLayer.sampleBufferRenderer.flush()
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let activeObserver {
            NotificationCenter.default.removeObserver(activeObserver)
        }
    }

    func setFill(_ fill: Bool) {
        guard isFill != fill else { return }
        isFill = fill
        displayLayer.videoGravity = fill ? .resizeAspectFill : .resizeAspect
        fallbackView?.videoContentMode = fill ? .scaleAspectFill : .scaleAspectFit
    }

    func flush() {
        displayLayer.sampleBufferRenderer.flush(removingDisplayedImage: true)
    }

    nonisolated func setSize(_ size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        let changed = renderLock.withLock { () -> Bool in
            guard lastReportedSize != size else { return false }
            lastReportedSize = size
            return true
        }
        guard changed else { return }
        let callback = onVideoSize
        Task { @MainActor in
            callback(size)
        }
    }

    nonisolated func renderFrame(_ frame: RTCVideoFrame?) {
        guard let frame else { return }
        guard let cvBuffer = frame.buffer as? RTCCVPixelBuffer,
              !cvBuffer.requiresCropping(),
              frame.rotation == ._0 else {
            renderWithFallback(frame)
            return
        }

        let pixelBuffer = cvBuffer.pixelBuffer
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let pixelFormat = CVPixelBufferGetPixelFormatType(pixelBuffer)

        let desc: CMVideoFormatDescription? = renderLock.withLock {
            if let existing = formatDescription,
               cachedWidth == width,
               cachedHeight == height,
               cachedPixelFormat == pixelFormat {
                return existing
            }
            var created: CMVideoFormatDescription?
            guard CMVideoFormatDescriptionCreateForImageBuffer(
                allocator: kCFAllocatorDefault,
                imageBuffer: pixelBuffer,
                formatDescriptionOut: &created
            ) == noErr, let created else {
                return nil
            }
            formatDescription = created
            cachedWidth = width
            cachedHeight = height
            cachedPixelFormat = pixelFormat
            return created
        }
        guard let desc, let renderer = sampleRenderer else { return }

        var timing = CMSampleTimingInfo(
            duration: .invalid,
            presentationTimeStamp: .invalid,
            decodeTimeStamp: .invalid
        )
        var sampleBuffer: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescription: desc,
            sampleTiming: &timing,
            sampleBufferOut: &sampleBuffer
        ) == noErr, let sampleBuffer else {
            return
        }

        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(
                dict,
                Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
            )
        }

        if renderer.status == .failed {
            renderer.flush()
        }
        renderer.enqueue(sampleBuffer)
        setSize(CGSize(width: width, height: height))
    }

    private nonisolated func renderWithFallback(_ frame: RTCVideoFrame) {
        nonisolated(unsafe) let sendableFrame = frame
        Task { @MainActor [weak self] in
            guard let self else { return }
            let mtl = self.fallbackView ?? {
                let v = RTCMTLVideoView(frame: self.bounds)
                v.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                v.backgroundColor = .black
                v.videoContentMode = self.isFill ? .scaleAspectFill : .scaleAspectFit
                self.addSubview(v)
                self.renderLock.withLock { self.fallbackView = v }
                return v
            }()
            mtl.renderFrame(sendableFrame)
        }
    }
}

/// In-game quick menu (opened via `⋯ + ≡` on Backbone One, Home button, or top-right pill).
struct InGameMenuSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(BackboneControllerManager.self) private var controller
    @Environment(\.dismiss) private var dismiss

    private var isWii: Bool { model.consoleState.system == .wii }

    var body: some View {
        @Bindable var model = model

        NavigationStack {
            List {
                if model.consoleState.canControl {
                    Section("Game") {
                        if isWii {
                            Picker("Hold As", selection: Binding(
                                get: { controller.mode },
                                set: { model.setControllerMode($0) }
                            )) {
                                ForEach(PadMode.wiiModes) { mode in
                                    Text(mode.displayName).tag(mode)
                                }
                            }

                            if controller.isMotionAvailable {
                                Toggle("Motion Aiming (Gyro)", isOn: Binding(
                                    get: { controller.isMotionEnabled },
                                    set: { controller.setMotionEnabled($0) }
                                ))
                            }

                            if controller.mode.usesPointer {
                                Button {
                                    controller.recenterPointer()
                                    dismiss()
                                } label: {
                                    Label("Recenter Wii Pointer", systemImage: "scope")
                                }
                                Button {
                                    controller.hidePointer()
                                    dismiss()
                                } label: {
                                    Label("Hide Wii Pointer", systemImage: "eye.slash")
                                }
                            }

                            Button {
                                dismiss()
                                Task { @MainActor in
                                    try? await Task.sleep(for: .milliseconds(150))
                                    controller.pulseButton(.home)
                                }
                            } label: {
                                Label("Press Wii Home", systemImage: "house")
                            }
                        }

                        if let discs = model.consoleState.discs, discs > 1 {
                            Picker("Disc", selection: Binding(
                                get: { model.consoleState.disc ?? 1 },
                                set: { newDisc in
                                    model.switchDisc(newDisc)
                                    dismiss()
                                }
                            )) {
                                ForEach(1...discs, id: \.self) { d in
                                    Text("Disc \(d)").tag(d)
                                }
                            }
                        }

                        Button {
                            dismiss()
                            model.isControlsPresented = true
                        } label: {
                            Label("Controller Mapping & Tester", systemImage: "gamecontroller")
                        }
                    }
                }

                Section("Display") {
                    Toggle("Fill Screen (Crop Edges)", isOn: $model.fillVideo)
                    Toggle("Show Stream Stats", isOn: $model.showStats)
                    if !controller.isConnected {
                        Toggle("On-Screen Touch Controls", isOn: $model.showTouchWhenDisconnected)
                    }
                }

                Section("Player Slot") {
                    ForEach([1, 2, 3, 4, 0], id: \.self) { slot in
                        let mine = model.consoleState.slot == slot
                        let taken = slot != 0 && !mine && model.consoleState.seats.contains(slot)
                        Button {
                            model.selectSeat(slot)
                        } label: {
                            HStack {
                                Text(slot == 0 ? "Just Watch" : "Player \(slot)")
                                    .foregroundStyle(taken ? .secondary : .primary)
                                if taken {
                                    Text("(taken)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if mine {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                        }
                        .disabled(taken)
                    }
                }

                if model.consoleState.canControl {
                    Section {
                        Button(role: .destructive) {
                            dismiss()
                            model.isQuitConfirmPresented = true
                        } label: {
                            Label("Quit Game", systemImage: "stop.circle")
                        }
                    }
                }
            }
            .navigationTitle(model.consoleState.game ?? "Paused")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Resume") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
