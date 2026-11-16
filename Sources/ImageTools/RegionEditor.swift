import AppKit
import KitCore
import SwiftUI

/// Shows an image and lets the user draw, move, resize and delete rectangles on it.
/// Rectangles are in 0...1 units of the image, origin top-left.
struct RegionEditor: View {
    let image: CGImage
    @Binding var regions: [CGRect]
    @Binding var selection: Int?

    private struct Drag {
        var index: Int?
        var handle: RegionHandle
        var original: CGRect
        var startUnit: CGPoint
    }

    @State private var drag: Drag?
    @State private var draft: CGRect?
    @FocusState private var focused: Bool

    private static let unitBounds = CGRect(x: 0, y: 0, width: 1, height: 1)

    var body: some View {
        GeometryReader { geometry in
            let mapping = FitMapping(imageSize: CGSize(width: image.width, height: image.height), in: geometry.size)
            ZStack(alignment: .topLeading) {
                Image(decorative: image, scale: 1).resizable()
                    .frame(width: mapping.frame.width, height: mapping.frame.height)
                    .offset(x: mapping.frame.minX, y: mapping.frame.minY)
                ForEach(Array(shownRegions.enumerated()), id: \.offset) { index, rect in
                    outline(mapping.unitToView(rect), selected: index == (drag?.index ?? selection))
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
            .contentShape(Rectangle())
            .gesture(dragGesture(mapping))
        }
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(keys: [.delete, .deleteForward]) { _ in
            guard let index = selection, regions.indices.contains(index) else { return .ignored }
            regions.remove(at: index)
            selection = nil
            return .handled
        }
    }

    /// Committed regions with the one being dragged swapped for its draft.
    private var shownRegions: [CGRect] {
        guard let draft else { return regions }
        guard let index = drag?.index, regions.indices.contains(index) else { return regions + [draft] }
        var copy = regions
        copy[index] = draft
        return copy
    }

    private func outline(_ rect: CGRect, selected: Bool) -> some View {
        ZStack(alignment: .topLeading) {
            Rectangle().fill(Color.accentColor.opacity(selected ? 0.12 : 0.05))
            Rectangle().strokeBorder(selected ? Color.accentColor : .white, style: StrokeStyle(lineWidth: selected ? 2 : 1.5, dash: selected ? [] : [5, 3]))
                .shadow(color: .black.opacity(0.5), radius: 1)
            if selected {
                ForEach(0..<4) { corner in
                    Rectangle().fill(Color.white).frame(width: 8, height: 8)
                        .overlay(Rectangle().stroke(Color.accentColor))
                        .offset(x: (corner % 2 == 0 ? 0 : rect.width) - 4, y: (corner < 2 ? 0 : rect.height) - 4)
                }
            }
        }
        .frame(width: max(rect.width, 1), height: max(rect.height, 1))
        .offset(x: rect.minX, y: rect.minY)
        .allowsHitTesting(false)
    }

    private func dragGesture(_ mapping: FitMapping) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                focused = true
                let unit = mapping.toUnit(value.location)
                if drag == nil { drag = begin(at: value.startLocation, mapping: mapping) }
                guard let current = drag else { return }
                if current.index == nil {
                    let start = clamp(current.startUnit)
                    draft = RegionGeometry.rect(from: start, to: clamp(unit))
                } else {
                    let translation = CGSize(width: unit.x - current.startUnit.x, height: unit.y - current.startUnit.y)
                    draft = RegionGeometry.applying(current.handle, translation: translation, to: current.original, bounds: Self.unitBounds, minSize: 0.01)
                }
            }
            .onEnded { _ in
                defer { drag = nil; draft = nil }
                guard let current = drag, let draft else { return }
                if let index = current.index, regions.indices.contains(index) {
                    regions[index] = draft
                    selection = index
                } else if draft.width * mapping.frame.width > 4 && draft.height * mapping.frame.height > 4 {
                    regions.append(draft)
                    selection = regions.count - 1
                } else {
                    selection = nil
                }
            }
    }

    /// Picks what the drag grabs: an edge or the body of a region (selected one first), else a new region.
    private func begin(at location: CGPoint, mapping: FitMapping) -> Drag {
        let startUnit = mapping.toUnit(location)
        let order = (selection.map { [$0] } ?? []) + regions.indices.reversed().filter { $0 != selection }
        for index in order where regions.indices.contains(index) {
            if let handle = RegionGeometry.handle(at: location, in: mapping.unitToView(regions[index]), tolerance: 6) {
                selection = index
                return Drag(index: index, handle: handle, original: regions[index], startUnit: startUnit)
            }
        }
        return Drag(index: nil, handle: .bottomRight, original: .zero, startUnit: startUnit)
    }

    private func clamp(_ point: CGPoint) -> CGPoint {
        CGPoint(x: min(max(point.x, 0), 1), y: min(max(point.y, 0), 1))
    }
}
