#if os(macOS) || os(Linux)
import Foundation

/// What the screens read on demand inside the open chat.
extension ChatEngine {
    /// The whole input and output of a call the server had cut. Nil when it cannot be read.
    public func wholeTool(message: String, tool: String) async -> (arguments: String?, result: String?)? {
        guard let account, let id = account.openID,
              let updates = try? await account.client.toolUpdates(conversation: id, message: message) else { return nil }
        let mine = updates.compactMap { update in update.tool.flatMap { $0.uuid == tool ? $0 : nil } }
        guard !mine.isEmpty else { return nil }
        let call = mine.compactMap { $0.call ?? $0.result?.call }.first { $0.parameters?.isEmpty == false }
        let result = mine.compactMap(\.result).last
        let text = result?.message ?? result?.outputs.flatMap(TranscriptBuilder.text) ?? mine.compactMap(\.message).last
        return (call?.parameters.map { TranscriptBuilder.pretty(.object($0)) }, text)
    }
}
#endif
