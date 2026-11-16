import SwiftUI
import PDFKit
import KitCore

/// How chosen pages look in a `PageGrid`.
enum PageMarkStyle {
    /// Chosen pages get an accent outline and a tick.
    case select
    /// Chosen pages are dimmed with a red cross: they will be removed.
    case remove
}

/// Thumbnails of pages in a grid. Clicking a page toggles it in `selection`.
/// With `onMove`, pages can be dragged onto each other to reorder.
struct PageGrid: View {
    let document: PDFDocument
    let pages: [PageEdit]
    @Binding var selection: Set<PageEdit.ID>
    var style: PageMarkStyle = .select
    var onMove: ((PageEdit.ID, PageEdit.ID) -> Void)?
    @State private var dragging: PageEdit.ID?

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 14)], spacing: 16) {
                ForEach(Array(pages.enumerated()), id: \.element.id) { position, edit in
                    tile(edit, position: position)
                }
            }
            .padding(14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous).strokeBorder(Theme.stroke))
    }

    @ViewBuilder
    private func tile(_ edit: PageEdit, position: Int) -> some View {
        let chosen = selection.contains(edit.id)
        let base = PageTile(page: document.page(at: edit.sourceIndex), rotation: edit.rotation, chosen: chosen, style: style,
                            label: position == edit.sourceIndex || onMove == nil ? "\(position + 1)" : "\(position + 1) (was \(edit.sourceIndex + 1))")
            .opacity(dragging == edit.id ? 0.4 : 1)
            .onTapGesture {
                if chosen { selection.remove(edit.id) } else { selection.insert(edit.id) }
            }
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("Page \(position + 1)\(chosen ? ", chosen" : "")")
        if let onMove {
            base
                .onDrag {
                    dragging = edit.id
                    return NSItemProvider(object: edit.id.uuidString as NSString)
                }
                .onDrop(of: [.text], delegate: PageDropDelegate(target: edit.id, dragging: $dragging, onMove: onMove))
        } else {
            base
        }
    }
}

private struct PageTile: View {
    let page: PDFPage?
    let rotation: Int
    let chosen: Bool
    let style: PageMarkStyle
    let label: String
    @State private var image: NSImage?

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                Group {
                    if let image {
                        Image(nsImage: image).resizable().scaledToFit()
                            .shadow(color: .black.opacity(0.18), radius: 3, y: 1)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
                .rotationEffect(.degrees(Double(rotation)))
                .opacity(chosen && style == .remove ? 0.35 : 1)
                if chosen {
                    Image(systemName: style == .remove ? "xmark.circle.fill" : "checkmark.circle.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(.white, style == .remove ? Color.red : Color.accentColor)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: style == .remove ? .center : .topTrailing)
                }
            }
            .frame(width: 120, height: 140)
            .padding(6)
            .background(RoundedRectangle(cornerRadius: 8).fill(chosen ? Color.accentColor.opacity(0.12) : .clear))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(chosen && style == .select ? Color.accentColor : .clear, lineWidth: 2))
            Text(label).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .contentShape(Rectangle())
        .task(id: page.map(ObjectIdentifier.init)) {
            image = page?.thumbnail(of: NSSize(width: 240, height: 280), for: .cropBox)
        }
    }
}

private struct PageDropDelegate: DropDelegate {
    let target: PageEdit.ID
    @Binding var dragging: PageEdit.ID?
    let onMove: (PageEdit.ID, PageEdit.ID) -> Void

    func dropEntered(info: DropInfo) {
        guard let dragging, dragging != target else { return }
        withAnimation(.easeOut(duration: 0.15)) { onMove(dragging, target) }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        dragging = nil
        return true
    }
}

extension Array where Element == PageEdit {
    /// The pages in their original order, unrotated.
    static func original(count: Int) -> [PageEdit] { (0..<count).map { PageEdit(sourceIndex: $0) } }

    /// A copy with the page `id` moved to where `target` is.
    func moving(_ id: PageEdit.ID, to target: PageEdit.ID) -> [PageEdit] {
        guard let from = firstIndex(where: { $0.id == id }), let to = firstIndex(where: { $0.id == target }), from != to else { return self }
        var copy = self
        copy.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
        return copy
    }
}
