import Foundation
import PlaycastCore

enum PlaycastAPIError: LocalizedError, Equatable {
    case invalidURL
    case unauthorized(asksUsername: Bool)
    case rateLimited
    case serverError(Int)
    case network(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            "Enter a valid Playcast server URL."
        case .unauthorized(let asksUsername):
            asksUsername ? "That username or password is not right." : "That password is not right."
        case .rateLimited:
            "Too many attempts. Try again in 10 minutes."
        case .serverError(let code):
            "The Playcast server answered with HTTP \(code)."
        case .network(let message):
            message
        }
    }
}

/// REST and WebSocket signaling client for a Playcast (`wiicast`) server.
final class PlaycastClient: @unchecked Sendable {
    static let cookieName = "wiicast_session"

    private let session: URLSession
    private let lock = NSLock()
    private var _sessionCookie: String?
    private var _baseURL: URL
    private var webSocketTask: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?

    var baseURL: URL {
        get { lock.withLock { _baseURL } }
        set { lock.withLock { _baseURL = newValue } }
    }

    var sessionCookie: String? {
        get { lock.withLock { _sessionCookie } }
        set { lock.withLock { _sessionCookie = newValue } }
    }

    init(baseURL: URL, sessionCookie: String? = nil) {
        self._baseURL = baseURL
        self._sessionCookie = sessionCookie
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.httpShouldSetCookies = true
        self.session = URLSession(configuration: config)
    }

    func authorizedRequest(for url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        if let cookie = sessionCookie, !cookie.isEmpty {
            request.setValue("\(Self.cookieName)=\(cookie)", forHTTPHeaderField: "Cookie")
        }
        return request
    }

    func coverRequest(for coverName: String) -> URLRequest {
        let url = baseURL.appending(path: "api/covers/\(coverName)")
        return authorizedRequest(for: url)
    }

    func fetchGames() async throws -> [PlaycastGame] {
        let url = baseURL.appending(path: "api/games")
        var req = authorizedRequest(for: url)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            throw PlaycastAPIError.network("Could not reach Playcast. \(error.localizedDescription)")
        }
        guard let http = response as? HTTPURLResponse else {
            throw PlaycastAPIError.network("Invalid server response.")
        }
        if http.statusCode == 401 {
            let asksUsername = http.value(forHTTPHeaderField: "X-Wiicast-Login")?.lowercased() == "username"
            throw PlaycastAPIError.unauthorized(asksUsername: asksUsername)
        }
        guard (200..<300).contains(http.statusCode) else {
            throw PlaycastAPIError.serverError(http.statusCode)
        }
        return try JSONDecoder().decode([PlaycastGame].self, from: data)
    }

    @discardableResult
    func login(username: String, password: String) async throws -> String {
        let url = baseURL.appending(path: "api/login")
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body = ["username": username, "password": password]
        req.httpBody = try JSONEncoder().encode(body)

        let (_, response): (Data, URLResponse)
        do {
            (_, response) = try await session.data(for: req)
        } catch {
            throw PlaycastAPIError.network("The server did not answer. \(error.localizedDescription)")
        }
        guard let http = response as? HTTPURLResponse else {
            throw PlaycastAPIError.network("Invalid server response.")
        }
        switch http.statusCode {
        case 200..<300:
            if let value = extractSessionCookie(from: http, url: url) {
                sessionCookie = value
                return value
            }
            throw PlaycastAPIError.network("Signed in, but the server did not return a session cookie.")
        case 401:
            throw PlaycastAPIError.unauthorized(asksUsername: !username.isEmpty)
        case 429:
            throw PlaycastAPIError.rateLimited
        default:
            throw PlaycastAPIError.serverError(http.statusCode)
        }
    }

    private func extractSessionCookie(from response: HTTPURLResponse, url: URL) -> String? {
        var headerFields: [String: String] = [:]
        for (k, v) in response.allHeaderFields {
            if let ks = k as? String, let vs = v as? String {
                headerFields[ks] = vs
            }
        }
        let cookies = HTTPCookie.cookies(withResponseHeaderFields: headerFields, for: url)
        if let match = cookies.first(where: { $0.name == Self.cookieName }) {
            return match.value
        }
        if let stored = HTTPCookieStorage.shared.cookies(for: url)?.first(where: { $0.name == Self.cookieName }) {
            return stored.value
        }
        return nil
    }

    // MARK: - WebSocket Signaling

    /// Opens `/ws?id=<sessionID>` and delivers decoded messages strictly in order.
    func connectWebSocket(
        sessionID: String,
        onMessage: @escaping @Sendable (ServerMessage) async -> Void,
        onClose: @escaping @Sendable (Error?) -> Void
    ) {
        disconnectWebSocket()
        guard let wsURL = SDPHelper.webSocketURL(baseURL: baseURL, sessionID: sessionID) else {
            onClose(PlaycastAPIError.invalidURL)
            return
        }
        var request = authorizedRequest(for: wsURL)
        request.timeoutInterval = 30
        // Omit mismatched Origin; coder/websocket allows no Origin or matching Host.
        if let scheme = baseURL.scheme, let host = baseURL.host {
            let portSuffix = baseURL.port.map { ":\($0)" } ?? ""
            request.setValue("\(scheme)://\(host)\(portSuffix)", forHTTPHeaderField: "Origin")
        }

        let task = session.webSocketTask(with: request)
        task.maximumMessageSize = 256 * 1024
        lock.withLock { self.webSocketTask = task }
        task.resume()

        let loop = Task { [weak self] in
            let decoder = JSONDecoder()
            var closeError: Error?
            while !Task.isCancelled {
                do {
                    let msg = try await task.receive()
                    let data: Data
                    switch msg {
                    case .string(let text):
                        data = Data(text.utf8)
                    case .data(let bytes):
                        data = bytes
                    @unknown default:
                        continue
                    }
                    let decoded = try decoder.decode(ServerMessage.self, from: data)
                    // Await handler sequentially so ICE candidates never overtake the offer.
                    await onMessage(decoded)
                } catch {
                    closeError = error
                    break
                }
            }
            guard !Task.isCancelled else { return }
            let isCurrent = self?.lock.withLock { () -> Bool in
                guard self?.webSocketTask === task else { return false }
                self?.webSocketTask = nil
                return true
            } ?? false
            if isCurrent {
                onClose(closeError)
            }
        }
        lock.withLock { self.receiveTask = loop }
    }

    func send(_ message: ClientMessage) {
        guard let task = lock.withLock({ webSocketTask }),
              let data = try? JSONEncoder().encode(message),
              let text = String(data: data, encoding: .utf8) else {
            return
        }
        task.send(.string(text)) { _ in }
    }

    func disconnectWebSocket() {
        let (task, loop) = lock.withLock { () -> (URLSessionWebSocketTask?, Task<Void, Never>?) in
            let t = webSocketTask
            let l = receiveTask
            webSocketTask = nil
            receiveTask = nil
            return (t, l)
        }
        loop?.cancel()
        task?.cancel(with: .normalClosure, reason: nil)
    }
}
