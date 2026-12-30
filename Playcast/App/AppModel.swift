import Foundation
import Observation
import PlaycastCore
import SwiftUI
@preconcurrency import WebRTC

enum LibraryTab: String, CaseIterable, Identifiable {
    case playcast
    case romm

    var id: String { rawValue }

    var title: String {
        switch self {
        case .playcast: "Playcast"
        case .romm: "RomM"
        }
    }
}

enum PlaycastAuthState: Equatable {
    case checking
    case signedOut(asksUsername: Bool, message: String?)
    case signedIn
}

enum RomMAuthState: Equatable {
    case idle
    case loading
    case needsSignIn(isCloudflareAccess: Bool, message: String?)
    case signedIn
    case error(String)
}

@MainActor
@Observable
final class AppModel {
    static let defaultPlaycastURL = "https://playcast.gunaratne.com"
    static let defaultRomMURL = "https://romm.gunaratne.com"

    private enum Keys {
        static let playcastURL = "playcast.server.url"
        static let rommURL = "romm.server.url"
        static let recentIDs = "playcast.recent.ids"
        static let selectedSystem = "playcast.selected.system"
        static let showStats = "playcast.stream.showStats"
        static let fillVideo = "playcast.stream.fillVideo"
        static let showTouchWhenDisconnected = "playcast.stream.showTouch"
        static let playcastCookie = "playcast.session.cookie"
        static let playcastUsername = "playcast.auth.username"
        static let rommCFClientID = "romm.cf.clientId"
        static let rommCFClientSecret = "romm.cf.clientSecret"
        static let rommUsername = "romm.auth.username"
        static let rommPassword = "romm.auth.password"
    }

    // MARK: - Services

    let controller = BackboneControllerManager()
    @ObservationIgnored let playcast: PlaycastClient
    @ObservationIgnored let romm: RomMClient
    @ObservationIgnored let webrtc = WebRTCStreamClient()
    @ObservationIgnored private let sessionID = SDPHelper.makeSessionID()

    // MARK: - Configuration

    var playcastURLString: String {
        didSet { UserDefaults.standard.set(playcastURLString, forKey: Keys.playcastURL) }
    }
    var rommURLString: String {
        didSet { UserDefaults.standard.set(rommURLString, forKey: Keys.rommURL) }
    }
    var savedPlaycastUsername: String

    // MARK: - Playcast State

    var authState: PlaycastAuthState = .checking
    var isSigningIn = false
    var games: [PlaycastGame] = []
    var isLoadingGames = false
    var selectedSystem: ConsoleSystem? {
        didSet { UserDefaults.standard.set(selectedSystem?.rawValue ?? "", forKey: Keys.selectedSystem) }
    }
    var recentIDs: [String] = []
    var consoleState = ConsoleState()
    var rtcState: WebRTCStreamClient.ConnectionState = .idle
    var isInputChannelReady = false
    var videoTrack: RTCVideoTrack?
    var videoSize: CGSize = CGSize(width: 1280, height: 720)
    var streamStats: StreamStats?
    var showStats: Bool {
        didSet {
            UserDefaults.standard.set(showStats, forKey: Keys.showStats)
            updateStatsPolling()
        }
    }
    var fillVideo: Bool {
        didSet { UserDefaults.standard.set(fillVideo, forKey: Keys.fillVideo) }
    }
    var showTouchWhenDisconnected: Bool {
        didSet { UserDefaults.standard.set(showTouchWhenDisconnected, forKey: Keys.showTouchWhenDisconnected) }
    }

    // MARK: - RomM State

    var rommAuthState: RomMAuthState = .idle
    var rommPlatforms: [RomMPlatform] = []
    var selectedRomMPlatformID: Int?
    var rommRoms: [RomMRom] = []
    var rommTotal = 0
    var isLoadingRomMRoms = false
    var isLoadingMoreRomMRoms = false
    var rommSearch = ""
    var activeRomMPlayer: RomMRom? {
        didSet { syncGameplayState() }
    }
    var isRomMSignInPresented = false
    var rommMetadataCache: [String: RomMRom] = [:] // keyed by PlaycastGame.id

    // MARK: - Navigation & Sheets

