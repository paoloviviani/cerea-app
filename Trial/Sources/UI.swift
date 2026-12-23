import AppKit
import CereaCore
import SwiftUI

/// The window of the trial. Throwaway: what is meant to survive is in CereaCore.
struct CereaTrialApp: App {
    @NSApplicationDelegateAdaptor(TrialAppDelegate.self) private var delegate
    @StateObject private var model = TrialModel()

    var body: some Scene {
        Window("CereaTrial (\(TrialSystem.familyTitle(TrialSystem.signingFamily)), build \(TrialSystem.binaryBuild))", id: "main") {
            TabView {
                GalopinTab(model: model, session: delegate.session).tabItem { Text("1. galopin") }
                SigningTab(model: model).tabItem { Text("2. Second build") }
                ChatTab(model: model).tabItem { Text("3. Long chat") }
                SealedTab(model: model).tabItem { Text("4. Sealed content") }
                ReportTab(model: model).tabItem { Text("Report") }
            }
            .padding()
            .frame(minWidth: 900, minHeight: 640)
        }
    }
}

@MainActor
final class TrialAppDelegate: NSObject, NSApplicationDelegate {
    let session = GalopinSession()
    private var terminate: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // A handler that does nothing, not SIG_IGN: child processes must not inherit "ignore".
        signal(SIGTERM, { _ in })
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { NSApp.terminate(nil) } }
        source.resume()
        terminate = source
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) { session.shutdown() }
}

/// Runs the unattended parts and reads the report back.
@MainActor
final class TrialModel: ObservableObject {
    let writer = ReportWriter(directory: TrialPaths.report)
    @Published var report = TrialReport.load(from: TrialPaths.report)
    @Published var running: String?
    @Published var lastLine = ""

    func reload() { report = TrialReport.load(from: TrialPaths.report) }

    func record(_ id: String, _ part: TrialReport.Part, _ title: String, _ ok: Bool, _ detail: String = "") {
        writer.record(.init(id, part, title, ok ? .pass : .fail, gating: false, detail: detail))
        reload()
    }

    func notRun(_ id: String, _ part: TrialReport.Part, _ title: String, _ detail: String) {
        writer.record(.init(id, part, title, .notRun, gating: false, detail: detail))
        reload()
    }

    func run(_ names: [String]) {
        guard running == nil else { return }
        let writer = self.writer
        Task { @MainActor in
            for name in names {
                running = name
                await Task.detached {
                    CommandLineTool.runPart(name, into: writer) { line in
                        Task { @MainActor [weak self] in self?.lastLine = line }
                    }
                }.value
                reload()
            }
            running = nil
        }
    }
}

struct RunButton: View {
    @ObservedObject var model: TrialModel
    let title: String
    let parts: [String]

    var body: some View {
        VStack(alignment: .leading) {
            Button { model.run(parts) } label: { Text(title).font(.title3).padding(.horizontal, 12).padding(.vertical, 4) }
                .buttonStyle(.borderedProminent)
                .disabled(model.running != nil)
            if let running = model.running {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Running \(running). \(model.lastLine)").lineLimit(1).truncationMode(.middle)
                }
            }
        }
    }
}

