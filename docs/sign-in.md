# Signing in to Cerea's public API v3

The code is in `Core/Sources/CereaCore/SignIn`. It follows Cerea's `docs/dev/app-sign-in.md`. The app
does not use it yet: v3 has no chat, so the app keeps its cookie sign-in.

## How the app uses it

Make one `SignInSession` per server and share it (a refresh token works once).

```swift
let store = TokenStore(directory: support + "/sign-in")   // a directory of its own
let session = try SignInSession(server: address, store: store)

// macOS: the browser comes back to 127.0.0.1.
let listener = try LoopbackReturn()
let attempt = try await session.start(appName: "Cerea", deviceName: name, redirectURI: listener.redirectURI)
listener.expect(state: attempt.state)
// open attempt.url in the browser
try await session.finish(attempt, try await listener.result())

let me = try await session.me()
let (data, response) = try await session.send(request)    // adds the token, refreshes, repeats once on 401
```

iOS and Catalyst have no listener: use a private scheme with a dot (`org.example.app:/callback`), open
`attempt.url` with `ASWebAuthenticationSession`, and read the address it returns with
`SignInReturn(url:redirectURI:)`.

What the app has to handle (`SignInError`):

| Error | What to do |
| --- | --- |
| `signInRequired` | Start a new sign-in, without `renewing`. |
| `reauthRequired(r)` | Start with `renewing: r`, then repeat the request. |
| `differentAccount` | Ask the user; to switch, start again and pass `replacingAccount: true`. |
| `unavailable(retryAfter:)` | Try again later. The tokens are kept. |
| `cancelled` | The user said no. Not a failure. |

`signOut()` says `removedHereOnly` when the server could not be told: show that.

## Choices

- **A file, not the keychain**, which asks again after each unsigned update: `tokens.json`, 0600, in a
  0700 directory, never through a symbolic link, excluded from backups on Apple systems.
- **No redirects and no cookies.** Addresses from discovery must stay on the server's origin.
- **Accounts.** `me` gives no stable id. A renewal is the same account when the same `sign_in_id`
  comes back (the server renews only the user's own). After a new sign-in over a kept one, the user
  name and e-mail are compared, or the name when there is neither.

## Not done yet

- The app's screens, opening the browser, `ASWebAuthenticationSession`.
- A server behind a sign-in portal: these requests do not pass it.
- Two processes sharing one token file: nothing locks it, and both would refresh the same token.
- `reauth_required` with a `sign_in_id` the server has already ended shows an error page and never
  returns: the app should let the user cancel, then sign in without `renewing`.
- Not covered by the Linux tests: anything on Apple systems (Apple's `URLSession`, the backup
  exclusion, a private scheme through `ASWebAuthenticationSession`).

## Trying it against a server

```
CEREA_SIGNIN_SERVER=https://cerea.example.org swift test --package-path Core --filter SignInReal
```

It prints the address to open (or runs the program named in `CEREA_SIGNIN_BROWSER` with it), and asks
to be allowed twice.
