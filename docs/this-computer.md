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

- Connecting runs `galopin enroll --connectors-only --loopback`, with `--issuer` and `--client-id`
  from the server's enroll.json so that galopin asks nothing; the browser is opened only on the
  server's identity provider. No coding agents and no browser use. A sign-in cancelled, or an app
  quit, just as it finishes leaves no pairing: the credentials saved are set aside.
- The computer is found on the server by its machine id, which is never logged or shown.
- A pairing made by the command line or the Electron app for the same server is reported only when
  the server lists its computer for this account (not while the server can't be asked), and used
  only after "take over", where it is. A taken-over pairing that three answers in a row do not list
  is let go and left where it is.
- Another galopin that holds the pairing is ended only with the user's yes: the process named by the
  pairing's lock file, still the same `galopin run` of this user at the signal. This app's own
  galopin, left running by an earlier launch, is ended without asking.
- galopin runs while the account that connected is signed in, unless switched off.
- A computer removed or revoked on the server (galopin exits 78, or its `revoked` marker names the
  machine id) is not connected any more: galopin is not restarted, the pairing is set aside, and
  connecting pairs anew.
- The first folder added turns shared folders on in chats (`PATCH /connectors`, a recent sign-in).
  After the user used that switch, adding folders leaves it alone. Only a refusal of the server ends
  the attempt; offline or a server error, it is made again at the next look.
- Adding a folder read-only also takes write access away from one already shared.
- Disconnecting removes the computer on the server, then renames the app's own pairing directory to
  `<directory>.unpaired-<ms>`, with its shared folders and connectors (`mcp.json` stays in it). Of
  another app's directory only `credentials.json` is renamed. Nothing is deleted.
- Without `API_REVISION` 2 or the right to connectors on computers: `notAllowed`.

## Files, in the app's support directory

| Path | What |
|---|---|
| `this-computer.json` (0600) | per account: the pairing's directory, taken over, switched off, folders switch; no tokens. One that can't be read is renamed to `….unreadable-<ms>` |
| `galopin/` | the pairing (`credentials.json`, `machine-id`, `mcp.json`, `files.json`) and `account`, a hash of whose they are |
| `galopin-<hash>/` | the same, for another account or server while `galopin/` is taken |
| `bin/`, `node/`, `shims/`, `npm-cache/` | the copies galopin and Node run from |

A pairing, shared folders or connectors of another server or account are never written over or reused.
