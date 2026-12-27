import Foundation

/// Answers a session's requests from a closure instead of the network.
final class StubServer: URLProtocol, @unchecked Sendable {
    struct Reply: Sendable {
        var status = 200
        var body = ""
        var redirect: String?
    }

    final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [URLRequest] = []
        var requests: [URLRequest] { lock.withLock { stored } }
        func add(_ request: URLRequest) { lock.withLock { stored.append(request) } }
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var servers: [String: (log: Log, reply: @Sendable (URLRequest) -> Reply)] = [:]

    /// A session whose requests all get `reply`, and the log of what was requested.
    static func session(reply: @escaping @Sendable (URLRequest) -> Reply) -> (URLSession, Log) {
        let key = UUID().uuidString, log = Log()
        lock.withLock { servers[key] = (log, reply) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubServer.self]
        configuration.httpAdditionalHeaders = ["X-Stub": key]
        return (URLSession(configuration: configuration), log)
    }

    static func session(status: Int = 200, body: String = "") -> (URLSession, Log) {
        session { _ in Reply(status: status, body: body) }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let key = request.value(forHTTPHeaderField: "X-Stub"),
              let server = Self.lock.withLock({ Self.servers[key] }), let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        server.log.add(request)
        let reply = server.reply(request)
        let headers = reply.redirect.map { ["Location": $0] }
        let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: nil, headerFields: headers)!
        if let target = reply.redirect.flatMap(URL.init(string:)) {
            var next = request
            next.url = target
            client?.urlProtocol(self, wasRedirectedTo: next, redirectResponse: response)
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
