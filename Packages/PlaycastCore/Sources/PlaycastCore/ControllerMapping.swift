import Foundation

/// Visual glyph family for the connected controller (Backbone One Standard vs PlayStation Edition).
public enum ControllerGlyphStyle: String, Codable, CaseIterable, Sendable {
    case xbox        // A / B / X / Y, LB / RB, LT / RT (Backbone One Standard)
    case playStation // ✕ / ○ / □ / △, L1 / R1, L2 / R2 (Backbone One PlayStation Edition)

    public var displayName: String {
        switch self {
        case .xbox: "Standard (A B X Y)"
        case .playStation: "PlayStation (✕ ○ □ △)"
        }
    }
}

/// Physical buttons on a Backbone One / `GCExtendedGamepad`.
public enum PhysicalButton: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case south         // buttonA (A / ✕)
    case east          // buttonB (B / ○)
    case west          // buttonX (X / □)
    case north         // buttonY (Y / △)
    case leftShoulder  // L1 / LB
    case rightShoulder // R1 / RB
    case leftTrigger   // L2 / LT
    case rightTrigger  // R2 / RT
    case leftStick     // L3
    case rightStick    // R3
    case options       // ⋯ (Select / Minus)
    case menu          // ≡ (Start / Plus)
    case dpadUp
    case dpadDown
    case dpadLeft
    case dpadRight

    public var id: String { rawValue }

    public func label(for style: ControllerGlyphStyle) -> String {
        switch (self, style) {
        case (.south, .xbox): "A"
        case (.south, .playStation): "✕"
        case (.east, .xbox): "B"
        case (.east, .playStation): "○"
        case (.west, .xbox): "X"
        case (.west, .playStation): "□"
        case (.north, .xbox): "Y"
        case (.north, .playStation): "△"
        case (.leftShoulder, .xbox): "LB"
        case (.leftShoulder, .playStation): "L1"
        case (.rightShoulder, .xbox): "RB"
        case (.rightShoulder, .playStation): "R1"
        case (.leftTrigger, .xbox): "LT"
        case (.leftTrigger, .playStation): "L2"
        case (.rightTrigger, .xbox): "RT"
        case (.rightTrigger, .playStation): "R2"
        case (.leftStick, _): "L3"
        case (.rightStick, _): "R3"
        case (.options, _): "⋯"
        case (.menu, _): "≡"
        case (.dpadUp, _): "D-Pad ↑"
        case (.dpadDown, _): "D-Pad ↓"
        case (.dpadLeft, _): "D-Pad ←"
        case (.dpadRight, _): "D-Pad →"
        }
    }

    public func sfSymbol(for style: ControllerGlyphStyle) -> String {
        switch (self, style) {
        case (.south, .xbox): "a.circle.fill"
        case (.south, .playStation): "xmark.circle.fill"
        case (.east, .xbox): "b.circle.fill"
        case (.east, .playStation): "circle.circle.fill"
        case (.west, .xbox): "x.circle.fill"
        case (.west, .playStation): "square.circle.fill"
        case (.north, .xbox): "y.circle.fill"
        case (.north, .playStation): "triangle.circle.fill"
        case (.leftShoulder, .xbox): "lb.rectangle.roundedbottom.fill"
        case (.leftShoulder, .playStation): "l1.rectangle.roundedbottom.fill"
        case (.rightShoulder, .xbox): "rb.rectangle.roundedbottom.fill"
        case (.rightShoulder, .playStation): "r1.rectangle.roundedbottom.fill"
        case (.leftTrigger, .xbox): "lt.rectangle.roundedtop.fill"
        case (.leftTrigger, .playStation): "l2.rectangle.roundedtop.fill"
        case (.rightTrigger, .xbox): "rt.rectangle.roundedtop.fill"
        case (.rightTrigger, .playStation): "r2.rectangle.roundedtop.fill"
        case (.leftStick, _): "l.joystick.press.down.fill"
        case (.rightStick, _): "r.joystick.press.down.fill"
        case (.options, _): "ellipsis.circle.fill"
        case (.menu, _): "line.3.horizontal.circle.fill"
        case (.dpadUp, _): "dpad.up.filled"
        case (.dpadDown, _): "dpad.down.filled"
        case (.dpadLeft, _): "dpad.left.filled"
        case (.dpadRight, _): "dpad.right.filled"
        }
    }

    public static let remappable: [PhysicalButton] = [
        .south, .east, .west, .north,
        .leftShoulder, .rightShoulder, .leftTrigger, .rightTrigger,
        .leftStick, .rightStick, .options, .menu,
    ]
}

