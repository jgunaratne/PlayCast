import Foundation

/// Small helpers for WebRTC SDP and Playcast/RomM URL handling.
public enum SDPHelper {
    /// Ensures the Opus answer asks for stereo playback (matching `web/app.js`).
    public static func enableOpusStereo(in sdp: String) -> String {
        sdp.components(separatedBy: "\r\n").map { line in
            guard line.hasPrefix("a=fmtp:"),
                  line.contains("useinbandfec=1"),
                  !line.contains("stereo=1") else {
                return line
            }
            return line.replacingOccurrences(of: "useinbandfec=1", with: "useinbandfec=1;stereo=1")
        }.joined(separator: "\r\n")
    }

    /// Normalizes a user-entered server URL (adds `https://` if missing, strips trailing slashes).
    public static func normalizeBaseURL(_ raw: String) -> URL? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if !trimmed.contains("://") {
            trimmed = "https://" + trimmed
        }
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              (scheme == "https" || scheme == "http"),
              let host = components.host, !host.isEmpty else {
            return nil
        }
        return components.url
    }

    /// Builds the `/ws?id=<sessionID>` WebSocket URL from a Playcast HTTP(S) base URL.
    public static func webSocketURL(baseURL: URL, sessionID: String) -> URL? {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            return nil
        }
        components.scheme = (components.scheme?.lowercased() == "https") ? "wss" : "ws"
        let basePath = components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path
        components.path = basePath + "/ws"
        components.queryItems = [URLQueryItem(name: "id", value: sessionID)]
        return components.url
    }

    /// Generates a 32-character lowercase hex session ID (Playcast requires 16...64 chars).
    public static func makeSessionID() -> String {
        (0..<16).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
    }

    /// Detects whether an HTTP response or redirect URL is a Cloudflare Access login gate.
    public static func isCloudflareAccessRedirect(url: URL?, statusCode: Int, headers: [AnyHashable: Any]) -> Bool {
        if let host = url?.host?.lowercased(), host.hasSuffix(".cloudflareaccess.com") {
            return true
        }
        if let location = headers.first(where: { "\($0.key)".lowercased() == "location" })?.value as? String,
           location.lowercased().contains("cloudflareaccess.com") {
            return true
        }
        if let auth = headers.first(where: { "\($0.key)".lowercased() == "www-authenticate" })?.value as? String,
           auth.lowercased().contains("cloudflare-access") {
            return true
        }
        return false
    }
}
