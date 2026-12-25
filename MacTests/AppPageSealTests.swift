import AppKit
import CereaCore
import WebKit
import XCTest

/// An app's page in the sealed web view: it speaks to the app as from a frame of its own, and only
/// that frame is heard.
@MainActor
final class AppPageSealTests: XCTestCase {
    func testThePagesFrameAndNoOtherIsHeard() async throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 360),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        // The page asks, is answered by its parent, and says so; a frame inside it speaks to the top.
        let page = """
        <script>
        window.addEventListener('message',function(e){
          if(e.source!==window.parent||!e.data||e.data.id!==1||!e.data.result) return;
          window.parent.postMessage({jsonrpc:'2.0',method:'answered',params:{own:window.parent!==window,
            handler:!!(window.webkit&&window.webkit.messageHandlers&&window.webkit.messageHandlers.mcp)}},'*');
          var inner=document.createElement('iframe');
          inner.srcdoc="<script>window.top.postMessage({jsonrpc:'2.0',method:'from-inside'},'*')<\\/script>";
          document.body.appendChild(inner);
        });
        window.parent.postMessage({jsonrpc:'2.0',id:1,method:'ui/initialize',params:{}},'*');
        </script>
        """
        var heard: [String] = []
        var view: SealedWebView?
        let html = McpAppDocument.wrapper(page, contentSecurityPolicy: "default-src 'none'; script-src 'unsafe-inline'")
        view = try await SealedWebView.make(html: html, policy: SealedPolicy(kind: .mcpApp), app: { text, mainFrame in
            heard.append(text)
            if mainFrame, text.contains("ui/initialize") {
                view?.post(#"{"jsonrpc":"2.0","id":1,"result":{}}"#)
            }
        })
        let made = try XCTUnwrap(view)
        defer { made.close() }
        window.contentView?.addSubview(made.webView)
        made.load()
        for _ in 0..<200 where !heard.contains(where: { $0.contains("answered") }) {
            try await Task.sleep(for: .milliseconds(50))
        }
        try await Task.sleep(for: .seconds(1))
        let answer = try XCTUnwrap(heard.first { $0.contains("answered") }, "no answer: \(heard)")
        XCTAssertTrue(answer.contains(#""own":true"#), answer)
        XCTAssertTrue(answer.contains(#""handler":false"#), answer)
        XCTAssertFalse(heard.contains { $0.contains("from-inside") || $0.contains("navigated") }, "\(heard)")
    }
}
