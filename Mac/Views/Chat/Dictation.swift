import AVFoundation
import CereaCore
import SwiftUI

/// Speaking a message: recorded on this Mac, written down by the server. The microphone is asked
/// for when the user first presses the button, and the recording is deleted afterwards.
@MainActor
@Observable
final class Dictation {
    enum Phase: Equatable { case idle, asking, recording, writing }

    private(set) var phase = Phase.idle
    private(set) var seconds = 0
    /// The last levels, 0 to 1, for the wave.
    private(set) var levels: [Double] = []
    var problem: String?

    var busy: Bool { phase != .idle }

    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var ticking: Task<Void, Never>?
    @ObservationIgnored private var finish: (@MainActor (URL, String) async -> Void)?
    @ObservationIgnored private var writing: Task<Void, Never>?

    /// Longer than this is written down as it is.
    private static let limit = 15 * 60

    nonisolated init() {}

    func start(then finish: @escaping @MainActor (URL, String) async -> Void) {
        guard phase == .idle else { return }
        problem = nil
        self.finish = finish
        phase = .asking
        Task { @MainActor in
            let allowed = await AVCaptureDevice.requestAccess(for: .audio)
            guard phase == .asking else { return }
            guard allowed else {
                phase = .idle
                problem = L("Cerea may not use the microphone. Allow it in System Settings, under Privacy & Security.")
                return
            }
            record()
        }
    }

    private func record() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("dictation-\(UUID().uuidString).m4a")
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC), AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 32_000,
        ]
        let prepared = try? AVAudioRecorder(url: file, settings: settings)
        prepared?.isMeteringEnabled = true
        guard let made = prepared, made.record() else {
            phase = .idle
            problem = L("The recording could not be started. Check that a microphone is connected.")
            return
        }
        recorder = made
        seconds = 0
        levels = []
        phase = .recording
        ticking = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled, let self else { return }
                self.tick()
            }
        }
    }

    private func tick() {
        guard phase == .recording, let recorder else { return }
        recorder.updateMeters()
        let power = Double(recorder.averagePower(forChannel: 0))
        levels = (levels + [max(0, min(1, (power + 50) / 50))]).suffix(40)
        seconds = Int(recorder.currentTime)
        if seconds >= Self.limit { done() }
    }

    func done() {
        guard phase == .recording, let recorder else { return }
        ticking?.cancel()
        let file = recorder.url
        recorder.stop()
        self.recorder = nil
        phase = .writing
        writing = Task { @MainActor in
            if !Task.isCancelled { await finish?(file, "audio/mp4") }
            try? FileManager.default.removeItem(at: file)
            phase = .idle
        }
    }

    func cancel() {
        ticking?.cancel()
        writing?.cancel()
        if let recorder {
            recorder.stop()
            try? FileManager.default.removeItem(at: recorder.url)
        }
        recorder = nil
        finish = nil
        phase = .idle
    }
}

/// The message box's row while speaking.
struct DictationBar: View {
    let dictation: Dictation

    var body: some View {
        DictationRow(levels: dictation.levels, seconds: dictation.seconds, writing: dictation.phase == .writing,
                     cancel: { dictation.cancel() }, done: { dictation.done() })
            .onDisappear { if dictation.phase == .recording { dictation.cancel() } }
    }
}

struct DictationRow: View {
    let levels: [Double]
    let seconds: Int
    var writing = false
    /// The same row records for the Tools, in other words.
    var listening = L("Listening")
    var finish = L("Stop Dictation")
    var working = L("Writing down what you said…")
    let cancel: () -> Void
    let done: () -> Void

    private var time: String { String(format: "%d:%02d", seconds / 60, seconds % 60) }

    var body: some View {
        HStack(spacing: 8) {
            if writing {
                ProgressView().controlSize(.small)
                Text(verbatim: working).textFont(12).foregroundStyle(Color.inkMuted)
                Spacer(minLength: 8)
            } else {
                Circle().fill(Color.danger).frame(width: 8, height: 8).accessibilityHidden(true)
                Text(verbatim: listening).textFont(12).foregroundStyle(Color.inkMuted)
                Text(verbatim: time).textFont(12).monospacedDigit().foregroundStyle(Color.inkFaint)
                HStack(alignment: .center, spacing: 2) {
                    ForEach(Array(levels.enumerated()), id: \.offset) { _, level in
                        Capsule().fill(Color.inkFaint).frame(width: 2, height: 3 + 17 * level)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
                .frame(height: 22).clipped()
                .accessibilityHidden(true)
            }
            Button(L("Cancel"), action: cancel).buttonStyle(AppButtonStyle()).keyboardShortcut(.cancelAction)
            if !writing {
                Button(finish, action: done).buttonStyle(AppButtonStyle(kind: .primary))
            }
        }
        .frame(minHeight: 30)
    }
}
