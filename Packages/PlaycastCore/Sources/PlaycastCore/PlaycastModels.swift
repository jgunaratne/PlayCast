import Foundation

/// Consoles streamed natively by Playcast.
public enum ConsoleSystem: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case wii
    case psx
    case ps2
    case psp

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .wii: "Wii"
        case .psx: "PlayStation"
        case .ps2: "PlayStation 2"
        case .psp: "PSP"
        }
    }

    public var shortName: String {
        switch self {
        case .wii: "Wii"
        case .psx: "PS1"
        case .ps2: "PS2"
        case .psp: "PSP"
        }
    }

    public var maxPlayers: Int {
        switch self {
        case .wii: 4
        case .psx, .ps2: 2
        case .psp: 1
        }
    }

    /// Maps a RomM platform slug/fs_slug to a Playcast-streamable console, if supported.
    public static func fromRomMSlug(_ slug: String) -> ConsoleSystem? {
        switch slug.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) {
        case "wii", "nintendo-wii":
            .wii
        case "psx", "ps", "ps1", "playstation", "playstation-1":
            .psx
        case "ps2", "playstation-2", "playstation2":
            .ps2
        case "psp", "playstation-portable":
            .psp
        default:
            nil
        }
    }
}

/// One game returned by Playcast's `GET /api/games`.
public struct PlaycastGame: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let code: String?
    public let system: ConsoleSystem
    public let discs: Int
    public let region: String?
    public let cover: String?
    public let note: String?
    public let file: String?

    public init(
        id: String,
        title: String,
        code: String? = nil,
        system: ConsoleSystem,
        discs: Int = 1,
        region: String? = nil,
        cover: String? = nil,
        note: String? = nil,
        file: String? = nil
    ) {
        self.id = id
        self.title = title
        self.code = code
        self.system = system
        self.discs = discs
        self.region = region
        self.cover = cover
        self.note = note
        self.file = file
    }

    public var subtitle: String {
        if let note, !note.isEmpty { return note }
        return facts
    }

    public var facts: String {
        var parts = [system.displayName]
        if let region, !region.isEmpty, region != "USA", region != "World" {
            parts.append(region)
        }
        if discs > 1 {
            parts.append("\(discs) discs")
        }
        return parts.joined(separator: " · ")
    }

    public var modeStorageKey: String {
        if let code, !code.isEmpty { return "playcast-mode:\(code)" }
        return "playcast-mode:\(title)"
    }
}

/// Console lifecycle phase sent by Playcast.
public enum ConsolePhase: String, Codable, Sendable {
    case idle
    case starting
    case running
    case stopping
}

/// Shared view of the Playcast console sent in `state` WebSocket messages.
public struct ConsoleState: Codable, Equatable, Sendable {
    public var phase: ConsolePhase
    public var game: String?
    public var code: String?
    public var system: ConsoleSystem?
    public var disc: Int?
    public var discs: Int?
    public var unpacking: Bool?
    public var players: Int?
    public var seats: [Int]
    public var slot: Int
    public var viewers: Int

    public init(
        phase: ConsolePhase = .idle,
        game: String? = nil,
        code: String? = nil,
        system: ConsoleSystem? = nil,
        disc: Int? = nil,
        discs: Int? = nil,
        unpacking: Bool? = nil,
        players: Int? = nil,
        seats: [Int] = [],
        slot: Int = 0,
        viewers: Int = 0
    ) {
        self.phase = phase
        self.game = game
        self.code = code
        self.system = system
        self.disc = disc
        self.discs = discs
        self.unpacking = unpacking
        self.players = players
        self.seats = seats
        self.slot = slot
        self.viewers = viewers
    }

    public var isActive: Bool { phase != .idle }
    public var isRunning: Bool { phase == .running }
    public var isUnpacking: Bool { unpacking == true }
    public var canControl: Bool { slot > 0 && phase == .running }
    public var highestOccupiedSeat: Int { max(1, seats.max() ?? 1) }