    var activeTab: LibraryTab = .playcast
    var playcastSearch = ""
    var selectedPlaycastGame: PlaycastGame?
    var selectedRomMRom: RomMRom?
    var isSettingsPresented = false
    var isControlsPresented = false {
        didSet { syncGameplayState() }
    }
    var isInGameMenuPresented = false {
        didSet { syncGameplayState() }
    }
    var isQuitConfirmPresented = false {
        didSet { syncGameplayState() }
    }
    var isRomMMenuPresented = false {
        didSet { syncGameplayState() }
    }
    var allowBrowseRomMWhileSignedOut = false
    var toastMessage: String?
    var latestNavEvent: (id: UUID, event: ControllerNavEvent)?

    // MARK: - Private

    @ObservationIgnored private var isSocketConnected = false
    @ObservationIgnored private var retryDelay: TimeInterval = 0.5
    @ObservationIgnored private var reconnectTask: Task<Void, Never>?
    @ObservationIgnored private var statsTask: Task<Void, Never>?
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var rommSearchTask: Task<Void, Never>?
    @ObservationIgnored private var didBoot = false
    @ObservationIgnored private var isEphemeralDebugSession = false

    init() {
        let defaults = UserDefaults.standard
        var pcURLStr = defaults.string(forKey: Keys.playcastURL) ?? Self.defaultPlaycastURL
        let rmURLStr = defaults.string(forKey: Keys.rommURL) ?? Self.defaultRomMURL
        var initialCookie = KeychainStore.get(Keys.playcastCookie)

        #if DEBUG
        if let debugURL = ProcessInfo.processInfo.environment["PLAYCAST_DEBUG_URL"], !debugURL.isEmpty {
            pcURLStr = debugURL
            initialCookie = nil
            isEphemeralDebugSession = true
        }
        #endif

        let pcURL = SDPHelper.normalizeBaseURL(pcURLStr) ?? URL(string: Self.defaultPlaycastURL)!
        let rmURL = SDPHelper.normalizeBaseURL(rmURLStr) ?? URL(string: Self.defaultRomMURL)!

        self.playcastURLString = pcURLStr
        self.rommURLString = rmURLStr
        self.savedPlaycastUsername = defaults.string(forKey: Keys.playcastUsername) ?? ""
        self.recentIDs = defaults.stringArray(forKey: Keys.recentIDs) ?? []
        if let rawSys = defaults.string(forKey: Keys.selectedSystem), !rawSys.isEmpty {
            self.selectedSystem = ConsoleSystem(rawValue: rawSys)
        }
        self.showStats = defaults.bool(forKey: Keys.showStats)
        self.fillVideo = defaults.bool(forKey: Keys.fillVideo)
        self.showTouchWhenDisconnected = defaults.object(forKey: Keys.showTouchWhenDisconnected) as? Bool ?? true

        self.playcast = PlaycastClient(baseURL: pcURL, sessionCookie: initialCookie)
        self.romm = RomMClient(baseURL: rmURL)
        self.romm.setServiceToken(
            clientID: KeychainStore.get(Keys.rommCFClientID),
            clientSecret: KeychainStore.get(Keys.rommCFClientSecret)
        )
        self.romm.setBasicCredentials(
            username: KeychainStore.get(Keys.rommUsername),
            password: KeychainStore.get(Keys.rommPassword)
        )

        wireCallbacks()
    }

    private func wireCallbacks() {
        let webrtc = self.webrtc
        controller.onPacket = { data in
            webrtc.sendInput(data)
        }
        controller.onToggleOverlay = { [weak self] in
            guard let self else { return }
            if self.activeRomMPlayer != nil {
                self.isRomMMenuPresented.toggle()
            } else if self.consoleState.isActive {
                self.isInGameMenuPresented.toggle()
            }
        }
        controller.onNavigation = { [weak self] event in
            self?.handleControllerNavigation(event)
        }

        webrtc.onLocalCandidate = { [weak self] candidate in
            self?.playcast.send(.candidate(candidate))
        }
        webrtc.onConnectionState = { [weak self] state in
            Task { @MainActor in
                guard let self else { return }
                self.rtcState = state
                if state == .connected {
                    self.retryDelay = 0.5
                } else if state == .failed {
                    self.showToast("Video connection failed. Reconnecting…")
                    self.playcast.disconnectWebSocket()
                    self.scheduleReconnect()
                }
                self.updateStatsPolling()
            }
        }
        webrtc.onVideoTrack = { [weak self] track in
            nonisolated(unsafe) let sendableTrack = track
            Task { @MainActor in
                self?.videoTrack = sendableTrack
            }
        }
        webrtc.onInputChannelReady = { [weak self] ready in
            Task { @MainActor in
                self?.isInputChannelReady = ready
            }
        }
    }

