import CoreMotion
import Foundation
import GameController
import Observation
import PlaycastCore
import UIKit

/// Discrete UI navigation events produced by a Backbone One while browsing menus/libraries.
enum ControllerNavEvent: Equatable, Sendable {
    case up, down, left, right
    case confirm       // A / ✕
    case cancel        // B / ○
    case prevFilter    // LB / L1
    case nextFilter    // RB / R1
    case prevTab       // LT / L2
    case nextTab       // RT / R2
    case openMenu      // ≡
}

/// High-priority, off-main-thread input encoder and 120 Hz polling loop.
/// `GCController.handlerQueue` points at `queue` so button/stick changes encode
/// and hit `RTCDataChannel.sendData` immediately without a `Task { @MainActor }` hop.
private final class InputEngine: @unchecked Sendable {
    let queue = DispatchQueue(label: "com.gunaratne.playcast.input", qos: .userInteractive)

    // All mutable fields below are accessed exclusively on `queue`.
    var mode: PadMode = .nunchuk
    var preferences: ControllerPreferences
    var isGameplayActive = false
    var isWebEmulatorActive = false
    var isTesterVisible = false
    var isMotionEnabled = false
    var activeGamepad: GCExtendedGamepad?

    var onPacket: (@Sendable (Data) -> Void)?
    var onToggleOverlay: (@Sendable () -> Void)?
    var onTesterSnapshot: (@Sendable (GamepadSnapshot) -> Void)?
    var onWebSnapshot: (@Sendable (GamepadSnapshot) -> Void)?
    var onNavigationSnapshot: (@Sendable (GamepadSnapshot) -> Void)?

    private var timer: DispatchSourceTimer?
    private var tickCount: UInt64 = 0
    private var seq: UInt16 = 0
    private var lastPollTime: CFTimeInterval = CACurrentMediaTime()
    private var pointer: (x: Double, y: Double, visible: Bool) = (0, 0, false)
    private var accel: Vec3 = .neutralAccel
    private var gyro: Vec3 = .zero
    private var touchButtons: PadButtons = []
    private var pulsedButtons: PadButtons = []
    private var touchLeftStick: (x: Double, y: Double) = (0, 0)
    private var touchRightStick: (x: Double, y: Double) = (0, 0)
    private var shortcutHeldSince: CFTimeInterval?
    private var shortcutFired = false

    init(preferences: ControllerPreferences) {
        self.preferences = preferences
    }

    func snapshot(from pad: GCExtendedGamepad) -> GamepadSnapshot {
        var pressed = Set<PhysicalButton>()
        if pad.buttonA.isPressed { pressed.insert(.south) }
        if pad.buttonB.isPressed { pressed.insert(.east) }
        if pad.buttonX.isPressed { pressed.insert(.west) }
        if pad.buttonY.isPressed { pressed.insert(.north) }
        if pad.leftShoulder.isPressed { pressed.insert(.leftShoulder) }
        if pad.rightShoulder.isPressed { pressed.insert(.rightShoulder) }
        let threshold = preferences.triggerThreshold
        if pad.leftTrigger.isPressed || Double(pad.leftTrigger.value) >= threshold {
            pressed.insert(.leftTrigger)
        }
        if pad.rightTrigger.isPressed || Double(pad.rightTrigger.value) >= threshold {
            pressed.insert(.rightTrigger)
        }
        if pad.leftThumbstickButton?.isPressed == true { pressed.insert(.leftStick) }
        if pad.rightThumbstickButton?.isPressed == true { pressed.insert(.rightStick) }
        if pad.buttonOptions?.isPressed == true { pressed.insert(.options) }
        if pad.buttonMenu.isPressed { pressed.insert(.menu) }
        if pad.dpad.up.isPressed { pressed.insert(.dpadUp) }
        if pad.dpad.down.isPressed { pressed.insert(.dpadDown) }
        if pad.dpad.left.isPressed { pressed.insert(.dpadLeft) }
        if pad.dpad.right.isPressed { pressed.insert(.dpadRight) }

        return GamepadSnapshot(
            pressed: pressed,
            leftX: Double(pad.leftThumbstick.xAxis.value),
            leftY: Double(pad.leftThumbstick.yAxis.value),
            rightX: Double(pad.rightThumbstick.xAxis.value),
            rightY: Double(pad.rightThumbstick.yAxis.value),
            leftTriggerValue: Double(pad.leftTrigger.value),
            rightTriggerValue: Double(pad.rightTrigger.value)
        )
    }

