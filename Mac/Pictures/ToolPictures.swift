#if DEBUG
import CereaCore
import SwiftUI

/// The Tools and the schedules: pictures 190 to 209.
extension PictureRunner {
    private static func tool(_ page: ToolPage, unavailable: Bool = false, empty: Bool = false,
                             _ then: @escaping @MainActor (MacStore, PageContext) -> Void = { _, _ in }) -> (MacStore) -> Void {
        { store in
            guard let context = SampleTools.context(unavailable: unavailable, empty: empty) else { return }
            store.pages = context
            store.page = .tools(page)
            then(store, context)
        }
    }

    @MainActor private static func runner(_ store: MacStore, _ context: PageContext, _ tool: ToolRunKind) -> ToolRunModel {
        store.resourceView.model(context, "tool." + tool.rawValue) { ToolRunModel($0, tool: tool) }
    }

    static let toolShots: [Shot] = [
        Shot(name: "190-extraction", prepare: tool(.extraction)),
        Shot(name: "191-extraction-result", prepare: tool(.extraction) { store, context in
            runner(store, context, .extraction).fill(
                source: .init(name: "River sediments, field report 2026.pdf", size: 2_483_000, runID: "r1"),
                result: SampleTools.document())
        }),
        Shot(name: "192-extraction-uploading", both: false, prepare: tool(.extraction) { store, context in
            runner(store, context, .extraction).fill(source: .init(name: "report.pdf", size: 2_483_000),
                                                     stage: .uploading(0.45))
        }),
        Shot(name: "192-extraction-failed", both: false, prepare: tool(.extraction, empty: true) { store, context in
            runner(store, context, .extraction).fill(source: .init(name: "report.pdf", size: 2_483_000),
                                                     problem: .tooManyRuns)
        }),
        Shot(name: "193-transcription", prepare: tool(.transcription)),
        Shot(name: "194-transcript", prepare: tool(.transcription) { store, context in
            runner(store, context, .transcription).fill(
                source: .init(name: "Weekly meeting.m4a", size: 6_400_000, runID: "t1"), result: SampleTools.transcript())
        }),
        Shot(name: "195-speech", prepare: tool(.speech) { store, context in
            let model = store.resourceView.model(context, "tool.speech") { SpeechModel($0) }
            model.text = "Welcome to the river sediments project."
            model.fill(audio: SpeechModel.Audio(data: SampleTools.sound, name: "speech.wav", model: "example/speak",
                                                voice: "anna", speed: 1))
        }),
        Shot(name: "196-tools-not-set-up", both: false, prepare: tool(.extraction, unavailable: true)),
    ]
}
#endif
