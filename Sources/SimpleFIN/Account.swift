import Foundation

/// A bank account, card, brokerage account or anything else with a balance.
public struct Account: Sendable, Equatable, Identifiable, Decodable {
    /// Unique within its connection. Servers may issue a new one when the user reconnects a bank.
    public let id: String
    public let name: String
    /// The bank login it belongs to; see ``AccountSet/connection(for:)``.
    public internal(set) var connectionID: String?
    /// An ISO 4217 code such as `USD`, or a URL for things like airline miles; see ``customCurrencyURL``.
    public let currency: String
    /// Negative when money is owed, for most banks.
    public let balance: Decimal
    /// What can be spent, if the bank says so.
    public let availableBalance: Decimal?
    /// When the balances were right.
    public let balanceDate: Date
    /// The transactions in the requested period.
    public let transactions: [Transaction]
    /// Investments. SimpleFIN Bridge sends these; they aren't part of the protocol.
    public let holdings: [Holding]

    /// Set if the balance isn't in a real currency. The address returns JSON with the unit's `name` and `abbr`.
    public var customCurrencyURL: URL? {
        currency.contains("://") ? URL(string: currency) : nil
    }

    enum CodingKeys: String, CodingKey {
        case id, name, currency, balance, transactions, holdings
        case connectionID = "conn_id"
        case availableBalance = "available-balance"
        case balanceDate = "balance-date"
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        connectionID = try values.decodeIfPresent(String.self, forKey: .connectionID)
        currency = try values.decode(String.self, forKey: .currency)
        balance = try values.decode(Amount.self, forKey: .balance).value
        availableBalance = values.optionalAmount(.availableBalance)
        balanceDate = Date(timeIntervalSince1970: try values.decode(TimeInterval.self, forKey: .balanceDate))
        transactions = try values.decodeIfPresent([Transaction].self, forKey: .transactions) ?? []
        holdings = try values.decodeIfPresent([Holding].self, forKey: .holdings) ?? []
    }
}

extension Account {
    public struct Transaction: Sendable, Equatable, Identifiable, Decodable {
        /// Unique within its account only: two accounts can have a transaction with the same ID.
        public let id: String
        /// When it posted, or nil while it's pending.
        public let posted: Date?
        /// When it happened, if the bank says so.
        public let transacted: Date?
        /// Positive when money comes into the account.
        public let amount: Decimal
        /// The bank's text.
        public let description: String
        /// Who was paid, tidied up. SimpleFIN Bridge sends this; it isn't part of the protocol.
        public let payee: String?
        /// More of the bank's text. SimpleFIN Bridge sends this; it isn't part of the protocol.
        public let memo: String?
        /// True if it hasn't posted yet. The amount can still change, and it can disappear.
        public let isPending: Bool

        /// The best date to show: when it happened, or else when it posted.
        public var date: Date? { transacted ?? posted }

        enum CodingKeys: String, CodingKey {
            case id, posted, amount, description, payee, memo, pending
            case transacted = "transacted_at"
        }

        public init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            id = try values.decode(String.self, forKey: .id)
            posted = try values.optionalDate(.posted)
            transacted = try values.optionalDate(.transacted)
            amount = try values.decode(Amount.self, forKey: .amount).value
            description = try values.decodeIfPresent(String.self, forKey: .description) ?? ""
            payee = try values.decodeIfPresent(String.self, forKey: .payee)
            memo = try values.decodeIfPresent(String.self, forKey: .memo)
            isPending = try values.decodeIfPresent(Bool.self, forKey: .pending) ?? false
        }
    }

    /// An investment in an account. How complete this is depends on the bank, so most of it is optional.
    public struct Holding: Sendable, Equatable, Identifiable, Decodable {
        public let id: String
        /// The ticker, as sent.
        public let symbol: String?
        public let description: String
        public let currency: String?
        public let shares: Decimal?
        public let marketValue: Decimal?
        /// What was paid in total.
        public let costBasis: Decimal?
        /// Banks differ on whether this is per share or in total.
        public let purchasePrice: Decimal?

        enum CodingKeys: String, CodingKey {
            case id, symbol, description, currency, shares
            case marketValue = "market_value"
            case costBasis = "cost_basis"
            case purchasePrice = "purchase_price"
        }

        public init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            let symbol = try values.decodeIfPresent(String.self, forKey: .symbol)
            self.symbol = symbol?.isEmpty == true ? nil : symbol
            description = try values.decodeIfPresent(String.self, forKey: .description) ?? ""
            id = try values.decodeIfPresent(String.self, forKey: .id) ?? self.symbol ?? description
            currency = try values.decodeIfPresent(String.self, forKey: .currency)
            shares = values.optionalAmount(.shares)
            marketValue = values.optionalAmount(.marketValue)
            costBasis = values.optionalAmount(.costBasis)
            purchasePrice = values.optionalAmount(.purchasePrice)
        }
    }
}

/// A number the protocol sends as text ("-12.34"), which some servers send as a plain number.
struct Amount: Decodable {
    let value: Decimal

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        guard let text = try? container.decode(String.self) else {
            value = try container.decode(Decimal.self)
            return
        }
        // Decimal(string:) stops at the first character it can't read, so "1,234" would become 1.
        guard text.range(of: #"^[+-]?([0-9]+\.?[0-9]*|\.[0-9]+)$"#, options: .regularExpression) != nil,
              let number = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "not a number")
        }
        value = number
    }
}

extension KeyedDecodingContainer {
    /// An amount that may be missing. One that can't be read counts as missing too.
    func optionalAmount(_ key: Key) -> Decimal? {
        (try? decodeIfPresent(Amount.self, forKey: key))?.value
    }

    /// A time that may be missing. Servers send 0 for "not yet".
    func optionalDate(_ key: Key) throws -> Date? {
        guard let seconds = try decodeIfPresent(TimeInterval.self, forKey: key), seconds > 0 else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }
}
