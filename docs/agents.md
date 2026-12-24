# Agent sessions: the engine

The coding agents on the user's computers, over `/api/v3`. Screens see only
`Core/Sources/CereaCore/Agents/AgentsState.swift`: `AgentsState` in, `AgentsActions` out.

## Attaching it

```swift
let agents = AgentsEngine(environment: AgentsEnvironment(notify: { … }))
agents.onChange = { … agents.state … }
chat.agents = agents   // the ChatEngine says who is signed in, and of the feed
```

"Sign in again" calls `ChatEngine.signInForAgents()`.

## Parts

| File | What |
| --- | --- |
| `API/AgentEndpoints.swift`, `API/Models/AgentRecords.swift` | the calls and what they answer |
| `Agents/TimelineFold.swift` | a session's stream events to its transcript; pure |
| `Agents/AgentFollower.swift` | the connections behind one session |
| `Agents/AgentsSpace.swift` | computers, lists, chat links, feed, asks, notifications |
| `Agents/AgentsSession.swift` | the sessions on screen and their transcript |
| `Agents/AgentsDoing.swift` | sending, approvals, settings, changes, new sessions |
| `Agents/LineDiff.swift` | the changed lines of a file |

Everything read with one sign-in is in one `AgentsSpace`, dropped whole with it.

## For the screens

- `sessions` has every top session, newest first. A row with a `chatID` belongs to that chat.
  How old a row may be is the screen's to decide.
- A message that was not sent ends in a `.notSent` block; `AgentsEngine.retry(_:of:)` sends it
  again with the same id, and `withdraw` forgets it. Nothing is sent twice by itself.
- A message needs words: the server takes none of files alone.
- A slash command that comes from the folder's repository, runs shell lines or reads files is held
  until the user allows it: `AgentSession.commandToConfirm` has the lines and files whole, then
  `confirmCommand` or `cancelCommand` (which gives the typed text back). The `templateHash` allowed
  is kept by computer and command name in `AgentsEnvironment.preferences`, with no end, as the web
  does; a command that changed is asked about again. The command list is read again after each run.
- A new session's permissions are set before its first message. If they can't be, or the computer
  names none although Plan or Ask was chosen, the message is kept as not sent
  (`LiveProblem.permissionsNotSet`); Try Again sets them first.
- `plan` is the mode a new session starts with under Plan, `build` under the others, else the
  computer's first.
- When the sign-in ends, what was not sent goes back to the drafts, by `AgentRef.draftKey`.
- A change of network or sleep gives up the reads under way. A stream that was refused is tried
  again when the computers are read, which also ends "Sign in again" after a full sign-in.
- The Mac keeps the sessions on screen and the Changes apart from the lists (`MacStore.agentSession`,
  `openHead`), so that the sidebar and the menu bar do not follow every word.
- A `LiveSubAgent`'s id is the sub-agent's session: open it on the same computer.
- An ask's `facts` end with what "always" would let through, one entry a line.
- `LiveNotification.agent` names the session a click goes to. A session a chat started tells
  only of its asks: its end is that chat's reply.
