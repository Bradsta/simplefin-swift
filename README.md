# simplefin-swift

Read bank balances, transactions and investments in a Swift app through [SimpleFIN](https://www.simplefin.org),
an open, read-only protocol. No dependencies.

- **Your users connect their own banks** at [SimpleFIN Bridge](https://bridge.simplefin.org), which charges them a
  small subscription, and paste a token into your app. You need no API key, and your app never sees a bank password.
- **Protocol version 2**, with version 1 responses converted to the same types.
- **Exact amounts:** money is `Decimal`, and an amount that can't be read is an error, never a silent 0.
- **Bank problems included:** "sign in to your bank again" comes with the data, ready to show.
- **Careful with credentials:** HTTPS only, no redirects, nothing written to disk, nothing secret in errors or logs.

Works on iOS 15+, macOS 12+, tvOS 15+, watchOS 8+ and visionOS. Building it needs Swift 6 (Xcode 16 or later).

This is an independent project, not made by SimpleFIN.

## Install

In Xcode, choose **File › Add Package Dependencies…** and enter:

```
https://github.com/Bradsta/simplefin-swift
```

Or in `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/Bradsta/simplefin-swift", from: "0.1.0")
],
targets: [
    .target(name: "MyApp", dependencies: [.product(name: "SimpleFIN", package: "simplefin-swift")])
]
```

## Try it

SimpleFIN has public sample accounts, so this works without a bank:

```swift
import SimpleFIN

let client = try SimpleFINClient(accessURL: SimpleFINClient.demoAccessURL)
let result = try await client.accounts(from: .now.addingTimeInterval(-30 * 86_400))

for account in result.accounts {
    print(account.name, account.balance, account.currency)
    for transaction in account.transactions {
        print("  ", transaction.amount, transaction.payee ?? transaction.description)
    }
}
```

## Connect a user's banks

1. Send the user to <https://bridge.simplefin.org/simplefin/create> to link their banks and copy a **setup token**.
2. Exchange the token for an **access URL**. This works once per token, so save the result straight away:

   ```swift
   let accessURL = try await SimpleFINClient.claim(setupToken: pastedText)
   // Save accessURL.absoluteString in the Keychain.
   ```

3. From then on, create the client with the saved access URL.

The access URL contains a password that can read the user's financial data until they revoke it. Keep it in the
Keychain, not in `UserDefaults` or a file.

## Fetch accounts

```swift
let result = try await client.accounts(
    from: start,            // transactions on or after this time
    to: end,                // and before this one
    includePending: true,   // also those that haven't posted
    accountIDs: ["ACT-1"],  // only these accounts
    balancesOnly: false     // true leaves out transactions
)
```

Everything is optional. Without `from`, Bridge sends about one day of transactions.

`result.accounts` has each account's balance, `transactions` and `holdings`. `result.connection(for: account)` is the
bank login it belongs to. `result.json` is the response as received, for fields the library doesn't read.

### Show the problems

A successful response can still say that a bank needs attention. Show these to the user, as plain text:

```swift
for issue in result.issues {
    print(issue.message)  // "Sign in to My Bank again"; issue.kind and issue.code say what it's about
}
```

### Handle errors

`SimpleFINError` has texts you can show with `localizedDescription`. Two need a reaction from your app:

- `.accessDenied`: the user revoked access. Forget the access URL and ask for a new setup token.
- `.claimRefused`: the setup token was already used. If the user hasn't used it, someone else may have, so they
  should disable it on the SimpleFIN website.

## Good to know

- **Limits:** Bridge updates about once a day and allows about 24 requests a day. Going far over gets the connection
  disabled. One request covers at most 90 days, with a warning above 45.
- **Fetch with some overlap:** transactions can show up late, so start each fetch about 5 days before the last one.
- **IDs:** a transaction's ID is unique within its account only, so store both. Pending transactions can change or
  disappear, and accounts can get new IDs when the user reconnects a bank.
- **Currencies:** `account.currency` is usually a code such as `USD`. For things like airline miles it's a URL; check
  `customCurrencyURL` before formatting it as money.
- **Holdings, payee and memo** come from SimpleFIN Bridge and aren't part of the protocol, so other servers may not
  send them.

## Development

```bash
swift test          # offline
LIVE=1 swift test   # also reads SimpleFIN's public sample accounts
```

## License

[MIT](LICENSE)
