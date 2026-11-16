import CoreGraphics

/// Paper sizes shared by the PDF-producing tools. Dimensions are PDF points (portrait).
enum PaperSize: String, CaseIterable, Identifiable {
    case letter = "Letter"
    case a4 = "A4"

    var id: String { rawValue }

    var size: CGSize {
        switch self {
        case .letter: CGSize(width: 612, height: 792)
        case .a4: CGSize(width: 595, height: 842)
        }
    }
}
