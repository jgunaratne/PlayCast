import Foundation

/// Controller mode matching Playcast's `internal/pad/pad.go` and `web/input.js`.
/// PlayStation sub-modes differ in UI labels and defaults; all encode as wire mode 4.
public enum PadMode: UInt8, CaseIterable, Codable, Sendable, Identifiable {
    case remote = 0
    case nunchuk = 1
    case classic = 2
    case sideways = 3
    case psx = 4
    case ps2 = 5
    case psp = 6

    public var id: UInt8 { rawValue }

    /// The byte written at offset 1 of the 28-byte input packet.
    public var wireValue: UInt8 {
        min(rawValue, PadMode.psx.rawValue)
    }

    public var isPlayStation: Bool {
        rawValue >= PadMode.psx.rawValue
    }

    /// True when `pointerX`/`pointerY` carry the right analog stick instead of the Wii IR pointer.
    public var usesDualSticks: Bool {
        self == .classic || isPlayStation
    }

    /// True when the Wii IR pointer is used for aiming.
    public var usesPointer: Bool {
        self == .remote || self == .nunchuk
    }

    public var displayName: String {
        switch self {
        case .remote: "Wii Remote"
        case .nunchuk: "Remote + Nunchuk"
        case .classic: "Classic Controller"
        case .sideways: "Sideways Remote"
        case .psx: "PlayStation"
        case .ps2: "PlayStation 2"
        case .psp: "PSP"
        }
    }

    public var shortName: String {
        switch self {
        case .remote: "Remote"
        case .nunchuk: "Nunchuk"
        case .classic: "Classic"
        case .sideways: "Sideways"
        case .psx: "PS1"
        case .ps2: "PS2"
        case .psp: "PSP"
        }
    }

    public static let wiiModes: [PadMode] = [.nunchuk, .classic, .sideways, .remote]
}

/// Bitmask of buttons in Playcast's 28-byte input packet.
/// Bit positions MUST match `internal/pad/pad.go`.
public struct PadButtons: OptionSet, Hashable, Codable, Sendable {
    public let rawValue: UInt32

    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    public static let a       = PadButtons(rawValue: 1 << 0)
    public static let b       = PadButtons(rawValue: 1 << 1)
    public static let one     = PadButtons(rawValue: 1 << 2)
    public static let two     = PadButtons(rawValue: 1 << 3)
    public static let minus   = PadButtons(rawValue: 1 << 4)
    public static let plus    = PadButtons(rawValue: 1 << 5)
    public static let home    = PadButtons(rawValue: 1 << 6)
    public static let up      = PadButtons(rawValue: 1 << 7)
    public static let down    = PadButtons(rawValue: 1 << 8)
    public static let left    = PadButtons(rawValue: 1 << 9)
    public static let right   = PadButtons(rawValue: 1 << 10)
    public static let c       = PadButtons(rawValue: 1 << 11)
    public static let z       = PadButtons(rawValue: 1 << 12)
    public static let x       = PadButtons(rawValue: 1 << 13)
    public static let y       = PadButtons(rawValue: 1 << 14)
    public static let l       = PadButtons(rawValue: 1 << 15)
    public static let r       = PadButtons(rawValue: 1 << 16)
    public static let zl      = PadButtons(rawValue: 1 << 17)
    public static let zr      = PadButtons(rawValue: 1 << 18)
    public static let shake   = PadButtons(rawValue: 1 << 19)
    public static let pointer = PadButtons(rawValue: 1 << 20)
    public static let l3      = PadButtons(rawValue: 1 << 21)
    public static let r3      = PadButtons(rawValue: 1 << 22)
}

/// Three-axis vector used for accelerometer (g) and gyroscope (deg/s).
public struct Vec3: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var z: Double

    public init(x: Double, y: Double, z: Double) {
        self.x = x
        self.y = y
        self.z = z
    }

    public static let zero = Vec3(x: 0, y: 0, z: 0)
    /// Controller lying flat, screen/top facing up (+1 g on Z).
    public static let neutralAccel = Vec3(x: 0, y: 0, z: 1)
}

/// Complete controller state sent over the unordered WebRTC `input` data channel.
public struct PadInput: Equatable, Sendable {
    public static let packetSize = 28
    public static let packetVersion: UInt8 = 1
    public static let accelRange = 8.0
    public static let gyroRange = 2000.0

