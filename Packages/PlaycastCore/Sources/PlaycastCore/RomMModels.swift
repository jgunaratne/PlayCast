import Foundation

/// A console/platform returned by RomM's `GET /api/platforms`.
public struct RomMPlatform: Codable, Hashable, Identifiable, Sendable {
    public let id: Int
    public let slug: String
    public let fsSlug: String?
    public let name: String
    public let customName: String?
    public let romCount: Int
    public let urlLogo: String?

    enum CodingKeys: String, CodingKey {
        case id, slug, name
        case fsSlug = "fs_slug"
        case customName = "custom_name"
        case romCount = "rom_count"
        case urlLogo = "url_logo"
    }

    public init(
        id: Int,
        slug: String,
        fsSlug: String? = nil,
        name: String,
        customName: String? = nil,
        romCount: Int = 0,
        urlLogo: String? = nil
    ) {
        self.id = id
        self.slug = slug
        self.fsSlug = fsSlug
        self.name = name
        self.customName = customName
        self.romCount = romCount
        self.urlLogo = urlLogo
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        slug = (try? c.decode(String.self, forKey: .slug)) ?? ""
        fsSlug = try? c.decodeIfPresent(String.self, forKey: .fsSlug)
        name = (try? c.decode(String.self, forKey: .name)) ?? slug
        customName = try? c.decodeIfPresent(String.self, forKey: .customName)
        romCount = (try? c.decode(Int.self, forKey: .romCount)) ?? 0
        urlLogo = try? c.decodeIfPresent(String.self, forKey: .urlLogo)
    }

    public var displayName: String {
        if let customName, !customName.isEmpty { return customName }
        return name
    }

    public var playcastSystem: ConsoleSystem? {
        ConsoleSystem.fromRomMSlug(slug) ?? fsSlug.flatMap(ConsoleSystem.fromRomMSlug)
    }

    public var supportsEmulatorJS: Bool {
        EmulatorJSSupport.isSupported(slug: slug) || (fsSlug.map(EmulatorJSSupport.isSupported) ?? false)
    }
}

/// Optional nested metadata on a RomM ROM (RomM 3.x/4.x).
public struct RomMMetadatum: Codable, Hashable, Sendable {
    public let genres: [String]
    public let companies: [String]
    public let franchises: [String]
    public let gameModes: [String]
    public let firstReleaseDate: Date?
    public let averageRating: Double?

    enum CodingKeys: String, CodingKey {
        case genres, companies, franchises
        case gameModes = "game_modes"
        case firstReleaseDate = "first_release_date"
        case averageRating = "average_rating"
    }

    public init(
        genres: [String] = [],
        companies: [String] = [],
        franchises: [String] = [],
        gameModes: [String] = [],
        firstReleaseDate: Date? = nil,
        averageRating: Double? = nil
    ) {
        self.genres = genres
        self.companies = companies
        self.franchises = franchises
        self.gameModes = gameModes
        self.firstReleaseDate = firstReleaseDate
        self.averageRating = averageRating
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        genres = (try? c.decode([String].self, forKey: .genres)) ?? []
        companies = (try? c.decode([String].self, forKey: .companies)) ?? []
        franchises = (try? c.decode([String].self, forKey: .franchises)) ?? []
        gameModes = (try? c.decode([String].self, forKey: .gameModes)) ?? []
        averageRating = try? c.decodeIfPresent(Double.self, forKey: .averageRating)
        if let raw = try? c.decodeIfPresent(Double.self, forKey: .firstReleaseDate) {
            // RomM stores IGDB timestamps in milliseconds (or occasionally seconds).
            let seconds = abs(raw) > 10_000_000_000 ? raw / 1000.0 : raw
            firstReleaseDate = Date(timeIntervalSince1970: seconds)
        } else if let str = try? c.decodeIfPresent(String.self, forKey: .firstReleaseDate) {
            firstReleaseDate = ISO8601DateFormatter().date(from: str)
        } else {
            firstReleaseDate = nil
        }
    }

    public var releaseYear: Int? {
        guard let firstReleaseDate else { return nil }
        return Calendar(identifier: .gregorian).component(.year, from: firstReleaseDate)
    }
}

