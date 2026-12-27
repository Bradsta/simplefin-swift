import Foundation

/// What can go wrong when talking to a SimpleFIN server. Network failures are thrown as `URLError`.
///
/// None of these contain credentials, so they're safe to log.
public enum SimpleFINError: Error, Equatable, Sendable {
    /// The text isn't a setup token.
    case invalidSetupToken
    /// The setup token doesn't exist or was already used, possibly by someone else.
    case claimRefused
    /// The access URL isn't an HTTPS URL with a user name and password.
    case invalidAccessURL
    /// The server no longer accepts the access URL. The user has to connect again with a new setup token.
    case accessDenied
    /// The user's SimpleFIN subscription needs a payment.
    case paymentRequired
    /// Any other HTTP status. Redirects end up here too, since they aren't followed.
    case server(status: Int)
    /// The response isn't what the protocol describes. The text says where, without any account data.
    case invalidResponse(String)
}

extension SimpleFINError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .invalidSetupToken:
            "That doesn't look like a SimpleFIN setup token. Copy it again and paste all of it."
        case .claimRefused:
            "SimpleFIN refused this setup token. Tokens work once: if you haven't used it, someone else may have, so disable it on the SimpleFIN website and create a new one."
        case .invalidAccessURL:
            "The saved SimpleFIN connection isn't valid. Connect again with a new setup token."
        case .accessDenied:
            "SimpleFIN refused the saved connection. Connect again with a new setup token."
        case .paymentRequired:
            "SimpleFIN needs a payment before it sends more data. Check your account on the SimpleFIN website."
        case .server(let status):
            "SimpleFIN returned an error (HTTP \(status)). Try again later."
        case .invalidResponse(let detail):
            "SimpleFIN sent a response that couldn't be read: \(detail)."
        }
    }
}
