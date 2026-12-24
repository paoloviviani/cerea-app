# This computer

`Core/Sources/CereaCore/Computer`. `ComputerEngine` shares folders and runs connectors of this
computer in chats, with the galopin built into the app. `ComputerState.swift` is what the screens
show and may ask. macOS and Linux only.

## In the app

```swift
let computer = ComputerEngine(environment: ComputerEnvironment(
    bundledGalopin: …, bundledNode: …,          // the Node tree has `.node-sha256`
    supportDirectory: …, homeDirectory: NSHomeDirectory(),
    processEnvironment: ProcessInfo.processInfo.environment, isMac: true,
    openBrowser: { NSWorkspace.shared.open($0) }))
computer.onChange = { … computer.state … }
chat.computer = computer                        // who is signed in, and the feed's news
```

- "Sign in again" (`problem == .signInAgain`): `chat.signInForComputer()`.
- Before sleep `suspend()`, after it `resume()`, another network `networkChanged()`.
- On quit `shutdownInBackground()`: it stops galopin; the app waits at most 10 seconds for it.

## How it works

- Connecting runs `galopin enroll --connectors-only --loopback`; the browser is opened only on the
  server's identity provider. No coding agents and no browser use.
- The computer is found on the server by its machine id, which is never logged or shown.
- A pairing made by the command line or the Electron app for the same server is reported, and used
  only after "take over", where it is. Its galopin is ended only with the user's yes: the process
  named by the pairing's lock file, still the same `galopin run` of this user at the signal.
- galopin runs while the account that connected is signed in, unless switched off.
- The first folder added turns shared folders on in chats (`PATCH /connectors`, a recent sign-in).
  After the user used that switch, adding folders leaves it alone.
- Disconnecting removes the computer on the server, then renames `credentials.json` to
  `credentials.json.unpaired-<ms>`. Nothing is deleted.
- Without `API_REVISION` 2 or the right to connectors on computers: `notAllowed`.

## Files, in the app's support directory

| Path | What |
|---|---|
| `this-computer.json` (0600) | per account: the pairing's directory, taken over, switched off, folders switch; no tokens |
| `galopin/` | the pairing (`credentials.json`, `machine-id`, `mcp.json`, `files.json`) |
| `galopin-<hash>/` | the same, for another account or server while `galopin/` is taken |
| `bin/`, `node/`, `shims/`, `npm-cache/` | the copies galopin and Node run from |

A pairing of another server or account is never written over.
