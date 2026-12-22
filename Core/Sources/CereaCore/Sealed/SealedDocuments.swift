import Foundation

/// The pages a sealed web view shows, and the two samples of the trial.
public enum SealedDocuments {
    /// A string literal for an inline script, with `</` escaped so the HTML parser cannot end it early.
    public static func scriptString(_ source: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: [source], options: [.withoutEscapingSlashes])) ?? Data("[\"\"]".utf8)
        let array = String(decoding: data, as: UTF8.self)
        return String(array.dropFirst().dropLast())
            .replacingOccurrences(of: "</", with: "<\\/")
            .replacingOccurrences(of: "<!--", with: "<\\!--")
    }

    /// The files a React page loads from the app itself, under `vendor/`.
    public static let reactScripts = ["react.production.min.js", "react-dom.production.min.js", "babel.min.js"]

    private static let hookPrelude = ["useState", "useEffect", "useMemo", "useCallback", "useRef", "useReducer"]
        .map { "var \($0) = React.\($0);" }.joined(separator: " ")

    /// One React component compiled in the page, as Cerea's buildReactSrcdoc does, with React and
    /// Babel served by the app instead of a CDN. (Tailwind's CDN script is not bundled.)
    public static func react(_ code: String) -> String {
        let scripts = reactScripts.map { "<script src=\"vendor/\($0)\"></script>" }.joined(separator: "\n")
        return """
        <!doctype html><html><head><meta charset="utf-8">
        <style>html,body{margin:0;background:#fff;font:14px -apple-system,sans-serif}</style>
        \(scripts)
        </head><body><div id="artifact-root"></div><script>
        (function(){
          var source = \(scriptString(code));
          try {
            var prepared = source.replace(/^[ \\t]*import[^\\n]*$/gm, "").replace(/\\bexport\\s+default\\s+/, "window.__artifactDefault = ");
            var compiled = Babel.transform(prepared, {filename: "artifact.tsx", presets: [["react"], ["typescript", {isTSX: true, allExtensions: true}]]}).code;
            (0, eval)(\(scriptString(hookPrelude)) + "\\n" + compiled);
            ReactDOM.createRoot(document.getElementById("artifact-root")).render(React.createElement(window.__artifactDefault));
          } catch (e) {
            document.getElementById("artifact-root").textContent = "error: " + e.message;
          }
        })();
        </script></body></html>
        """
    }

    public static let sampleReactArtifact = """
    import React from "react";

    type Row = { name: string; value: number };
    const rows: Row[] = [{ name: "alpha", value: 3 }, { name: "beta", value: 5 }];

    export default function Trial() {
      const [count, setCount] = useState(0);
      return (
        <main style={{ padding: 16 }}>
          <h2 id="title">Cerea trial artifact</h2>
          <ul>{rows.map((r) => <li key={r.name}>{r.name}: {r.value}</li>)}</ul>
          <button id="add" onClick={() => setCount(count + 1)}>Add one</button>
          <p id="count">Clicked {count} times</p>
        </main>
      );
    }
    """

    public static let sampleToolName = "trial_add"

    /// A minimal MCP app: the handshake, one tool call, the answer on the page.
    public static let sampleMCPApp = """
    <!doctype html><html><head><meta charset="utf-8">
    <style>body{font:14px -apple-system,sans-serif;padding:16px;margin:0;background:#fff;color:#111}</style></head>
    <body><h3>Cerea trial MCP app</h3><p id="status">connecting</p><p id="result"></p><script>
    var next = 0, waiting = {};
    function send(m) { window.parent.postMessage(m, "*"); }
    function request(method, params) {
      var id = ++next;
      return new Promise(function (ok, fail) { waiting[id] = {ok: ok, fail: fail}; send({jsonrpc: "2.0", id: id, method: method, params: params}); });
    }
    window.addEventListener("message", function (e) {
      var m = e.data;
      if (!m || m.jsonrpc !== "2.0" || m.method || !waiting[m.id]) return;
      var w = waiting[m.id]; delete waiting[m.id];
      if (m.error) w.fail(new Error(m.error.message)); else w.ok(m.result);
    });
    request("ui/initialize", {protocolVersion: "2026-01-26", appInfo: {name: "trial", version: "1"}, appCapabilities: {}})
      .then(function () {
        document.getElementById("status").textContent = "connected";
        send({jsonrpc: "2.0", method: "ui/notifications/initialized", params: {}});
        return request("tools/call", {name: "trial_add", arguments: {a: 2, b: 3}});
      })
      .then(function (r) { document.getElementById("result").textContent = r.content[0].text; })
      .catch(function (e) { document.getElementById("result").textContent = "error: " + e.message; });
    </script></body></html>
    """
}
