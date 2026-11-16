import Foundation

struct DiffOptions: Equatable {
    var ignoreWhitespace = false
    var ignoreCase = false
}

/// One displayed side of a changed or unchanged line.
struct DiffCell: Equatable {
    enum Kind { case equal, removed, added }
    let kind: Kind
    /// 1-based line number in its own text.
    let number: Int
    let text: String
    /// Character ranges (in `text`) of the words that differ from the paired line.
    let highlights: [Range<Int>]
}

enum DiffRow: Equatable {
    /// A line of the side-by-side view. `left` is the original, `right` the changed text.
    case line(left: DiffCell?, right: DiffCell?)
    /// A run of unchanged lines hidden by "Hide Unchanged".
    case fold(Int)
}

struct DiffResult: Equatable {
    var rows: [DiffRow]
    var added: Int
    var removed: Int
    /// True when the two texts were so different that part of them was shown as fully replaced.
    var isApproximate: Bool
    var hasChanges: Bool { added + removed > 0 }
}

enum DiffLogic {
    static let maxLines = 200_000
    /// Largest edit distance the line diff searches for before giving up and treating the rest as replaced.
    static let maxEditDistance = 3_000
    static let contextLines = 3

    enum Op: Equatable { case equal(old: Int, new: Int), delete(old: Int), insert(new: Int) }

    // MARK: Lines

