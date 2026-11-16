import Foundation

/// Reads CSV and renders it as an HTML table, so spreadsheets can be printed without another app.
enum CSVTable {
    /// RFC 4180 style parsing: quoted fields, doubled quotes, newlines inside quotes.
    static func parse(_ text: String, delimiter: Character = ",") -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        var iterator = text.makeIterator()
        var pending: Character? = iterator.next()
        while let character = pending {
            pending = iterator.next()
            if quoted {
                if character == "\"" {
                    if pending == "\"" { field.append("\""); pending = iterator.next() } else { quoted = false }
                } else {
                    field.append(character)
                }
            } else if character == "\"" && field.isEmpty {
                quoted = true
            } else if character == delimiter {
                row.append(field); field = ""
            } else if character == "\n" || character == "\r\n" || character == "\r" {
                row.append(field); field = ""
                rows.append(row); row = []
            } else {
                field.append(character)
            }
        }
        if !field.isEmpty || !row.isEmpty { row.append(field); rows.append(row) }
        return rows.filter { !($0.count == 1 && $0[0].isEmpty) }
    }

    /// Picks the delimiter that splits the first line into the most columns.
    static func guessDelimiter(_ text: String) -> Character {
        let first = text.prefix { !$0.isNewline }
        let candidates: [Character] = [",", ";", "\t"]
        return candidates.max { a, b in first.filter { $0 == a }.count < first.filter { $0 == b }.count } ?? ","
    }

    static func html(rows: [[String]], title: String) -> String {
        let columns = rows.map(\.count).max() ?? 0
        func cell(_ value: String, tag: String) -> String {
            let numeric = Double(value.replacingOccurrences(of: ",", with: "")) != nil
            return "<\(tag)\(numeric ? " class=\"n\"" : "")>\(MarkdownHTML.escape(value, quotes: false))</\(tag)>"
        }
        let body = rows.enumerated().map { index, row in
            let padded = row + Array(repeating: "", count: columns - row.count)
            return "<tr>" + padded.map { cell($0, tag: index == 0 ? "th" : "td") }.joined() + "</tr>"
        }.joined(separator: "\n")
        return """
        <!DOCTYPE html><html><head><meta charset="utf-8"><title>\(MarkdownHTML.escape(title))</title><style>
        body{font:13px/1.35 -apple-system,Helvetica,sans-serif;color:#111;margin:0;background:#fff}
        table{border-collapse:collapse;width:100%}
        th,td{border:1px solid #c8c8cc;padding:4px 8px;text-align:left;vertical-align:top}
        th{background:#eeeef1;font-weight:600}.n{text-align:right;font-variant-numeric:tabular-nums}
        </style></head><body><table>\(body)</table></body></html>
        """
    }
}
