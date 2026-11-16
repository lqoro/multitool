import CoreGraphics
import Testing
@testable import ImageTools

@Test func fitMappingRoundTrips() {
    let mapping = FitMapping(imageSize: CGSize(width: 200, height: 100), in: CGSize(width: 400, height: 400))
    #expect(mapping.frame == CGRect(x: 0, y: 100, width: 400, height: 200))
    #expect(mapping.scale == 2)
    #expect(mapping.toImage(CGPoint(x: 200, y: 200)) == CGPoint(x: 100, y: 50))
    #expect(mapping.toView(CGPoint(x: 100, y: 50)) == CGPoint(x: 200, y: 200))
    #expect(mapping.toUnit(CGPoint(x: 400, y: 300)) == CGPoint(x: 1, y: 1))
    #expect(mapping.unitToView(CGRect(x: 0, y: 0, width: 0.5, height: 0.5)) == CGRect(x: 0, y: 100, width: 200, height: 100))
}

@Test func regionHandles() {
    let rect = CGRect(x: 10, y: 10, width: 100, height: 50)
    #expect(RegionGeometry.handle(at: CGPoint(x: 10, y: 10), in: rect, tolerance: 4) == .topLeft)
    #expect(RegionGeometry.handle(at: CGPoint(x: 110, y: 60), in: rect, tolerance: 4) == .bottomRight)
    #expect(RegionGeometry.handle(at: CGPoint(x: 60, y: 11), in: rect, tolerance: 4) == .top)
    #expect(RegionGeometry.handle(at: CGPoint(x: 60, y: 35), in: rect, tolerance: 4) == .move)
    #expect(RegionGeometry.handle(at: CGPoint(x: 200, y: 35), in: rect, tolerance: 4) == nil)
}

@Test func regionEditsStayInBounds() {
    let bounds = CGRect(x: 0, y: 0, width: 1, height: 1)
    let rect = CGRect(x: 0.5, y: 0.5, width: 0.2, height: 0.2)
    let moved = RegionGeometry.applying(.move, translation: CGSize(width: 0.5, height: -0.7), to: rect, bounds: bounds, minSize: 0.01)
    #expect(abs(moved.minX - 0.8) < 1e-9 && moved.minY == 0 && abs(moved.width - 0.2) < 1e-9)
    let grown = RegionGeometry.applying(.right, translation: CGSize(width: 0.1, height: 0), to: rect, bounds: bounds, minSize: 0.01)
    #expect(abs(grown.width - 0.3) < 1e-9 && grown.minX == 0.5)
    let collapsed = RegionGeometry.applying(.left, translation: CGSize(width: 0.5, height: 0), to: rect, bounds: bounds, minSize: 0.01)
    #expect(abs(collapsed.width - 0.01) < 1e-9)
    #expect(RegionGeometry.rect(from: CGPoint(x: 5, y: 9), to: CGPoint(x: 1, y: 2)) == CGRect(x: 1, y: 2, width: 4, height: 7))
}

@Test func shiftSnapsTo45Degrees() {
    let start = CGPoint.zero
    let flat = RegionGeometry.snapped(from: start, to: CGPoint(x: 100, y: 8))
    #expect(abs(flat.y) < 1e-6)
    let diagonal = RegionGeometry.snapped(from: start, to: CGPoint(x: 100, y: 90))
    #expect(abs(diagonal.x - diagonal.y) < 1e-6)
}

private func mark(_ shape: Annotation.Shape) -> Annotation { Annotation(shape: shape, style: AnnotationStyle()) }

@Test func annotationHitTestingAndMoving() {
    let line = mark(.line(CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0)))
    #expect(line.hitTest(CGPoint(x: 50, y: 4), tolerance: 2))
    #expect(!line.hitTest(CGPoint(x: 50, y: 30), tolerance: 2))
    let moved = line.offset(by: CGSize(width: 10, height: 20))
    #expect(moved.shape == .line(CGPoint(x: 10, y: 20), CGPoint(x: 110, y: 20)))
    #expect(moved.id == line.id)

    let box = mark(.rectangle(CGRect(x: 10, y: 10, width: 50, height: 50)))
    let document = AnnotationDocument(annotations: [box, line])
    #expect(document.hit(CGPoint(x: 30, y: 30), tolerance: 2) == box.id)
    #expect(document.hit(CGPoint(x: 90, y: 1), tolerance: 2) == line.id)
    #expect(document.hit(CGPoint(x: 300, y: 300), tolerance: 2) == nil)
}

