import CereaCore
import SwiftUI

/// Pieces of the forms on the Resources pages: a labelled field, a longer text, what the server
/// refused, and Save with Discard.

struct ResourceFormField<Content: View>: View {
    let title: String
    var help: String? = nil
    /// Said under the field when the server refused it.
    var problem: String? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: title).textFont(13, .medium).foregroundStyle(Color.ink)
            content()
            if let problem {
                Label(problem, systemImage: "exclamationmark.circle").textFont(12).foregroundStyle(Color.danger)
            }
            if let help {
                Text(verbatim: help).textFont(12).foregroundStyle(Color.inkMuted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A text of several lines.
struct ResourceTextArea: View {
    let label: String
    @Binding var text: String
    var height: CGFloat = 160
    var monospaced = false

    var body: some View {
        TextEditor(text: $text)
            .textFont(monospaced ? 12 : 13, design: monospaced ? .monospaced : .default)
            .scrollContentBackground(.hidden)
            .padding(6)
            .frame(height: height)
            .background(Color.surface, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous).strokeBorder(Color.line))
            .accessibilityLabel(label)
    }
}

/// Save and Discard under a form, with what went wrong.
struct ResourceFormBar: View {
    var save: String = L("Save")
    let canSave: Bool
    let canDiscard: Bool
    let saving: Bool
    var problem: ResourceFormProblem? = nil
    let onSave: () -> Void
    var discard: String = L("Discard")
    let onDiscard: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let problem {
                Label(LiveMapping.words(problem.problem), systemImage: "exclamationmark.circle")
                    .textFont(12).foregroundStyle(Color.danger).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Button(save, action: onSave)
                    .buttonStyle(AppButtonStyle(kind: .primary)).keyboardShortcut("s", modifiers: .command)
                    .disabled(!canSave || saving)
                Button(discard, action: onDiscard).buttonStyle(AppButtonStyle()).disabled(!canDiscard || saving)
                if saving { ProgressView().controlSize(.small) }
                Spacer(minLength: 0)
            }
        }
    }
}

/// What a list row or a detail says went wrong.
struct ResourceProblemLine: View {
    let problem: LiveProblem?
    var what: String = ""

    var body: some View {
        if let problem {
            Label((what.isEmpty ? "" : what + " ") + LiveMapping.words(problem), systemImage: "exclamationmark.circle")
                .textFont(12).foregroundStyle(Color.danger).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// "‹ All models" above a detail.
struct ResourceBackButton: View {
    let title: String
    /// Going back drops something the user wrote: ask first.
    var asks = false
    let back: () -> Void
    @State private var asking = false

    var body: some View {
        Button(action: { if asks { asking = true } else { back() } }) {
            Label(title, systemImage: "chevron.left").textFont(13)
        }
        .buttonStyle(.link)
        .confirmationDialog(L("Discard your changes?"), isPresented: $asking) {
            Button(L("Discard"), role: .destructive, action: back)
            Button(L("Keep Editing"), role: .cancel) {}
        }
    }
}
