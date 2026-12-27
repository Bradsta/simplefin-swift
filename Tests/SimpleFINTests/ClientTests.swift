import Foundation
import Testing
import SimpleFIN

private let access = URL(string: "https://user:p%40ss%25@bank.example/simplefin")!
private let empty = #"{"errlist":[],"connections":[],"accounts":[]}"#

private func token(_ url: String) -> String { Data(url.utf8).base64EncodedString() }

@Suite struct SetupTokenTests {
    @Test func readsTheClaimURL() throws {
        let url = "https://bank.example/claim/AB"
        #expect(try SimpleFINClient.claimURL(fromSetupToken: token(url)).absoluteString == url)
    }

    @Test func forgivesPastingMistakes() throws {
        for url in ["https://bank.example/claim/A", "https://bank.example/claim/AB", "https://bank.example/claim/ABC"] {
            let text = token(url)
            let unpadded = text.replacingOccurrences(of: "=", with: "")
            let wrapped = " \(text.prefix(10))\n\(text.dropFirst(10)) \n"
            #expect(try SimpleFINClient.claimURL(fromSetupToken: unpadded).absoluteString == url)
            #expect(try SimpleFINClient.claimURL(fromSetupToken: wrapped).absoluteString == url)
        }
    }

    @Test(arguments: ["", "hello there", token("http://bank.example/claim/A"), token("not a url"), token("https://")])
    func refusesAnythingElse(text: String) {
        #expect(throws: SimpleFINError.invalidSetupToken) { try SimpleFINClient.claimURL(fromSetupToken: text) }
    }

    @Test func claims() async throws {
        let (session, log) = StubServer.session(body: access.absoluteString + "\n")
        let result = try await SimpleFINClient.claim(setupToken: token("https://bank.example/claim/A"), session: session)
        #expect(result == access)
        #expect(log.requests.map(\.httpMethod) == ["POST"])
        #expect(log.requests.first?.url?.absoluteString == "https://bank.example/claim/A")
    }

    @Test func reportsAUsedToken() async {
        let (session, _) = StubServer.session(status: 403, body: "Forbidden")
        await #expect(throws: SimpleFINError.claimRefused) {
            try await SimpleFINClient.claim(setupToken: token("https://bank.example/claim/A"), session: session)
        }
    }

    @Test(arguments: ["", "<html>", "http://user:pass@bank.example/simplefin", "https://bank.example/simplefin"])
    func refusesAnUnusableAccessURL(body: String) async {
        let (session, _) = StubServer.session(body: body)
        await #expect(throws: SimpleFINError.invalidResponse("the server didn't return an access URL")) {
            try await SimpleFINClient.claim(setupToken: token("https://bank.example/claim/A"), session: session)
        }
    }
}

@Suite struct RequestTests {
    @Test func signsInWithoutPuttingCredentialsInTheURL() async throws {
        let (session, log) = StubServer.session(body: empty)
        _ = try await SimpleFINClient(accessURL: access, session: session).accounts()
        let request = try #require(log.requests.first)
        #expect(request.url?.absoluteString == "https://bank.example/simplefin/accounts?version=2")
        let expected = Data("user:p@ss%".utf8).base64EncodedString()
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Basic \(expected)")
    }

    @Test func sendsEveryOption() async throws {
        let (session, log) = StubServer.session(body: empty)
        _ = try await SimpleFINClient(accessURL: access, session: session).accounts(
            from: Date(timeIntervalSince1970: 1000.9), to: Date(timeIntervalSince1970: 2000), includePending: true,
            accountIDs: ["A 1", "B+2&x=1"], balancesOnly: true)
        #expect(log.requests.first?.url?.query
            == "version=2&start-date=1000&end-date=2000&pending=1&balances-only=1&account=A%201&account=B%2B2%26x%3D1")
    }

    @Test(arguments: [(401, SimpleFINError.accessDenied), (403, .accessDenied), (402, .paymentRequired),
                      (500, .server(status: 500))])
    func reportsStatus(status: Int, error: SimpleFINError) async throws {
        let (session, _) = StubServer.session(status: status, body: empty)
        let client = try SimpleFINClient(accessURL: access, session: session)
        await #expect(throws: error) { try await client.accounts() }
    }

    @Test(arguments: ["http://user:pass@bank.example/simplefin", "https://bank.example/simplefin",
                      "https://user@bank.example/simplefin", "file:///tmp/x"])
    func refusesAnUnsafeAccessURL(url: String) {
        #expect(throws: SimpleFINError.invalidAccessURL) { try SimpleFINClient(accessURL: URL(string: url)!) }
    }

    @Test func doesNotFollowRedirects() async throws {
        let (session, log) = StubServer.session { _ in
            .init(status: 302, redirect: "https://elsewhere.example/accounts")
        }
        let client = try SimpleFINClient(accessURL: access, session: session)
        await #expect(throws: SimpleFINError.server(status: 302)) { try await client.accounts() }
        #expect(log.requests.compactMap(\.url?.host) == ["bank.example"])
    }

    @Test func printingAClientHidesTheCredentials() throws {
        let client = try SimpleFINClient(accessURL: access)
        var dumped = ""
        dump(client, to: &dumped)
        let secret = Data("user:p@ss%".utf8).base64EncodedString()
        for text in ["\(client)", String(reflecting: client), dumped] {
            #expect(text.contains("bank.example"))
            #expect(!text.contains("p@ss") && !text.contains("p%40ss") && !text.contains(secret))
        }
    }
}

/// SimpleFIN's public sample data. Needs the network: `LIVE=1 swift test`.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["LIVE"] != nil))
struct LiveTests {
    @Test func readsTheDemoAccounts() async throws {
        let client = try SimpleFINClient(accessURL: SimpleFINClient.demoAccessURL)
        let result = try await client.accounts(from: Date().addingTimeInterval(-30 * 86_400), includePending: true)
        #expect(result.issues.isEmpty)
        let savings = try #require(result.accounts.first { $0.id == "Demo Savings" })
        #expect(savings.balance > 0)
        #expect(savings.transactions.count > 10)
        #expect(savings.holdings.first?.symbol == "AAPL")
        #expect(result.connection(for: savings)?.name == "SimpleFIN Demo")
    }

    @Test func filtersOnTheServer() async throws {
        let client = try SimpleFINClient(accessURL: SimpleFINClient.demoAccessURL)
        let result = try await client.accounts(accountIDs: ["Demo Checking"], balancesOnly: true)
        #expect(result.accounts.map(\.id) == ["Demo Checking"])
        #expect(result.accounts.flatMap(\.transactions).isEmpty)
    }

    @Test func reportsATooLongPeriod() async throws {
        let client = try SimpleFINClient(accessURL: SimpleFINClient.demoAccessURL)
        let result = try await client.accounts(from: Date().addingTimeInterval(-120 * 86_400))
        #expect(result.issues.map(\.code) == ["gen.api"])
    }

    @Test func reportsRefusedCredentials() async throws {
        let client = try SimpleFINClient(accessURL: URL(string: "https://no:body@beta-bridge.simplefin.org/simplefin")!)
        await #expect(throws: SimpleFINError.accessDenied) { try await client.accounts() }
    }
}
