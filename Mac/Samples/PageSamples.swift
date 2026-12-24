#if DEBUG
import CereaCore
import Foundation

/// What the pages show in pictures. Set by a picture before the page appears.
@MainActor
enum PageSamples {
    static var chats: ((ChatsModel) -> Void)? = nil

    static func context() -> PageContext? { PageContext.sample() }

    static func rows(_ json: String) -> [ConversationSummary] {
        (try? JSONDecoder().decode([ConversationSummary].self, from: Data(json.utf8))) ?? []
    }

    private static func date(_ hours: Double) -> String {
        ISO8601DateFormatter().string(from: Date().addingTimeInterval(-hours * 3600))
    }

    static func chatRows(found: Bool = false, archived: Bool = false) -> [ConversationSummary] {
        let snippet = found
            ? #","snippet":{"text":"…we agreed to retry the upload three times before giving up","spans":[{"start":18,"end":23}],"from":"assistant","messageId":"m-a1"}"#
            : ""
        let gone = archived ? #","archivedAt":"\#(date(200))""# : ""
        let titles = ["Explain our retry policy", "Quota policy recommendation",
                      "A very long chat title that goes on and on about the retry policy, the backoff schedule, the queue depth and everything else we discussed on Tuesday",
                      "ترجمة إعلان الإطلاق", "Release notes outline", "Weekly status email"]
        let items = titles.enumerated().map { index, title in
            let project = index == 0 ? #","projectId":"p-infra""# : index == 4 ? #","projectId":"p-launch""# : ""
            let unread = index == 5 ? #","unread":true"# : ""
            let model = index == 3 ? "removed-model" : "oss"
            return #"{"id":"c\#(index)","title":"\#(title)","model":"\#(model)","lastActivityAt":"\#(date(Double(index * index * 9 + 1)))"\#(project)\#(unread)\#(gone)\#(snippet)}"#
        }
        return rows("[" + items.joined(separator: ",") + "]")
    }
}
#endif