/// One ROM returned by RomM's `GET /api/roms` or `GET /api/roms/{id}`.
public struct RomMRom: Codable, Hashable, Identifiable, Sendable {
    public let id: Int
    public let platformID: Int
    public let platformSlug: String
    public let platformFSSlug: String?
    public let platformName: String?
    public let name: String
    public let fsName: String?
    public let fsNameNoExt: String?
    public let fsSizeBytes: Int64?
    public let summary: String?
    public let regions: [String]
    public let pathCoverSmall: String?
    public let pathCoverLarge: String?
    public let urlCover: String?
    public let metadatum: RomMMetadatum?
    public let isUnidentified: Bool

    enum CodingKeys: String, CodingKey {
        case id, name, summary, regions, metadatum
        case platformID = "platform_id"
        case platformSlug = "platform_slug"
        case platformFSSlug = "platform_fs_slug"
        case platformName = "platform_name"
        case platformDisplayName = "platform_display_name"
        case platformCustomName = "platform_custom_name"
        case fsName = "fs_name"
        case fsNameNoExt = "fs_name_no_ext"
        case fsSizeBytes = "fs_size_bytes"
        case pathCoverSmall = "path_cover_small"
        case pathCoverLarge = "path_cover_large"
        case urlCover = "url_cover"
        case isUnidentified = "is_unidentified"
    }

    public init(
        id: Int,
        platformID: Int,
        platformSlug: String,
        platformFSSlug: String? = nil,
        platformName: String? = nil,
        name: String,
        fsName: String? = nil,
        fsNameNoExt: String? = nil,
        fsSizeBytes: Int64? = nil,
        summary: String? = nil,
        regions: [String] = [],
        pathCoverSmall: String? = nil,
        pathCoverLarge: String? = nil,
        urlCover: String? = nil,
        metadatum: RomMMetadatum? = nil,
        isUnidentified: Bool = false
    ) {
        self.id = id
        self.platformID = platformID
        self.platformSlug = platformSlug
        self.platformFSSlug = platformFSSlug
        self.platformName = platformName
        self.name = name
        self.fsName = fsName
        self.fsNameNoExt = fsNameNoExt
        self.fsSizeBytes = fsSizeBytes
        self.summary = summary
        self.regions = regions
        self.pathCoverSmall = pathCoverSmall
        self.pathCoverLarge = pathCoverLarge
        self.urlCover = urlCover
        self.metadatum = metadatum
        self.isUnidentified = isUnidentified
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        platformID = (try? c.decode(Int.self, forKey: .platformID)) ?? 0
        platformSlug = (try? c.decode(String.self, forKey: .platformSlug)) ?? ""
        platformFSSlug = try? c.decodeIfPresent(String.self, forKey: .platformFSSlug)
        let custom = try? c.decodeIfPresent(String.self, forKey: .platformCustomName)
        let display = try? c.decodeIfPresent(String.self, forKey: .platformDisplayName)
        let plain = try? c.decodeIfPresent(String.self, forKey: .platformName)
        platformName = [custom, display, plain].compactMap { $0 }.first { !$0.isEmpty }
        let fs = try? c.decodeIfPresent(String.self, forKey: .fsName)
        let fsNoExt = try? c.decodeIfPresent(String.self, forKey: .fsNameNoExt)
        fsName = fs
        fsNameNoExt = fsNoExt
        let rawName = try? c.decodeIfPresent(String.self, forKey: .name)
        name = (rawName?.isEmpty == false ? rawName : nil) ?? fsNoExt ?? fs ?? "ROM #\(id)"
        fsSizeBytes = try? c.decodeIfPresent(Int64.self, forKey: .fsSizeBytes)
        summary = try? c.decodeIfPresent(String.self, forKey: .summary)
        regions = (try? c.decode([String].self, forKey: .regions)) ?? []
        pathCoverSmall = try? c.decodeIfPresent(String.self, forKey: .pathCoverSmall)
        pathCoverLarge = try? c.decodeIfPresent(String.self, forKey: .pathCoverLarge)
        urlCover = try? c.decodeIfPresent(String.self, forKey: .urlCover)
        metadatum = try? c.decodeIfPresent(RomMMetadatum.self, forKey: .metadatum)
        isUnidentified = (try? c.decode(Bool.self, forKey: .isUnidentified)) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(platformID, forKey: .platformID)
        try c.encode(platformSlug, forKey: .platformSlug)
        try c.encodeIfPresent(platformFSSlug, forKey: .platformFSSlug)
        try c.encodeIfPresent(platformName, forKey: .platformName)
        try c.encode(name, forKey: .name)
        try c.encodeIfPresent(fsName, forKey: .fsName)
        try c.encodeIfPresent(fsNameNoExt, forKey: .fsNameNoExt)
        try c.encodeIfPresent(fsSizeBytes, forKey: .fsSizeBytes)
        try c.encodeIfPresent(summary, forKey: .summary)
        try c.encode(regions, forKey: .regions)
        try c.encodeIfPresent(pathCoverSmall, forKey: .pathCoverSmall)
        try c.encodeIfPresent(pathCoverLarge, forKey: .pathCoverLarge)
        try c.encodeIfPresent(urlCover, forKey: .urlCover)
        try c.encodeIfPresent(metadatum, forKey: .metadatum)
        try c.encode(isUnidentified, forKey: .isUnidentified)
    }