@Test func stepNumbersCountUp() {
    var document = AnnotationDocument()
    #expect(document.nextStepNumber == 1)
    document.annotations = [mark(.step(.zero, 1)), mark(.step(.zero, 4)), mark(.pen([.zero]))]
    #expect(document.nextStepNumber == 5)
}

@Test func undoStackRestoresInOrder() {
    var stack = UndoStack()
    #expect(!stack.canUndo)
    stack.push(AnnotationDocument())
    stack.push(AnnotationDocument(annotations: [mark(.pen([.zero]))]))
    #expect(stack.pop()?.annotations.count == 1)
    #expect(stack.pop()?.annotations.isEmpty == true)
    #expect(stack.pop() == nil)
    for _ in 0..<(UndoStack.limit + 5) { stack.push(AnnotationDocument()) }
    #expect(stack.snapshots.count == UndoStack.limit)
}

@Test func renderDrawsMarksBlursAndCrops() throws {
    let base = TestImages.make(width: 200, height: 100, color: .white, marker: RGBA(r: 0, g: 0, b: 1))
    var style = AnnotationStyle()
    style.shadow = false
    style.color = RGBA(r: 1, g: 0, b: 0)
    style.width = 6
    let box = Annotation(shape: .rectangle(CGRect(x: 120, y: 20, width: 60, height: 60)), style: style)
    let blackout = Annotation(shape: .blur(CGRect(x: 0, y: 0, width: 50, height: 50), .blackBox), style: style)
    var document = AnnotationDocument(annotations: [box, blackout])

    let full = try AnnotationRenderer.render(base: base, document: document)
    #expect(full.width == 200 && full.height == 100)
    let edge = TestImages.pixel(full, x: 120, y: 50) // left side of the box, y counted from the top
    #expect(edge.r > 200 && edge.g < 60)
    #expect(TestImages.pixel(full, x: 150, y: 50).g == 255) // inside the outline stays white
    #expect(TestImages.pixel(full, x: 25, y: 25).b == 0) // blacked out
    #expect(TestImages.pixel(full, x: 75, y: 25).b == 255) // rest of the blue marker untouched

    document.crop = CGRect(x: 100, y: 0, width: 100, height: 100)
    let cropped = try AnnotationRenderer.render(base: base, document: document)
    #expect(cropped.width == 100 && cropped.height == 100)
    #expect(TestImages.pixel(cropped, x: 20, y: 50).r > 200 && TestImages.pixel(cropped, x: 20, y: 50).g < 60)
}

@Test func textIsDrawnUpright() throws {
    // A wide "T": its crossbar (top) must be near the top of the text box, not the bottom.
    var style = AnnotationStyle()
    style.shadow = false
    style.color = .black
    style.fontSize = 60
    let text = Annotation(shape: .text(CGPoint(x: 10, y: 10), "T"), style: style)
    let image = try AnnotationRenderer.render(base: TestImages.make(width: 120, height: 120), document: AnnotationDocument(annotations: [text]))
    let size = AnnotationRenderer.textSize("T", fontSize: 60)
    let rows = (10..<(10 + Int(size.height))).map { y in
        (y, (10..<(10 + Int(size.width))).filter { TestImages.pixel(image, x: $0, y: y).r < 100 }.count)
    }.filter { $0.1 > 0 }
    let first = try #require(rows.first).0, last = try #require(rows.last).0
    let widest = rows.max { $0.1 < $1.1 }!.0
    #expect(widest - first < last - widest)
}

@Test func redactionCoversUnitRegions() throws {
    let image = TestImages.make(width: 100, height: 100, color: .white)
    let result = try Redaction.apply(image, regions: [CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)], style: .blackBox, strength: 1)
    #expect(TestImages.pixel(result, x: 75, y: 75).r == 0)
    #expect(TestImages.pixel(result, x: 25, y: 25).r == 255)
}
