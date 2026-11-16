import Testing
import PDFKit
@testable import PDFTools

@Suite struct GeometryTests {
    @Test(arguments: [0, 1, 2, 3])
    func normalizedRoundTrip(_ turns: Int) {
        let box = CGRect(x: 10, y: 20, width: 600, height: 800)
        let rect = CGRect(x: 100, y: 200, width: 50, height: 80)
        let normalized = PageGeometry.normalized(rect, box: box, quarterTurns: turns)
        let back = PageGeometry.pageRect(normalized, box: box, quarterTurns: turns)
        #expect(abs(back.minX - rect.minX) < 0.001 && abs(back.minY - rect.minY) < 0.001)
        #expect(abs(back.width - rect.width) < 0.001 && abs(back.height - rect.height) < 0.001)
    }

    @Test func topLeftOriginOnUnrotatedPage() {
        let box = CGRect(x: 0, y: 0, width: 100, height: 200)
        // A rect at the top of the page (high y in PDF space) has a small display-space y.
        let normalized = PageGeometry.normalized(CGRect(x: 0, y: 180, width: 100, height: 20), box: box, quarterTurns: 0)
        #expect(normalized == CGRect(x: 0, y: 0, width: 1, height: 0.1))
    }

    @Test func fittedKeepsAspect() {
        #expect(CanvasMath.fitted(CGSize(width: 612, height: 792), in: CGSize(width: 612, height: 396)) == CGSize(width: 306, height: 396))
        #expect(CanvasMath.fitted(.zero, in: CGSize(width: 10, height: 10)) == .zero)
    }

    @Test func moveStopsAtEdges() {
        let rect = CGRect(x: 0.5, y: 0.5, width: 0.4, height: 0.4)
        #expect(CanvasMath.moved(rect, dx: 0.5, dy: -0.9) == CGRect(x: 0.6, y: 0, width: 0.4, height: 0.4))
    }

    @Test func resizeFromEachCorner() {
        let rect = CGRect(x: 0.2, y: 0.2, width: 0.4, height: 0.4)
        let grown = CanvasMath.resized(rect, corner: .bottomTrailing, dx: 0.1, dy: 0.2)
        #expect(abs(grown.width - 0.5) < 1e-9 && abs(grown.height - 0.6) < 1e-9 && grown.minX == 0.2)
        let fromTop = CanvasMath.resized(rect, corner: .topLeading, dx: -0.1, dy: 0.1)
        #expect(abs(fromTop.minX - 0.1) < 1e-9 && abs(fromTop.minY - 0.3) < 1e-9 && abs(fromTop.maxX - 0.6) < 1e-9)
        // Dragging past the opposite corner leaves a tiny box rather than flipping.
        let crushed = CanvasMath.resized(rect, corner: .bottomTrailing, dx: -1, dy: -1)
        #expect(crushed.minX == 0.2 && crushed.width <= CanvasMath.minimumSide + 1e-9)
    }

    @Test func resizeKeepingAspect() {
        let rect = CGRect(x: 0.1, y: 0.1, width: 0.4, height: 0.2)
        let result = CanvasMath.resized(rect, corner: .bottomTrailing, dx: 0.2, dy: 0, keepsAspect: true)
        #expect(abs(result.width / result.height - 2) < 1e-6)
        #expect(abs(result.width - 0.6) < 1e-9)
        let capped = CanvasMath.resized(rect, corner: .bottomTrailing, dx: 5, dy: 5, keepsAspect: true)
        #expect(capped.maxX <= 1 + 1e-9 && capped.maxY <= 1 + 1e-9)
        #expect(abs(capped.width / capped.height - 2) < 1e-6)
    }
}