    /// Called directly on `queue` from `GCExtendedGamepad.valueChangedHandler`.
    func handleGamepadChange(_ pad: GCExtendedGamepad) {
        let snap = snapshot(from: pad)
        if isGameplayActive {
            checkOverlayShortcut(pressed: snap.pressed, now: CACurrentMediaTime())
            emitPacket(using: snap)
        } else if isWebEmulatorActive {
            checkOverlayShortcut(pressed: snap.pressed, now: CACurrentMediaTime())
            onWebSnapshot?(snap)
        } else {
            onNavigationSnapshot?(snap)
        }
        if isTesterVisible {
            onTesterSnapshot?(snap)
        }
    }

    func handleHomePressed() {
        if (isGameplayActive || isWebEmulatorActive) && preferences.homeButtonOpensOverlay {
            onToggleOverlay?()
        } else if isGameplayActive {
            pulseButton(.home, duration: 0.12)
        }
    }

    func updateLoopState() {
        let needed = isGameplayActive || isWebEmulatorActive
        if needed {
            guard timer == nil else { return }
            lastPollTime = CACurrentMediaTime()
            tickCount = 0
            let t = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
            // 120 Hz tight-leeway timer (~8.33 ms) for smooth stick/pointer updates & keepalive.
            t.schedule(deadline: .now(), repeating: .nanoseconds(8_333_333), leeway: .microseconds(200))
            t.setEventHandler { [weak self] in
                self?.tick()
            }
            t.resume()
            timer = t
        } else {
            timer?.cancel()
            timer = nil
            shortcutHeldSince = nil
            shortcutFired = false
        }
    }

    private func tick() {
        tickCount &+= 1
        let snap = activeGamepad.map(snapshot(from:)) ?? GamepadSnapshot()
        if isGameplayActive || isWebEmulatorActive {
            checkOverlayShortcut(pressed: snap.pressed, now: CACurrentMediaTime())
        }
        if isGameplayActive {
            emitPacket(using: snap)
        } else if isWebEmulatorActive && activeGamepad != nil && tickCount.isMultiple(of: 2) {
            // 60 Hz is plenty for WKWebView's JS Gamepad bridge.
            onWebSnapshot?(snap)
        }
    }

    private func checkOverlayShortcut(pressed: Set<PhysicalButton>, now: CFTimeInterval) {
        let shortcut = preferences.overlayShortcut
        if shortcut.isHeld(in: pressed) {
            if let start = shortcutHeldSince {
                if !shortcutFired && (now - start) >= shortcut.holdDuration {
                    shortcutFired = true
                    onToggleOverlay?()
                }
            } else {
                shortcutHeldSince = now
                shortcutFired = false
            }
        } else {
            shortcutHeldSince = nil
            shortcutFired = false
        }
    }

    func emitPacketIfActive() {
        guard isGameplayActive else { return }
        let snap = activeGamepad.map(snapshot(from:)) ?? GamepadSnapshot()
        emitPacket(using: snap)
    }

    func emitPacket(using snap: GamepadSnapshot) {
        let now = CACurrentMediaTime()
        let dt = min(0.05, max(0, now - lastPollTime))
        lastPollTime = now

        let eval = preferences.evaluate(snapshot: snap, mode: mode, dt: dt, pointer: &pointer)
        var buttons = eval.buttons.union(touchButtons).union(pulsedButtons)

        var sx = eval.stickX != 0 ? eval.stickX : touchLeftStick.x
        var sy = eval.stickY != 0 ? eval.stickY : touchLeftStick.y
        let sLen = hypot(sx, sy)
        if sLen > 1 { sx /= sLen; sy /= sLen }

        let px: Double
        let py: Double
        if mode.usesDualSticks {
            var rx = eval.rightX != 0 ? eval.rightX : touchRightStick.x
            var ry = eval.rightY != 0 ? eval.rightY : touchRightStick.y
            let rLen = hypot(rx, ry)
            if rLen > 1 { rx /= rLen; ry /= rLen }
            px = rx
            py = ry
        } else {
            px = pointer.x
            py = pointer.y
            if pointer.visible {
                buttons.insert(.pointer)
            }
        }

        seq &+= 1
        let packet = PadInput(
            mode: mode,
            seq: seq,
            buttons: buttons,
            stickX: sx,
            stickY: sy,
            pointerX: px,
            pointerY: py,
            accel: accel,
            gyro: gyro
        )
        onPacket?(packet.encode())
    }