/// Target console button/action a physical button can trigger.
public enum VirtualAction: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case none
    case a, b, x, y
    case one, two
    case c, z
    case l, r, zl, zr
    case l3, r3
    case minus, plus, home
    case shake
    case recenterPointer

    public var id: String { rawValue }

    public var padButton: PadButtons? {
        switch self {
        case .none, .recenterPointer: nil
        case .a: .a
        case .b: .b
        case .x: .x
        case .y: .y
        case .one: .one
        case .two: .two
        case .c: .c
        case .z: .z
        case .l: .l
        case .r: .r
        case .zl: .zl
        case .zr: .zr
        case .l3: .l3
        case .r3: .r3
        case .minus: .minus
        case .plus: .plus
        case .home: .home
        case .shake: .shake
        }
    }

    public func label(in mode: PadMode) -> String {
        if mode.isPlayStation {
            switch self {
            case .none: return "Unassigned"
            case .b: return "Cross (✕)"
            case .a: return "Circle (○)"
            case .y: return "Square (□)"
            case .x: return "Triangle (△)"
            case .l: return mode == .psp ? "L" : "L1"
            case .r: return mode == .psp ? "R" : "R1"
            case .zl: return "L2"
            case .zr: return "R2"
            case .l3: return "L3"
            case .r3: return "R3"
            case .minus: return "Select"
            case .plus: return "Start"
            default: break
            }
        }
        switch self {
        case .none: return "Unassigned"
        case .a: return "A"
        case .b: return "B"
        case .x: return "X"
        case .y: return "Y"
        case .one: return "1"
        case .two: return "2"
        case .c: return "C (Nunchuk)"
        case .z: return "Z (Nunchuk)"
        case .l: return "L"
        case .r: return "R"
        case .zl: return "ZL"
        case .zr: return "ZR"
        case .l3: return "L3"
        case .r3: return "R3"
        case .minus: return "− (Minus)"
        case .plus: return "+ (Plus)"
        case .home: return "Wii Home"
        case .shake: return "Shake"
        case .recenterPointer: return "Recenter Pointer"
        }
    }

    public static func available(in mode: PadMode) -> [VirtualAction] {
        switch mode {
        case .remote:
            [.none, .a, .b, .one, .two, .shake, .minus, .plus, .home, .recenterPointer]
        case .nunchuk:
            [.none, .a, .b, .c, .z, .one, .two, .shake, .minus, .plus, .home, .recenterPointer]
        case .sideways:
            [.none, .two, .one, .a, .b, .shake, .minus, .plus, .home]
        case .classic:
            [.none, .a, .b, .x, .y, .l, .r, .zl, .zr, .minus, .plus, .home]
        case .psx, .ps2:
            [.none, .b, .a, .y, .x, .l, .r, .zl, .zr, .l3, .r3, .minus, .plus]
        case .psp:
            [.none, .b, .a, .y, .x, .l, .r, .minus, .plus]
        }
    }
}

/// Snapshot of a physical gamepad's current state (all axes in [-1, 1], right & up positive).
public struct GamepadSnapshot: Equatable, Sendable {
    public var pressed: Set<PhysicalButton>
    public var leftX: Double
    public var leftY: Double
    public var rightX: Double
    public var rightY: Double
    public var leftTriggerValue: Double
    public var rightTriggerValue: Double

    public init(
        pressed: Set<PhysicalButton> = [],
        leftX: Double = 0,
        leftY: Double = 0,
        rightX: Double = 0,
        rightY: Double = 0,
        leftTriggerValue: Double = 0,
        rightTriggerValue: Double = 0
    ) {
        self.pressed = pressed
        self.leftX = leftX
        self.leftY = leftY
        self.rightX = rightX
        self.rightY = rightY
        self.leftTriggerValue = leftTriggerValue
        self.rightTriggerValue = rightTriggerValue
    }
}

