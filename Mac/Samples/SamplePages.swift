#if DEBUG
import CereaCore
import Foundation

/// A server's answers for the pictures of the Resources pages and of the account's settings.
enum SamplePages {
    static let features = ["webSearch": true, "toolApprovalAuto": true, "knowledge": true, "memory": true,
                           "usage": true, "agents": true, "localConnectors": true, "artifactSharing": true]

    @MainActor static func context(empty: Bool = false) -> PageContext? {
        PageContext.sample(features: features) { method, path, query in
            guard method == "GET" else { return (204, "") }
            return answer(path, query: query, empty: empty)
        }
    }

    static func answer(_ path: String, query: [String: String], empty: Bool) -> (status: Int, body: String) {
        if empty, let none = emptied[path] { return (200, none) }
        if let body = models[path] { return (200, body) }
        return (404, #"{"code":"not_found","detail":""}"#)
    }

    private static let emptied = ["custom-models": #"{"items":[]}"#]

    private static let models: [String: String] = [
        "models": #"""
        {"items":[
        {"id":"example/swift-large","name":"Swift Large","description":"The general model: long documents, tools and pictures.","abilities":{"images":true,"tools":true,"reasoning":true},"contextLength":262144},
        {"id":"example/swift-mini","name":"Swift Mini","description":"Quick answers for short questions.","abilities":{"images":false,"tools":true,"reasoning":false},"contextLength":65536},
        {"id":"example/careful","name":"Careful Reasoner with a rather long name that has to be cut somewhere","description":"Thinks before it answers. Slower, and better with proofs, plans and code that has to be right the first time, even when the request is long.","abilities":{"images":false,"tools":false,"reasoning":true},"contextLength":131072}
        ]}
        """#,
        "custom-models": #"""
        {"items":[
        {"id":"custom:menu","name":"Menu helper","description":"Plans the week's lunches","baseModelId":"example/swift-large","systemPrompt":"You are a menu planner. Always answer with a table."},
        {"id":"custom:old","name":"Old translator","baseModelId":"example/retired","systemPrompt":"Translate into plain Italian."}
        ]}
        """#,
        "settings": #"""
        {"defaultModelId":"example/swift-large","toolOverrides":{"example/careful":true},"instructions":"Answer in British English.","adminInstructions":"Do not include personal data in examples.","language":"en","languages":["en","it","fr"],"webSearchEnabled":true,"toolApprovalPolicy":"manual","memoryEnabled":true,"showRedactionValues":false,"locationMode":"place","locationPlace":"Torino, Italy","notifications":{"permission":true,"agentTurn":true,"scheduleRun":true,"backgroundTask":true,"chatTurn":false}}
        """#,
        "document-readers": #"{"items":[{"id":"example/ocr","isDefault":true},{"id":"example/layout-reader"}]}"#,
    ]
}
#endif