    func sendNeutral() {
        releaseTouch()
        seq &+= 1
        onPacket?(PadInput.neutral(mode: mode, seq: seq).encode())
    }

    func pulseButton(_ button: PadButtons, duration: TimeInterval) {
        pulsedButtons.insert(button)
        emitPacketIfActive()
        queue.asyncAfter(deadline: .now() + duration) { [weak self] in
            self?.pulsedButtons.remove(button)
            self?.emitPacketIfActive()
        }
    }

    func setTouchButton(_ button: PadButtons, pressed: Bool) {
        if pressed { touchButtons.insert(button) } else { touchButtons.remove(button) }
        emitPacketIfActive()
    }

    func setTouchLeftStick(x: Double, y: Double) {
        touchLeftStick = (x, y)
        emitPacketIfActive()
    }

    func setTouchRightStick(x: Double, y: Double) {
        touchRightStick = (x, y)
        emitPacketIfActive()
    }

    func setTouchPointer(x: Double, y: Double, visible: Bool) {
        guard !isMotionEnabled else { return }
        pointer = (InputMath.clamp(x), InputMath.clamp(y), visible)
        emitPacketIfActive()
    }

    func recenterPointer() {
        pointer = (0, 0, true)
        emitPacketIfActive()
    }

    func hidePointer() {
        pointer.visible = false
        emitPacketIfActive()
    }

    func releaseTouch() {
        touchButtons = []
        pulsedButtons = []
        touchLeftStick = (0, 0)
        touchRightStick = (0, 0)
    }

    func applyMotion(accel: Vec3, gyro: Vec3, dt: Double) {
        self.accel = accel
        self.gyro = gyro
        if mode.usesPointer && dt > 0 {
            pointer.x = InputMath.clamp(pointer.x - (gyro.z * dt) / InputMath.aimDegreesX)
            pointer.y = InputMath.clamp(pointer.y + (gyro.x * dt) / InputMath.aimDegreesY)
            pointer.visible = true
        }
    }

    func resetMotion() {
        isMotionEnabled = false
        accel = .neutralAccel
        gyro = .zero
    }
}

/// Manages `GCController` (tailored for Backbone One Standard & PlayStation Edition),
/// optional CoreMotion Wii Remote aiming, virtual touch controls, and low-latency
/// 28-byte packet output for Playcast.
@MainActor
@Observable
final class BackboneControllerManager {
    private static let prefsKey = "playcast.controller.preferences.v1"

    // MARK: - Observable State

    private(set) var isConnected = false
    private(set) var isBackbone = false
    private(set) var controllerName: String?
    private(set) var detectedGlyphStyle: ControllerGlyphStyle = .xbox
    private(set) var liveSnapshot = GamepadSnapshot()
    private(set) var lastInputWasController = false
    private(set) var isMotionEnabled = false
    private(set) var isMotionAvailable: Bool

    var mode: PadMode = .nunchuk {
        didSet {
            guard oldValue != mode else { return }
            let next = mode
            engine.queue.async { [engine] in
                engine.mode = next
                engine.releaseTouch()
                engine.emitPacketIfActive()
            }
        }
    }

    var preferences: ControllerPreferences {
        didSet {
            savePreferences()
            let next = preferences
            engine.queue.async { [engine] in
                engine.preferences = next
            }
        }
    }

    /// True while a Playcast WebRTC game is actively receiving input (and no menu sheet is open).
    var isGameplayActive = false {
        didSet {
            guard oldValue != isGameplayActive else { return }
            let active = isGameplayActive
            engine.queue.async { [engine] in
                engine.isGameplayActive = active
                if !active {
                    engine.sendNeutral()
                }
                engine.updateLoopState()
            }
        }
    }