    /// Splits on \n, \r\n or \r. A final line break does not start another line.
    static func lines(_ text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        var result: [String] = []
        var current = ""
        var previousWasCR = false
        for character in text.unicodeScalars {
            if character == "\n" {
                if !previousWasCR { result.append(current); current = "" }
                previousWasCR = false
            } else if character == "\r" {
                result.append(current); current = ""
                previousWasCR = true
            } else {
                current.unicodeScalars.append(character)
                previousWasCR = false
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    private static func key(_ line: String, _ options: DiffOptions) -> String {
        var text = line
        if options.ignoreWhitespace {
            text = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        return options.ignoreCase ? text.lowercased() : text
    }

    // MARK: Comparing

    static func compare(_ original: String, _ changed: String, options: DiffOptions = DiffOptions(), hideUnchanged: Bool = false) -> DiffResult {
        let a = lines(original), b = lines(changed)
        var ids: [String: Int] = [:]
        func id(_ line: String) -> Int {
            let k = key(line, options)
            if let found = ids[k] { return found }
            ids[k] = ids.count
            return ids.count - 1
        }
        let (ops, approximate) = diffOps(a.map(id), b.map(id))
        return DiffResult(
            rows: rows(from: ops, old: a, new: b, hideUnchanged: hideUnchanged),
            added: ops.filter { if case .insert = $0 { true } else { false } }.count,
            removed: ops.filter { if case .delete = $0 { true } else { false } }.count,
            isApproximate: approximate
        )
    }

    /// Myers' O(ND) diff on lines turned into integers, after trimming the shared start and end.
    static func diffOps(_ a: [Int], _ b: [Int]) -> (ops: [Op], approximate: Bool) {
        var prefix = 0
        while prefix < a.count, prefix < b.count, a[prefix] == b[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < a.count - prefix, suffix < b.count - prefix, a[a.count - 1 - suffix] == b[b.count - 1 - suffix] { suffix += 1 }
        let midA = Array(a[prefix..<(a.count - suffix)]), midB = Array(b[prefix..<(b.count - suffix)])

        var ops: [Op] = (0..<prefix).map { .equal(old: $0, new: $0) }
        let (middle, approximate) = myers(midA, midB)
        for op in middle {
            switch op {
            case .equal(let o, let n): ops.append(.equal(old: o + prefix, new: n + prefix))
            case .delete(let o): ops.append(.delete(old: o + prefix))
            case .insert(let n): ops.append(.insert(new: n + prefix))
            }
        }
        for offset in 0..<suffix {
            ops.append(.equal(old: a.count - suffix + offset, new: b.count - suffix + offset))
        }
        return (ops, approximate)
    }

    private static func myers(_ a: [Int], _ b: [Int]) -> (ops: [Op], approximate: Bool) {
        let n = a.count, m = b.count
        if n == 0 { return ((0..<m).map { .insert(new: $0) }, false) }
        if m == 0 { return ((0..<n).map { .delete(old: $0) }, false) }
        let limit = min(n + m, maxEditDistance)
        let offset = limit + 1
        var v = [Int](repeating: 0, count: 2 * limit + 3)
        var trace: [[Int32]] = []
        var found = -1
        search: for d in 0...limit {
            trace.append(v[(offset - d)...(offset + d)].map { Int32($0) })
            var k = -d
            while k <= d {
                var x: Int
                if k == -d || (k != d && v[offset + k - 1] < v[offset + k + 1]) {
                    x = v[offset + k + 1]
                } else {
                    x = v[offset + k - 1] + 1
                }
                var y = x - k
                while x < n, y < m, a[x] == b[y] { x += 1; y += 1 }
                v[offset + k] = x
                if x >= n, y >= m { found = d; break search }
                k += 2
            }
        }
        guard found >= 0 else {
            return ((0..<n).map { .delete(old: $0) } + (0..<m).map { .insert(new: $0) }, true)
        }
        // Walk the recorded steps backwards to recover the edit script.
        var ops: [Op] = []
        var x = n, y = m
        for d in stride(from: found, through: 0, by: -1) {
            let k = x - y
            let layer = trace[d]
            func previous(_ kk: Int) -> Int { Int(layer[kk + d]) }
            let prevK: Int
            if k == -d || (k != d && previous(k - 1) < previous(k + 1)) { prevK = k + 1 } else { prevK = k - 1 }
            let prevX = d == 0 ? 0 : previous(prevK)
            let prevY = d == 0 ? 0 : prevX - prevK
            while x > prevX, y > prevY {
                x -= 1; y -= 1
                ops.append(.equal(old: x, new: y))
            }
            if d > 0 {
                if x == prevX { y -= 1; ops.append(.insert(new: y)) } else { x -= 1; ops.append(.delete(old: x)) }
            }
        }
        return (ops.reversed(), false)
    }

    // MARK: Rows

    private static func rows(from ops: [Op], old: [String], new: [String], hideUnchanged: Bool) -> [DiffRow] {
        var rows: [DiffRow] = []
        var index = 0
        while index < ops.count {
            if case .equal(let o, let n) = ops[index] {
                rows.append(.line(left: DiffCell(kind: .equal, number: o + 1, text: old[o], highlights: []),
                                  right: DiffCell(kind: .equal, number: n + 1, text: new[n], highlights: [])))
                index += 1
                continue
            }
            var removed: [Int] = [], added: [Int] = []
            while index < ops.count {
                if case .delete(let o) = ops[index] { removed.append(o) } else if case .insert(let n) = ops[index] { added.append(n) } else { break }
                index += 1
            }
            for position in 0..<max(removed.count, added.count) {
                let o = position < removed.count ? removed[position] : nil
                let n = position < added.count ? added[position] : nil
                var leftMarks: [Range<Int>] = [], rightMarks: [Range<Int>] = []
                if let o, let n { (leftMarks, rightMarks) = wordHighlights(old[o], new[n]) }
                rows.append(.line(
                    left: o.map { DiffCell(kind: .removed, number: $0 + 1, text: old[$0], highlights: leftMarks) },
                    right: n.map { DiffCell(kind: .added, number: $0 + 1, text: new[$0], highlights: rightMarks) }
                ))
            }
        }
        return hideUnchanged ? fold(rows) : rows
    }

    /// Keeps `contextLines` unchanged lines around each change and replaces longer runs with a fold.
    private static func fold(_ rows: [DiffRow]) -> [DiffRow] {
        func isEqual(_ row: DiffRow) -> Bool {
            if case .line(let left, _) = row { return left?.kind == .equal }
            return false
        }
        var keep = [Bool](repeating: false, count: rows.count)
        for (index, row) in rows.enumerated() where !isEqual(row) {
            for near in max(0, index - contextLines)...min(rows.count - 1, index + contextLines) { keep[near] = true }
        }
        var result: [DiffRow] = []
        var hidden = 0
        for (index, row) in rows.enumerated() {
            if keep[index] {
                if hidden > 0 { result.append(.fold(hidden)); hidden = 0 }
                result.append(row)
            } else {
                hidden += 1
            }
        }
        if hidden > 0 { result.append(.fold(hidden)) }
        return result
    }

    // MARK: Words

    /// Runs of letters and digits, runs of spaces, or single other characters.
    static func tokens(_ line: String) -> [Range<Int>] {
        let characters = Array(line)
        var result: [Range<Int>] = []
        var start = 0
        func kind(_ c: Character) -> Int { c.isLetter || c.isNumber || c == "_" ? 0 : c.isWhitespace ? 1 : 2 }
        while start < characters.count {
            var end = start + 1
            let k = kind(characters[start])
            if k != 2 { while end < characters.count, kind(characters[end]) == k { end += 1 } }
            result.append(start..<end)
            start = end
        }
        return result
    }

    /// Character ranges of the words that differ between two lines. Very long lines are not compared.
    static func wordHighlights(_ old: String, _ new: String) -> ([Range<Int>], [Range<Int>]) {
        let oldChars = Array(old), newChars = Array(new)
        let oldTokens = tokens(old), newTokens = tokens(new)
        guard oldTokens.count <= 400, newTokens.count <= 400 else { return ([], []) }
        func text(_ chars: [Character], _ range: Range<Int>) -> String { String(chars[range]) }
        let a = oldTokens.map { text(oldChars, $0) }, b = newTokens.map { text(newChars, $0) }
        var table = [[Int]](repeating: [Int](repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in stride(from: a.count - 1, through: 0, by: -1) {
            for j in stride(from: b.count - 1, through: 0, by: -1) {
                table[i][j] = a[i] == b[j] ? table[i + 1][j + 1] + 1 : max(table[i + 1][j], table[i][j + 1])
            }
        }
        var oldChanged = Set<Int>(), newChanged = Set<Int>()
        var i = 0, j = 0
        while i < a.count || j < b.count {
            if i < a.count, j < b.count, a[i] == b[j] { i += 1; j += 1 }
            else if j >= b.count || (i < a.count && table[i + 1][j] >= table[i][j + 1]) { oldChanged.insert(i); i += 1 }
            else { newChanged.insert(j); j += 1 }
        }
        func merge(_ tokens: [Range<Int>], _ changed: Set<Int>) -> [Range<Int>] {
            var result: [Range<Int>] = []
            for index in changed.sorted() {
                let range = tokens[index]
                if let last = result.last, last.upperBound == range.lowerBound {
                    result[result.count - 1] = last.lowerBound..<range.upperBound
                } else {
                    result.append(range)
                }
            }
            return result
        }
        return (merge(oldTokens, oldChanged), merge(newTokens, newChanged))
    }

    // MARK: Unified diff

    /// Standard unified diff with 3 lines of context. Empty when there are no changes.
    static func unified(_ original: String, _ changed: String, options: DiffOptions = DiffOptions(),
                        oldName: String = "original", newName: String = "changed") -> String {
        let a = lines(original), b = lines(changed)
        var ids: [String: Int] = [:]
        func id(_ line: String) -> Int {
            let k = key(line, options)
            if let found = ids[k] { return found }
            ids[k] = ids.count
            return ids.count - 1
        }
        let ops = diffOps(a.map(id), b.map(id)).ops
        let changedIndexes = ops.indices.filter { if case .equal = ops[$0] { false } else { true } }
        guard !changedIndexes.isEmpty else { return "" }

        // Group changes whose context would touch.
        var groups: [ClosedRange<Int>] = []
        for index in changedIndexes {
            let lower = max(0, index - contextLines), upper = min(ops.count - 1, index + contextLines)
            if let last = groups.last, lower <= last.upperBound + 1 {
                groups[groups.count - 1] = last.lowerBound...max(last.upperBound, upper)
            } else {
                groups.append(lower...upper)
            }
        }
        var out = ["--- \(oldName)", "+++ \(newName)"]
        for group in groups {
            var oldStart: Int?, newStart: Int?, oldCount = 0, newCount = 0
            var body: [String] = []
            for index in group {
                switch ops[index] {
                case .equal(let o, let n):
                    oldStart = oldStart ?? o; newStart = newStart ?? n
                    oldCount += 1; newCount += 1
                    body.append(" " + a[o])
                case .delete(let o):
                    oldStart = oldStart ?? o
                    if newStart == nil { newStart = nextNew(ops, from: index) }
                    oldCount += 1
                    body.append("-" + a[o])
                case .insert(let n):
                    newStart = newStart ?? n
                    if oldStart == nil { oldStart = nextOld(ops, from: index) }
                    newCount += 1
                    body.append("+" + b[n])
                }
            }
            func start(_ value: Int?, count: Int) -> Int { count == 0 ? (value ?? 0) : (value ?? 0) + 1 }
            out.append("@@ -\(start(oldStart, count: oldCount)),\(oldCount) +\(start(newStart, count: newCount)),\(newCount) @@")
            out.append(contentsOf: body)
        }
        return out.joined(separator: "\n") + "\n"
    }

    /// Index in the new text where the ops from `index` on resume (for hunks that begin with a deletion).
    private static func nextNew(_ ops: [Op], from index: Int) -> Int {
        for op in ops[index...] {
            if case .insert(let n) = op { return n }
            if case .equal(_, let n) = op { return n }
        }
        return ops.reduce(0) { count, op in if case .insert = op { count + 1 } else if case .equal = op { count + 1 } else { count } }
    }

    private static func nextOld(_ ops: [Op], from index: Int) -> Int {
        for op in ops[index...] {
            if case .delete(let o) = op { return o }
            if case .equal(let o, _) = op { return o }
        }
        return ops.reduce(0) { count, op in if case .delete = op { count + 1 } else if case .equal = op { count + 1 } else { count } }
    }
}
