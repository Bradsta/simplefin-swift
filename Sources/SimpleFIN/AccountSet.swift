import Foundation

/// Everything a server returned for one request.
///
/// Servers that still speak version 1 of the protocol are converted: their organizations become ``connections``
/// and their plain error texts become general ``issues``.
public struct AccountSet: Sendable, Equatable {
    /// Problems to show to the user, in the server's words. Treat the text as plain text, not HTML or Markdown.
    public let issues: [Issue]
    /// The user's logins at their banks. Two logins at one bank are two connections.
    public let connections: [Connection]
    public let accounts: [Account]
    /// The response as received, for fields this library doesn't read (such as `extra`). Contains financial data.
    public let json: Data

    /// Reads an `/accounts` response.
    public init(json: Data) throws {
        let body: Body
        do {
            body = try JSONDecoder().decode(Body.self, from: json)
        } catch {
            throw SimpleFINError.invalidResponse(Self.describe(error))
        }
        self.json = json
        issues = body.errlist ?? (body.errors ?? []).map { Issue(code: "gen.", message: $0) }
        accounts = body.accounts.map(\.account)
        var connections = body.connections ?? []
        for organization in body.accounts.compactMap(\.organization)
        where !connections.contains(where: { $0.id == organization.id }) {
            connections.append(organization)
        }
        self.connections = connections
    }

    /// The bank login an account belongs to.
    public func connection(for account: Account) -> Connection? {
        connections.first { $0.id == account.connectionID }
    }

    private struct Body: Decodable {
        let errlist: [Issue]?
        let errors: [String]?
        let connections: [Connection]?
        let accounts: [AccountEntry]
    }

    /// An account, plus the organization that version 1 puts inside it.
    private struct AccountEntry: Decodable {
        var account: Account
        var organization: Connection?

        enum CodingKeys: String, CodingKey { case org }

        init(from decoder: Decoder) throws {
            account = try Account(from: decoder)
            guard account.connectionID == nil else { return }
            organization = try decoder.container(keyedBy: CodingKeys.self)
                .decodeIfPresent(Organization.self, forKey: .org)?.connection
            account.connectionID = organization?.id
        }
    }

    private struct Organization: Decodable {
        let id: String?
        let name: String?
        let domain: String?
        let url: String?
        let server: String?

        enum CodingKeys: String, CodingKey {
            case id, name, domain, url
            case server = "sfin-url"
        }

        var connection: Connection? {
            guard let key = id ?? domain ?? server ?? name else { return nil }
            return Connection(id: key, name: name ?? domain ?? key, organizationID: id,
                              organizationURL: url.flatMap(URL.init(string:)))
        }
    }

    /// Where decoding failed, without the value.
    private static func describe(_ error: Error) -> String {
        func path(_ context: DecodingError.Context, _ last: CodingKey? = nil) -> String {
            let keys = (context.codingPath + [last].compactMap { $0 }).map { $0.intValue.map(String.init) ?? $0.stringValue }
            return keys.isEmpty ? "the response" : keys.joined(separator: ".")
        }
        switch error {
        case DecodingError.keyNotFound(let key, let context): return "\(path(context, key)) is missing"
        case DecodingError.valueNotFound(_, let context): return "\(path(context)) is empty"
        case DecodingError.typeMismatch(_, let context): return "\(path(context)) has the wrong type"
        case DecodingError.dataCorrupted(let context):
            return context.codingPath.isEmpty ? "it isn't JSON" : "\(path(context)) isn't valid"
        default: return "unknown problem"
        }
    }
}

extension AccountSet {
    /// A problem the server reported alongside the data.
    public struct Issue: Sendable, Equatable, Decodable {
        public enum Kind: Sendable { case general, connection, account }

        /// The protocol's code, such as `con.auth` (sign in to the bank again) or `act.missingdata`.
        public let code: String
        /// Text meant for the user.
        public let message: String
        /// The connection it's about, if it's about one.
        public let connectionID: String?
        /// The account it's about, if it's about one.
        public let accountID: String?

        /// What the problem is about, from the code's prefix. Codes this library doesn't know count as general.
        public var kind: Kind {
            switch code.prefix(while: { $0 != "." }) {
            case "con": .connection
            case "act": .account
            default: .general
            }
        }

        public init(code: String, message: String, connectionID: String? = nil, accountID: String? = nil) {
            self.code = code
            self.message = message
            self.connectionID = connectionID
            self.accountID = accountID
        }

        enum CodingKeys: String, CodingKey {
            case code
            case message = "msg"
            case connectionID = "conn_id"
            case accountID = "account_id"
        }
    }

    /// One login at a bank or other institution.
    public struct Connection: Sendable, Equatable, Identifiable, Decodable {
        public let id: String
        /// A name for people, which includes the institution's.
        public let name: String
        /// The institution, unique per SimpleFIN server.
        public let organizationID: String?
        public let organizationURL: URL?

        public init(id: String, name: String, organizationID: String? = nil, organizationURL: URL? = nil) {
            self.id = id
            self.name = name
            self.organizationID = organizationID
            self.organizationURL = organizationURL
        }

        enum CodingKeys: String, CodingKey {
            case name
            case id = "conn_id"
            case organizationID = "org_id"
            case organizationURL = "org_url"
        }

        public init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            id = try values.decode(String.self, forKey: .id)
            name = try values.decode(String.self, forKey: .name)
            organizationID = try values.decodeIfPresent(String.self, forKey: .organizationID)
            organizationURL = try values.decodeIfPresent(String.self, forKey: .organizationURL).flatMap(URL.init(string:))
        }
    }
}
