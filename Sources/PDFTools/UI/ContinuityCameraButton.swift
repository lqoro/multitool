import SwiftUI
import AppKit

/// A button that opens the system "Import from iPhone or iPad" menu (Continuity Camera).
/// Scanned documents arrive as PDF data; photos as images.
struct ContinuityCameraButton: NSViewRepresentable {
    let title: String
    let onPDF: (Data) -> Void
    let onImage: (CGImage) -> Void

    func makeNSView(context: Context) -> RequestorButton {
        let button = RequestorButton(title: title, target: nil, action: nil)
        button.bezelStyle = .push
        button.image = NSImage(systemSymbolName: "iphone", accessibilityDescription: nil)
        button.imagePosition = .imageLeading
        button.target = button
        button.action = #selector(RequestorButton.showMenu)
        return button
    }

    func updateNSView(_ button: RequestorButton, context: Context) {
        button.title = title
        button.onPDF = onPDF
        button.onImage = onImage
    }

    final class RequestorButton: NSButton, NSServicesMenuRequestor {
        var onPDF: ((Data) -> Void)?
        var onImage: ((CGImage) -> Void)?
        private static let accepted: [NSPasteboard.PasteboardType] = [.pdf, .tiff, .png, NSPasteboard.PasteboardType("public.jpeg"), NSPasteboard.PasteboardType("public.heic")]

        override var acceptsFirstResponder: Bool { true }

        @objc func showMenu() {
            window?.makeFirstResponder(self)
            let menu = NSMenu()
            let item = NSMenuItem(title: "Import from iPhone or iPad", action: nil, keyEquivalent: "")
            item.identifier = NSMenuItem.importFromDeviceIdentifier
            menu.addItem(item)
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: bounds.height + 4), in: self)
        }

        override func validRequestor(forSendType sendType: NSPasteboard.PasteboardType?, returnType: NSPasteboard.PasteboardType?) -> Any? {
            if sendType == nil, let returnType, Self.accepted.contains(returnType) { return self }
            return super.validRequestor(forSendType: sendType, returnType: returnType)
        }

        func readSelection(from pasteboard: NSPasteboard) -> Bool {
            if let data = pasteboard.data(forType: .pdf) {
                onPDF?(data)
                return true
            }
            if let image = NSImage(pasteboard: pasteboard), let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                onImage?(cgImage)
                return true
            }
            return false
        }

        func writeSelection(to pasteboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool { false }
    }
}
