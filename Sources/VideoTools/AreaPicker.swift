import SwiftUI
import AppKit

/// Full-screen overlay on one display where the user drags out the area to record.
@MainActor
enum AreaPicker {
    private static var window: AreaPickerWindow?

    /// Returns the area in points, top-left origin, relative to the display; nil if cancelled.
    static func pick(displayID: CGDirectDisplayID) async -> CGRect? {
        let screen = NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == displayID
        } ?? NSScreen.main
        guard let screen else { return nil }
        window?.close()
        return await withCheckedContinuation { continuation in
            let picker = AreaPickerWindow(screen: screen) { rect in
                window?.orderOut(nil)
                window = nil
                continuation.resume(returning: rect)
            }
            window = picker
            NSApp.activate()
            picker.makeKeyAndOrderFront(nil)
        }
    }
}

private final class AreaPickerWindow: NSWindow {
    private var onFinish: ((CGRect?) -> Void)?

    init(screen: NSScreen, onFinish: @escaping (CGRect?) -> Void) {
        self.onFinish = onFinish
        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        level = .screenSaver
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        setFrame(screen.frame, display: true)
        contentView = NSHostingView(rootView: AreaPickerOverlay { [weak self] rect in self?.complete(rect) })
    }

    override var canBecomeKey: Bool { true }

    override func cancelOperation(_ sender: Any?) { complete(nil) }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { complete(nil) } else { super.keyDown(with: event) }
    }

    private func complete(_ rect: CGRect?) {
        let finish = onFinish
        onFinish = nil
        finish?(rect)
    }
}

private struct AreaPickerOverlay: View {
    let onFinish: (CGRect?) -> Void
    @State private var start: CGPoint?
    @State private var current: CGPoint?

    private var selection: CGRect? {
        guard let start, let current else { return nil }
        return CGRect(x: min(start.x, current.x), y: min(start.y, current.y),
                      width: abs(current.x - start.x), height: abs(current.y - start.y))
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Path { path in
                    path.addRect(CGRect(origin: .zero, size: geo.size))
                    if let selection { path.addRect(selection) }
                }
                .fill(Color.black.opacity(0.35), style: FillStyle(eoFill: true))
                if let selection {
                    Rectangle().strokeBorder(Color.white, lineWidth: 1.5)
                        .frame(width: selection.width, height: selection.height)
                        .offset(x: selection.minX, y: selection.minY)
                    Text("\(Int(selection.width)) × \(Int(selection.height))")
                        .font(.caption.monospacedDigit()).padding(4)
                        .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 4))
                        .foregroundStyle(.white)
                        .offset(x: selection.minX, y: max(selection.minY - 24, 0))
                } else {
                    Text("Drag to choose the area to record. Press Esc to cancel.")
                        .font(.title3.weight(.medium)).padding(12)
                        .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 10))
                        .foregroundStyle(.white)
                        .frame(width: geo.size.width, height: geo.size.height)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 2)
                .onChanged { value in
                    if start == nil { start = value.startLocation }
                    current = value.location
                }
                .onEnded { _ in
                    if let selection, selection.width >= 16, selection.height >= 16 {
                        onFinish(selection.integral)
                    } else {
                        start = nil
                        current = nil
                    }
                })
        }
        .ignoresSafeArea()
    }
}
