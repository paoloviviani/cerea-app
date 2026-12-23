# Cerea for Mac: chat, first real version

Decided by the owner: fully native (SwiftUI/AppKit), no web view except the sealed one for HTML artifacts and MCP
apps; public API v3 only; no Apple account; polished. macOS 14+. The iPhone target must keep building but isn't the
subject.

## How it fits together
- `Core/` (CereaCore): no UI. API client, reply folding, sign-in. Tests on Linux.
- `Mac/`: the new Mac app's screens. Views take plain value types ("view state", in Mac/State) and closures. They
  never see an API type. Sample data in Mac/Samples fills every screen without a server.
- `Core/Sources/CereaCore/Live/ChatEngine` holds the state of the app as plain values; `Mac/Live` maps it
  one to one to view state and does what needs the Mac (browser, files, notifications, sleep, network).
  Sample data is used only for `--pictures`.
- `Shared/SealedWebView.swift` shows HTML artifacts (and is what the trial app tests).
- A self-signed certificate: the system's check runs first; only when it fails is the user shown the
  SHA-256 fingerprint. Trust is for that certificate at that host and port, kept in `certificates.json`
  (0600, beside the tokens); another certificate there is refused. The screen says why the system refused it.
  "Change Server…" removes it at once when the new address has the same host and port, and otherwise once
  the old server is signed out of
  (`SignIn/ServerTrust.swift`, used by every `URLSession` that talks to the server).
- Sign-out and another account remove downloaded files, pasted pictures and delivered notifications.
- A page from the assistant is not opened when this macOS lacks a layer of the sealed view. It shows
  progress until it has loaded, and says so if it can't.
- Not done: dictation, schedules, agent sessions, terminals, maths.

## End to end
The `e2e` job builds the app and Cerea's `main` on the Mac runner, starts it with its stand-ins
(`scripts/real-server/run.mjs`) and runs the debug app with `--e2e` (see `Mac/Live/EndToEnd.swift`), which
walks through it and pictures its window (artifact `e2e`): sign-in, streaming, failures, a question, an
artifact, offline, edit, try again, versions, rename, projects, search, an attached file, delete, tool
approvals, then a second launch that must start signed in on the same chat, and a third against a
self-signed HTTPS proxy (asked, trusted, a streaming reply, then the certificate is swapped and refused).
The `package` job uploads `Cerea-arm64.zip` and `Cerea-x86_64.zip`, signed ad hoc: after unzipping,
macOS asks to allow it in System Settings, Privacy & Security, the first time. Release builds have no
test hooks: `--pictures`, `--e2e` and the sample data are in debug builds only.

## Look
Cerea's own design language on native controls: tokens in Cerea's src/styles/tokens.css and docs/dev/design-tokens.md
(light and dark). Blue is for actions, never for "selected". Native where macOS has an answer: NavigationSplitView with
a real sidebar material, toolbar, Settings scene, menus, context menus, sheets, popovers, focus rings, SF Symbols.
UI text: short, user-side, says "users" not "people", no marketing.

## The screens (Mac/)
- `Mac/State`: `MacStore` (observable) holds the view state; `MacActions` holds the closures. An adapter fills both.
- `Mac/Samples`: sample data with the hard cases, and `SampleDriver`, which answers the actions.
- `Mac/Views`: the screens. The whole transcript is behind `TranscriptView`, so a renderer on one `NSTextView`
  can replace it after measurements on a real Mac. Text is selectable within a block, not across blocks.
- Pure decisions live in `Core/Sources/CereaCore/Screen` with Linux tests: day headings, stick to bottom,
  drafts, reading direction, syntax colouring, list and quote grouping.
- Strings go through `L("…")`; `scripts/strings.py` keeps `Mac/Localizable.xcstrings` in step (CI checks it).

## Pictures
`Cerea --pictures <folder>` writes every screen and state as PNG (light, dark, 1280x800 and minimum size, more
contrast, larger text) and quits. They are what the window server shows of the app's own windows (no permission
needed), at the screen's scale: the Mac job adds a 2x virtual display (`scripts/retina-display.m`) and uploads them
as the `mac-pictures` artifact. The app's own drawing (`cacheDisplay`) is not used: on macOS 26 it loses the glass
sidebar. Menus and context menus are not pictured; "more contrast" shows the app's colours, not the system controls'.
The CI Mac's icon service sometimes stops answering, which hangs any alert: Settings is pictured before the delete
question, and a run that sticks there still passes, without `29-delete`.


## Rules worth keeping
- What an approval shows is plain text through `PlainText.visible`: no Markdown, nothing cut.
- The transcript stops following only on a user's scroll (`StickToBottom`); content that grows while no
  reply is written, such as an opened fold, stays put.
- What is typed, chosen or unfolded lives in `MacStore`, not in rows of a lazy list.
- What is built for a finished message is kept (`TranscriptCache`): only what changes is built again.