/// The checks of one part, as they are in the report.
struct CheckList: View {
    @ObservedObject var model: TrialModel
    let part: TrialReport.Part

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(model.report.checks.filter { $0.part == part }, id: \.id) { check in
                    Text("\(check.status.rawValue.uppercased())  \(check.title)")
                        .foregroundStyle(check.status == .fail ? Color.red : Color.primary)
                        .help(check.detail)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: Part 1

/// The steps with a real Cerea server, done by hand.
@MainActor
final class GalopinSession: ObservableObject {
    @Published var address = ""
    @Published var engine = "goose"
    @Published var group = ""
    @Published var server: Pairing.Server?
    @Published var busy = false
    @Published var lines: [String] = []
    private var client: GalopinClient?

    private var notes: String { TrialPaths.documents + "/notes.txt" }
    static let originalNotes = "Fruit: apple, pear.\n"

    func log(_ line: String) {
        lines.append(TrialSystem.redactor.redact(line))
        if lines.count > 200 { lines.removeFirst(lines.count - 200) }
    }

    private func makeClient() throws -> GalopinClient {
        if let client { return client }
        let made = try GalopinChecks.makeClient(support: TrialPaths.support, writer: nil) { line in
            Task { @MainActor [weak self] in self?.log(line) }
        }.0
        client = made
        return made
    }

    func findServer() {
        let input = address
        TrialSystem.hide([input])
        busy = true
        Task {
            server = await Task.detached { ServerProbe.find(input) }.value
            busy = false
            if let server {
                TrialSystem.hide([server.address, server.issuer, server.identityProvider, server.gateway])
                log("Found the server. Sign-in is at \(server.identityProvider).")
            } else {
                log("No Cerea server answered at that address.")
            }
        }
    }

    /// Connectors only (`agent` false) or a coding-agent computer, then `galopin run`.
    func pair(agent: Bool, model: TrialModel) {
        guard let server else { return }
        let client: GalopinClient
        do {
            client = try makeClient()
            if agent {
                try TrialFolder.claim(TrialPaths.documents)
                try Data(Self.originalNotes.utf8).write(to: URL(fileURLWithPath: notes))
            }
            try FileManager.default.createDirectory(atPath: TrialPaths.connectorFolder, withIntermediateDirectories: true)
            try Data("The word is heliotrope.\n".utf8).write(to: URL(fileURLWithPath: TrialPaths.connectorFolder + "/hello.txt"))
            try ConnectorsFile.write(to: client.home.mcpFile, folder: TrialPaths.connectorFolder)
        } catch {
            log("\(error)")
            return
        }
        var options = GalopinArguments.PairOptions(agent: agent)
        if agent {
            options.engine = engine
            options.group = group.isEmpty ? nil : group
            options.noTerminal = true
            options.workspaceRoots = [TrialPaths.documents]
        }
        let home = NSHomeDirectory()
        let chosen = options
        // Stop pressed from here on stays pressed.
        let intent = client.intent
        busy = true
        Task {
            let (result, started) = await Task.detached { () -> (GalopinClient.EnrollResult, Bool) in
                let result = client.enroll(server: server, options: chosen, userHome: home, replace: agent, since: intent) { url in
                    Task { @MainActor in NSWorkspace.shared.open(url) }
                }
                return (result, result == .ok && client.startRun(server: server, since: intent))
            }.value
            busy = false
            let id = agent ? "agent" : "connectors"
            let title = agent ? "Pairs as a coding-agent computer and starts galopin" : "Pairs for connectors only and starts galopin"
            switch result {
            case .ok where started:
                model.record("galopin.enroll.\(id)", .galopin, title, true, agent ? "engine \(chosen.engine ?? "")" : "")
            case .ok:
                log("Paired, but galopin was not started.")
                model.notRun("galopin.enroll.\(id)", .galopin, title, "paired, but galopin was not started")
            case .failed(let why):
                log(why)
                model.record("galopin.enroll.\(id)", .galopin, title, false, why)
            }
            let others = await Task.detached { client.otherGalopins().count }.value
            if others > 0 {
                log("Note: \(others) other galopin process(es) of yours are running. They are left alone.")
            }
        }
    }

    func stop() {
        let client = self.client
        Task.detached { client?.stopRun() }
        log("Stopping galopin.")
    }

    func checkConnector(model: TrialModel) {
        let audit = GalopinHome(support: TrialPaths.support).galopinDirectory + "/audit.log"
        let text = (try? String(contentsOfFile: audit, encoding: .utf8)) ?? ""
        let used = text.split(separator: "\n").contains { $0.contains("mcp.call") && $0.contains(ConnectorsFile.name) }
        model.record("galopin.connector-used", .galopin, "Cerea used the npx connector through this app", used,
                     used ? "" : "no connector call in galopin's audit log yet")
        log(used ? "The connector was used." : "No connector call yet.")
    }

    func checkEdit(model: TrialModel) {
        let text = try? String(contentsOfFile: notes, encoding: .utf8)
        let changed = text != nil && text != Self.originalNotes
        model.record("galopin.agent-edit", .galopin, "A coding agent edited the file in the Documents folder", changed,
                     changed ? "" : "notes.txt has not changed")
        log(changed ? "notes.txt changed." : "notes.txt has not changed.")
    }

    func shutdown() { client?.shutdown() }
}

struct GalopinTab: View {
    @ObservedObject var model: TrialModel
    @ObservedObject var session: GalopinSession

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Unattended checks").font(.headline)
            RunButton(model: model, title: "Run the galopin checks", parts: ["galopin"])
            Divider()
            Text("With your Cerea server").font(.headline)
            HStack {
                TextField("Cerea address", text: $session.address).frame(maxWidth: 360)
                Button("Find server") { session.findServer() }.disabled(session.address.isEmpty || session.busy)
            }
            HStack {
                Button("Connect the test folder") { session.pair(agent: false, model: model) }
                Button("Check: connector used") { session.checkConnector(model: model) }
            }
            .disabled(session.server == nil || session.busy)
            HStack {
                Picker("Engine", selection: $session.engine) {
                    Text("goose").tag("goose")
                    Text("vibe").tag("vibe")
                }
                .frame(maxWidth: 180)
                TextField("Billing group (optional)", text: $session.group).frame(maxWidth: 200)
                Button("Add a coding agent") { session.pair(agent: true, model: model) }.disabled(session.server == nil || session.busy)
                Button("Check: file edited") { session.checkEdit(model: model) }
                Button("Stop galopin") { session.stop() }
            }
            if session.busy { ProgressView().controlSize(.small) }
            ScrollView {
                Text(session.lines.joined(separator: "\n"))
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 120)
            .border(Color.secondary.opacity(0.3))
            CheckList(model: model, part: .galopin)
        }
        .padding()
    }
}