    // MARK: - Lifecycle & Playcast Auth

    func boot() async {
        guard !didBoot else { return }
        didBoot = true

        #if DEBUG
        if isEphemeralDebugSession,
           let debugPass = ProcessInfo.processInfo.environment["PLAYCAST_DEBUG_PASSWORD"] {
            let debugUser = ProcessInfo.processInfo.environment["PLAYCAST_DEBUG_USERNAME"] ?? ""
            if ProcessInfo.processInfo.environment["PLAYCAST_DEBUG_STATS"] == "1" {
                showStats = true
            }
            await signInPlaycast(username: debugUser, password: debugPass, serverURL: playcastURLString)
            if ProcessInfo.processInfo.environment["PLAYCAST_DEBUG_AUTO_LAUNCH"] == "1",
               let first = games.first {
                // Wait briefly for WebSocket seat assignment.
                for _ in 0..<20 where consoleState.slot == 0 {
                    try? await Task.sleep(for: .milliseconds(150))
                }
                launch(game: first, players: 1)
            }
            return
        }
        #endif

        await refreshPlaycast()
        await refreshRomMIfPossible()
    }

    func handleScenePhase(_ phase: ScenePhase) {
        switch phase {
        case .background, .inactive:
            if controller.isGameplayActive {
                controller.sendNeutral()
            }
        case .active:
            controller.refreshActiveController()
            if authState == .signedIn && !isSocketConnected {
                connectSignaling()
            }
        @unknown default:
            break
        }
    }

    func refreshPlaycast() async {
        guard let url = SDPHelper.normalizeBaseURL(playcastURLString) else {
            authState = .signedOut(asksUsername: true, message: "Enter a valid Playcast server URL.")
            return
        }
        playcast.baseURL = url
        isLoadingGames = true
        defer { isLoadingGames = false }

        do {
            let list = try await playcast.fetchGames()
            games = list
            if let selectedSystem, !list.contains(where: { $0.system == selectedSystem }) {
                self.selectedSystem = nil
            }
            authState = .signedIn
            if !isSocketConnected {
                connectSignaling()
            }
        } catch let err as PlaycastAPIError {
            switch err {
            case .unauthorized(let asksUsername):
                disconnectSignaling()
                authState = .signedOut(asksUsername: asksUsername, message: nil)
            default:
                if authState != .signedIn {
                    authState = .signedOut(asksUsername: true, message: err.errorDescription)
                } else {
                    showToast(err.errorDescription ?? "Could not refresh games.")
                }
            }
        } catch {
            if authState != .signedIn {
                authState = .signedOut(asksUsername: true, message: error.localizedDescription)
            } else {
                showToast(error.localizedDescription)
            }
        }
    }

    func signInPlaycast(username: String, password: String, serverURL: String) async {
        guard let url = SDPHelper.normalizeBaseURL(serverURL) else {
            authState = .signedOut(asksUsername: true, message: "Enter a valid Playcast server URL.")
            return
        }
        if !isEphemeralDebugSession {
            playcastURLString = url.absoluteString
        }
        playcast.baseURL = url
        isSigningIn = true
        defer { isSigningIn = false }

        do {
            let cookie = try await playcast.login(username: username, password: password)
            if !isEphemeralDebugSession {
                KeychainStore.set(cookie, for: Keys.playcastCookie)
                savedPlaycastUsername = username
                UserDefaults.standard.set(username, forKey: Keys.playcastUsername)
            }
            allowBrowseRomMWhileSignedOut = false
            await refreshPlaycast()
        } catch let err as PlaycastAPIError {
            let asksUser: Bool
            if case .signedOut(let prev, _) = authState {
                asksUser = prev || !username.isEmpty
            } else {
                asksUser = true
            }
            authState = .signedOut(asksUsername: asksUser, message: err.errorDescription)
        } catch {
            authState = .signedOut(asksUsername: true, message: error.localizedDescription)
        }
    }

