import SwiftUI
import WebKit

/// In-app `WKWebView` sign-in sheet for RomM behind Cloudflare Access.
/// Uses `WKWebsiteDataStore.default()` so both `CF_Authorization` and RomM's session
/// cookies persist and are shared with `RomMClient` and `RomMPlayerView` (EmulatorJS).
struct RomMSignInSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var isChecking = false
    @State private var statusText = "Complete Cloudflare Access and RomM sign-in below."

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Text(statusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .padding(.horizontal, 16)
                    .background(Color(.secondarySystemGroupedBackground))

                RomMAuthWebView(url: model.romm.baseURL) { currentURL in
                    guard let host = currentURL?.host?.lowercased(),
                          host == model.romm.baseURL.host?.lowercased() else {
                        return
                    }
                    Task { await checkIfAuthenticated() }
                }
            }
            .navigationTitle("Sign In to RomM")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task {
                            await checkIfAuthenticated(forceDismissOnFailure: false)
                        }
                    } label: {
                        if isChecking {
                            ProgressView()
                        } else {
                            Text("Done").fontWeight(.semibold)
                        }
                    }
                }
            }
        }
    }

    private func checkIfAuthenticated(forceDismissOnFailure: Bool = false) async {
        guard !isChecking else { return }
        isChecking = true
        defer { isChecking = false }

        await model.refreshRomMIfPossible()
        if model.rommAuthState == .signedIn {
            model.showToast("Connected to RomM (\(model.rommPlatforms.count) platforms)")
            dismiss()
        } else if !forceDismissOnFailure {
            if case .needsSignIn(let isCF, _) = model.rommAuthState {
                statusText = isCF
                    ? "Finish Cloudflare Access verification, then sign in to RomM."
                    : "Now sign in with your RomM account, then tap Done."
            }
        }
    }
}

private struct RomMAuthWebView: UIViewRepresentable {
    let url: URL
    let onNavigationFinished: (URL?) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onNavigationFinished: onNavigationFinished)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        let onNavigationFinished: (URL?) -> Void

        init(onNavigationFinished: @escaping (URL?) -> Void) {
            self.onNavigationFinished = onNavigationFinished
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            onNavigationFinished(webView.url)
        }
    }
}