/// Shortcut chord used on a Backbone One to open the in-game Playcast menu.
public enum OverlayShortcut: String, CaseIterable, Codable, Sendable, Identifiable {
    case optionsAndMenu
    case l3AndR3
    case holdOptions

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .optionsAndMenu: "Hold ⋯ + ≡"
        case .l3AndR3: "Hold L3 + R3"
        case .holdOptions: "Hold ⋯ (1s)"
        }
    }

    public var holdDuration: TimeInterval {
        switch self {
        case .optionsAndMenu, .l3AndR3: 0.35
        case .holdOptions: 0.9
        }
    }

    public func isHeld(in pressed: Set<PhysicalButton>) -> Bool {
        switch self {
        case .optionsAndMenu:
            pressed.contains(.options) && pressed.contains(.menu)
        case .l3AndR3:
            pressed.contains(.leftStick) && pressed.contains(.rightStick)
        case .holdOptions:
            pressed.contains(.options) && !pressed.contains(.menu)
        }
    }
}

/// User-customizable controller settings and per-mode bindings.
public struct ControllerPreferences: Codable, Equatable, Sendable {
    /// Overrides keyed by `PadMode.rawValue` string -> `PhysicalButton.rawValue` -> `VirtualAction`.
    public var overrides: [String: [String: VirtualAction]] = [:]
    /// When true in Wii Classic mode, swaps A/B and X/Y to match printed Xbox-style letters.
    public var swapClassicFaceButtons: Bool = false
    /// Radial deadzone for both thumbsticks (0.0 ... 0.35).
    public var deadzone: Double = 0.12
    /// Analog trigger press threshold (0.1 ... 0.8).
    public var triggerThreshold: Double = 0.35
    /// Right-stick Wii IR pointer speed in normalized screen halves per second.
    public var pointerSpeed: Double = 2.0
    /// In-game menu shortcut chord.
    public var overlayShortcut: OverlayShortcut = .optionsAndMenu
    /// When true, pressing the Backbone/Home button (if delivered by iOS) opens the Playcast menu.
    public var homeButtonOpensOverlay: Bool = true
    /// Optional manual glyph override; nil means auto-detect from the connected controller.
    public var glyphOverride: ControllerGlyphStyle?

    public init() {}

    public func action(for button: PhysicalButton, in mode: PadMode) -> VirtualAction {
        if let custom = overrides[String(mode.rawValue)]?[button.rawValue] {
            return custom
        }
        var base = Self.defaultBindings(for: mode)[button] ?? .none
        if mode == .classic && swapClassicFaceButtons {
            switch base {
            case .a: base = .b
            case .b: base = .a
            case .x: base = .y
            case .y: base = .x
            default: break
            }
        }
        return base
    }

    public mutating func setAction(_ action: VirtualAction, for button: PhysicalButton, in mode: PadMode) {
        let key = String(mode.rawValue)
        var map = overrides[key] ?? [:]
        map[button.rawValue] = action
        overrides[key] = map
    }

    public mutating func reset(mode: PadMode) {
        overrides.removeValue(forKey: String(mode.rawValue))
    }

    public func hasCustomBindings(for mode: PadMode) -> Bool {
        !(overrides[String(mode.rawValue)]?.isEmpty ?? true)
    }

    /// Default Backbone One bindings mirroring `web/input.js` `GAMEPAD`.
    public static func defaultBindings(for mode: PadMode) -> [PhysicalButton: VirtualAction] {
        switch mode {
        case .remote:
            [
                .south: .a, .east: .b, .west: .one, .north: .two,
                .rightShoulder: .shake, .rightTrigger: .b,
                .rightStick: .recenterPointer,
                .options: .minus, .menu: .plus,
            ]
        case .nunchuk:
            [
                .south: .a, .east: .b, .west: .one, .north: .two,
                .leftShoulder: .c, .leftTrigger: .z,
                .rightShoulder: .shake, .rightTrigger: .b,
                .rightStick: .recenterPointer,
                .options: .minus, .menu: .plus,
            ]
        case .sideways:
            [
                .south: .two, .east: .a, .west: .one, .north: .b,
                .rightShoulder: .shake,
                .options: .minus, .menu: .plus,
            ]
        case .classic:
            // Positional Nintendo layout: bottom=B, right=A, left=Y, top=X.
            [
                .south: .b, .east: .a, .west: .y, .north: .x,
                .leftShoulder: .l, .rightShoulder: .r,
                .leftTrigger: .zl, .rightTrigger: .zr,
                .options: .minus, .menu: .plus,
            ]
        case .psx, .ps2:
            [
                .south: .b, .east: .a, .west: .y, .north: .x,
                .leftShoulder: .l, .rightShoulder: .r,
                .leftTrigger: .zl, .rightTrigger: .zr,
                .leftStick: .l3, .rightStick: .r3,
                .options: .minus, .menu: .plus,
            ]
        case .psp:
            [
                .south: .b, .east: .a, .west: .y, .north: .x,
                .leftShoulder: .l, .rightShoulder: .r,
                .options: .minus, .menu: .plus,
            ]
        }
    }

