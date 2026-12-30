import PlaycastCore
import SwiftUI

/// Lightweight translucent virtual controller shown only when no Backbone One (or other
/// `GCController`) is connected.
struct TouchControlsOverlay: View {
    @Environment(BackboneControllerManager.self) private var controller

    private var mode: PadMode { controller.mode }

    var body: some View {
        VStack {
            // Shoulder buttons
            HStack {
                HStack(spacing: 10) {
                    if mode == .nunchuk {
                        padButton("C", .c, width: 54, height: 34)
                        padButton("Z", .z, width: 54, height: 34)
                    } else if mode == .classic || mode.isPlayStation {
                        padButton(mode.isPlayStation ? "L1" : "L", .l, width: 54, height: 34)
                        if mode != .psp {
                            padButton(mode.isPlayStation ? "L2" : "ZL", .zl, width: 54, height: 34)
                        }
                    }
                }
                Spacer()
                HStack(spacing: 10) {
                    if !mode.isPlayStation && mode != .classic {
                        padButton("Shake", .shake, width: 68, height: 34)
                    } else {
                        if mode != .psp {
                            padButton(mode.isPlayStation ? "R2" : "ZR", .zr, width: 54, height: 34)
                        }
                        padButton(mode.isPlayStation ? "R1" : "R", .r, width: 54, height: 34)
                    }
                }
            }
            .padding(.top, 52)
            .padding(.horizontal, 24)

            Spacer()

            // Lower controls: stick / D-pad on left, center start/select, face buttons on right.
            HStack(alignment: .bottom) {
                if mode == .sideways || mode == .remote {
                    dpadCluster
                } else {
                    VirtualThumbstick { x, y in
                        controller.setTouchLeftStick(x: x, y: y)
                    }
                }

                Spacer()

                HStack(spacing: 14) {
                    padButton(mode.isPlayStation ? "SEL" : "−", .minus, width: 48, height: 30)
                    padButton(mode.isPlayStation ? "STR" : "+", .plus, width: 48, height: 30)
                }
                .padding(.bottom, 8)

                Spacer()

                faceCluster
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 18)
        }
    }

    private var dpadCluster: some View {
        VStack(spacing: 4) {
            padButton("▲", .up, width: 48, height: 48)
            HStack(spacing: 48) {
                padButton("◀", .left, width: 48, height: 48)
                padButton("▶", .right, width: 48, height: 48)
            }
            padButton("▼", .down, width: 48, height: 48)
        }
    }

    @ViewBuilder
    private var faceCluster: some View {
        if mode.isPlayStation {
            diamond(top: ("△", .x), left: ("□", .y), right: ("○", .a), bottom: ("✕", .b))
        } else if mode == .classic {
            diamond(top: ("X", .x), left: ("Y", .y), right: ("A", .a), bottom: ("B", .b))
        } else if mode == .sideways {
            diamond(top: ("B", .b), left: ("1", .one), right: ("A", .a), bottom: ("2", .two))
        } else {
            diamond(top: ("2", .two), left: ("1", .one), right: ("B", .b), bottom: ("A", .a))
        }
    }

    private func diamond(
        top: (String, PadButtons),
        left: (String, PadButtons),
        right: (String, PadButtons),
        bottom: (String, PadButtons)
    ) -> some View {
        VStack(spacing: 4) {
            padButton(top.0, top.1, width: 50, height: 50)
            HStack(spacing: 44) {
                padButton(left.0, left.1, width: 50, height: 50)
                padButton(right.0, right.1, width: 50, height: 50)
            }
            padButton(bottom.0, bottom.1, width: 50, height: 50)
        }
    }

    private func padButton(_ label: String, _ button: PadButtons, width: CGFloat, height: CGFloat) -> some View {
        TouchPadButton(label: label, width: width, height: height) { pressed in
            controller.setTouchButton(button, pressed: pressed)
        }
    }
}

private struct TouchPadButton: View {
    let label: String
    let width: CGFloat
    let height: CGFloat
    let onChange: (Bool) -> Void

    @State private var isPressed = false

    var body: some View {
        Text(label)
            .font(.subheadline.weight(.bold))
            .foregroundStyle(.white.opacity(isPressed ? 1.0 : 0.85))
            .frame(width: width, height: height)
            .background(
                (isPressed ? Color.white.opacity(0.42) : Color.white.opacity(0.16)),
                in: Capsule()
            )
            .overlay(Capsule().strokeBorder(.white.opacity(0.28), lineWidth: 0.75))
            .scaleEffect(isPressed ? 0.92 : 1.0)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        if !isPressed {
                            isPressed = true
                            onChange(true)
                        }
                    }
                    .onEnded { _ in
                        if isPressed {
                            isPressed = false
                            onChange(false)
                        }
                    }
            )
    }
}

private struct VirtualThumbstick: View {
    let onChange: (Double, Double) -> Void
    @State private var offset: CGSize = .zero
    private let radius: CGFloat = 62

    var body: some View {
        ZStack {
            Circle()
                .fill(.white.opacity(0.12))
                .overlay(Circle().strokeBorder(.white.opacity(0.25), lineWidth: 1))
                .frame(width: radius * 2, height: radius * 2)

            Circle()
                .fill(.white.opacity(0.42))
                .frame(width: 52, height: 52)
                .offset(offset)
        }
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let dx = value.location.x - radius
                    let dy = value.location.y - radius
                    let dist = max(1, hypot(dx, dy) / radius)
                    let nx = (dx / radius) / dist
                    let ny = (dy / radius) / dist
                    offset = CGSize(width: nx * radius * 0.58, height: ny * radius * 0.58)
                    onChange(Double(nx), Double(-ny)) // up is positive
                }
                .onEnded { _ in
                    offset = .zero
                    onChange(0, 0)
                }
        )
    }
}
