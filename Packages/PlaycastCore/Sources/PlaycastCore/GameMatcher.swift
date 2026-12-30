import Foundation

/// Matches RomM catalog entries with Playcast streamable games and groups libraries.
public enum GameMatcher {
    private static let romanReplacements: [(String, String)] = [
        (" viii", " 8"), (" vii", " 7"), (" vi", " 6"),
        (" ix", " 9"), (" iv", " 4"), (" iii", " 3"), (" ii", " 2"),
    ]

    /// Normalizes a game title or filename stem for fuzzy matching.
    public static func normalize(_ raw: String) -> String {
        var s = raw
        // Strip file extension if it looks like a ROM/disc extension.
        if let dot = s.lastIndex(of: ".") {
            let ext = s[s.index(after: dot)...].lowercased()
            let knownExts: Set<String> = [
                "iso", "rvz", "wbfs", "ciso", "wia", "gcz", "wad", "gcm",
                "chd", "cue", "bin", "img", "mds", "pbp", "cso", "7z", "zip", "rar",
            ]
            if knownExts.contains(ext) {
                s = String(s[..<dot])
            }
        }
        // Strip parenthetical and bracketed tags such as (USA), (Disc 1), [SLUS-00001], [!].
        s = stripDelimited(s, open: "(", close: ")")
        s = stripDelimited(s, open: "[", close: "]")
        s = s.replacingOccurrences(of: "_", with: " ")
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("the ") {
            s.removeFirst(4)
        }
        if s.hasSuffix(", the") {
            s.removeLast(5)
        }
        for (roman, digit) in romanReplacements {
            s = s.replacingOccurrences(of: roman, with: digit)
        }
        return String(s.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    private static func stripDelimited(_ text: String, open: Character, close: Character) -> String {
        var out = ""
        var depth = 0
        for ch in text {
            if ch == open {
                depth += 1
            } else if ch == close && depth > 0 {
                depth -= 1
            } else if depth == 0 {
                out.append(ch)
            }
        }
        return out
    }

    /// Finds the matching Playcast game for a RomM ROM (same console, matching file stem or title).
    public static func findPlaycastGame(for rom: RomMRom, in games: [PlaycastGame]) -> PlaycastGame? {
        guard let system = rom.playcastSystem else { return nil }
        let candidates = games.filter { $0.system == system }
        guard !candidates.isEmpty else { return nil }

        let romKeys = Set([rom.fsNameNoExt, rom.fsName, rom.name].compactMap { $0 }.map(normalize).filter { !$0.isEmpty })
        guard !romKeys.isEmpty else { return nil }

        // Prefer exact file-stem match first.
        if let match = candidates.first(where: { game in
            guard let file = game.file else { return false }
            let key = normalize(file)
            return !key.isEmpty && romKeys.contains(key)
        }) {
            return match
        }
        // Then normalized title match.
        return candidates.first { game in
            let key = normalize(game.title)
            return !key.isEmpty && romKeys.contains(key)
        }
    }

    /// Finds the matching RomM ROM for a Playcast game (for metadata enrichment).
    public static func findRomMRom(for game: PlaycastGame, in roms: [RomMRom]) -> RomMRom? {
        let gameKeys = Set([game.file, game.title].compactMap { $0 }.map(normalize).filter { !$0.isEmpty })
        guard !gameKeys.isEmpty else { return nil }
        return roms.first { rom in
            guard rom.playcastSystem == game.system else { return false }
            let romKeys = [rom.fsNameNoExt, rom.fsName, rom.name].compactMap { $0 }.map(normalize)
            return romKeys.contains { !$0.isEmpty && gameKeys.contains($0) }
        }
    }

    /// Returns the alphabetical section letter for a title, ignoring a leading "The ".
    public static func sectionLetter(for title: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let withoutThe: String
        if trimmed.lowercased().hasPrefix("the ") {
            withoutThe = String(trimmed.dropFirst(4))
        } else {
            withoutThe = trimmed
        }
        let folded = withoutThe.folding(options: [.diacriticInsensitive], locale: .current).uppercased()
        guard let first = folded.first, first >= "A", first <= "Z" else {
            return "#"
        }
        return String(first)
    }

    /// Groups items by `sectionLetter`, sorting A–Z with `#` last.
    public static func groupByLetter<T>(_ items: [T], title: (T) -> String) -> [(letter: String, items: [T])] {
        let grouped = Dictionary(grouping: items) { sectionLetter(for: title($0)) }
        let order = grouped.keys.sorted { lhs, rhs in
            if lhs == "#" { return false }
            if rhs == "#" { return true }
            return lhs < rhs
        }
        return order.map { ($0, grouped[$0] ?? []) }
    }
}
