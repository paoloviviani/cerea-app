import SwiftUI
#if canImport(UIKit)
import UIKit
typealias PlatformImage = UIImage
#else
import AppKit
typealias PlatformImage = NSImage
#endif

// What differs between iOS and macOS, so the views need no `#if` of their own.

/// Printed in debug builds only. Pass addresses and errors through `loggable`.
func debugLog(_ text: @autoclosure () -> String) {
    #if DEBUG
    print(text())
    #endif
}

@MainActor
func openOutside(_ url: URL) {
    #if os(macOS)
    NSWorkspace.shared.open(url)
    #else
    UIApplication.shared.open(url)
    #endif
}

@MainActor
func copyText(_ text: String) {
    #if os(macOS)
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
    #else
    UIPasteboard.general.string = text
    #endif
}

extension Image {
    init(platformImage: PlatformImage) {
        #if os(macOS)
        self.init(nsImage: platformImage)
        #else
        self.init(uiImage: platformImage)
        #endif
    }
}

extension ToolbarItemPlacement {
    static var barTrailing: ToolbarItemPlacement {
        #if os(macOS)
        .primaryAction
        #else
        .topBarTrailing
        #endif
    }
    /// The button that closes a sheet without keeping anything.
    static var sheetCancel: ToolbarItemPlacement {
        #if os(macOS)
        .cancellationAction
        #else
        .topBarTrailing
        #endif
    }
    static var sheetDone: ToolbarItemPlacement {
        #if os(macOS)
        .confirmationAction
        #else
        .topBarTrailing
        #endif
    }
}

extension View {
    func inlineTitle() -> some View {
        #if os(macOS)
        self
        #else
        navigationBarTitleDisplayMode(.inline)
        #endif
    }

    func hiddenNavigationBar() -> some View {
        #if os(macOS)
        self
        #else
        toolbar(.hidden, for: .navigationBar)
        #endif
    }

    func dismissesKeyboardOnScroll() -> some View {
        #if os(macOS)
        self
        #else
        scrollDismissesKeyboard(.interactively)
        #endif
    }

    func addressEntry() -> some View {
        #if os(macOS)
        autocorrectionDisabled()
        #else
        textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
        #endif
    }

    func compactSections() -> some View {
        #if os(macOS)
        self
        #else
        listSectionSpacing(.compact)
        #endif
    }

    /// A menu whose label draws itself: macOS would otherwise make it a pop-up button.
    func plainMenu() -> some View {
        #if os(macOS)
        menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        #else
        self
        #endif
    }

    /// A macOS sheet takes the size of its content, and a web view has none.
    func sheetSize(width: CGFloat, height: CGFloat) -> some View {
        #if os(macOS)
        frame(minWidth: width, idealWidth: width, minHeight: height, idealHeight: height)
        #else
        self
        #endif
    }
}
