# The API client (public API v3)

`Core/Sources/CereaCore/API`, on top of the app sign-in ([sign-in.md](sign-in.md)). It follows the
contract of Cerea's `claude/api-reply-stream` branch, which is **preview** and not merged: shapes can
still change. The app does not use it yet.

## How a screen uses it

```swift
let client = CereaClient(session: try SignInSession.shared(typed: address, store: store))

// Sidebar: a pager, refreshed when the feed says something changed.
let list = CursorPager<ConversationSummary> { try await client.conversations(cursor: $0) }
var rows = try await list.loadMore()

// The one feed, for the whole app.
for await update in FeedFollower(client: client).updates() {
    switch update.event {
    case .snapshot, .conversation: rows = try await list.refresh()
    default: break            // update.state: running replies, open approvals, tasks
    }
}

// A chat: pages newest first into a tree; show the path to a leaf.
var tree = MessageTree()
let page = try await client.messages(conversation: id)
tree.insert(page.items)                       // older pages: cursor: page.nextCursor
var leaf = tree.defaultLeaf()!
let shown = tree.path(to: leaf).messages
let (i, n) = tree.position(of: shown.last!.id)!          // "2 of 3"
if let other = tree.sibling(of: shown.last!.id, offset: -1) { leaf = tree.newestLeaf(under: other) }

// A reply still being written.
for await reply in ReplyFollower(client: client, conversationID: id, message: message).states() {
    // reply.parts, reply.updates (.tool, .elicitation, .turnState, …), reply.phase
}
```

Cancel the task that reads a follower to stop it (when the view goes, or before the app sleeps).
Start a new one from the message as last read. A follower's states are whole, so a slow reader
skips the ones between; it sends at most about 30 a second, the first text and the end at once.

- **Errors.** A refusal is an `APIError` (`code`, `detail`, `requestID`, `retryAfter`); sign-in and
  network failures are `SignInError`. `detail` is for the screen only: it is in no description.
  A follower retries by itself and gives up (`.failed`) only when trying again cannot help.
- **Open values** are `Open<…>`: `.raw` is what came, `.known` is nil for a new one.
- **A list** drops an item it cannot read and keeps the others, approvals included.
- **After each feed snapshot**, read again what is on screen: there is no history.
- **Files.** `download(_:to:)` fetches in 1 MB ranges and goes on where it stopped;
  `thumbnail(…, cache:)` with one `ByteCache` for the app; `upload(file:…, created:, progress:)`,
  keeping the id for `resuming:`. A finished upload can still be `processing`: ask `upload(id)`.
- **Approvals.** Show every field an `Approval` has and offer only its `actions`.
- **Logs.** The client writes none. Do not print models: they hold titles and messages.

## Sending

`APISender` posts a message with ids the client chose and, when the answer is lost (no answer, one
that can't be read, 502/503/504), posts the same bytes again: the server answers as the first time,
so nothing is there twice. A refusal (4xx) is not repeated. Retry and edit make a new branch.
`stopReply` and `wakeReply` are beside it. Nothing this app can run itself is declared.

## The app on top of it

`Live/ChatEngine` owns the sign-in, client, feed, open chat, followers and sends, and gives the
screens a `LiveState` of plain values. It is platform-free and tested on Linux, against the fake
server and (`LiveRealTests`) a real one. `Mac/Live` maps it to the screens and does what needs the
system.

## What is missing

- Live dictation (not built in the server), project creation, sharing, knowledge bases, schedules,
  agents, terminals, editing files, creating custom models, deleting all conversations: no screen
  needs them yet, or the API has none.
- Persistence: nothing is cached on disk.
- On iOS, suspending the app cuts the streams: the followers reconnect when it wakes, after at
  most 45 seconds of silence. Cancelling on background and starting again is quicker.

## Tests

`swift test --package-path Core` runs the client against a fake server over real connections, with
time moved by the tests, and decodes an example of every response of the contract
(`scripts/gen-api-fixtures.py path/to/openapi-v3.json` remakes the fixtures).

Against a real Cerea: build a checkout of it (`npm ci && npm run build`), copy
`scripts/real-server/*.mjs` to its root and run there (add `LiveRealTests` at the end for the engine)
`node --experimental-strip-types --no-warnings run.mjs /path/to/cerea-app`. It uses that checkout's
e2e stand-ins (database, model, sign-in provider), seeds chats through the web's routes and runs
`APIRealTests`. `CHROMIUM` and `SWIFT` say where those are.

Not covered by these tests, which run on Linux only: Apple's `URLSession` (the delegate streaming in
`StreamTransport`, HEAD, range and 304 answers), behaviour over sleep and network changes, HTTP/2
and a proxy that buffers events.