    /// True while RomM's EmulatorJS web player is active (drives the optional JS Gamepad bridge).
    var isWebEmulatorActive = false {
        didSet {
            guard oldValue != isWebEmulatorActive else { return }
            let active = isWebEmulatorActive
            engine.queue.async { [engine] in
                engine.isWebEmulatorActive = active
                engine.updateLoopState()
            }
        }
    }

    /// True while the live controller tester is visible in ControlsSheet.
    var isTesterVisible = false {
        didSet {
            let visible = isTesterVisible
            engine.queue.async { [engine] in
                engine.isTesterVisible = visible
            }
        }
    }

    var glyphStyle: ControllerGlyphStyle {
        preferences.glyphOverride ?? detectedGlyphStyle
    }

    // MARK: - Callbacks

    /// Invoked directly on the `.userInteractive` input queue for minimum latency.
    @ObservationIgnored var onPacket: (@Sendable (Data) -> Void)? {
        didSet {
            let handler = onPacket
            engine.queue.async { [engine] in
                engine.onPacket = handler
            }
        }
    }
    @ObservationIgnored var onWebGamepadSnapshot: ((GamepadSnapshot, Bool) -> Void)?
    @ObservationIgnored var onNavigation: ((ControllerNavEvent) -> Void)?
    @ObservationIgnored var onToggleOverlay: (() -> Void)?

    // MARK: - Private State

    @ObservationIgnored private let engine: InputEngine
    @ObservationIgnored private var activeController: GCController?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var previousNavButtons: Set<PhysicalButton> = []
    @ObservationIgnored private var lastNavDirection: ControllerNavEvent?
    @ObservationIgnored private var lastNavRepeatTime: CFTimeInterval = 0
    @ObservationIgnored private var navRepeatTimer: Timer?
    @ObservationIgnored private let motionManager = CMMotionManager()
    @ObservationIgnored private var lastMotionTimestamp: TimeInterval?

    init() {
        let loaded: ControllerPreferences
        if let data = UserDefaults.standard.data(forKey: Self.prefsKey),
           let decoded = try? JSONDecoder().decode(ControllerPreferences.self, from: data) {
            loaded = decoded
        } else {
            loaded = ControllerPreferences()
        }
        self.preferences = loaded
        self.engine = InputEngine(preferences: loaded)
        self.isMotionAvailable = CMMotionManager().isDeviceMotionAvailable

        wireEngine()
        observeControllers()
        refreshActiveController()
    }

    private func wireEngine() {
        engine.onToggleOverlay = { [weak self] in
            Task { @MainActor in
                self?.onToggleOverlay?()
            }
        }
        engine.onTesterSnapshot = { [weak self] snap in
            Task { @MainActor in
                self?.liveSnapshot = snap
            }
        }
        engine.onWebSnapshot = { [weak self] snap in
            Task { @MainActor in
                self?.onWebGamepadSnapshot?(snap, true)
            }
        }
        engine.onNavigationSnapshot = { [weak self] snap in
            Task { @MainActor in
                guard let self else { return }
                if !self.lastInputWasController { self.lastInputWasController = true }
                self.emitNavigationEvents(from: snap)
            }
        }
    }

    // MARK: - Controller Discovery

