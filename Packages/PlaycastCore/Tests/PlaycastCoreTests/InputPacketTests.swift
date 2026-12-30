import XCTest
@testable import PlaycastCore

final class InputPacketTests: XCTestCase {
    func testNeutralPacketMatchesGoWireFormat() throws {
        let input = PadInput.neutral(mode: .nunchuk, seq: 1)
        let data = input.encode()
        XCTAssertEqual(data.count, 28)
        XCTAssertEqual(data[0], 1) // version
        XCTAssertEqual(data[1], 1) // ModeNunchuk
        XCTAssertEqual(data[2], 1) // seq LE lo
        XCTAssertEqual(data[3], 0) // seq LE hi
        XCTAssertEqual(Array(data[4..<8]), [0, 0, 0, 0])

        let decoded = try PadInput.decode(data)
        XCTAssertEqual(decoded.mode, .nunchuk)
        XCTAssertEqual(decoded.seq, 1)
        XCTAssertEqual(decoded.buttons, [])
        XCTAssertEqual(decoded.accel.x, 0, accuracy: 0.001)
        XCTAssertEqual(decoded.accel.y, 0, accuracy: 0.001)
        XCTAssertEqual(decoded.accel.z, 1.0, accuracy: 0.001)
        XCTAssertEqual(decoded.gyro, .zero)
    }

    func testPlayStationSubModesAllEncodeAsWireMode4() throws {
        for mode in [PadMode.psx, .ps2, .psp] {
            let data = PadInput(mode: mode, seq: 42, buttons: [.b, .l3, .r3]).encode()
            XCTAssertEqual(data[1], 4)
            let decoded = try PadInput.decode(data)
            XCTAssertEqual(decoded.mode, .psx)
            XCTAssertEqual(decoded.buttons, [.b, .l3, .r3])
        }
    }

    func testButtonBitPositionsMatchPadGo() {
        XCTAssertEqual(PadButtons.a.rawValue, 1 << 0)
        XCTAssertEqual(PadButtons.b.rawValue, 1 << 1)
        XCTAssertEqual(PadButtons.one.rawValue, 1 << 2)
        XCTAssertEqual(PadButtons.two.rawValue, 1 << 3)
        XCTAssertEqual(PadButtons.minus.rawValue, 1 << 4)
        XCTAssertEqual(PadButtons.plus.rawValue, 1 << 5)
        XCTAssertEqual(PadButtons.home.rawValue, 1 << 6)
        XCTAssertEqual(PadButtons.up.rawValue, 1 << 7)
        XCTAssertEqual(PadButtons.down.rawValue, 1 << 8)
        XCTAssertEqual(PadButtons.left.rawValue, 1 << 9)
        XCTAssertEqual(PadButtons.right.rawValue, 1 << 10)
        XCTAssertEqual(PadButtons.c.rawValue, 1 << 11)
        XCTAssertEqual(PadButtons.z.rawValue, 1 << 12)
        XCTAssertEqual(PadButtons.x.rawValue, 1 << 13)
        XCTAssertEqual(PadButtons.y.rawValue, 1 << 14)
        XCTAssertEqual(PadButtons.l.rawValue, 1 << 15)
        XCTAssertEqual(PadButtons.r.rawValue, 1 << 16)
        XCTAssertEqual(PadButtons.zl.rawValue, 1 << 17)
        XCTAssertEqual(PadButtons.zr.rawValue, 1 << 18)
        XCTAssertEqual(PadButtons.shake.rawValue, 1 << 19)
        XCTAssertEqual(PadButtons.pointer.rawValue, 1 << 20)
        XCTAssertEqual(PadButtons.l3.rawValue, 1 << 21)
        XCTAssertEqual(PadButtons.r3.rawValue, 1 << 22)
    }

    func testRoundTripAxesAndClamping() throws {
        let input = PadInput(
            mode: .classic,
            seq: 0xBEEF,
            buttons: [.a, .zr, .pointer],
            stickX: -0.5,
            stickY: 0.75,
            pointerX: 1.5,   // clamped to 1.0
            pointerY: -2.0,  // clamped to -1.0
            accel: Vec3(x: -4.0, y: 2.0, z: 8.0),
            gyro: Vec3(x: 500, y: -1000, z: 2500) // z clamped to 2000
        )
        let data = input.encode()
        XCTAssertEqual(data[2], 0xEF)
        XCTAssertEqual(data[3], 0xBE)

        let decoded = try PadInput.decode(data)
        XCTAssertEqual(decoded.seq, 0xBEEF)
        XCTAssertEqual(decoded.stickX, -0.5, accuracy: 0.0001)
        XCTAssertEqual(decoded.stickY, 0.75, accuracy: 0.0001)
        XCTAssertEqual(decoded.pointerX, 1.0, accuracy: 0.0001)
        XCTAssertEqual(decoded.pointerY, -1.0, accuracy: 0.0001)
        XCTAssertEqual(decoded.accel.x, -4.0, accuracy: 0.001)
        XCTAssertEqual(decoded.accel.y, 2.0, accuracy: 0.001)
        XCTAssertEqual(decoded.accel.z, 8.0, accuracy: 0.001)
        XCTAssertEqual(decoded.gyro.x, 500, accuracy: 0.1)
        XCTAssertEqual(decoded.gyro.y, -1000, accuracy: 0.1)
        XCTAssertEqual(decoded.gyro.z, 2000, accuracy: 0.1)
    }

    func testDecodeRejectsInvalidPackets() {
        XCTAssertThrowsError(try PadInput.decode(Data(count: 10)))
        var badVersion = Data(count: 28)
        badVersion[0] = 2
        XCTAssertThrowsError(try PadInput.decode(badVersion))
        var badMode = Data(count: 28)
        badMode[0] = 1
        badMode[1] = 5
        XCTAssertThrowsError(try PadInput.decode(badMode))
    }

    func testDeadzoneAndPointerFromTouch() {
        let zero = InputMath.applyDeadzone(x: 0.05, y: -0.05, inner: 0.12)
        XCTAssertEqual(zero.x, 0)
        XCTAssertEqual(zero.y, 0)

        let full = InputMath.applyDeadzone(x: 0, y: 1.0, inner: 0.12)
        XCTAssertEqual(full.x, 0, accuracy: 0.0001)
        XCTAssertEqual(full.y, 1.0, accuracy: 0.0001)

        // 16:9 video centered inside a wider 2000x900 landscape screen -> video is 1600x900 at x=200.
        let center = InputMath.pointerFromTouch(
            touchX: 1000, touchY: 450,
            containerWidth: 2000, containerHeight: 900,
            videoWidth: 1280, videoHeight: 720
        )
        XCTAssertEqual(center.x, 0, accuracy: 0.0001)
        XCTAssertEqual(center.y, 0, accuracy: 0.0001)
        XCTAssertTrue(center.visible)

        let topLeft = InputMath.pointerFromTouch(
            touchX: 200, touchY: 0,
            containerWidth: 2000, containerHeight: 900,
            videoWidth: 1280, videoHeight: 720
        )
        XCTAssertEqual(topLeft.x, -1, accuracy: 0.0001)
        XCTAssertEqual(topLeft.y, 1, accuracy: 0.0001)
        XCTAssertTrue(topLeft.visible)

        let pillarbox = InputMath.pointerFromTouch(
            touchX: 50, touchY: 450,
            containerWidth: 2000, containerHeight: 900,
            videoWidth: 1280, videoHeight: 720
        )
        XCTAssertFalse(pillarbox.visible)
    }
}
