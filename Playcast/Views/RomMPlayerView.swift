import PlaycastCore
import SwiftUI
import WebKit

/// Full-screen landscape player for RomM's built-in EmulatorJS (`/rom/{id}/ejs`).
/// Shares `WKWebsiteDataStore.default()` (so Cloudflare Access & RomM save sync work)
/// and injects a non-intrusive `navigator.getGamepads()` fallback bridge that activates
/// only if WebKit itself does not expose the connected Backbone One.
struct RomMPlayerView: View {
    @Environment(AppModel.self) private var model
    @Environment(BackboneControllerManager.self) private var controller

    let rom: RomMRom
    @State private var reloadToken = 0
    @State private var isHUDVisible = true
    @State private var hideTask: Task<Void, Never>?

    var body: some View {
        @Bindable var model = model

        ZStack {
            Color.black.ignoresSafeArea()

            EmulatorJSWebView(
                url: rom.emulatorJSURL(baseURL: model.romm.baseURL),
                reloadToken: reloadToken,
                controller: controller
            )
            .ignoresSafeArea()

            VStack {
                HStack {
                    Spacer()
                    Button {
                        wakeHUD()
                        model.isRomMMenuPresented = true
                    } label: {
                        HStack(spacing: 6) {
                            if controller.isConnected {
                                Image(systemName: "gamecontroller.fill")
                                    .font(.caption)
                                    .foregroundStyle(.green)
                            }
                            Image(systemName: "ellipsis")
                                .font(.caption.weight(.bold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(.black.opacity(isHUDVisible ? 0.58 : 0.25), in: Capsule())
                        .overlay(Capsule().strokeBorder(.white.opacity(isHUDVisible ? 0.22 : 0.08), lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                    .opacity(isHUDVisible ? 1.0 : 0.35)
                    .accessibilityLabel("Emulator menu")
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                Spacer()
            }
        }
        .onAppear { wakeHUD() }
        .onDisappear {
            hideTask?.cancel()
            controller.onWebGamepadSnapshot = nil
        }
        .confirmationDialog(rom.name, isPresented: $model.isRomMMenuPresented, titleVisibility: .visible) {
            Button("Reload Emulator") {
                reloadToken += 1
            }
            Button("Controller Settings") {
                model.isControlsPresented = true
            }
            Button("Exit to Library", role: .destructive) {
                model.activeRomMPlayer = nil
            }
            Button("Resume", role: .cancel) {}
        } message: {
            Text("Save inside EmulatorJS before exiting so RomM syncs your progress.")
        }
    }

    private func wakeHUD() {
        isHUDVisible = true
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: .seconds(3.5))
            guard !Task.isCancelled else { return }
            isHUDVisible = false
        }
    }
}

private struct EmulatorJSWebView: UIViewRepresentable {
    let url: URL
    let reloadToken: Int
    let controller: BackboneControllerManager

    /// Standard W3C Gamepad API fallback: only returns the bridged Backbone One when
    /// WebKit's native `navigator.getGamepads()` reports no connected gamepads.
    private static let bridgeScript = """
    (function() {
      if (window.__playcastPadInstalled) return;
      window.__playcastPadInstalled = true;
      const nativeGet = navigator.getGamepads ? navigator.getGamepads.bind(navigator) : () => [];
      let state = null;
      let wasConnected = false;
      function makePad(s) {
        return {
          id: "Backbone One (STANDARD GAMEPAD)",
          index: 0,
          connected: true,
          timestamp: performance.now(),
          mapping: "standard",
          axes: s.axes,
          buttons: s.buttons.map((v) => ({ pressed: v >= 0.35, touched: v > 0.05, value: v }))
        };
      }
      window.__playcastSetPad = function(s) {
        const native = Array.from(nativeGet() || []).some((p) => p && p.connected);
        state = s;
        if (native) return;
        const now = Boolean(s);
        if (now && !wasConnected) {
          wasConnected = true;
          const ev = new Event("gamepadconnected");
          ev.gamepad = makePad(s);
          window.dispatchEvent(ev);
        } else if (!now && wasConnected) {
          wasConnected = false;
          window.dispatchEvent(new Event("gamepaddisconnected"));
        }
      };
      navigator.getGamepads = function() {
        const list = nativeGet();
        if (list && Array.from(list).some((p) => p && p.connected)) return list;
        return state ? [makePad(state), null, null, null] : [null, null, null, null];
      };
    })();
    """

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.isElementFullscreenEnabled = true

        let userScript = WKUserScript(
            source: Self.bridgeScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )
        config.userContentController.addUserScript(userScript)

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.scrollView.backgroundColor = .black
        webView.scrollView.bounces = false
        webView.load(URLRequest(url: url))

        context.coordinator.webView = webView
        context.coordinator.lastReloadToken = reloadToken
        bindBridge(to: webView)
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        if context.coordinator.lastReloadToken != reloadToken {
            context.coordinator.lastReloadToken = reloadToken
            uiView.reload()
        }
        bindBridge(to: uiView)
    }

    private func bindBridge(to webView: WKWebView) {
        controller.onWebGamepadSnapshot = { [weak webView] snap, connected in
            guard let webView else { return }
            guard connected else {
                webView.evaluateJavaScript("window.__playcastSetPad && window.__playcastSetPad(null);")
                return
            }
            let p = snap.pressed
            func b(_ btn: PhysicalButton) -> Double { p.contains(btn) ? 1.0 : 0.0 }
            // W3C Standard Gamepad button order (0..16).
            let buttons: [Double] = [
                b(.south), b(.east), b(.west), b(.north),
                b(.leftShoulder), b(.rightShoulder),
                max(b(.leftTrigger), snap.leftTriggerValue),
                max(b(.rightTrigger), snap.rightTriggerValue),
                b(.options), b(.menu), b(.leftStick), b(.rightStick),
                b(.dpadUp), b(.dpadDown), b(.dpadLeft), b(.dpadRight), 0,
            ]
            // W3C Gamepad Y axes are down-positive (opposite of GCController).
            let axes = [snap.leftX, -snap.leftY, snap.rightX, -snap.rightY]
            let btnStr = buttons.map { String(format: "%.2f", $0) }.joined(separator: ",")
            let axStr = axes.map { String(format: "%.3f", $0) }.joined(separator: ",")
            let js = "window.__playcastSetPad && window.__playcastSetPad({buttons:[\(btnStr)],axes:[\(axStr)]});"
            webView.evaluateJavaScript(js)
        }
    }

    final class Coordinator {
        weak var webView: WKWebView?
        var lastReloadToken = 0
    }
}
