import PDFKit
import KitCore

enum FormFieldKind {
    case text, checkbox, radio, choice, signature, other
}

/// One form field. Radio buttons sharing a name are one field with several widgets.
struct FormField: Identifiable {
    let id: String
    let name: String
    let kind: FormFieldKind
    let pageIndex: Int
    var widgets: [PDFAnnotation]
    var options: [String]
}

enum PDFForms {
    static func isWidget(_ annotation: PDFAnnotation) -> Bool { annotation.type == "Widget" }

    static func kind(of widget: PDFAnnotation) -> FormFieldKind {
        switch widget.widgetFieldType {
        case .text: return .text
        case .choice: return .choice
        case .signature: return .signature
        case .button:
            switch widget.widgetControlType {
            case .checkBoxControl: return .checkbox
            case .radioButtonControl: return .radio
            default: return .other
            }
        default: return .other
        }
    }

    /// Every field, in page order.
    static func fields(in document: PDFDocument) -> [FormField] {
        var result: [FormField] = []
        var radioGroups: [String: Int] = [:]
        for pageIndex in 0..<document.pageCount {
            guard let page = document.page(at: pageIndex) else { continue }
            for (position, widget) in page.annotations.enumerated() where isWidget(widget) {
                let kind = kind(of: widget)
                let name = widget.fieldName ?? "Unnamed field"
                if kind == .radio, let existing = radioGroups[name] {
                    result[existing].widgets.append(widget)
                    let state = widget.buttonWidgetStateString
                    if !state.isEmpty, !result[existing].options.contains(state) {
                        result[existing].options.append(state)
                    }
                    continue
                }
                let options: [String] = switch kind {
                case .choice: widget.choices ?? []
                case .radio: widget.buttonWidgetStateString.isEmpty ? [] : [widget.buttonWidgetStateString]
                default: []
                }
                if kind == .radio { radioGroups[name] = result.count }
                result.append(FormField(id: "\(pageIndex)-\(position)-\(name)", name: name, kind: kind,
                                        pageIndex: pageIndex, widgets: [widget], options: options))
            }
        }
        return result
    }

    static func text(_ field: FormField) -> String { field.widgets.first?.widgetStringValue ?? "" }

    static func setText(_ field: FormField, _ value: String) {
        field.widgets.forEach { $0.widgetStringValue = value }
    }

    static func isChecked(_ field: FormField) -> Bool { field.widgets.first?.buttonWidgetState == .onState }

    static func setChecked(_ field: FormField, _ on: Bool) {
        field.widgets.forEach { $0.buttonWidgetState = on ? .onState : .offState }
    }

    static func selectedOption(_ field: FormField) -> String {
        field.widgets.first { $0.buttonWidgetState == .onState }?.buttonWidgetStateString ?? ""
    }

    static func selectOption(_ field: FormField, _ option: String) {
        for widget in field.widgets {
            widget.buttonWidgetState = widget.buttonWidgetStateString == option ? .onState : .offState
        }
    }

    /// A new text field on `page` with its left edge at `point` (page space), kept inside the page.
    @discardableResult
    static func addTextBox(to page: PDFPage, at point: CGPoint, name: String) -> PDFAnnotation {
        let box = page.bounds(for: .cropBox)
        let size = CGSize(width: min(200, box.width), height: min(22, box.height))
        let x = min(max(point.x, box.minX), box.maxX - size.width)
        let y = min(max(point.y - size.height / 2, box.minY), box.maxY - size.height)
        let widget = PDFAnnotation(bounds: CGRect(origin: CGPoint(x: x, y: y), size: size), forType: .widget, withProperties: nil)
        widget.widgetFieldType = .text
        widget.fieldName = name
        widget.font = NSFont.systemFont(ofSize: 12)
        widget.fontColor = .black
        widget.backgroundColor = .clear
        page.addAnnotation(widget)
        return widget
    }

    /// A copy where pages with form fields are redrawn with the answers baked in and no fields left.
    static func flattened(_ document: PDFDocument, progress: (Double) -> Void = { _ in }) throws -> PDFDocument {
        let result = PDFDocument()
        for index in 0..<document.pageCount {
            try Task.checkCancellation()
            guard let page = document.page(at: index) else { continue }
            let hasFields = page.annotations.contains(where: isWidget)
            result.insert(hasFields ? try PDFRender.overlay(page) { _, _ in } : try PDFOps.copy(page), at: result.pageCount)
            progress(Double(index + 1) / Double(document.pageCount))
        }
        result.documentAttributes = document.documentAttributes
        return result
    }
}