    public var mode: PadMode
    public var seq: UInt16
    public var buttons: PadButtons
    /// Range [-1, 1], right and up positive.
    public var stickX: Double
    public var stickY: Double
    /// Range [-1, 1], right and up positive. Right stick in Classic/PlayStation modes.
    public var pointerX: Double
    public var pointerY: Double
    /// Acceleration in g: (left, front, top).
    public var accel: Vec3
    /// Angular velocity in deg/s: (pitch up, roll left, yaw left).
    public var gyro: Vec3

    public init(
        mode: PadMode,
        seq: UInt16 = 0,
        buttons: PadButtons = [],
        stickX: Double = 0,
        stickY: Double = 0,
        pointerX: Double = 0,
        pointerY: Double = 0,
        accel: Vec3 = .neutralAccel,
        gyro: Vec3 = .zero
    ) {
        self.mode = mode
        self.seq = seq
        self.buttons = buttons
        self.stickX = stickX
        self.stickY = stickY
        self.pointerX = pointerX
        self.pointerY = pointerY
        self.accel = accel
        self.gyro = gyro
    }

    public static func neutral(mode: PadMode, seq: UInt16 = 0) -> PadInput {
        PadInput(mode: mode, seq: seq)
    }

    /// Encodes into the exact 28-byte little-endian wire format read by `pad.ParseInput`.
    public func encode() -> Data {
        var data = Data(count: Self.packetSize)
        data.withUnsafeMutableBytes { raw in
            raw.storeBytes(of: Self.packetVersion, toByteOffset: 0, as: UInt8.self)
            raw.storeBytes(of: mode.wireValue, toByteOffset: 1, as: UInt8.self)
            raw.storeBytes(of: seq.littleEndian, toByteOffset: 2, as: UInt16.self)
            raw.storeBytes(of: buttons.rawValue.littleEndian, toByteOffset: 4, as: UInt32.self)
            raw.storeBytes(of: Self.encodeAxis(stickX).littleEndian, toByteOffset: 8, as: Int16.self)
            raw.storeBytes(of: Self.encodeAxis(stickY).littleEndian, toByteOffset: 10, as: Int16.self)
            raw.storeBytes(of: Self.encodeAxis(pointerX).littleEndian, toByteOffset: 12, as: Int16.self)
            raw.storeBytes(of: Self.encodeAxis(pointerY).littleEndian, toByteOffset: 14, as: Int16.self)
            raw.storeBytes(of: Self.encodeAxis(accel.x / Self.accelRange).littleEndian, toByteOffset: 16, as: Int16.self)
            raw.storeBytes(of: Self.encodeAxis(accel.y / Self.accelRange).littleEndian, toByteOffset: 18, as: Int16.self)
            raw.storeBytes(of: Self.encodeAxis(accel.z / Self.accelRange).littleEndian, toByteOffset: 20, as: Int16.self)
            raw.storeBytes(of: Self.encodeAxis(gyro.x / Self.gyroRange).littleEndian, toByteOffset: 22, as: Int16.self)
            raw.storeBytes(of: Self.encodeAxis(gyro.y / Self.gyroRange).littleEndian, toByteOffset: 24, as: Int16.self)
            raw.storeBytes(of: Self.encodeAxis(gyro.z / Self.gyroRange).littleEndian, toByteOffset: 26, as: Int16.self)
        }
        return data
    }

    public enum DecodeError: Error, Equatable {
        case invalidLength(Int)
        case unknownVersion(UInt8)
        case unknownMode(UInt8)
    }

