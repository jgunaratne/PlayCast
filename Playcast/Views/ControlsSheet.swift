import PlaycastCore
import SwiftUI

/// Backbone One status, button remapping per console mode, stick/trigger tuning, and live input tester.
struct ControlsSheet: View {
    @Environment(BackboneControllerManager.self) private var controller
    @Environment(\.dismiss) private var dismiss

    @State private var inspectedMode: PadMode = .nunchuk

    var body: some View {
        @Bindable var controller = controller
        let style = controller.glyphStyle

        NavigationStack {
            List {
                // Connected controller status
                Section("Controller") {
                    HStack(spacing: 12) {
                        Image(systemName: controller.isConnected ? "gamecontroller.fill" : "gamecontroller")
                            .font(.title2)
                            .foregroundStyle(controller.isConnected ? .green : .secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(controller.controllerName ?? "No Controller Connected")
                                .font(.body.weight(.semibold))
                            Text(
                                controller.isConnected
                                ? (controller.isBackbone ? "Backbone One · \(style.displayName)" : style.displayName)
                                : "Snap your iPhone into your Backbone One (or pair a Bluetooth controller)."
                            )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)

                    Picker("Button Labels", selection: $controller.preferences.glyphOverride) {
                        Text("Auto (\(controller.detectedGlyphStyle == .playStation ? "PS" : "ABXY"))")
                            .tag(ControllerGlyphStyle?.none)
                        ForEach(ControllerGlyphStyle.allCases, id: \.self) { s in
                            Text(s.displayName).tag(ControllerGlyphStyle?.some(s))
                        }
                    }

                    Picker("In-Game Menu Shortcut", selection: $controller.preferences.overlayShortcut) {
                        ForEach(OverlayShortcut.allCases) { shortcut in
                            Text(shortcut.displayName).tag(shortcut)
                        }
                    }

                    Toggle("Backbone / Home Opens Menu", isOn: $controller.preferences.homeButtonOpensOverlay)
                }

                // Live input tester when connected
                if controller.isConnected {
                    Section("Live Input Tester") {
                        LiveInputTesterView(snapshot: controller.liveSnapshot, style: style)
                    }
                }

                // Tuning
                Section("Sticks & Triggers") {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Stick Deadzone")
                            Spacer()
                            Text("\(Int((controller.preferences.deadzone * 100).rounded()))%")
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Slider(value: $controller.preferences.deadzone, in: 0.0...0.30, step: 0.01)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Trigger Threshold")
                            Spacer()
                            Text("\(Int((controller.preferences.triggerThreshold * 100).rounded()))%")
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Slider(value: $controller.preferences.triggerThreshold, in: 0.10...0.75, step: 0.05)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Wii Pointer Speed (Right Stick)")
                            Spacer()
                            Text(String(format: "%.1f×", controller.preferences.pointerSpeed / 2.0))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Slider(value: $controller.preferences.pointerSpeed, in: 0.8...4.0, step: 0.2)
                    }

                    Toggle("Swap A/B & X/Y in Wii Classic", isOn: $controller.preferences.swapClassicFaceButtons)
                }

                // Per-mode button mapping
                Section {
                    Picker("Console Layout", selection: $inspectedMode) {
                        ForEach(PadMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }

                    let actions = VirtualAction.available(in: inspectedMode)
                    ForEach(PhysicalButton.remappable) { button in
                        Picker(selection: Binding(
                            get: { controller.preferences.action(for: button, in: inspectedMode) },
                            set: { controller.preferences.setAction($0, for: button, in: inspectedMode) }
                        )) {
                            ForEach(actions) { action in
                                Text(action.label(in: inspectedMode)).tag(action)
                            }
                        } label: {
                            Label(button.label(for: style), systemImage: button.sfSymbol(for: style))
                        }
                    }

                    if controller.preferences.hasCustomBindings(for: inspectedMode) {
                        Button("Reset \(inspectedMode.shortName) Defaults", role: .destructive) {
                            controller.preferences.reset(mode: inspectedMode)
                        }
                    }
                } header: {
                    Text("Button Mapping")
                } footer: {
                    if inspectedMode.usesPointer {
                        Text("In \(inspectedMode.displayName) mode, the right stick moves the Wii pointer, or you can drag directly on the screen. Optional gyro aiming is in the in-game menu.")
                    } else if inspectedMode == .sideways {
                        Text("Both the D-pad and left stick move in Sideways Remote mode.")
                    }
                }
            }
            .navigationTitle("Controls")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
        .onAppear {
            inspectedMode = controller.mode
            controller.isTesterVisible = true
        }
        .onDisappear {
            controller.isTesterVisible = false
        }
    }
}

private struct LiveInputTesterView: View {
    let snapshot: GamepadSnapshot
    let style: ControllerGlyphStyle

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 24) {
                stickGauge(label: "L", x: snapshot.leftX, y: snapshot.leftY)
                stickGauge(label: "R", x: snapshot.rightX, y: snapshot.rightY)
                VStack(alignment: .leading, spacing: 8) {
                    triggerBar(label: PhysicalButton.leftTrigger.label(for: style), value: snapshot.leftTriggerValue)
                    triggerBar(label: PhysicalButton.rightTrigger.label(for: style), value: snapshot.rightTriggerValue)
                }
            }

            let pressed = PhysicalButton.allCases.filter { snapshot.pressed.contains($0) }
            if pressed.isEmpty {
                Text("Press any button on your controller…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text(pressed.map { $0.label(for: style) }.joined(separator: "  ·  "))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
            }
        }
        .padding(.vertical, 4)
    }

    private func stickGauge(label: String, x: Double, y: Double) -> some View {
        ZStack {
            Circle()
                .fill(Color(.tertiarySystemFill))
                .frame(width: 56, height: 56)
            Text(label)
                .font(.caption2.bold())
                .foregroundStyle(.tertiary)
            Circle()
                .fill(Color.accentColor)
                .frame(width: 14, height: 14)
                .offset(x: x * 20, y: -y * 20)
        }
    }

    private func triggerBar(label: String, value: Double) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.caption.weight(.semibold))
                .frame(width: 26, alignment: .leading)
            ProgressView(value: min(1, max(0, value)))
        }
    }
}