    public var playcastSystem: ConsoleSystem? {
        ConsoleSystem.fromRomMSlug(platformSlug) ?? platformFSSlug.flatMap(ConsoleSystem.fromRomMSlug)
    }

    public var supportsEmulatorJS: Bool {
        EmulatorJSSupport.isSupported(slug: platformSlug)
            || (platformFSSlug.map(EmulatorJSSupport.isSupported) ?? false)
    }

    public var platformLabel: String {
        platformName ?? platformSlug.uppercased()
    }

    /// Resolves the best cover URL against the RomM server base URL.
    public func coverURL(baseURL: URL, preferLarge: Bool = false) -> URL? {
        let candidates = preferLarge
            ? [pathCoverLarge, pathCoverSmall, urlCover]
            : [pathCoverSmall, pathCoverLarge, urlCover]
        for raw in candidates {
            guard let raw, !raw.isEmpty else { continue }
            if raw.hasPrefix("http://") || raw.hasPrefix("https://") {
                return URL(string: raw)
            }
            if let url = URL(string: raw, relativeTo: baseURL)?.absoluteURL {
                return url
            }
        }
        return nil
    }

    public func emulatorJSURL(baseURL: URL) -> URL {
        baseURL.appending(path: "rom/\(id)/ejs")
    }

    public func webPageURL(baseURL: URL) -> URL {
        baseURL.appending(path: "rom/\(id)")
    }
}

/// Paginated response for `GET /api/roms` (also accepts a bare JSON array).
public struct RomMPage: Decodable, Sendable {
    public let items: [RomMRom]
    public let total: Int
    public let limit: Int?
    public let offset: Int?

    enum CodingKeys: String, CodingKey {
        case items, total, limit, offset
    }

    public init(items: [RomMRom], total: Int, limit: Int? = nil, offset: Int? = nil) {
        self.items = items
        self.total = total
        self.limit = limit
        self.offset = offset
    }

    public init(from decoder: Decoder) throws {
        if let c = try? decoder.container(keyedBy: CodingKeys.self), c.contains(.items) {
            let decoded = try c.decode([RomMRom].self, forKey: .items)
            items = decoded
            total = (try? c.decode(Int.self, forKey: .total)) ?? decoded.count
            limit = try? c.decodeIfPresent(Int.self, forKey: .limit)
            offset = try? c.decodeIfPresent(Int.self, forKey: .offset)
        } else {
            let single = try decoder.singleValueContainer()
            let decoded = try single.decode([RomMRom].self)
            items = decoded
            total = decoded.count
            limit = nil
            offset = nil
        }
    }
}

/// Platforms RomM can run in-browser through EmulatorJS (WebAssembly RetroArch cores).
public enum EmulatorJSSupport {
    public static let supportedSlugs: Set<String> = [
        "nes", "fds", "snes", "sfam", "n64", "gb", "gbc", "gba", "nds", "ds", "virtualboy", "vb",
        "genesis", "genesis-slash-megadrive", "megadrive", "sms", "mastersystem", "gamegear", "gg",
        "segacd", "sega-cd", "32x", "sega32", "sg-1000", "sg1000", "saturn",
        "psx", "ps", "ps1", "psp",
        "arcade", "mame", "fbneo", "neogeo", "neo-geo", "ngp", "ngpc",
        "pcengine", "turbografx-16", "turbografx16", "turbografx-16-slash-pc-engine",
        "pcenginecd", "turbografx-16-slash-pc-engine-cd", "supergrafx",
        "atari2600", "atari5200", "atari7800", "lynx", "jaguar",
        "3do", "colecovision", "c64", "amiga", "msx", "msx2", "wonderswan", "wonderswan-color",
        "dos", "pc-dos",
    ]

    public static func isSupported(slug: String) -> Bool {
        supportedSlugs.contains(slug.lowercased().trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