    /// Decodes a 28-byte packet, mirroring `internal/pad/pad.go`'s `ParseInput`.
    public static func decode(_ data: Data) throws -> PadInput {
        guard data.count == packetSize else {
            throw DecodeError.invalidLength(data.count)
        }
        let bytes = Array(data)
        guard bytes[0] == packetVersion else {
            throw DecodeError.unknownVersion(bytes[0])
        }
        guard bytes[1] <= PadMode.psx.rawValue, let mode = PadMode(rawValue: bytes[1]) else {
            throw DecodeError.unknownMode(bytes[1])
        }
        func u16(_ offset: Int) -> UInt16 {
            UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
        }
        func u32(_ offset: Int) -> UInt32 {
            UInt32(bytes[offset])
                | (UInt32(bytes[offset + 1]) << 8)
                | (UInt32(bytes[offset + 2]) << 16)
                | (UInt32(bytes[offset + 3]) << 24)
        }
        func axis(_ offset: Int) -> Double {
            let signed = Int16(bitPattern: u16(offset))
            return max(Double(signed) / Double(Int16.max), -1.0)
        }
        return PadInput(
            mode: mode,
            seq: u16(2),
            buttons: PadButtons(rawValue: u32(4)),
            stickX: axis(8),
            stickY: axis(10),
            pointerX: axis(12),
            pointerY: axis(14),
            accel: Vec3(x: axis(16) * accelRange, y: axis(18) * accelRange, z: axis(20) * accelRange),
            gyro: Vec3(x: axis(22) * gyroRange, y: axis(24) * gyroRange, z: axis(26) * gyroRange)
        )
    }

    public static func encodeAxis(_ value: Double) -> Int16 {
        guard value.isFinite else { return 0 }
        let clamped = min(1.0, max(-1.0, value))
        return Int16((clamped * 32767.0).rounded())
    }
}

/// Shared math helpers for analog sticks and Wii IR pointer mapping.
public enum InputMath {
    /// Degrees from center to edge matching `wiimoteINI` in `internal/dolphin/input.go`.
    public static let aimDegreesX = 9.45
    public static let aimDegreesY = 9.7

    public static func clamp(_ value: Double, min lo: Double = -1, max hi: Double = 1) -> Double {
        Swift.min(hi, Swift.max(lo, value))
    }

    /// Radial deadzone with smooth rescaling, matching `web/input.js`.
    public static func applyDeadzone(
        x: Double,
        y: Double,
        inner: Double = 0.12,
        outer: Double = 0.95
    ) -> (x: Double, y: Double) {
        let clampedInner = clamp(inner, min: 0, max: 0.45)
        let span = max(0.05, outer - clampedInner)
        let length = hypot(x, y)
        guard length >= clampedInner, length > 0 else { return (0, 0) }
        let scale = min(1.0, (length - clampedInner) / span) / length
        return (x * scale, y * scale)
    }

    /// Computes the aspect-fit or aspect-fill rectangle of a video inside a container.
    public static func videoRect(
        containerWidth: Double,
        containerHeight: Double,
        videoWidth: Double,
        videoHeight: Double,
        fill: Bool
    ) -> (x: Double, y: Double, width: Double, height: Double) {
        guard containerWidth > 0, containerHeight > 0 else {
            return (0, 0, 0, 0)
        }
        let ratio = (videoWidth > 0 && videoHeight > 0) ? (videoWidth / videoHeight) : (16.0 / 9.0)
        let width: Double
        if fill {
            width = max(containerWidth, containerHeight * ratio)
        } else {
            width = min(containerWidth, containerHeight * ratio)
        }
        let height = width / ratio
        return (
            x: (containerWidth - width) / 2.0,
            y: (containerHeight - height) / 2.0,
            width: width,
            height: height
        )
    }

    /// Converts a touch location inside the video container into normalized Wii IR pointer
    /// coordinates in [-1, 1] (right and up positive), ignoring letterboxing.
    public static func pointerFromTouch(
        touchX: Double,
        touchY: Double,
        containerWidth: Double,
        containerHeight: Double,
        videoWidth: Double,
        videoHeight: Double,
        fill: Bool = false
    ) -> (x: Double, y: Double, visible: Bool) {
        let rect = videoRect(
            containerWidth: containerWidth,
            containerHeight: containerHeight,
            videoWidth: videoWidth,
            videoHeight: videoHeight,
            fill: fill
        )
        guard rect.width > 0, rect.height > 0 else { return (0, 0, false) }
        let nx = ((touchX - rect.x) / rect.width) * 2.0 - 1.0
        let ny = 1.0 - ((touchY - rect.y) / rect.height) * 2.0
        return (clamp(nx), clamp(ny), abs(nx) <= 1.0 && abs(ny) <= 1.0)
    }
}