    private func observeControllers() {
        let center = NotificationCenter.default
        let connect = center.addObserver(
            forName: .GCControllerDidConnect, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshActiveController() }
        }
        let disconnect = center.addObserver(
            forName: .GCControllerDidDisconnect, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshActiveController() }
        }
        observers = [connect, disconnect]
    }

    func refreshActiveController() {
        let candidates = GCController.controllers().filter { $0.extendedGamepad != nil }
        // Prefer a Backbone One if multiple controllers are connected.
        let chosen = candidates.first(where: {
            ($0.vendorName ?? "").localizedCaseInsensitiveContains("backbone")
        }) ?? candidates.first

        if activeController !== chosen {
            activeController?.extendedGamepad?.valueChangedHandler = nil
            activeController?.extendedGamepad?.buttonHome?.pressedChangedHandler = nil
            activeController = chosen
            if let chosen {
                configure(controller: chosen)
            }
        }

        nonisolated(unsafe) let pad = chosen?.extendedGamepad
        engine.queue.async { [engine] in
            engine.activeGamepad = pad
        }

        if let chosen, let pad = chosen.extendedGamepad {
            let detection = ControllerPreferences.detectGlyphStyle(
                vendorName: chosen.vendorName,
                productCategory: chosen.productCategory,
                southSymbolName: pad.buttonA.sfSymbolsName
            )
            isConnected = true
            isBackbone = detection.isBackbone
            detectedGlyphStyle = detection.style
            controllerName = chosen.vendorName ?? (detection.isBackbone ? "Backbone One" : "Game Controller")
        } else {
            isConnected = false
            isBackbone = false
            controllerName = nil
            liveSnapshot = GamepadSnapshot()
            previousNavButtons.removeAll()
            if isWebEmulatorActive {
                onWebGamepadSnapshot?(GamepadSnapshot(), false)
            }
        }
    }

    private func configure(controller: GCController) {
        guard let pad = controller.extendedGamepad else { return }
        // Deliver controller callbacks directly on our .userInteractive input queue.
        controller.handlerQueue = engine.queue

        // Prevent iOS system gestures from swallowing Menu/Options/Home when supported.
        pad.buttonMenu.preferredSystemGestureState = .disabled
        pad.buttonOptions?.preferredSystemGestureState = .disabled
        pad.buttonHome?.preferredSystemGestureState = .disabled

        let engine = self.engine
        pad.buttonHome?.pressedChangedHandler = { _, _, pressed in
            guard pressed else { return }
            engine.handleHomePressed()
        }
        pad.valueChangedHandler = { gamepad, _ in
            engine.handleGamepadChange(gamepad)
        }
    }

    // MARK: - Library Navigation

    private func emitNavigationEvents(from snap: GamepadSnapshot) {
        var effective = snap.pressed
        if snap.leftX < -0.55 { effective.insert(.dpadLeft) }
        if snap.leftX > 0.55 { effective.insert(.dpadRight) }
        if snap.leftY > 0.55 { effective.insert(.dpadUp) }
        if snap.leftY < -0.55 { effective.insert(.dpadDown) }

        let newlyPressed = effective.subtracting(previousNavButtons)
        previousNavButtons = effective

        let mapping: [(PhysicalButton, ControllerNavEvent)] = [
            (.dpadUp, .up), (.dpadDown, .down), (.dpadLeft, .left), (.dpadRight, .right),
            (.south, .confirm), (.east, .cancel),
            (.leftShoulder, .prevFilter), (.rightShoulder, .nextFilter),
            (.leftTrigger, .prevTab), (.rightTrigger, .nextTab),
            (.menu, .openMenu),
        ]
        for (btn, event) in mapping where newlyPressed.contains(btn) {
            onNavigation?(event)
        }

        // Repeat held directions smoothly for scrolling large ROM libraries.
        let heldDir: ControllerNavEvent? =
            effective.contains(.dpadUp) ? .up :
            effective.contains(.dpadDown) ? .down :
            effective.contains(.dpadLeft) ? .left :
            effective.contains(.dpadRight) ? .right : nil

        if heldDir != lastNavDirection {
            lastNavDirection = heldDir
            navRepeatTimer?.invalidate()
            navRepeatTimer = nil
            if let heldDir {
                lastNavRepeatTime = CACurrentMediaTime() + 0.28
                navRepeatTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
                    Task { @MainActor in
                        guard let self, !self.isGameplayActive, !self.isWebEmulatorActive else { return }
                        let now = CACurrentMediaTime()
                        if now >= self.lastNavRepeatTime, self.lastNavDirection == heldDir {
                            self.lastNavRepeatTime = now + 0.13
                            self.onNavigation?(heldDir)
                        }
                    }
                }
            }
        }
    }

    func markTouchInteraction() {
        if lastInputWasController { lastInputWasController = false }
    }

    // MARK: - Actions & Touch

    func sendNeutral() {
        engine.queue.async { [engine] in engine.sendNeutral() }
    }

    /// Briefly presses a console button (e.g. Wii Home from the in-game menu).
    func pulseButton(_ button: PadButtons, duration: TimeInterval = 0.12) {
        engine.queue.async { [engine] in engine.pulseButton(button, duration: duration) }
    }

    func setTouchButton(_ button: PadButtons, pressed: Bool) {
        engine.queue.async { [engine] in engine.setTouchButton(button, pressed: pressed) }
    }

    func setTouchLeftStick(x: Double, y: Double) {
        engine.queue.async { [engine] in engine.setTouchLeftStick(x: x, y: y) }
    }

    func setTouchRightStick(x: Double, y: Double) {
        engine.queue.async { [engine] in engine.setTouchRightStick(x: x, y: y) }
    }

    func setTouchPointer(x: Double, y: Double, visible: Bool) {
        engine.queue.async { [engine] in engine.setTouchPointer(x: x, y: y, visible: visible) }
    }

    func recenterPointer() {
        engine.queue.async { [engine] in engine.recenterPointer() }
    }

    func hidePointer() {
        engine.queue.async { [engine] in engine.hidePointer() }
    }

    func releaseTouch() {
        engine.queue.async { [engine] in engine.releaseTouch() }
    }

    // MARK: - CoreMotion (Wii Remote Gyro / Accel)

    func setMotionEnabled(_ enabled: Bool) {
        guard enabled != isMotionEnabled else { return }
        if enabled && motionManager.isDeviceMotionAvailable {
            isMotionEnabled = true
            lastMotionTimestamp = nil
            engine.queue.async { [engine] in
                engine.isMotionEnabled = true
                engine.recenterPointer()
            }
            motionManager.deviceMotionUpdateInterval = 1.0 / 60.0
            motionManager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
                guard let self, let motion else { return }
                self.handleMotion(motion)
            }
        } else {
            isMotionEnabled = false
            motionManager.stopDeviceMotionUpdates()
            lastMotionTimestamp = nil
            engine.queue.async { [engine] in
                engine.resetMotion()
            }
        }
    }

    private func handleMotion(_ motion: CMDeviceMotion) {
        let g = motion.gravity
        let u = motion.userAcceleration
        // CoreMotion reports gravity as -1 on Z when lying flat screen-up; invert to match Wii (+1 up).
        let ax = -(g.x + u.x)
        let ay = -(g.y + u.y)
        let az = -(g.z + u.z)

        let radToDeg = 180.0 / Double.pi
        let rx = motion.rotationRate.x * radToDeg
        let ry = motion.rotationRate.y * radToDeg
        let rz = motion.rotationRate.z * radToDeg

        let orientation = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.effectiveGeometry.interfaceOrientation
            ?? .landscapeRight

        var mappedAccel: Vec3
        var mappedGyro: Vec3
        switch orientation {
        case .landscapeRight:
            mappedAccel = Vec3(x: ay, y: ax, z: az)
            mappedGyro = Vec3(x: -ry, y: -rx, z: rz)
        case .landscapeLeft:
            mappedAccel = Vec3(x: -ay, y: -ax, z: az)
            mappedGyro = Vec3(x: ry, y: rx, z: rz)
        default:
            mappedAccel = Vec3(x: -ax, y: ay, z: az)
            mappedGyro = Vec3(x: rx, y: -ry, z: rz)
        }

        if mode == .sideways {
            mappedAccel = Vec3(x: mappedAccel.y, y: -mappedAccel.x, z: mappedAccel.z)
            mappedGyro = Vec3(x: mappedGyro.y, y: -mappedGyro.x, z: mappedGyro.z)
        }

        let dt: Double
        if let last = lastMotionTimestamp {
            dt = min(0.05, max(0, motion.timestamp - last))
        } else {
            dt = 0
        }
        lastMotionTimestamp = motion.timestamp

        let finalAccel = mappedAccel
        let finalGyro = mappedGyro
        engine.queue.async { [engine] in
            engine.applyMotion(accel: finalAccel, gyro: finalGyro, dt: dt)
        }
    }

    private func savePreferences() {
        if let data = try? JSONEncoder().encode(preferences) {
            UserDefaults.standard.set(data, forKey: Self.prefsKey)
        }
    }
}
