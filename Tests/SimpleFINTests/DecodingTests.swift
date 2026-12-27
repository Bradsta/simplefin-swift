import Foundation
import Testing
@testable import SimpleFIN

private func read(_ json: String) throws -> AccountSet { try AccountSet(json: Data(json.utf8)) }

private func account(_ fields: String) -> String {
    #"{"accounts":[{"id":"A","name":"Checking","currency":"USD","balance-date":1760000000,\#(fields)}]}"#
}

@Suite struct DecodingTests {
    @Test func readsVersion2() throws {
        let result = try read("""
        {"errlist":[{"code":"con.auth","msg":"Sign in to My Bank again","conn_id":"C1"},
                    {"code":"act.new","msg":"Try later","account_id":"A1"},{"code":"odd","msg":"Hm"}],
         "connections":[{"conn_id":"C1","name":"My Bank - Jill","org_id":"O1","org_url":"https://bank.example","sfin_url":"x"},
                        {"conn_id":"C2","name":"My Bank - Jack","org_id":"O1","org_url":"","sfin_url":"x"}],
         "accounts":[{"id":"A1","name":"Card","conn_id":"C2","currency":"USD","balance":"-1234.56",
           "available-balance":"0","balance-date":1760000000,"extra":{"x":1},"transactions":[
             {"id":"T1","posted":1759900000,"amount":"-12.34","description":"STARBUCKS #12","payee":"Starbucks","memo":"M"},
             {"id":"T2","posted":0,"transacted_at":1759950000,"amount":"5","description":"REFUND","pending":true}]}]}
        """)
        #expect(result.issues.map(\.kind) == [.connection, .account, .general])
        #expect(result.issues[0].connectionID == "C1" && result.issues[1].accountID == "A1")
        let account = try #require(result.accounts.first)
        #expect(result.connection(for: account)?.name == "My Bank - Jack")
        #expect(result.connections[0].organizationURL?.host == "bank.example")
        #expect(account.balance == Decimal(string: "-1234.56") && account.availableBalance == 0)
        #expect(account.balanceDate == Date(timeIntervalSince1970: 1_760_000_000))
        #expect(account.holdings.isEmpty && account.customCurrencyURL == nil)
        let (posted, pending) = (account.transactions[0], account.transactions[1])
        #expect(posted.date == Date(timeIntervalSince1970: 1_759_900_000) && !posted.isPending)
        #expect(posted.payee == "Starbucks" && posted.memo == "M")
        #expect(pending.posted == nil && pending.isPending)
        #expect(pending.date == Date(timeIntervalSince1970: 1_759_950_000))
        #expect(String(decoding: result.json, as: UTF8.self).contains(#""extra""#))
    }

    @Test func convertsVersion1() throws {
        let result = try read("""
        {"errors":["Chase needs attention"],"accounts":[
          {"org":{"domain":"chase.com","name":"Chase","sfin-url":"x","url":""},"id":"A1","name":"Sapphire","currency":"USD","balance":"1","balance-date":1},
          {"org":{"domain":"chase.com","name":"Chase"},"id":"A2","name":"Checking","currency":"USD","balance":"2","balance-date":1},
          {"org":{"sfin-url":"https://x"},"id":"A3","name":"Other","currency":"USD","balance":"3","balance-date":1}]}
        """)
        #expect(result.issues == [AccountSet.Issue(code: "gen.", message: "Chase needs attention")])
        #expect(result.issues[0].kind == .general)
        #expect(result.connections.map(\.name) == ["Chase", "https://x"])
        #expect(result.accounts.map { result.connection(for: $0)?.name } == ["Chase", "Chase", "https://x"])
    }

    @Test func readsHoldings() throws {
        let result = try read(account("""
        "balance":"12500.50","holdings":[
          {"id":"H1","cost_basis":"4000","currency":"USD","description":"Apple Inc","market_value":"6000.25","purchase_price":"","shares":"30","symbol":"AAPL"},
          {"description":"Bitcoin","market_value":6000,"shares":0.12,"symbol":"BTC"},
          {"description":"Private fund","symbol":""}]
        """))
        let holdings = result.accounts[0].holdings
        #expect(holdings.map(\.id) == ["H1", "BTC", "Private fund"])
        #expect(holdings[0].marketValue == Decimal(string: "6000.25") && holdings[0].purchasePrice == nil)
        #expect(holdings[1].shares == Decimal(string: "0.12"))
        #expect(holdings[2].symbol == nil && holdings[2].marketValue == nil)
    }

    @Test(arguments: [("\"0.10\"", "0.1"), ("\"-.5\"", "-0.5"), ("\"+7.\"", "7"), ("12.34", "12.34"),
                      ("\"12345678901234567.89\"", "12345678901234567.89")])
    func readsAmountsExactly(json: String, expected: String) throws {
        #expect(try read(account("\"balance\":\(json)")).accounts[0].balance == Decimal(string: expected))
    }

    /// A wrong balance is worse than an error, so nothing is guessed.
    @Test(arguments: ["\"1,234.56\"", "\"\"", "\"12abc\"", "\"NaN\"", "\"1e5\"", "\"$5\"", "true"])
    func refusesUnreadableAmounts(json: String) {
        #expect(throws: SimpleFINError.self) { try read(account("\"balance\":\(json)")) }
    }

    @Test func errorsSayWhereWithoutTheValue() {
        #expect(throws: SimpleFINError.invalidResponse("accounts.0.balance isn't valid")) {
            try read(account(#""balance":"secret""#))
        }
        #expect(throws: SimpleFINError.invalidResponse("accounts.0.balance is missing")) {
            try read(account(#""x":1"#))
        }
        #expect(throws: SimpleFINError.invalidResponse("it isn't JSON")) { try read("<html>") }
    }

    @Test func recognizesCustomCurrencies() throws {
        let json = #"{"accounts":[{"id":"A","name":"Miles","currency":"https://air.example/miles","balance":"5","balance-date":1}]}"#
        #expect(try read(json).accounts[0].customCurrencyURL?.host == "air.example")
    }
}
