import PlaycastCore
import SwiftUI

/// Detail & launch sheet for a Playcast-streamable game, enriched with RomM metadata when available.
struct PlaycastGameDetailSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(BackboneControllerManager.self) private var controller
    @Environment(\.dismiss) private var dismiss

    let game: PlaycastGame
    @State private var players = 1
    @State private var selectedMode: PadMode = .nunchuk
    @State private var rommMeta: RomMRom?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header

                    if game.system.maxPlayers > 1 {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Players")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Picker("Players", selection: $players) {
                                ForEach(1...game.system.maxPlayers, id: \.self) { count in
                                    Text("\(count)").tag(count)
                                }
                            }
                            .pickerStyle(.segmented)
                        }
                    }

                    if game.system == .wii {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Controller Mode")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Picker("Controller Mode", selection: $selectedMode) {
                                ForEach(PadMode.wiiModes) { mode in
                                    Text(mode.shortName).tag(mode)
                                }
                            }
                            .pickerStyle(.segmented)
                            .onChange(of: selectedMode) { _, mode in
                                UserDefaults.standard.set(Int(mode.rawValue), forKey: game.modeStorageKey)
                            }
                        }
                    }

                    VStack(spacing: 8) {
                        Button(action: launchGame) {
                            Label("Play", systemImage: "play.fill")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .frame(height: 50)
                        }
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.capsule)
                        .disabled(model.consoleState.slot == 0)

                        if model.consoleState.slot == 0 {
                            Text("You're currently watching. Pick a player slot in Settings to start a game.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        } else if !controller.isConnected {
                            Text("No controller attached — on-screen touch controls will appear. Dock your Backbone One anytime.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                    }

                    if let summary = rommMeta?.summary, !summary.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("About")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Text(summary)
                                .font(.subheadline)
                                .foregroundStyle(.primary)
                        }
                    }

                    if let genres = rommMeta?.metadatum?.genres, !genres.isEmpty {
                        Text(genres.joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(20)
            }
            .background(Color(.systemGroupedBackground))
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear {
            players = min(model.consoleState.highestOccupiedSeat, game.system.maxPlayers)
            selectedMode = model.savedOrSuggestedMode(for: game)
        }
        .task {
            rommMeta = await model.fetchRomMMetadata(for: game)
        }
        .onChange(of: model.latestNavEvent?.id) { _, _ in
            guard let event = model.latestNavEvent?.event else { return }
            if event == .confirm && model.consoleState.slot > 0 {
                launchGame()
            }
        }
    }

    private var header: some View {
        let coverReq: URLRequest? = game.cover.map { model.playcast.coverRequest(for: $0) }
            ?? rommMeta?.coverURL(baseURL: model.romm.baseURL, preferLarge: true).map { model.romm.authorizedRequest(for: $0) }

        return HStack(alignment: .top, spacing: 16) {
            CoverArtView(
                request: coverReq,
                title: game.title,
                platformLabel: game.system.displayName,
                accentColor: CoverArtView.color(for: game.system),
                cornerRadius: 14
            )
            .frame(width: 108, height: 146)
            .shadow(color: .black.opacity(0.2), radius: 10, y: 4)

            VStack(alignment: .leading, spacing: 6) {
                Text(game.title)
                    .font(.title3.bold())
                    .fixedSize(horizontal: false, vertical: true)
                Text(game.facts)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if let year = rommMeta?.metadatum?.releaseYear {
                    HStack(spacing: 8) {
                        Text(String(year))
                        if let rating = rommMeta?.metadatum?.averageRating, rating > 0 {
                            Label(String(format: "%.0f", rating), systemImage: "star.fill")
                                .foregroundStyle(.orange)
                        }
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                }
                if let note = game.note, !note.isEmpty {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func launchGame() {
        UserDefaults.standard.set(Int(selectedMode.rawValue), forKey: game.modeStorageKey)
        model.launch(game: game, players: players)
    }
}

/// Detail & launch sheet for a RomM ROM.
struct RomMGameDetailSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    let rom: RomMRom
    @State private var detailed: RomMRom?

    private var current: RomMRom { detailed ?? rom }
    private var matchedPlaycastGame: PlaycastGame? {
        GameMatcher.findPlaycastGame(for: current, in: model.games)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(alignment: .top, spacing: 16) {
                        CoverArtView(
                            request: current.coverURL(baseURL: model.romm.baseURL, preferLarge: true)
                                .map { model.romm.authorizedRequest(for: $0) },
                            title: current.name,
                            platformLabel: current.platformLabel,
                            accentColor: CoverArtView.color(forSlug: current.platformSlug),
                            cornerRadius: 14
                        )
                        .frame(width: 108, height: 146)
                        .shadow(color: .black.opacity(0.2), radius: 10, y: 4)

                        VStack(alignment: .leading, spacing: 6) {
                            Text(current.name)
                                .font(.title3.bold())
                                .fixedSize(horizontal: false, vertical: true)
                            Text(current.platformLabel)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)

                            HStack(spacing: 8) {
                                if let year = current.metadatum?.releaseYear {
                                    Text(String(year))
                                }
                                if let rating = current.metadatum?.averageRating, rating > 0 {
                                    Label(String(format: "%.0f", rating), systemImage: "star.fill")
                                        .foregroundStyle(.orange)
                                }
                                if let bytes = current.fsSizeBytes, bytes > 0 {
                                    Text(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
                                }
                            }
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)

                            if !current.regions.isEmpty {
                                Text(current.regions.joined(separator: ", "))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 0)
                    }

                    VStack(spacing: 10) {
                        if let match = matchedPlaycastGame {
                            Button {
                                model.launch(game: match, players: 1)
                            } label: {
                                Label("Stream on Playcast", systemImage: "play.tv.fill")
                                    .font(.headline)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 50)
                            }
                            .buttonStyle(.borderedProminent)
                            .buttonBorderShape(.capsule)
                            .disabled(model.consoleState.slot == 0)
                        }

                        if current.supportsEmulatorJS {
                            if matchedPlaycastGame == nil {
                                Button {
                                    model.selectedRomMRom = nil
                                    model.activeRomMPlayer = current
                                } label: {
                                    Label("Play in EmulatorJS", systemImage: "play.fill")
                                        .font(.headline)
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 50)
                                }
                                .buttonStyle(.borderedProminent)
                                .buttonBorderShape(.capsule)
                            } else {
                                Button {
                                    model.selectedRomMRom = nil
                                    model.activeRomMPlayer = current
                                } label: {
                                    Label("Play Locally in EmulatorJS", systemImage: "play.fill")
                                        .font(.headline)
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 50)
                                }
                                .buttonStyle(.bordered)
                                .buttonBorderShape(.capsule)
                            }
                        }

                        if matchedPlaycastGame == nil && !current.supportsEmulatorJS {
                            VStack(spacing: 8) {
                                Text("This console isn't streamed by Playcast yet and isn't supported by RomM's built-in EmulatorJS.")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                                Button("Open in RomM") {
                                    openURL(current.webPageURL(baseURL: model.romm.baseURL))
                                }
                                .buttonStyle(.bordered)
                                .buttonBorderShape(.capsule)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }

                    if let summary = current.summary, !summary.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("About")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Text(summary)
                                .font(.subheadline)
                        }
                    }

                    if let meta = current.metadatum {
                        if !meta.genres.isEmpty {
                            Text(meta.genres.joined(separator: " · "))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if !meta.companies.isEmpty {
                            Text(meta.companies.joined(separator: ", "))
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                    }

                    if let fsName = current.fsName, !fsName.isEmpty {
                        Text(fsName)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(20)
            }
            .background(Color(.systemGroupedBackground))
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .task {
            if let full = try? await model.romm.fetchRom(id: rom.id) {
                detailed = full
            }
        }
        .onChange(of: model.latestNavEvent?.id) { _, _ in
            guard model.latestNavEvent?.event == .confirm else { return }
            if let match = matchedPlaycastGame, model.consoleState.slot > 0 {
                model.launch(game: match, players: 1)
            } else if current.supportsEmulatorJS {
                model.selectedRomMRom = nil
                model.activeRomMPlayer = current
            }
        }
    }
}

