import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    private var isPlayingFullScreen: Bool {
        model.consoleState.isActive || model.activeRomMPlayer != nil
    }

    var body: some View {
        @Bindable var model = model

        ZStack {
            if let rom = model.activeRomMPlayer {
                RomMPlayerView(rom: rom)
                    .transition(.opacity)
            } else if model.consoleState.isActive {
                StreamView()
                    .transition(.opacity)
            } else {
                switch model.authState {
                case .checking:
                    VStack(spacing: 16) {
                        ProgressView()
                            .controlSize(.large)
                        Text("Connecting to Playcast…")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(.systemGroupedBackground))

                case .signedOut(let asksUsername, let message) where !model.allowBrowseRomMWhileSignedOut:
                    SignInView(asksUsername: asksUsername, errorMessage: message)

                default:
                    LibraryView()
                }
            }

            if let toast = model.toastMessage {
                VStack {
                    Text(toast)
                        .font(.subheadline.weight(.medium))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 11)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
                        .shadow(color: .black.opacity(0.25), radius: 12, y: 4)
                        .padding(.top, isPlayingFullScreen ? 16 : 8)
                        .padding(.horizontal, 24)
                    Spacer()
                }
                .allowsHitTesting(false)
                .transition(.move(edge: .top).combined(with: .opacity))
                .zIndex(100)
            }
        }
        .statusBarHidden(isPlayingFullScreen)
        .persistentSystemOverlays(isPlayingFullScreen ? .hidden : .automatic)
        .defersSystemGestures(on: isPlayingFullScreen ? .all : [])
        .sheet(isPresented: $model.isRomMSignInPresented) {
            RomMSignInSheet()
        }
        .sheet(isPresented: $model.isSettingsPresented) {
            SettingsSheet()
        }
        .sheet(isPresented: $model.isControlsPresented) {
            ControlsSheet()
        }
        .animation(.easeInOut(duration: 0.2), value: isPlayingFullScreen)
    }
}
