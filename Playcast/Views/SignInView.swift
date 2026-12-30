import SwiftUI

struct SignInView: View {
    @Environment(AppModel.self) private var model
    @Environment(BackboneControllerManager.self) private var controller

    let asksUsername: Bool
    let errorMessage: String?

    @State private var serverURL = ""
    @State private var username = ""
    @State private var password = ""
    @State private var showServerField = false
    @FocusState private var focusedField: Field?

    private enum Field { case server, username, password }

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                Spacer(minLength: 28)

                // Playcast mark
                VStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color(red: 0.22, green: 0.65, blue: 1.0), Color(red: 0.04, green: 0.34, blue: 0.82)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .frame(width: 84, height: 84)
                            .shadow(color: Color.accentColor.opacity(0.35), radius: 16, y: 8)

                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(.white)
                            .frame(width: 22, height: 52)
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(.white)
                            .frame(width: 52, height: 22)
                        Image(systemName: "play.fill")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(Color(red: 0.06, green: 0.38, blue: 0.85))
                            .offset(x: 1.5)
                    }

                    Text("Playcast")
                        .font(.largeTitle.bold())

                    Text("Stream your Wii and PlayStation games, or browse your RomM library with Backbone One.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 320)

                    if controller.isConnected {
                        Label(controller.controllerName ?? "Controller Connected", systemImage: "gamecontroller.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.green)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(.green.opacity(0.14), in: Capsule())
                    }
                }

                // Credentials card
                VStack(spacing: 0) {
                    if showServerField {
                        HStack(spacing: 12) {
                            Text("Server")
                                .frame(width: 84, alignment: .leading)
                                .foregroundStyle(.secondary)
                            TextField("https://playcast.gunaratne.com", text: $serverURL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .keyboardType(.URL)
                                .textContentType(.URL)
                                .focused($focusedField, equals: .server)
                                .submitLabel(.next)
                                .onSubmit { focusedField = asksUsername ? .username : .password }
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 50)
                        Divider().padding(.leading, 16)
                    }

                    if asksUsername {
                        HStack(spacing: 12) {
                            Text("Username")
                                .frame(width: 84, alignment: .leading)
                                .foregroundStyle(.secondary)
                            TextField("Required", text: $username)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .textContentType(.username)
                                .focused($focusedField, equals: .username)
                                .submitLabel(.next)
                                .onSubmit { focusedField = .password }
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 50)
                        Divider().padding(.leading, 16)
                    }

                    HStack(spacing: 12) {
                        Text("Password")
                            .frame(width: 84, alignment: .leading)
                            .foregroundStyle(.secondary)
                        SecureField("Required", text: $password)
                            .textContentType(.password)
                            .focused($focusedField, equals: .password)
                            .submitLabel(.go)
                            .onSubmit { submit() }
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 50)
                }
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .frame(maxWidth: 380)

                if let errorMessage, !errorMessage.isEmpty {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 360)
                }

                VStack(spacing: 12) {
                    Button(action: submit) {
                        HStack(spacing: 8) {
                            if model.isSigningIn {
                                ProgressView().tint(.white)
                            }
                            Text(model.isSigningIn ? "Signing In…" : "Sign In")
                                .fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .disabled(model.isSigningIn || password.isEmpty || (asksUsername && username.isEmpty))

                    HStack(spacing: 18) {
                        Button(showServerField ? "Hide Server" : "Change Server") {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                showServerField.toggle()
                            }
                        }
                        .font(.footnote.weight(.medium))

                        Text("·").foregroundStyle(.tertiary)

                        Button("Browse RomM Only") {
                            model.allowBrowseRomMWhileSignedOut = true
                            model.activeTab = .romm
                        }
                        .font(.footnote.weight(.medium))
                    }
                }
                .frame(maxWidth: 380)

                Spacer(minLength: 24)
            }
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity)
        }
        .background(Color(.systemGroupedBackground))
        .onAppear {
            serverURL = model.playcastURLString
            username = model.savedPlaycastUsername
        }
    }

    private func submit() {
        guard !model.isSigningIn else { return }
        focusedField = nil
        let pass = password
        Task {
            await model.signInPlaycast(username: username, password: pass, serverURL: serverURL)
            if model.authState == .signedIn {
                password = ""
            }
        }
    }
}
