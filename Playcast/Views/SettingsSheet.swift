import SwiftUI

struct SettingsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(BackboneControllerManager.self) private var controller
    @Environment(\.dismiss) private var dismiss

    @State private var rommURL = ""
    @State private var cfClientID = ""
    @State private var cfClientSecret = ""
    @State private var rommUsername = ""
    @State private var rommPassword = ""
    @State private var showAdvancedRomM = false
    @State private var isSavingRomM = false

    var body: some View {
        @Bindable var model = model

        NavigationStack {
            List {
                if model.authState == .signedIn {
                    Section("Player Slot") {
                        ForEach([1, 2, 3, 4, 0], id: \.self) { slot in
                            let mine = model.consoleState.slot == slot
                            let taken = slot != 0 && !mine && model.consoleState.seats.contains(slot)
                            Button {
                                model.selectSeat(slot)
                            } label: {
                                HStack {
                                    Text(slot == 0 ? "Just Watch" : "Player \(slot)")
                                        .foregroundStyle(taken ? .secondary : .primary)
                                    if taken {
                                        Text("(taken)")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if mine {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(Color.accentColor)
                                    }
                                }
                            }
                            .disabled(taken)
                        }
                    }
                }

                Section("Playcast Streamer") {
                    LabeledContent("Server", value: model.playcastURLString)
                    LabeledContent("Status") {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(model.rtcState == .connected ? .green : (model.authState == .signedIn ? .orange : .secondary))
                                .frame(width: 8, height: 8)
                            Text(model.authState == .signedIn ? model.roleLabel : "Signed Out")
                        }
                    }
                    if model.authState == .signedIn {
                        Button("Refresh Library") {
                            Task { await model.refreshPlaycast() }
                        }
                        Button("Sign Out of Playcast", role: .destructive) {
                            model.signOutPlaycast()
                            dismiss()
                        }
                    } else {
                        Button("Sign In to Playcast") {
                            model.allowBrowseRomMWhileSignedOut = false
                            dismiss()
                        }
                    }
                }

                Section {
                    LabeledContent("Status") {
                        switch model.rommAuthState {
                        case .signedIn:
                            Text("Connected (\(model.rommPlatforms.count) platforms)")
                                .foregroundStyle(.green)
                        case .loading:
                            Text("Connecting…")
                        case .needsSignIn(let isCF, _):
                            Text(isCF ? "Cloudflare Access" : "Signed Out")
                                .foregroundStyle(.orange)
                        case .error:
                            Text("Error").foregroundStyle(.red)
                        case .idle:
                            Text("Not Connected")
                        }
                    }

                    Button {
                        dismiss()
                        model.isRomMSignInPresented = true
                    } label: {
                        Label(
                            model.rommAuthState == .signedIn ? "Re-authenticate in Browser" : "Sign In via Cloudflare Access",
                            systemImage: "lock.shield"
                        )
                    }

                    DisclosureGroup("Server URL & Service Token", isExpanded: $showAdvancedRomM) {
                        TextField("RomM URL", text: $rommURL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                        TextField("CF-Access-Client-Id (optional)", text: $cfClientID)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        SecureField("CF-Access-Client-Secret (optional)", text: $cfClientSecret)
                        TextField("RomM Username (optional)", text: $rommUsername)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        SecureField("RomM Password (optional)", text: $rommPassword)

                        Button {
                            isSavingRomM = true
                            Task {
                                await model.saveRomMCredentials(
                                    serverURL: rommURL,
                                    cfClientID: cfClientID,
                                    cfClientSecret: cfClientSecret,
                                    username: rommUsername,
                                    password: rommPassword
                                )
                                isSavingRomM = false
                            }
                        } label: {
                            HStack {
                                Text("Save & Connect")
                                if isSavingRomM {
                                    Spacer()
                                    ProgressView()
                                }
                            }
                        }
                        .disabled(isSavingRomM)
                    }

                    if model.rommAuthState == .signedIn {
                        Button("Sign Out of RomM", role: .destructive) {
                            Task { await model.signOutRomM() }
                        }
                    }
                } header: {
                    Text("RomM Library")
                } footer: {
                    Text("RomM is protected by Cloudflare Access. Browser sign-in works with your usual login and also enables EmulatorJS cloud saves.")
                }

                Section("Streaming & Controller") {
                    Button {
                        dismiss()
                        model.isControlsPresented = true
                    } label: {
                        HStack {
                            Label("Controls & Backbone One", systemImage: "gamecontroller")
                            Spacer()
                            Text(controller.isConnected ? "Connected" : "None")
                                .foregroundStyle(.secondary)
                        }
                    }
                    Toggle("Fill Screen (Crop Edges)", isOn: $model.fillVideo)
                    Toggle("Show Stream Stats", isOn: $model.showStats)
                    Toggle("Touch Controls When Undocked", isOn: $model.showTouchWhenDisconnected)
                }

                Section("Storage") {
                    Button("Clear Cached Box Art") {
                        Task {
                            await ImageCache.shared.clear()
                            model.showToast("Cleared cached box art.")
                        }
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
        .onAppear {
            rommURL = model.rommURLString
            let stored = model.loadStoredRomMCredentials()
            cfClientID = stored.cfID
            cfClientSecret = stored.cfSecret
            rommUsername = stored.username
            rommPassword = stored.password
        }
    }
}