    func signOutPlaycast() {
        disconnectSignaling()
        playcast.sessionCookie = nil
        KeychainStore.set(nil, for: Keys.playcastCookie)
        games = []
        consoleState = ConsoleState()
        authState = .signedOut(asksUsername: true, message: nil)
        syncGameplayState()
    }

    // MARK: - Signaling

    private func connectSignaling() {
        reconnectTask?.cancel()
        reconnectTask = nil
        isSocketConnected = true

        playcast.connectWebSocket(
            sessionID: sessionID,
            onMessage: { [weak self] message in
                await self?.handleServerMessage(message)
            },
            onClose: { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.isSocketConnected = false
                    self.webrtc.close()
                    if self.authState == .signedIn {
                        self.scheduleReconnect()
                    }
                }
            }
        )
    }

    private func disconnectSignaling() {
        reconnectTask?.cancel()
        reconnectTask = nil
        isSocketConnected = false
        playcast.disconnectWebSocket()
        webrtc.close()
    }

    private func scheduleReconnect() {
        guard reconnectTask == nil, authState == .signedIn else { return }
        let delay = retryDelay
        retryDelay = min(retryDelay * 2, 8.0)
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            self.reconnectTask = nil
            await self.refreshPlaycast()
        }
    }

    private func handleServerMessage(_ message: ServerMessage) async {
        switch message.type {
        case "welcome":
            webrtc.start(iceServers: message.iceServers ?? [])
        case "offer":
            guard let sdp = message.sdp else { return }
            do {
                let answerSDP = try await webrtc.handleOffer(sdp: sdp)
                playcast.send(.answer(sdp: answerSDP))
            } catch {
                showToast("Could not start video session: \(error.localizedDescription)")
                playcast.disconnectWebSocket()
                scheduleReconnect()
            }
        case "candidate":
            if let candidate = message.candidate {
                await webrtc.addRemoteCandidate(candidate)
            }
        case "state":
            guard let next = message.state else { return }
            let before = consoleState
            consoleState = next
            if next.isActive && (next.game != before.game || next.system != before.system) {
                applyModeForCurrentGame()
            }
            if !next.isActive && before.isActive {
                isInGameMenuPresented = false
                isQuitConfirmPresented = false
                controller.setMotionEnabled(false)
            }
            syncGameplayState()
            updateStatsPolling()
        case "library":
            if let list = try? await playcast.fetchGames() {
                games = list
            }
        case "error":
            if let text = message.error, !text.isEmpty {
                showToast(text)
            }
        default:
            break
        }
    }

    // MARK: - Playcast Actions

    func launch(game: PlaycastGame, players: Int) {
        rememberRecent(game.id)
        selectedPlaycastGame = nil
        selectedRomMRom = nil
        activeRomMPlayer = nil
        playcast.send(.launch(gameID: game.id, players: max(1, min(game.system.maxPlayers, players))))
    }

    func stopGame() {
        isQuitConfirmPresented = false
        isInGameMenuPresented = false
        playcast.send(.stop())
    }

    func selectSeat(_ slot: Int) {
        playcast.send(.seat(slot))
    }

    func switchDisc(_ disc: Int) {
        playcast.send(.disc(disc))
    }

    func setControllerMode(_ mode: PadMode, persistForCurrentGame: Bool = true) {
        controller.mode = mode
        if persistForCurrentGame && consoleState.isActive {
            UserDefaults.standard.set(Int(mode.rawValue), forKey: consoleState.modeStorageKey)
        }
    }

    func savedOrSuggestedMode(for game: PlaycastGame) -> PadMode {
        if let raw = UserDefaults.standard.object(forKey: game.modeStorageKey) as? Int,
           let mode = PadMode(rawValue: UInt8(raw)) {
            return mode
        }
        return ControllerPreferences.suggestedMode(system: game.system, code: game.code)
    }

    private func applyModeForCurrentGame() {
        if let raw = UserDefaults.standard.object(forKey: consoleState.modeStorageKey) as? Int,
           let mode = PadMode(rawValue: UInt8(raw)) {
            controller.mode = mode
        } else {
            controller.mode = ControllerPreferences.suggestedMode(
                system: consoleState.system,
                code: consoleState.code
            )
        }
    }

    private func rememberRecent(_ id: String) {
        var next = [id] + recentIDs.filter { $0 != id }
        if next.count > 10 { next = Array(next.prefix(10)) }
        recentIDs = next
        if !isEphemeralDebugSession {
            UserDefaults.standard.set(next, forKey: Keys.recentIDs)
        }
    }

    private func syncGameplayState() {
        let inStream = consoleState.isActive
        let inWebEmu = activeRomMPlayer != nil
        let streamBlocked = isInGameMenuPresented || isControlsPresented || isQuitConfirmPresented || inWebEmu
        controller.isGameplayActive = consoleState.canControl && !streamBlocked
        controller.isWebEmulatorActive = inWebEmu && !isRomMMenuPresented && !isControlsPresented
        OrientationController.shared.setLandscapeLocked(inStream || inWebEmu)
    }

    private func updateStatsPolling() {
        let shouldPoll = showStats && consoleState.isActive && rtcState == .connected
        if shouldPoll {
            guard statsTask == nil else { return }
            statsTask = Task { [weak self] in
                while !Task.isCancelled {
                    if let stats = await self?.webrtc.fetchStats() {
                        self?.streamStats = stats
                    }
                    try? await Task.sleep(for: .seconds(1))
                }
            }
        } else {
            statsTask?.cancel()
            statsTask = nil
            if !consoleState.isActive { streamStats = nil }
        }
    }

    // MARK: - Filtered Playcast Library

    var availableSystems: [ConsoleSystem] {
        ConsoleSystem.allCases.filter { sys in games.contains { $0.system == sys } }
    }

    var filteredPlaycastGames: [PlaycastGame] {
        let words = playcastSearch.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        return games.filter { game in
            if let selectedSystem, game.system != selectedSystem { return false }
            guard !words.isEmpty else { return true }
            let haystack = "\(game.title) \(game.file ?? "")".lowercased()
            return words.allSatisfy { haystack.contains($0) }
        }
    }

    var recentPlaycastGames: [PlaycastGame] {
        guard playcastSearch.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        let pool = filteredPlaycastGames
        return recentIDs.compactMap { id in pool.first { $0.id == id } }
    }

    var roleLabel: String {
        guard rtcState == .connected else { return "Connecting…" }
        return consoleState.slot > 0 ? "Player \(consoleState.slot)" : "Watching"
    }

    var shortRoleLabel: String {
        guard rtcState == .connected else { return "…" }
        return consoleState.slot > 0 ? "P\(consoleState.slot)" : "Watch"
    }

    // MARK: - RomM

    func refreshRomMIfPossible() async {
        guard let url = SDPHelper.normalizeBaseURL(rommURLString) else {
            rommAuthState = .error("Enter a valid RomM server URL.")
            return
        }
        romm.baseURL = url
        rommAuthState = .loading
        await romm.syncCookiesFromWebView()

        do {
            let platforms = try await romm.fetchPlatforms()
            rommPlatforms = platforms
            if let selectedRomMPlatformID, !platforms.contains(where: { $0.id == selectedRomMPlatformID }) {
                self.selectedRomMPlatformID = nil
            }
            rommAuthState = .signedIn
            await loadRomMRoms(reset: true)
        } catch let err as RomMError {
            switch err {
            case .cloudflareAccessRequired:
                rommAuthState = .needsSignIn(isCloudflareAccess: true, message: err.errorDescription)
            case .unauthorized:
                rommAuthState = .needsSignIn(isCloudflareAccess: false, message: err.errorDescription)
            default:
                rommAuthState = .error(err.errorDescription ?? "Could not load RomM.")
            }
        } catch {
            rommAuthState = .error(error.localizedDescription)
        }
    }

    func loadRomMRoms(reset: Bool) async {
        guard rommAuthState == .signedIn else { return }
        if reset {
            isLoadingRomMRoms = true
        } else {
            guard !isLoadingMoreRomMRoms, rommRoms.count < rommTotal else { return }
            isLoadingMoreRomMRoms = true
        }
        defer {
            isLoadingRomMRoms = false
            isLoadingMoreRomMRoms = false
        }

        let offset = reset ? 0 : rommRoms.count
        let platformID = selectedRomMPlatformID
        let query = rommSearch
        do {
            let page = try await romm.fetchRoms(platformID: platformID, search: query, limit: 60, offset: offset)
            guard platformID == selectedRomMPlatformID, query == rommSearch else { return }
            if reset {
                rommRoms = page.items
            } else {
                let existing = Set(rommRoms.map(\.id))
                rommRoms.append(contentsOf: page.items.filter { !existing.contains($0.id) })
            }
            rommTotal = page.total
        } catch let err as RomMError {
            if err == .cloudflareAccessRequired || err == .unauthorized {
                rommAuthState = .needsSignIn(isCloudflareAccess: err == .cloudflareAccessRequired, message: err.errorDescription)
            } else {
                showToast(err.errorDescription ?? "Could not load ROMs.")
            }
        } catch {
            showToast(error.localizedDescription)
        }
    }

    func scheduleRomMSearch() {
        rommSearchTask?.cancel()
        rommSearchTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(280))
            guard !Task.isCancelled else { return }
            await self?.loadRomMRoms(reset: true)
        }
    }

    func fetchRomMMetadata(for game: PlaycastGame) async -> RomMRom? {
        if let cached = rommMetadataCache[game.id] { return cached }
        if let local = GameMatcher.findRomMRom(for: game, in: rommRoms) {
            rommMetadataCache[game.id] = local
            return local
        }
        guard rommAuthState == .signedIn else { return nil }
        let platformID = rommPlatforms.first(where: { $0.playcastSystem == game.system })?.id
        guard let page = try? await romm.fetchRoms(platformID: platformID, search: game.title, limit: 10, offset: 0),
              let match = GameMatcher.findRomMRom(for: game, in: page.items) else {
            return nil
        }
        rommMetadataCache[game.id] = match
        return match
    }

    func saveRomMCredentials(
        serverURL: String,
        cfClientID: String,
        cfClientSecret: String,
        username: String,
        password: String
    ) async {
        if let url = SDPHelper.normalizeBaseURL(serverURL) {
            rommURLString = url.absoluteString
            romm.baseURL = url
        }
        KeychainStore.set(cfClientID, for: Keys.rommCFClientID)
        KeychainStore.set(cfClientSecret, for: Keys.rommCFClientSecret)
        KeychainStore.set(username, for: Keys.rommUsername)
        KeychainStore.set(password, for: Keys.rommPassword)
        romm.setServiceToken(clientID: cfClientID, clientSecret: cfClientSecret)
        romm.setBasicCredentials(username: username, password: password)
        await refreshRomMIfPossible()
    }

    func loadStoredRomMCredentials() -> (cfID: String, cfSecret: String, username: String, password: String) {
        (
            KeychainStore.get(Keys.rommCFClientID) ?? "",
            KeychainStore.get(Keys.rommCFClientSecret) ?? "",
            KeychainStore.get(Keys.rommUsername) ?? "",
            KeychainStore.get(Keys.rommPassword) ?? ""
        )
    }

    func signOutRomM() async {
        await romm.clearCookies()
        KeychainStore.set(nil, for: Keys.rommCFClientID)
        KeychainStore.set(nil, for: Keys.rommCFClientSecret)
        KeychainStore.set(nil, for: Keys.rommUsername)
        KeychainStore.set(nil, for: Keys.rommPassword)
        romm.setServiceToken(clientID: nil, clientSecret: nil)
        romm.setBasicCredentials(username: nil, password: nil)
        rommPlatforms = []
        rommRoms = []
        rommTotal = 0
        rommMetadataCache = [:]
        rommAuthState = .needsSignIn(isCloudflareAccess: true, message: nil)
    }

    // MARK: - Controller UI Navigation

    private func handleControllerNavigation(_ event: ControllerNavEvent) {
        if event == .cancel {
            if isQuitConfirmPresented { isQuitConfirmPresented = false; return }
            if isControlsPresented { isControlsPresented = false; return }
            if isInGameMenuPresented { isInGameMenuPresented = false; return }
            if isRomMMenuPresented { isRomMMenuPresented = false; return }
            if isSettingsPresented { isSettingsPresented = false; return }
            if isRomMSignInPresented { isRomMSignInPresented = false; return }
            if selectedPlaycastGame != nil { selectedPlaycastGame = nil; return }
            if selectedRomMRom != nil { selectedRomMRom = nil; return }
        }
        latestNavEvent = (UUID(), event)
    }

    // MARK: - Toasts

    func showToast(_ message: String) {
        toastTask?.cancel()
        withAnimation(.spring(duration: 0.25)) {
            toastMessage = message
        }
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                self?.toastMessage = nil
            }
        }
    }
}
