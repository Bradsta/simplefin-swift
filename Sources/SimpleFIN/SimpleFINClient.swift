import Foundation

/// Reads bank accounts, transactions and holdings from a SimpleFIN server.
///
/// ```swift
/// let accessURL = try await SimpleFINClient.claim(setupToken: pastedToken)  // once; keep it in the Keychain
/// let client = try SimpleFINClient(accessURL: accessURL)
/// let result = try await client.accounts(from: .now.addingTimeInterval(-30 * 86_400))
/// ```
///
/// Requests go over HTTPS only, redirects aren't followed, and the default session writes nothing to disk.
/// Printing a client doesn't reveal its credentials.
public struct SimpleFINClient: Sendable {
    /// Keeps cookies, credentials and responses in memory only.
    public static let defaultSession = URLSession(configuration: .ephemeral)

    /// Public sample data from SimpleFIN Bridge, for trying things out without a bank.
    public static let demoAccessURL = URL(string: "https://demo:demo@beta-bridge.simplefin.org/simplefin")!

    private let accountsURL: URL
    private let authorization: String
    private let session: URLSession

    /// - Parameter accessURL: What ``claim(setupToken:session:)`` returned. It contains the user name and password.
    /// - Throws: ``SimpleFINError/invalidAccessURL`` unless it's an HTTPS URL with credentials.
    public init(accessURL: URL, session: URLSession = SimpleFINClient.defaultSession) throws {
        guard Self.isUsable(accessURL: accessURL),
              var parts = URLComponents(url: accessURL, resolvingAgainstBaseURL: false),
              let user = parts.user, let password = parts.password else { throw SimpleFINError.invalidAccessURL }
        parts.user = nil
        parts.password = nil
        parts.query = nil
        parts.fragment = nil
        parts.path += parts.path.hasSuffix("/") ? "accounts" : "/accounts"
        guard let url = parts.url else { throw SimpleFINError.invalidAccessURL }
        accountsURL = url
        authorization = "Basic " + Data("\(user):\(password)".utf8).base64EncodedString()
        self.session = session
    }

    /// Exchanges a setup token for an access URL.
    ///
    /// A setup token works once, so save the result straight away. It gives access to the user's financial data
    /// until they revoke it: store it in the Keychain, not in `UserDefaults` or a file.
    ///
    /// - Throws: ``SimpleFINError/claimRefused`` if the token was used before. The user should then disable it on
    ///   their SimpleFIN server, because someone else may have claimed it.
    public static func claim(
        setupToken: String, session: URLSession = SimpleFINClient.defaultSession
    ) async throws -> URL {
        var request = URLRequest(url: try claimURL(fromSetupToken: setupToken))
        request.httpMethod = "POST"
        request.setValue("0", forHTTPHeaderField: "Content-Length")
        let (body, status) = try await send(request, session: session)
        switch status {
        case 200: break
        case 403: throw SimpleFINError.claimRefused
        default: throw SimpleFINError.server(status: status)
        }
        let text = String(decoding: body, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: text), isUsable(accessURL: url) else {
            throw SimpleFINError.invalidResponse("the server didn't return an access URL")
        }
        return url
    }

    /// The address inside a setup token, which is Base64 text. Sends nothing, so it can check what a user pasted.
    public static func claimURL(fromSetupToken token: String) throws -> URL {
        var base64 = token.filter { !$0.isWhitespace }
        while base64.hasSuffix("=") { base64.removeLast() }
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        guard let data = Data(base64Encoded: base64),
              let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let url = URL(string: text), url.scheme?.lowercased() == "https", url.host?.isEmpty == false else {
            throw SimpleFINError.invalidSetupToken
        }
        return url
    }

    /// Fetches accounts with their balances, transactions and holdings.
    ///
    /// A successful result can still carry problems, such as a bank that needs the user to sign in again: show
    /// ``AccountSet/issues`` to the user.
    ///
    /// SimpleFIN Bridge allows about 24 requests a day and at most 90 days per request, and warns above 45 days.
    ///
    /// - Parameters:
    ///   - start: Only transactions on or after this time. Without it the server chooses; Bridge sends about a day.
    ///   - end: Only transactions before this time.
    ///   - includePending: Also return transactions that haven't posted yet, where the bank supports it.
    ///   - accountIDs: Only these accounts. Empty means all.
    ///   - balancesOnly: Leave out transactions.
    public func accounts(
        from start: Date? = nil, to end: Date? = nil, includePending: Bool = false,
        accountIDs: [String] = [], balancesOnly: Bool = false
    ) async throws -> AccountSet {
        var query = [URLQueryItem(name: "version", value: "2")]
        if let start { query.append(URLQueryItem(name: "start-date", value: Self.timestamp(start))) }
        if let end { query.append(URLQueryItem(name: "end-date", value: Self.timestamp(end))) }
        if includePending { query.append(URLQueryItem(name: "pending", value: "1")) }
        if balancesOnly { query.append(URLQueryItem(name: "balances-only", value: "1")) }
        query += accountIDs.map { URLQueryItem(name: "account", value: $0) }

        guard var parts = URLComponents(url: accountsURL, resolvingAgainstBaseURL: false) else {
            throw SimpleFINError.invalidAccessURL
        }
        parts.queryItems = query
        // URLComponents leaves "+" alone, but servers read it as a space.
        let encoded = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        parts.percentEncodedQuery = encoded
        guard let url = parts.url else { throw SimpleFINError.invalidAccessURL }

        var request = URLRequest(url: url)
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (body, status) = try await Self.send(request, session: session)
        switch status {
        case 200: return try AccountSet(json: body)
        case 401, 403: throw SimpleFINError.accessDenied
        case 402: throw SimpleFINError.paymentRequired
        default: throw SimpleFINError.server(status: status)
        }
    }

    private static func timestamp(_ date: Date) -> String {
        String(Int(date.timeIntervalSince1970.rounded(.down)))
    }

    private static func isUsable(accessURL url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host?.isEmpty == false
            && url.user?.isEmpty == false && url.password?.isEmpty == false
    }

    private static func send(_ request: URLRequest, session: URLSession) async throws -> (Data, Int) {
        var request = request
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await session.data(for: request, delegate: RedirectBlocker())
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
}

/// Stops redirects, so credentials and setup tokens only ever go to the server they belong to.
private final class RedirectBlocker: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        nil
    }
}

extension SimpleFINClient: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String { "SimpleFINClient(\(accountsURL.host ?? ""))" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: ["host": accountsURL.host ?? ""]) }
}
