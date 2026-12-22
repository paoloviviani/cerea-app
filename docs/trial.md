# CereaTrial

A small macOS app that is thrown away afterwards. It settles four risks of replacing the Electron
desktop app with a native SwiftUI app on a Mac, without an Apple developer account (no notarisation,
no Team ID).

Its code is in `Trial/`. What is meant to stay is in `Core/Sources/CereaCore/Galopin` and
`Core/Sources/CereaCore/Sealed`, with tests that run on Linux and macOS.

## What is tested

A check is **pass**, **fail** or **not run**. A fail marked "a finding, not an error" is an answer we
wanted to have (for example, what an ad hoc signature loses) and does not fail the run.

| Part | Question | A pass means |
| --- | --- | --- |
| 1. galopin | Can an unsandboxed, unnotarised app run galopin as its child? | It runs from a private copy checked by hash; it is stopped, restarted after a crash and given up after three quick failures; a second copy on the same pairing is refused; galopin starts an npx MCP server with the app's own Node. With a server (session): the computer pairs, Cerea uses the connector, a coding agent edits a file in Documents. |
| 2. Second build | What survives replacing the app with a new build? | For each of the two signatures: the designated requirement is the same, build 2 reads build 1's keychain item without a question, and (session) Documents, microphone and notifications are still allowed. |
| 3. Long chat | Can SwiftUI or TextKit show 500 messages and a streaming reply smoothly? | Both renderers open the chat, scroll to the end and take the reply. The numbers, not the pass, are the answer: frame intervals, pauses over 33 ms and 100 ms, memory, time to open. Session: a whole reply can be selected and copied. |
| 4. Sealed content | Can artifacts and MCP apps run with no network and no Cerea session? | No connection and no datagram reaches a local listener from any hostile page, while the same page in an ordinary web view does reach it; a planted cookie is out of reach; a React artifact and a minimal MCP app with one tool call work. |

Choices made:

- **Signatures.** Each build is signed ad hoc and with a self-made certificate. The ad hoc copies use
  the bundle id `org.cerea.trial.adhoc`, so that the two do not share permissions.
- **galopin** always gets `--creds` in `~/Library/Application Support/CereaTrial/galopin`. The app
  refuses to use galopin's default directory, so the pairing of the Cerea desktop app is not touched.
- **Connector.** `@modelcontextprotocol/server-filesystem` 2.5.0, limited to a folder in the
  temporary directory. Its own dependencies are not pinned: npm resolves them when it runs.
- **Chat renderer B** is one `NSTextView` for the whole transcript (TextKit 1): selection runs across
  messages, there are no row heights to manage, and streaming only replaces the end of the text.
- **Maths** is not typeset. Both renderers show the source.

### Limits of the numbers

- Timing and memory from the CI runner come from a virtual machine and are only indicative. The
  report says so.
- Frame intervals are measured on the main thread. They show when the app was busy, not what reached
  the screen.

## Sealed content: what stops what

The sealed web view uses all of these; the test also runs them one at a time.

- A non-persistent data store: nothing of the app's cookies or storage.
- Content served by a `WKURLSchemeHandler`, so the Content Security Policy is a real response header.
  It includes `sandbox allow-scripts`, which gives the page an opaque origin.