// MARK: Part 2

struct SigningTab: View {
    @ObservedObject var model: TrialModel

    private func permissions(ask: Bool) {
        let writer = model.writer
        Task { @MainActor in
            await SigningChecks.permissions(ask: ask, writer: writer)
            model.reload()
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("This is build \(TrialSystem.binaryBuild), \(TrialSystem.familyTitle(TrialSystem.signingFamily)).").font(.headline)
            Text("Build 1: ask for the permissions and allow each one. Build 2, put in place of build 1: only check them.")
            HStack {
                Button { permissions(ask: true) } label: { Text("Ask for permissions").font(.title3).padding(4) }
                Button { permissions(ask: false) } label: { Text("Check permissions").font(.title3).padding(4) }
            }
            .buttonStyle(.borderedProminent)
            Text("The signature and keychain checks are run by the session script.").foregroundStyle(.secondary)
            CheckList(model: model, part: .signing)
        }
        .padding()
    }
}

// MARK: Part 3

private struct TextKitView: NSViewRepresentable {
    let messages: [ChatContent.Message]

    @MainActor final class Coordinator { let transcript = TextKitTranscript() }

    @MainActor func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor func makeNSView(context: Context) -> NSScrollView {
        context.coordinator.transcript.load(messages)
        return context.coordinator.transcript.scrollView
    }

    func updateNSView(_ view: NSScrollView, context: Context) {}
}

struct ChatTab: View {
    @ObservedObject var model: TrialModel
    @State private var renderer = ChatRenderer.swiftUI
    @State private var note = ""
    @StateObject private var store = ChatStore(messages: ChatContent.messages())

    private func checkCopy() {
        let copied = NSPasteboard.general.string(forType: .string) ?? ""
        let found = SelectionCheck.wholeReply(in: copied, messages: store.messages)
        model.record("chat.\(renderer.rawValue).selection", .chat,
                     "\(renderer.title): a whole reply can be selected and copied", found != nil,
                     found != nil ? "" : "what was copied did not hold the first and last block of one reply")
        note = found != nil ? "A whole reply was copied." : "Not a whole reply."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            RunButton(model: model, title: "Measure both renderers", parts: ["chat-swiftui", "chat-textkit"])
            HStack {
                Picker("Show", selection: $renderer) {
                    ForEach(ChatRenderer.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Button("Check what I copied") { checkCopy() }
                Text(note)
            }
            Text("Drag from the first line of one reply to its last line, press Command-C, then press the button. Maths is shown as its source.")
                .foregroundStyle(.secondary)
            if renderer == .swiftUI {
                SwiftUIChatView(store: store)
            } else {
                TextKitView(messages: store.messages)
            }
        }
        .padding()
    }
}

// MARK: Part 4

private struct SealedView: NSViewRepresentable {
    let react: Bool

    final class Coordinator { var sealed: SealedWebView? }

    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor func makeNSView(context: Context) -> NSView {
        let container = NSView()
        let coordinator = context.coordinator
        let react = self.react
        Task { @MainActor in
            do {
                let view = try await react
                    ? SealedWebView.make(html: SealedDocuments.react(SealedDocuments.sampleReactArtifact),
                                         policy: SealedPolicy(kind: .artifact), layers: .sealed, vendor: SealedDocuments.reactScripts, vendorDirectory: TrialPaths.vendorWeb)
                    : SealedWebView.make(html: SealedDocuments.sampleMCPApp, policy: SealedPolicy(kind: .mcpApp), layers: .sealed,
                                         bridge: MCPAppBridge(allowedTools: [SealedDocuments.sampleToolName]))
                view.webView.frame = container.bounds
                view.webView.autoresizingMask = [.width, .height]
                container.addSubview(view.webView)
                view.load()
                coordinator.sealed = view
            } catch {
                container.addSubview(NSTextField(labelWithString: "\(error)"))
            }
        }
        return container
    }

    func updateNSView(_ view: NSView, context: Context) {}
}

struct SealedTab: View {
    @ObservedObject var model: TrialModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            RunButton(model: model, title: "Run the sealed content checks", parts: ["sealed"])
            HStack {
                VStack(alignment: .leading) {
                    Text("A React artifact").font(.headline)
                    SealedView(react: true)
                }
                VStack(alignment: .leading) {
                    Text("A minimal MCP app").font(.headline)
                    SealedView(react: false)
                }
            }
            .frame(height: 220)
            CheckList(model: model, part: .sealed)
        }
        .padding()
    }
}

// MARK: Report

struct ReportTab: View {
    @ObservedObject var model: TrialModel

    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                Button("Reload") { model.reload() }
                Button("Show the report files") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: TrialPaths.report + "/report.md")])
                }
            }
            ScrollView {
                Text(model.report.markdown(short: true))
                    .font(.system(size: 12, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding()
    }
}
