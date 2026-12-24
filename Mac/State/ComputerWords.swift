import CereaCore
import Foundation

/// The words and colours for this computer's state, shared by Settings and the menu.
enum ComputerWords {
    enum Tone { case good, busy, warn, bad, idle }

    static func status(_ run: ComputerState.Run) -> (words: String, tone: Tone) {
        switch run {
        case .off: (L("Stopped"), .idle)
        case .starting: (L("Starting…"), .busy)
        case .running(let online):
            online ? (L("Connected"), Tone.good) : (L("Waiting for your server"), Tone.warn)
        case .heldByAnother: (L("In use by another app"), .warn)
        case .failed: (L("Stopped after a problem"), .bad)
        }
    }

    /// The menu's line about this computer. Nil while there is nothing to say.
    static func menuLine(_ state: ComputerState) -> String? {
        let words: String
        switch state.phase {
        case .checking, .unavailable, .notAllowed: return nil
        case .notConnected: words = L("Not connected")
        case .signingIn: words = L("Waiting for your browser")
        case .connected(let run): words = status(run).words
        }
        return L("This Mac: \(words)")
    }

    /// Words from elsewhere, without the name of the program inside. The log keeps them as they are.
    static func plain(_ text: String) -> String {
        text.replacingOccurrences(of: "galopin", with: L("connection"), options: .caseInsensitive)
    }

    /// What went wrong, and what to do about it.
    static func problem(_ problem: ComputerState.Problem) -> (title: String, detail: String) {
        switch problem {
        case .offline:
            (L("Your server can't be reached."), L("Check your internet connection, then try again."))
        case .signInAgain:
            (L("Sign in again to make this change."),
             L("For your security, this needs a sign-in from the last 7 days. Sign out under General, sign in, then try again."))
        case .pairingFailed(let why):
            (L("This Mac couldn't be connected."), words(why, or: L("Try again.")))
        case .takeOverFailed(let why):
            (L("The existing connection couldn't be used."), words(why, or: L("Quit the other app, then try again.")))
        case .folder(let why):
            (L("The folder couldn't be changed."), words(why, or: L("Try again.")))
        case .connector(let why):
            (L("Couldn't change the connector."), words(why, or: L("Try again.")))
        case .other:
            (L("Something went wrong."), L("Try again."))
        }
    }

    private static func words(_ text: String, or other: String) -> String {
        text.isEmpty ? other : plain(text)
    }
}