- A `WKContentRuleList` that blocks every load but the page's own
  ([Apple](https://developer.apple.com/documentation/safariservices/creating-a-content-blocker)).
- A proxy that leads nowhere (`ProxyConfiguration`), for what the policy does not cover, such as
  preconnect. Connections to the computer's own addresses are reported not to go through it
  ([a write-up](https://dev.to/puritanic/giving-a-wkwebview-no-route-to-the-internet-in-a-sandboxed-mac-app-6nc)).
- No navigation after the first load, no new windows, no downloads, media capture refused
  ([WKUIDelegate](https://developer.apple.com/documentation/webkit/wkuidelegate)), no dialog methods
  implemented.
- WebRTC: a content policy and content rules are not expected to stop it. WebKit has no public switch
  ([WebKit bug 176638](https://bugs.webkit.org/show_bug.cgi?id=176638)). The app uses the private
  preference `peerConnectionEnabled`
  ([WKPreferencesPrivate.h](https://opensource.apple.com/source/WebKit2/WebKit2-7606.4.5/UIProcess/API/Cocoa/WKPreferencesPrivate.h.auto.html))
  and, as a second line, a script that removes the constructors. The test measures each alone, and
  Lockdown Mode for the web view. The private preference can disappear in any macOS update, and an app
  using it could not go to the App Store.

The test is what decides. If a sealed run leaks, the report lists the cases.

WebRTC can only be seen leaking to a network address, not to the loopback one. On a computer with no
network address the report says "not run" for it. A leak test whose ordinary web view does not reach
the listener proves nothing: the report then does not pass it.

## Not covered

- A real MCP app from a real server, and the size and theme messages between an app and its host.
- Declared hosts (`connect`, `resource` and `frame` domains) are built and unit-tested, but the trial
  declares none. The proxy would need them excluded.
- Tailwind in React artifacts.
- Intel Macs in CI: CI builds for Apple silicon only. A build from source uses the Mac's own
  processor.
- Updating the app by any installer: the second build is copied over the first.
- Start at login, and galopin's service mode.

## Bundled third-party code

React and ReactDOM 18.3.1 (the last release with ready-made browser files) and `@babel/standalone`
7.29.21, all MIT. The licences are in the app (`Resources/web/LICENSES.txt`). Node 24.22.2 and galopin
0.95.1. All downloads are pinned by SHA-256 (`scripts/trial-deps.sh`), galopin by commit.

## The session

About 20 minutes on the Mac, one command:

```
bash scripts/trial-session.sh
```

It works in two ways:

- **Without Xcode:** download the `CereaTrial-session` artifact of a `trial` run on GitHub, unzip it,
  and run the command in the unzipped folder. Download it with a browser, so that step 2 can be
  tested. The builds are for Apple silicon.
- **From a source checkout:** needs Xcode. It builds the app first, with a certificate made on the
  Mac in its own keychain (`scripts/make-signing-cert.sh`). Step 2 is then skipped.

| Step | What happens | Minutes |
| --- | --- | --- |
| 0 | Unpack the builds, or build them | 1 (5 from source) |
| 1 | Signature and keychain checks, no action needed | 1 |
| 2 | Open the downloaded app as users would | 2 |
| 3 | Unattended checks: windows open and scroll; leave the Mac alone and plugged in | 6 |
| 4 | Build 1 asks for permissions, build 2 checks them, for both signatures | 4 |
| 5 | Select and copy in the long chat; look at the two sealed samples | 2 |
| 6 | Pair with Cerea, use the connector, let an agent edit a file | 6 |

The minutes are estimates: nobody has run the session yet.

The script prints the report and shows where it is
(`~/Library/Application Support/CereaTrial/report`). The report holds the macOS version, the machine
model and the results. User names, home paths, server addresses and tokens are taken out before it is
written. Read it before sending it on.

Then remove everything:

```
bash scripts/trial-session.sh --clean
```

It first names the computer to remove in Cerea, then removes the app, its data, the test folder in
Documents, the certificate and its keychain, the keychain items and the permissions. It does not
touch `/Applications/Cerea.app` or the desktop app's data. An entry may remain under System Settings,
Notifications.

### Needed before the session

- The macOS version (14 or newer).
- Whether Xcode is installed (only for the build from source).
- A Cerea server address and a sign-in.
- Whether the account may use coding agents, and a billing group if one has to be chosen.
- That a folder `~/Documents/CereaTrial` may be made. `--clean` only deletes it if it carries the
  trial's marker file.

## The certificate

`scripts/make-signing-cert.sh create` makes a self-made code-signing certificate in a keychain of its
own, never the login keychain. The private key and passwords are files readable only by their owner,
outside the repository. `remove` takes all of it away. The certificate is not added to any trust
store; `--trust` adds it to the user's own trust settings after asking. Whether `codesign` signs with
an untrusted certificate is checked by `create` itself, which says so in its output (and so in the CI
log).

In CI each run makes its own certificate and removes it. So builds from two different runs do not
count as the same signer: compare builds 1 and 2 of one run only.

A self-made certificate does not give a Team ID. There are reports that the keychain still asks again
after an update of such an app
([one](https://github.com/lifefeel/extrashot/issues/46),
[two](https://github.com/nledford/Ladderback/issues/892)); these were found by search and not read
in full. The trial measures it.

An app with no Team ID uses the file-based login keychain, not the data protection keychain
([TN3137](https://developer.apple.com/documentation/technotes/tn3137-on-mac-keychains)).

## Running parts by hand

```
CereaTrial.app/Contents/MacOS/CereaTrial --auto <report folder>
```

runs every unattended check and exits non-zero when one fails. `bash scripts/trial-ci.sh <folder>` is
what CI runs.
