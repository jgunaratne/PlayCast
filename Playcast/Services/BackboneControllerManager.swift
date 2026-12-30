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

/// Manages `GCController` (tailored for Backbone One Standard & PlayStation Edition),
/// optional CoreMotion Wii Remote aiming, virtual touch controls, and 60 Hz + edge-triggered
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
            if oldValue != mode {
                releaseTouch()
                emitPacketIfActive()
            }
        }
    }

    var preferences: ControllerPreferences {
        didSet { savePreferences() }
    }

    /// True while a Playcast WebRTC game is actively receiving input (and no menu sheet is open).
    var isGameplayActive = false {
        didSet {
            guard oldValue != isGameplayActive else { return }
            if isGameplayActive {
                startLoop()
            } else {
                sendNeutral()
                stopLoopIfIdle()
            }
        }
    }

    /// True while RomM's EmulatorJS web player is active (drives the optional JS Gamepad bridge).
    var isWebEmulatorActive = false {
        didSet {
            guard oldValue != isWebEmulatorActive else { return }
            if isWebEmulatorActive {
                startLoop()
            } else {
                stopLoopIfIdle()
            }
        }
    }

    /// True while the live controller tester is visible in ControlsSheet.
    var isTesterVisible = false

    var glyphStyle: ControllerGlyphStyle {
        preferences.glyphOverride ?? detectedGlyphStyle
    }

    // MARK: - Callbacks

    @ObservationIgnored var onPacket: ((Data) -> Void)?
    @ObservationIgnored var onWebGamepadSnapshot: ((GamepadSnapshot, Bool) -> Void)?
    @ObservationIgnored var onNavigation: ((ControllerNavEvent) -> Void)?
    @ObservationIgnored var onToggleOverlay: (() -> Void)?

    // MARK: - Private State

    @ObservationIgnored private var activeController: GCController?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var pollTimer: Timer?
    @ObservationIgnored private var seq: UInt16 = 0
    @ObservationIgnored private var lastPollTime: CFTimeInterval = CACurrentMediaTime()
    @ObservationIgnored private var pointer: (x: Double, y: Double, visible: Bool) = (0, 0, false)
    @ObservationIgnored private var accel: Vec3 = .neutralAccel
    @ObservationIgnored private var gyro: Vec3 = .zero
    @ObservationIgnored private var touchButtons: PadButtons = []
    @ObservationIgnored private var pulsedButtons: PadButtons = []
    @ObservationIgnored private var touchLeftStick: (x: Double, y: Double) = (0, 0)
    @ObservationIgnored private var touchRightStick: (x: Double, y: Double) = (0, 0)
    @ObservationIgnored private var shortcutHeldSince: CFTimeInterval?
    @ObservationIgnored private var shortcutFired = false
    @ObservationIgnored private var previousNavButtons: Set<PhysicalButton> = []
    @ObservationIgnored private var lastNavDirection: ControllerNavEvent?
    @ObservationIgnored private var lastNavRepeatTime: CFTimeInterval = 0
    @ObservationIgnored private var navRepeatTimer: Timer?
    @ObservationIgnored private let motionManager = CMMotionManager()
    @ObservationIgnored private var lastMotionTimestamp: TimeInterval?

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.prefsKey),
           let decoded = try? JSONDecoder().decode(ControllerPreferences.self, from: data) {
            self.preferences = decoded
        } else {
            self.preferences = ControllerPreferences()
        }
        self.isMotionAvailable = CMMotionManager().isDeviceMotionAvailable
        observeControllers()
        refreshActiveController()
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
            shortcutHeldSince = nil
            shortcutFired = false
            if isWebEmulatorActive {
                onWebGamepadSnapshot?(GamepadSnapshot(), false)
            }
        }
    }

    private func configure(controller: GCController) {
        guard let pad = controller.extendedGamepad else { return }
        // Prevent iOS system gestures from swallowing Menu/Options/Home when supported.
        pad.buttonMenu.preferredSystemGestureState = .disabled
        pad.buttonOptions?.preferredSystemGestureState = .disabled
        pad.buttonHome?.preferredSystemGestureState = .disabled

        pad.buttonHome?.pressedChangedHandler = { [weak self] _, _, pressed in
            guard pressed else { return }
            Task { @MainActor in
                guard let self else { return }
                if (self.isGameplayActive || self.isWebEmulatorActive) && self.preferences.homeButtonOpensOverlay {
                    self.onToggleOverlay?()
                } else if self.isGameplayActive {
                    self.pulseButton(.home)
                }
            }
        }

        pad.valueChangedHandler = { [weak self] gamepad, _ in
            Task { @MainActor in
                self?.handleGamepadChange(gamepad)
            }
        }
    }

    private func snapshot(from pad: GCExtendedGamepad) -> GamepadSnapshot {
        var pressed = Set<PhysicalButton>()
        if pad.buttonA.isPressed { pressed.insert(.south) }
        if pad.buttonB.isPressed { pressed.insert(.east) }
        if pad.buttonX.isPressed { pressed.insert(.west) }
        if pad.buttonY.isPressed { pressed.insert(.north) }
        if pad.leftShoulder.isPressed { pressed.insert(.leftShoulder) }
        if pad.rightShoulder.isPressed { pressed.insert(.rightShoulder) }
        if pad.leftTrigger.isPressed || Double(pad.leftTrigger.value) >= preferences.triggerThreshold {
            pressed.insert(.leftTrigger)
        }
        if pad.rightTrigger.isPressed || Double(pad.rightTrigger.value) >= preferences.triggerThreshold {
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

    private func handleGamepadChange(_ pad: GCExtendedGamepad) {
        let snap = snapshot(from: pad)
        if !lastInputWasController { lastInputWasController = true }
        if isTesterVisible { liveSnapshot = snap }

        if isGameplayActive || isWebEmulatorActive {
            checkOverlayShortcut(pressed: snap.pressed, now: CACurrentMediaTime())
            if isGameplayActive {
                emitPacket(using: snap)
            } else if isWebEmulatorActive {
                onWebGamepadSnapshot?(snap, true)
            }
        } else {
            emitNavigationEvents(from: snap)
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

    // MARK: - 60 Hz Loop & Packet Encoding

    private func startLoop() {
        guard pollTimer == nil else { return }
        lastPollTime = CACurrentMediaTime()
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    private func stopLoopIfIdle() {
        guard !isGameplayActive && !isWebEmulatorActive else { return }
        pollTimer?.invalidate()
        pollTimer = nil
        shortcutHeldSince = nil
        shortcutFired = false
    }

    private func tick() {
        let snap = activeController?.extendedGamepad.map(snapshot(from:)) ?? GamepadSnapshot()
        if isGameplayActive || isWebEmulatorActive {
            checkOverlayShortcut(pressed: snap.pressed, now: CACurrentMediaTime())
        }
        if isGameplayActive {
            emitPacket(using: snap)
        } else if isWebEmulatorActive && isConnected {
            onWebGamepadSnapshot?(snap, true)
        }
    }

    private func emitPacketIfActive() {
        guard isGameplayActive else { return }
        let snap = activeController?.extendedGamepad.map(snapshot(from:)) ?? GamepadSnapshot()
        emitPacket(using: snap)
    }

    private func emitPacket(using snap: GamepadSnapshot) {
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

    /// Briefly presses a console button (e.g. Wii Home from the in-game menu).
    func pulseButton(_ button: PadButtons, duration: TimeInterval = 0.12) {
        pulsedButtons.insert(button)
        emitPacketIfActive()
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            self?.pulsedButtons.remove(button)
            self?.emitPacketIfActive()
        }
    }

    // MARK: - Touch & Pointer

    func setTouchButton(_ button: PadButtons, pressed: Bool) {
        if pressed {
            touchButtons.insert(button)
        } else {
            touchButtons.remove(button)
        }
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

    // MARK: - CoreMotion (Wii Remote Gyro / Accel)

    func setMotionEnabled(_ enabled: Bool) {
        guard enabled != isMotionEnabled else { return }
        if enabled && motionManager.isDeviceMotionAvailable {
            isMotionEnabled = true
            lastMotionTimestamp = nil
            recenterPointer()
            motionManager.deviceMotionUpdateInterval = 1.0 / 60.0
            motionManager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
                guard let self, let motion else { return }
                self.handleMotion(motion)
            }
        } else {
            isMotionEnabled = false
            motionManager.stopDeviceMotionUpdates()
            accel = .neutralAccel
            gyro = .zero
            lastMotionTimestamp = nil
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

        // Map phone axes to (left, front, up) and (pitchUp, rollLeft, yawLeft) for landscape Backbone hold.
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
        accel = mappedAccel
        gyro = mappedGyro

        let dt: Double
        if let last = lastMotionTimestamp {
            dt = min(0.05, max(0, motion.timestamp - last))
        } else {
            dt = 0
        }
        lastMotionTimestamp = motion.timestamp

        if mode.usesPointer && dt > 0 {
            pointer.x = InputMath.clamp(pointer.x - (mappedGyro.z * dt) / InputMath.aimDegreesX)
            pointer.y = InputMath.clamp(pointer.y + (mappedGyro.x * dt) / InputMath.aimDegreesY)
            pointer.visible = true
        }
    }

    private func savePreferences() {
        if let data = try? JSONEncoder().encode(preferences) {
            UserDefaults.standard.set(data, forKey: Self.prefsKey)
        }
    }
}