    /// Maps a `GamepadSnapshot` into `PadButtons`, stick axes, and optional Wii IR pointer updates.
    public func evaluate(
        snapshot: GamepadSnapshot,
        mode: PadMode,
        dt: Double,
        pointer: inout (x: Double, y: Double, visible: Bool)
    ) -> (buttons: PadButtons, stickX: Double, stickY: Double, rightX: Double, rightY: Double, recenter: Bool) {
        var buttons: PadButtons = []
        var recenter = false

        var active = snapshot.pressed
        if snapshot.leftTriggerValue >= triggerThreshold { active.insert(.leftTrigger) }
        if snapshot.rightTriggerValue >= triggerThreshold { active.insert(.rightTrigger) }

        if active.contains(.dpadUp) { buttons.insert(.up) }
        if active.contains(.dpadDown) { buttons.insert(.down) }
        if active.contains(.dpadLeft) { buttons.insert(.left) }
        if active.contains(.dpadRight) { buttons.insert(.right) }

        for button in PhysicalButton.remappable where active.contains(button) {
            let act = action(for: button, in: mode)
            if act == .recenterPointer {
                recenter = true
            } else if let bit = act.padButton {
                buttons.insert(bit)
            }
        }

        let left = InputMath.applyDeadzone(x: snapshot.leftX, y: snapshot.leftY, inner: deadzone)
        let right = InputMath.applyDeadzone(x: snapshot.rightX, y: snapshot.rightY, inner: deadzone)

        var stickX = 0.0
        var stickY = 0.0
        if mode == .sideways || mode == .remote {
            if left.x < -0.5 { buttons.insert(.left) }
            if left.x > 0.5 { buttons.insert(.right) }
            if left.y < -0.5 { buttons.insert(.down) }
            if left.y > 0.5 { buttons.insert(.up) }
        } else {
            stickX = left.x
            stickY = left.y
        }

        var rightX = 0.0
        var rightY = 0.0
        if mode.usesDualSticks {
            rightX = right.x
            rightY = right.y
        } else if right.x != 0 || right.y != 0 {
            let step = min(0.05, max(0, dt)) * pointerSpeed
            pointer.x = InputMath.clamp(pointer.x + right.x * step)
            pointer.y = InputMath.clamp(pointer.y + right.y * step)
            pointer.visible = true
        }

        if recenter && mode.usesPointer {
            pointer = (0, 0, true)
        }

        return (buttons, stickX, stickY, rightX, rightY, recenter)
    }

    /// Suggested controller mode for a game, matching `web/input.js`.
    public static func suggestedMode(system: ConsoleSystem?, code: String?) -> PadMode {
        switch system {
        case .psx: return .psx
        case .ps2: return .ps2
        case .psp: return .psp
        case .wii, .none:
            let prefix = String((code ?? "").prefix(3)).uppercased()
            if classicGamePrefixes.contains(prefix) { return .classic }
            if sidewaysGamePrefixes.contains(prefix) { return .sideways }
            return .nunchuk
        }
    }

    private static let classicGamePrefixes: Set<String> = [
        "RMC", "RSB", "RDG", "STK", "RMH", "RSF", "SNC",
    ]
    private static let sidewaysGamePrefixes: Set<String> = [
        "SMN", "SF8", "R8P", "RWL", "SUK", "R3O", "SSQ",
    ]

    /// Detects whether a controller is a Backbone One and which glyph style fits it.
    public static func detectGlyphStyle(
        vendorName: String?,
        productCategory: String?,
        southSymbolName: String?
    ) -> (isBackbone: Bool, style: ControllerGlyphStyle) {
        let vendor = (vendorName ?? "").lowercased()
        let category = (productCategory ?? "").lowercased()
        let symbol = (southSymbolName ?? "").lowercased()
        let isBackbone = vendor.contains("backbone") || category.contains("backbone")
        let isPS = symbol.contains("xmark")
            || vendor.contains("playstation")
            || vendor.contains("dualsense")
            || vendor.contains("dualshock")
            || category.contains("dualsense")
            || category.contains("dualshock")
        return (isBackbone, isPS ? .playStation : .xbox)
    }
}
