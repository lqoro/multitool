import SwiftUI

/// Borderless windows that cover every display above everything else (menu bar and Dock included).
@MainActor
final class ScreenCover {
    private var windows: [NSWindow] = []

    var isShown: Bool { !windows.isEmpty }

    /// Covers each screen with `content`. Replaces any covers already up.
    func show<Content: View>(@ViewBuilder content: @escaping (NSScreen) -> Content) {
        hide()
        for screen in NSScreen.screens {
            let window = CoverWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.level = .screenSaver
            window.backgroundColor = .black
            window.isReleasedWhenClosed = false
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            window.contentView = NSHostingView(rootView: content(screen).frame(maxWidth: .infinity, maxHeight: .infinity))
            window.setFrame(screen.frame, display: true)
            window.orderFrontRegardless()
            windows.append(window)
        }
        windows.first?.makeKey()
        NSApp.activate(ignoringOtherApps: true)
    }

    func hide() {
        windows.forEach { $0.orderOut(nil) }
        windows = []
    }
}

private final class CoverWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}
