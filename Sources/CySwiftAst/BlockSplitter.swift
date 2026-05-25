/// Splits a Cython source string into top-level logical blocks.
///
/// A block is either a single blank line, a single top-level comment line,
/// or a header line at indent 0 followed by every line until the next line
/// at indent 0 (or EOF). Blank/comment lines inside an indented body stay
/// in the body.
///
/// This is indentation-aware but token-free — sufficient for milestone-1
/// dispatch between Cython-only constructs and plain Python.
enum Block: Sendable {
    case blank
    case comment(String)
    case statement(header: String, lines: [String])
}

enum BlockSplitter {
    static func split(_ source: String) -> [Block] {
        let raw = source.components(separatedBy: "\n")
        var blocks: [Block] = []
        var i = 0
        while i < raw.count {
            let line = raw[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                blocks.append(.blank)
                i += 1
                continue
            }
            if leadingSpaces(line) == 0 && trimmed.first == "#" {
                blocks.append(.comment(line))
                i += 1
                continue
            }
            // Header at indent 0 (anything else at indent > 0 also lands here
            // and is reported via parser; M1 callers always pass dedented bodies).
            var end = i + 1
            while end < raw.count {
                let l = raw[end]
                let t = l.trimmingCharacters(in: .whitespaces)
                if t.isEmpty {
                    end += 1
                    continue
                }
                if leadingSpaces(l) == 0 {
                    break
                }
                end += 1
            }
            // Trim trailing blank lines back out of the block so they remain
            // as top-level `.blank` separators.
            var realEnd = end
            while realEnd > i + 1
                && raw[realEnd - 1].trimmingCharacters(in: .whitespaces).isEmpty {
                realEnd -= 1
            }
            let bodyLines = Array(raw[(i + 1)..<realEnd])
            blocks.append(.statement(header: line, lines: bodyLines))
            i = realEnd
        }
        return blocks
    }
}

/// Number of leading ASCII spaces on a line (tabs count as one each — Cython
/// source in this project is expected to use spaces).
func leadingSpaces(_ line: String) -> Int {
    var n = 0
    for ch in line {
        if ch == " " || ch == "\t" { n += 1 } else { break }
    }
    return n
}

/// Drop a fixed leading whitespace prefix from each non-empty line.
func dedent(_ lines: [String], by amount: Int) -> [String] {
    guard amount > 0 else { return lines }
    return lines.map { line in
        if line.trimmingCharacters(in: .whitespaces).isEmpty { return "" }
        let prefix = leadingSpaces(line)
        let drop = min(prefix, amount)
        return String(line.dropFirst(drop))
    }
}

/// Minimum indent across all non-empty lines (0 if any non-empty line is at 0).
func minIndent(_ lines: [String]) -> Int {
    var m: Int? = nil
    for line in lines {
        if line.trimmingCharacters(in: .whitespaces).isEmpty { continue }
        let ind = leadingSpaces(line)
        if m == nil || ind < m! { m = ind }
    }
    return m ?? 0
}
