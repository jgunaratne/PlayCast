import Foundation
import PlaycastCore
import WebKit

enum RomMError: LocalizedError, Equatable {
    case cloudflareAccessRequired
    case unauthorized
    case serverError(Int)
    case network(String)
    case decoding(String)

    var errorDescription: String? {
        switch self {
        case .cloudflareAccessRequired:
            "Sign in through Cloudflare Access to browse your RomM library."
        case .unauthorized:
            "Sign in to RomM to view your ROMs."
        case .serverError(let code):
            "RomM answered with HTTP \(code)."
        case .network(let message):
            message
        case .decoding(let message):
            "Could not read RomM response: \(message)"
        }
    }
}

/// Prevents URLSession from silently following 302 redirects to Cloudflare Access login pages.
private final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        if SDPHelper.isCloudflareAccessRedirect(
            url: request.url,
            statusCode: response.statusCode,
            headers: response.allHeaderFields
        ) {
            completionHandler(nil)
        } else {
            completionHandler(request)
        }
    }
}

/// REST client for RomM (`https://romm.gunaratne.com`), supporting Cloudflare Access
/// cookies synced from `WKWebsiteDataStore.default()` as well as optional CF Access
/// Service Tokens and HTTP Basic credentials.
final class RomMClient: @unchecked Sendable {
    private let session: URLSession
    private let cookieStorage = HTTPCookieStorage.shared
    private let lock = NSLock()
    private var _baseURL: URL
    private var _cfClientID: String?
    private var _cfClientSecret: String?
    private var _basicAuth: String?

    var baseURL: URL {
        get { lock.withLock { _baseURL } }
        set { lock.withLock { _baseURL = newValue } }
    }

    init(baseURL: URL) {
        self._baseURL = baseURL
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.httpCookieStorage = cookieStorage
        config.httpShouldSetCookies = true
        self.session = URLSession(configuration: config, delegate: NoRedirectDelegate(), delegateQueue: nil)
    }

    func setServiceToken(clientID: String?, clientSecret: String?) {
        lock.withLock {
            _cfClientID = clientID?.isEmpty == false ? clientID : nil
            _cfClientSecret = clientSecret?.isEmpty == false ? clientSecret : nil
        }
    }

    func setBasicCredentials(username: String?, password: String?) {
        lock.withLock {
            if let username, !username.isEmpty, let password, !password.isEmpty {
                _basicAuth = Data("\(username):\(password)".utf8).base64EncodedString()
            } else {
                _basicAuth = nil
            }
        }
    }

    /// Copies cookies for the RomM host (including `CF_Authorization` and RomM's session cookie)
    /// from the shared `WKWebsiteDataStore` into `HTTPCookieStorage.shared`.
    @MainActor
    func syncCookiesFromWebView() async {
        let store = WKWebsiteDataStore.default().httpCookieStore
        let cookies = await store.allCookies()
        let host = baseURL.host?.lowercased() ?? ""
        for cookie in cookies {
            let domain = cookie.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
            if !host.isEmpty && (host == domain || host.hasSuffix("." + domain)) {
                cookieStorage.setCookie(cookie)
            }
        }
    }

    @MainActor
    func clearCookies() async {
        let host = baseURL.host?.lowercased() ?? ""
        for cookie in cookieStorage.cookies ?? [] {
            let domain = cookie.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
            if !host.isEmpty && (host == domain || host.hasSuffix("." + domain)) {
                cookieStorage.deleteCookie(cookie)
            }
        }
        let store = WKWebsiteDataStore.default().httpCookieStore
        for cookie in await store.allCookies() {
            let domain = cookie.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
            if !host.isEmpty && (host == domain || host.hasSuffix("." + domain) || domain.hasSuffix("cloudflareaccess.com")) {
                await store.deleteCookie(cookie)
            }
        }
    }

    func authorizedRequest(for url: URL) -> URLRequest {
        var req = URLRequest(url: url)
        let (cfID, cfSecret, basic) = lock.withLock { (_cfClientID, _cfClientSecret, _basicAuth) }
        if let cfID, let cfSecret {
            req.setValue(cfID, forHTTPHeaderField: "CF-Access-Client-Id")
            req.setValue(cfSecret, forHTTPHeaderField: "CF-Access-Client-Secret")
        }
        if let basic {
            req.setValue("Basic \(basic)", forHTTPHeaderField: "Authorization")
        }
        if let cookies = cookieStorage.cookies(for: url), !cookies.isEmpty {
            let headers = HTTPCookie.requestHeaderFields(with: cookies)
            for (k, v) in headers {
                req.setValue(v, forHTTPHeaderField: k)
            }
        }
        return req
    }

    func fetchPlatforms() async throws -> [RomMPlatform] {
        let url = baseURL.appending(path: "api/platforms")
        let data = try await get(url)
        do {
            let list = try JSONDecoder().decode([RomMPlatform].self, from: data)
            return list.filter { $0.romCount > 0 }.sorted {
                $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
            }
        } catch {
            throw RomMError.decoding(error.localizedDescription)
        }
    }

    func fetchRoms(
        platformID: Int? = nil,
        search: String = "",
        limit: Int = 60,
        offset: Int = 0
    ) async throws -> RomMPage {
        var components = URLComponents(url: baseURL.appending(path: "api/roms"), resolvingAgainstBaseURL: false)!
        var items = [
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "offset", value: String(offset)),
            URLQueryItem(name: "order_by", value: "name"),
            URLQueryItem(name: "order_dir", value: "asc"),
        ]
        if let platformID {
            items.append(URLQueryItem(name: "platform_id", value: String(platformID)))
        }
        let trimmed = search.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            items.append(URLQueryItem(name: "search_term", value: trimmed))
        }
        components.queryItems = items
        guard let url = components.url else {
            throw RomMError.network("Invalid RomM URL.")
        }
        let data = try await get(url)
        do {
            return try JSONDecoder().decode(RomMPage.self, from: data)
        } catch {
            throw RomMError.decoding(error.localizedDescription)
        }
    }

    func fetchRom(id: Int) async throws -> RomMRom {
        let url = baseURL.appending(path: "api/roms/\(id)")
        let data = try await get(url)
        do {
            return try JSONDecoder().decode(RomMRom.self, from: data)
        } catch {
            throw RomMError.decoding(error.localizedDescription)
        }
    }

    private func get(_ url: URL) async throws -> Data {
        var req = authorizedRequest(for: url)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            throw RomMError.network("Could not reach RomM. \(error.localizedDescription)")
        }
        guard let http = response as? HTTPURLResponse else {
            throw RomMError.network("Invalid RomM response.")
        }
        if SDPHelper.isCloudflareAccessRedirect(url: http.url, statusCode: http.statusCode, headers: http.allHeaderFields) {
            throw RomMError.cloudflareAccessRequired
        }
        if http.statusCode == 401 || http.statusCode == 403 {
            throw RomMError.unauthorized
        }
        guard (200..<300).contains(http.statusCode) else {
            throw RomMError.serverError(http.statusCode)
        }
        return data
    }
}
