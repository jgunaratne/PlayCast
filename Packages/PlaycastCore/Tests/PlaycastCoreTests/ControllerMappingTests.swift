import XCTest
@testable import PlaycastCore

final class ControllerMappingTests: XCTestCase {
    func testPlayStationPositionalMapping() {
        let prefs = ControllerPreferences()
        var pointer = (x: 0.0, y: 0.0, visible: false)
        let snap = GamepadSnapshot(
            pressed: [.south, .east, .leftShoulder, .leftStick, .options, .menu],
            leftX: 0.0, leftY: 1.0, // up is positive in GCController
            rightX: -1.0, rightY: 0.0,
            leftTriggerValue: 0.0, rightTriggerValue: 0.8
        )
        let out = prefs.evaluate(snapshot: snap, mode: .ps2, dt: 1.0 / 60.0, pointer: &pointer)
        // Cross (south) -> BtnB, Circle (east) -> BtnA, L1 -> BtnL, R2 -> BtnZR, L3 -> BtnL3.
        XCTAssertEqual(out.buttons, [.b, .a, .l, .zr, .l3, .minus, .plus])
        XCTAssertEqual(out.stickY, 1.0, accuracy: 0.001)
        XCTAssertEqual(out.rightX, -1.0, accuracy: 0.001)
        XCTAssertFalse(pointer.visible)
    }

    func testNunchukRightStickDrivesPointerAndR3Recenters() {
        let prefs = ControllerPreferences()
        var pointer = (x: 0.0, y: 0.0, visible: false)
        let move = GamepadSnapshot(pressed: [.south], rightX: 1.0, rightY: 0.5, leftTriggerValue: 0.9)
        let out = prefs.evaluate(snapshot: move, mode: .nunchuk, dt: 0.05, pointer: &pointer)
        XCTAssertEqual(out.buttons, [.a, .z])
        XCTAssertGreaterThan(pointer.x, 0)
        XCTAssertGreaterThan(pointer.y, 0)
        XCTAssertTrue(pointer.visible)

        let recenter = GamepadSnapshot(pressed: [.rightStick])
        _ = prefs.evaluate(snapshot: recenter, mode: .nunchuk, dt: 0.016, pointer: &pointer)
        XCTAssertEqual(pointer.x, 0)
        XCTAssertEqual(pointer.y, 0)
        XCTAssertTrue(pointer.visible)
    }

    func testClassicSwapAndCustomOverride() {
        var prefs = ControllerPreferences()
        XCTAssertEqual(prefs.action(for: .south, in: .classic), .b)
        XCTAssertEqual(prefs.action(for: .east, in: .classic), .a)

        prefs.swapClassicFaceButtons = true
        XCTAssertEqual(prefs.action(for: .south, in: .classic), .a)
        XCTAssertEqual(prefs.action(for: .east, in: .classic), .b)

        prefs.setAction(.shake, for: .leftStick, in: .nunchuk)
        XCTAssertEqual(prefs.action(for: .leftStick, in: .nunchuk), .shake)
        XCTAssertTrue(prefs.hasCustomBindings(for: .nunchuk))
        prefs.reset(mode: .nunchuk)
        XCTAssertFalse(prefs.hasCustomBindings(for: .nunchuk))
    }

    func testSuggestedModeMatchesWebClient() {
        XCTAssertEqual(ControllerPreferences.suggestedMode(system: .wii, code: "RMCE01"), .classic)
        XCTAssertEqual(ControllerPreferences.suggestedMode(system: .wii, code: "SMNE01"), .sideways)
        XCTAssertEqual(ControllerPreferences.suggestedMode(system: .wii, code: "RMGE01"), .nunchuk)
        XCTAssertEqual(ControllerPreferences.suggestedMode(system: .psx, code: nil), .psx)
        XCTAssertEqual(ControllerPreferences.suggestedMode(system: .ps2, code: nil), .ps2)
        XCTAssertEqual(ControllerPreferences.suggestedMode(system: .psp, code: nil), .psp)
    }

    func testBackboneEditionDetection() {
        let std = ControllerPreferences.detectGlyphStyle(
            vendorName: "Backbone One",
            productCategory: "MFi",
            southSymbolName: "a.circle"
        )
        XCTAssertTrue(std.isBackbone)
        XCTAssertEqual(std.style, .xbox)

        let ps = ControllerPreferences.detectGlyphStyle(
            vendorName: "Backbone One PlayStation Edition",
            productCategory: "MFi",
            southSymbolName: "xmark.circle"
        )
        XCTAssertTrue(ps.isBackbone)
        XCTAssertEqual(ps.style, .playStation)
    }
}