    public var modeStorageKey: String {
        if let code, !code.isEmpty { return "playcast-mode:\(code)" }
        return "playcast-mode:\(game ?? "")"
    }
}

/// STUN/TURN server handed to the client in `welcome`.
public struct ICEServerConfig: Codable, Equatable, Sendable {
    public let urls: [String]
    public let username: String?
    public let credential: String?

    public init(urls: [String], username: String? = nil, credential: String? = nil) {
        self.urls = urls
        self.username = username
        self.credential = credential
    }
}

/// WebRTC ICE candidate JSON payload matching Pion's `webrtc.ICECandidateInit`.
public struct ICECandidatePayload: Codable, Equatable, Sendable {
    public let candidate: String
    public let sdpMid: String?
    public let sdpMLineIndex: Int32?

    public init(candidate: String, sdpMid: String?, sdpMLineIndex: Int32?) {
        self.candidate = candidate
        self.sdpMid = sdpMid
        self.sdpMLineIndex = sdpMLineIndex
    }
}

/// Incoming JSON message on Playcast's `/ws`.
public struct ServerMessage: Codable, Sendable {
    public let type: String
    public let sdp: String?
    public let candidate: ICECandidatePayload?
    public let iceServers: [ICEServerConfig]?
    public let state: ConsoleState?
    public let error: String?
}

/// Outgoing JSON message on Playcast's `/ws`.
public struct ClientMessage: Encodable, Sendable {
    public let type: String
    public var sdp: String?
    public var candidate: ICECandidatePayload?
    public var game: String?
    public var players: Int?
    public var slot: Int?
    public var disc: Int?

    public static func answer(sdp: String) -> ClientMessage {
        ClientMessage(type: "answer", sdp: sdp)
    }

    public static func candidate(_ candidate: ICECandidatePayload) -> ClientMessage {
        ClientMessage(type: "candidate", candidate: candidate)
    }

    public static func seat(_ slot: Int) -> ClientMessage {
        ClientMessage(type: "seat", slot: slot)
    }

    public static func launch(gameID: String, players: Int) -> ClientMessage {
        ClientMessage(type: "launch", game: gameID, players: players)
    }

    public static func stop() -> ClientMessage {
        ClientMessage(type: "stop")
    }

    public static func disc(_ number: Int) -> ClientMessage {
        ClientMessage(type: "disc", disc: number)
    }
}

/// Live WebRTC stream metrics shown in the optional HUD.
public struct StreamStats: Equatable, Sendable {
    public var width: Int = 0
    public var height: Int = 0
    public var fps: Double = 0
    public var megabitsPerSecond: Double = 0
    public var packetsLost: Int = 0
    public var roundTripMs: Int = 0
    public var jitterBufferMs: Int = 0
    public var isRelayed: Bool = false
    public var transportProtocol: String = "?"

    public init(
        width: Int = 0,
        height: Int = 0,
        fps: Double = 0,
        megabitsPerSecond: Double = 0,
        packetsLost: Int = 0,
        roundTripMs: Int = 0,
        jitterBufferMs: Int = 0,
        isRelayed: Bool = false,
        transportProtocol: String = "?"
    ) {
        self.width = width
        self.height = height
        self.fps = fps
        self.megabitsPerSecond = megabitsPerSecond
        self.packetsLost = packetsLost
        self.roundTripMs = roundTripMs
        self.jitterBufferMs = jitterBufferMs
        self.isRelayed = isRelayed
        self.transportProtocol = transportProtocol
    }

    public var summaryLines: [String] {
        [
            "\(width)×\(height) · \(Int(fps.rounded())) fps",
            String(format: "%.1f Mbit/s · %d lost", megabitsPerSecond, packetsLost),
            "RTT \(roundTripMs) ms · buf \(jitterBufferMs) ms",
            "\(isRelayed ? "relayed" : "direct") · \(transportProtocol.uppercased())",
        ]
    }
}
