import PlaycastCore
import SwiftUI

struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @Environment(BackboneControllerManager.self) private var controller
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var focusedPlaycastIndex = 0
    @State private var focusedRomMIndex = 0
    @State private var gridColumnsCount = 3

    private var showFocusRing: Bool {
        controller.isConnected && controller.lastInputWasController
    }

    private var isAnySheetOpen: Bool {
        model.selectedPlaycastGame != nil
            || model.selectedRomMRom != nil
            || model.isSettingsPresented
            || model.isControlsPresented
            || model.isRomMSignInPresented
    }

    var body: some View {
        @Bindable var model = model

        NavigationStack {
            GeometryReader { geo in
                let cols = columnCount(for: geo.size.width)
                let gridItems = Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: cols)

                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            // Source switcher (placed in content, not toolbar, to avoid iOS 27 nested glass).
                            sourceSwitcher

                            if model.activeTab == .playcast {
                                playcastContent(gridItems: gridItems)
                            } else {
                                rommContent(gridItems: gridItems)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        .padding(.bottom, controller.isConnected ? 64 : 28)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .refreshable {
                        if model.activeTab == .playcast {
                            await model.refreshPlaycast()
                        } else {
                            await model.refreshRomMIfPossible()
                        }
                    }
                    .onChange(of: cols, initial: true) { _, newCols in
                        gridColumnsCount = newCols
                    }
                    .onChange(of: model.latestNavEvent?.id) { _, _ in
                        guard let event = model.latestNavEvent?.event, !isAnySheetOpen else { return }
                        handleNav(event, proxy: proxy)
                    }
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        model.isControlsPresented = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: controller.isConnected ? "gamecontroller.fill" : "gamecontroller")
                                .foregroundStyle(controller.isConnected ? .green : .secondary)
                            if controller.isConnected {
                                Text(controller.isBackbone ? "Backbone" : "Pad")
                                    .font(.caption.weight(.semibold))
                            }
                        }
                    }
                    .accessibilityLabel(controller.isConnected ? "Controller connected, open controls" : "Open controller settings")
                }

                ToolbarItem(placement: .principal) {
                    Text("Playcast")
                        .font(.headline.weight(.semibold))
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        model.isSettingsPresented = true
                    } label: {
                        HStack(spacing: 5) {
                            if model.authState == .signedIn {
                                Circle()
                                    .fill(model.rtcState == .connected ? .green : .orange)
                                    .frame(width: 7, height: 7)
                                Text(model.shortRoleLabel)
                                    .font(.caption.weight(.semibold))
                            }
                            Image(systemName: "gearshape")
                        }
                    }
                    .accessibilityLabel("Settings and player slot")
                }
            }
            .searchable(
                text: model.activeTab == .playcast ? $model.playcastSearch : $model.rommSearch,
                placement: .navigationBarDrawer(displayMode: .automatic),
                prompt: model.activeTab == .playcast ? "Search Playcast games" : "Search RomM library"
            )
            .onChange(of: model.rommSearch) { _, _ in
                if model.activeTab == .romm {
                    focusedRomMIndex = 0
                    model.scheduleRomMSearch()
                }
            }
            .onChange(of: model.playcastSearch) { _, _ in
                focusedPlaycastIndex = 0
            }
            .safeAreaInset(edge: .bottom) {
                if controller.isConnected {
                    controllerHintBar
                }
            }
            .simultaneousGesture(
                TapGesture().onEnded { controller.markTouchInteraction() }
            )
        }
        .sheet(item: $model.selectedPlaycastGame) { game in
            PlaycastGameDetailSheet(game: game)
        }
        .sheet(item: $model.selectedRomMRom) { rom in
            RomMGameDetailSheet(rom: rom)
        }
    }

    // MARK: - Source Switcher

    private var sourceSwitcher: some View {
        HStack(spacing: 8) {
            ForEach(LibraryTab.allCases) { tab in
                let selected = model.activeTab == tab
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        model.activeTab = tab
                    }
                    if tab == .romm && model.rommAuthState == .idle {
                        Task { await model.refreshRomMIfPossible() }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: tab == .playcast ? "play.tv.fill" : "square.stack.3d.up.fill")
                            .font(.subheadline)
                        Text(tab.title)
                            .font(.subheadline.weight(.semibold))
                        if tab == .playcast && !model.games.isEmpty {
                            Text("\(model.games.count)")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(selected ? .white.opacity(0.85) : .secondary)
                        } else if tab == .romm && model.rommTotal > 0 {
                            Text("\(model.rommTotal)")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(selected ? .white.opacity(0.85) : .secondary)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .foregroundStyle(selected ? .white : .primary)
                    .background(
                        selected ? Color.accentColor : Color(.secondarySystemGroupedBackground),
                        in: Capsule()
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: 420)
    }

    // MARK: - Playcast Content

    @ViewBuilder
    private func playcastContent(gridItems: [GridItem]) -> some View {
        if model.authState != .signedIn {
            ContentUnavailableView {
                Label("Sign in to Playcast", systemImage: "play.tv")
            } description: {
                Text("Connect to \(model.playcastURLString) to stream Wii, PS1, PS2, and PSP games.")
            } actions: {
                Button("Sign In") {
                    model.allowBrowseRomMWhileSignedOut = false
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
            }
            .padding(.top, 40)
        } else {
            if model.availableSystems.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        filterChip(title: "All", selected: model.selectedSystem == nil) {
                            model.selectedSystem = nil
                            focusedPlaycastIndex = 0
                        }
                        ForEach(model.availableSystems) { sys in
                            filterChip(title: sys.shortName, selected: model.selectedSystem == sys) {
                                model.selectedSystem = sys
                                focusedPlaycastIndex = 0
                            }
                        }
                    }
                }
            }

            let recent = model.recentPlaycastGames
            if !recent.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Recently Played")
                        .font(.title3.bold())
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(recent) { game in
                                GameCardView(
                                    title: game.title,
                                    subtitle: game.system.shortName,
                                    platformLabel: game.system.displayName,
                                    coverRequest: game.cover.map { model.playcast.coverRequest(for: $0) },
                                    accentColor: CoverArtView.color(for: game.system)
                                ) {
                                    model.selectedPlaycastGame = game
                                }
                                .frame(width: 124)
                            }
                        }
                    }
                }
            }

            let filtered = model.filteredPlaycastGames
            if model.isLoadingGames && model.games.isEmpty {
                ProgressView("Loading games…")
                    .frame(maxWidth: .infinity)
                    .padding(.top, 60)
            } else if filtered.isEmpty {
                ContentUnavailableView(
                    model.games.isEmpty ? "No Games Found" : "No Results",
                    systemImage: "gamecontroller",
                    description: Text(
                        model.games.isEmpty
                        ? "Add games to your Playcast folders on the Mac mini, then pull to refresh."
                        : "Try a different search or console filter."
                    )
                )
                .padding(.top, 40)
            } else {
                let indexByID = Dictionary(uniqueKeysWithValues: filtered.enumerated().map { ($1.id, $0) })
                if filtered.count <= 18 {
                    LazyVGrid(columns: gridItems, spacing: 16) {
                        ForEach(filtered) { game in
                            let idx = indexByID[game.id] ?? -1
                            GameCardView(
                                title: game.title,
                                subtitle: game.subtitle,
                                platformLabel: game.system.displayName,
                                coverRequest: game.cover.map { model.playcast.coverRequest(for: $0) },
                                accentColor: CoverArtView.color(for: game.system),
                                isFocused: showFocusRing && idx == focusedPlaycastIndex
                            ) {
                                model.selectedPlaycastGame = game
                            }
                            .id("pc-\(game.id)")
                        }
                    }
                } else {
                    let sections = GameMatcher.groupByLetter(filtered, title: \.title)
                    LazyVStack(alignment: .leading, spacing: 20) {
                        ForEach(sections, id: \.letter) { section in
                            VStack(alignment: .leading, spacing: 10) {
                                Text(section.letter)
                                    .font(.headline)
                                    .foregroundStyle(.secondary)
                                LazyVGrid(columns: gridItems, spacing: 16) {
                                    ForEach(section.items) { game in
                                        let idx = indexByID[game.id] ?? -1
                                        GameCardView(
                                            title: game.title,
                                            subtitle: game.subtitle,
                                            platformLabel: game.system.displayName,
                                            coverRequest: game.cover.map { model.playcast.coverRequest(for: $0) },
                                            accentColor: CoverArtView.color(for: game.system),
                                            isFocused: showFocusRing && idx == focusedPlaycastIndex
                                        ) {
                                            model.selectedPlaycastGame = game
                                        }
                                        .id("pc-\(game.id)")
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - RomM Content

    @ViewBuilder
    private func rommContent(gridItems: [GridItem]) -> some View {
        switch model.rommAuthState {
        case .idle, .loading:
            ProgressView("Connecting to RomM…")
                .frame(maxWidth: .infinity)
                .padding(.top, 60)

        case .needsSignIn(let isCF, let message):
            ContentUnavailableView {
                Label(isCF ? "Cloudflare Access Sign-In" : "Sign in to RomM", systemImage: "lock.shield")
            } description: {
                Text(message ?? "Sign in to \(model.rommURLString) to browse your full ROM collection, enrich Playcast metadata, and launch retro games in EmulatorJS.")
            } actions: {
                VStack(spacing: 10) {
                    Button("Sign In to RomM") {
                        model.isRomMSignInPresented = true
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)

                    Button("Use Service Token in Settings") {
                        model.isSettingsPresented = true
                    }
                    .font(.footnote)
                }
            }
            .padding(.top, 36)

        case .error(let message):
            ContentUnavailableView {
                Label("Couldn't Reach RomM", systemImage: "wifi.exclamationmark")
            } description: {
                Text(message)
            } actions: {
                Button("Try Again") {
                    Task { await model.refreshRomMIfPossible() }
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
            }
            .padding(.top, 36)

        case .signedIn:
            if !model.rommPlatforms.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        filterChip(title: "All", selected: model.selectedRomMPlatformID == nil) {
                            model.selectedRomMPlatformID = nil
                            focusedRomMIndex = 0
                            Task { await model.loadRomMRoms(reset: true) }
                        }
                        ForEach(model.rommPlatforms) { platform in
                            filterChip(
                                title: "\(platform.displayName) (\(platform.romCount))",
                                selected: model.selectedRomMPlatformID == platform.id
                            ) {
                                model.selectedRomMPlatformID = platform.id
                                focusedRomMIndex = 0
                                Task { await model.loadRomMRoms(reset: true) }
                            }
                        }
                    }
                }
            }

            if model.isLoadingRomMRoms && model.rommRoms.isEmpty {
                ProgressView("Loading ROMs…")
                    .frame(maxWidth: .infinity)
                    .padding(.top, 60)
            } else if model.rommRoms.isEmpty {
                ContentUnavailableView(
                    "No ROMs Found",
                    systemImage: "square.stack.3d.up.slash",
                    description: Text("Try another platform or search term.")
                )
                .padding(.top, 40)
            } else {
                LazyVGrid(columns: gridItems, spacing: 16) {
                    ForEach(Array(model.rommRoms.enumerated()), id: \.element.id) { idx, rom in
                        let matched = GameMatcher.findPlaycastGame(for: rom, in: model.games) != nil
                        let badge: String? = matched ? "STREAM" : (rom.supportsEmulatorJS ? "PLAY" : nil)
                        let badgeColor: Color = matched ? .accentColor : .green
                        let coverURL = rom.coverURL(baseURL: model.romm.baseURL)
                        GameCardView(
                            title: rom.name,
                            subtitle: rom.platformLabel,
                            platformLabel: rom.platformLabel,
                            coverRequest: coverURL.map { model.romm.authorizedRequest(for: $0) },
                            accentColor: CoverArtView.color(forSlug: rom.platformSlug),
                            badge: badge,
                            badgeColor: badgeColor,
                            isFocused: showFocusRing && idx == focusedRomMIndex
                        ) {
                            model.selectedRomMRom = rom
                        }
                        .id("rm-\(rom.id)")
                        .onAppear {
                            if idx >= model.rommRoms.count - 12 {
                                Task { await model.loadRomMRoms(reset: false) }
                            }
                        }
                    }
                }

                if model.isLoadingMoreRomMRoms {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                }
            }
        }
    }

    // MARK: - Helpers

    private func filterChip(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(selected ? .semibold : .medium))
                .foregroundStyle(selected ? Color.white : Color.primary)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(
                    selected ? Color.accentColor : Color(.secondarySystemGroupedBackground),
                    in: Capsule()
                )
        }
        .buttonStyle(.plain)
    }

    private var controllerHintBar: some View {
        let style = controller.glyphStyle
        return HStack(spacing: 14) {
            hintItem(symbol: PhysicalButton.south.sfSymbol(for: style), text: "Open")
            hintItem(symbol: PhysicalButton.leftShoulder.sfSymbol(for: style), text: "Console")
            hintItem(symbol: PhysicalButton.leftTrigger.sfSymbol(for: style), text: "Source")
            hintItem(symbol: PhysicalButton.menu.sfSymbol(for: style), text: "Settings")
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.primary.opacity(0.1), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.1), radius: 8, y: 2)
        .padding(.bottom, 6)
    }

    private func hintItem(symbol: String, text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
            Text(text)
        }
    }

    private func columnCount(for width: CGFloat) -> Int {
        if width >= 1000 { return 6 }
        if width >= 740 { return 5 } // iPhone landscape in Backbone One!
        if width >= 540 { return 4 }
        return horizontalSizeClass == .regular ? 4 : 3
    }

    private func handleNav(_ event: ControllerNavEvent, proxy: ScrollViewProxy) {
        switch event {
        case .prevTab:
            model.activeTab = .playcast
        case .nextTab:
            model.activeTab = .romm
            if model.rommAuthState == .idle {
                Task { await model.refreshRomMIfPossible() }
            }
        case .openMenu:
            model.isSettingsPresented = true
        case .prevFilter, .nextFilter:
            let delta = event == .nextFilter ? 1 : -1
            if model.activeTab == .playcast {
                let options: [ConsoleSystem?] = [nil] + model.availableSystems.map { Optional($0) }
                guard options.count > 1, let cur = options.firstIndex(of: model.selectedSystem) else { return }
                let next = (cur + delta + options.count) % options.count
                model.selectedSystem = options[next]
                focusedPlaycastIndex = 0
            } else if model.rommAuthState == .signedIn {
                let options: [Int?] = [nil] + model.rommPlatforms.map { Optional($0.id) }
                guard options.count > 1, let cur = options.firstIndex(of: model.selectedRomMPlatformID) else { return }
                let next = (cur + delta + options.count) % options.count
                model.selectedRomMPlatformID = options[next]
                focusedRomMIndex = 0
                Task { await model.loadRomMRoms(reset: true) }
            }
        case .left, .right, .up, .down:
            let step: Int = switch event {
            case .left: -1
            case .right: 1
            case .up: -max(1, gridColumnsCount)
            case .down: max(1, gridColumnsCount)
            default: 0
            }
            if model.activeTab == .playcast {
                let list = model.filteredPlaycastGames
                guard !list.isEmpty else { return }
                focusedPlaycastIndex = max(0, min(list.count - 1, focusedPlaycastIndex + step))
                withAnimation(.easeOut(duration: 0.15)) {
                    proxy.scrollTo("pc-\(list[focusedPlaycastIndex].id)", anchor: .center)
                }
            } else {
                let list = model.rommRoms
                guard !list.isEmpty else { return }
                focusedRomMIndex = max(0, min(list.count - 1, focusedRomMIndex + step))
                withAnimation(.easeOut(duration: 0.15)) {
                    proxy.scrollTo("rm-\(list[focusedRomMIndex].id)", anchor: .center)
                }
            }
        case .confirm:
            if model.activeTab == .playcast {
                let list = model.filteredPlaycastGames
                guard list.indices.contains(focusedPlaycastIndex) else { return }
                model.selectedPlaycastGame = list[focusedPlaycastIndex]
            } else if model.rommAuthState == .signedIn {
                let list = model.rommRoms
                guard list.indices.contains(focusedRomMIndex) else { return }
                model.selectedRomMRom = list[focusedRomMIndex]
            } else {
                model.isRomMSignInPresented = true
            }
        case .cancel:
            break
        }
    }
}
