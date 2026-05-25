import PySwiftAST

/// Thrown when a Cython construct can't be parsed. Plain-Python parse errors
/// are wrapped with `.python`.
public enum CythonParseError: Error, Equatable, Sendable {
    case emptyInput
    case python(String)
    case cython(String)
}

/// Lightweight character-level scanner shared by the small Cython parsers.
/// Token-free by design — each parser knows its grammar and walks the string.
struct Scanner {
    let text: String
    private var idx: String.Index

    init(_ text: String) {
        self.text = text
        self.idx = text.startIndex
    }

    var isAtEnd: Bool { idx == text.endIndex }
    var rest: Substring { text[idx...] }

    mutating func skipSpaces() {
        while idx < text.endIndex, text[idx] == " " || text[idx] == "\t" {
            idx = text.index(after: idx)
        }
    }

    /// Returns true and advances past `s` if `s` is the next chars; otherwise no-op.
    mutating func match(_ s: String) -> Bool {
        if text[idx...].hasPrefix(s) {
            idx = text.index(idx, offsetBy: s.count)
            return true
        }
        return false
    }

    /// Returns true and advances past `s` only when `s` is a standalone word
    /// (terminated by EOF or non-identifier char).
    mutating func matchWord(_ word: String) -> Bool {
        let save = idx
        if text[idx...].hasPrefix(word) {
            let after = text.index(idx, offsetBy: word.count)
            if after == text.endIndex || !Scanner.isIdentChar(text[after]) {
                idx = after
                return true
            }
        }
        idx = save
        return false
    }

    mutating func readIdent() -> String? {
        skipSpaces()
        guard idx < text.endIndex, Scanner.isIdentStart(text[idx]) else { return nil }
        let start = idx
        while idx < text.endIndex, Scanner.isIdentChar(text[idx]) {
            idx = text.index(after: idx)
        }
        return String(text[start..<idx])
    }

    /// Reads a dotted identifier (`a.b.c`).
    mutating func readDottedIdent() -> String? {
        guard let first = readIdent() else { return nil }
        var parts = [first]
        var save = idx
        while true {
            skipSpaces()
            if idx < text.endIndex, text[idx] == "." {
                idx = text.index(after: idx)
                if let p = readIdent() {
                    parts.append(p)
                    save = idx
                } else {
                    idx = save
                    break
                }
            } else {
                break
            }
        }
        return parts.joined(separator: ".")
    }

    static func isIdentStart(_ c: Character) -> Bool {
        return c == "_" || c.isLetter
    }

    static func isIdentChar(_ c: Character) -> Bool {
        return c == "_" || c.isLetter || c.isNumber
    }
}

/// Top-level driver: splits source into blocks and dispatches each to the
/// matching mini-parser, falling back to PySwiftAST for plain Python.
enum CyParser {
    static func parseModule(_ source: String) throws -> [CyStatement] {
        if source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw CythonParseError.emptyInput
        }
        return try parseBlocks(source)
    }

    static func parseBlocks(_ source: String) throws -> [CyStatement] {
        let blocks = BlockSplitter.split(source)
        var out: [CyStatement] = []
        for block in blocks {
            switch block {
            case .blank:
                out.append(.blank)
            case .comment(let line):
                out.append(.comment(line))
            case .statement(let header, let bodyLines):
                do {
                    out.append(try classifyAndParse(header: header, bodyLines: bodyLines))
                } catch {
                    // Graceful degradation: anything we can't classify gets
                    // stored verbatim so the source still round-trips.
                    out.append(.raw(rawBlockText(header: header, bodyLines: bodyLines)))
                }
            }
        }
        return out
    }

    /// Rebuild the original block source from the splitter's header + raw body
    /// lines (the splitter does not dedent bodies, so this is byte-faithful
    /// relative to the parent frame).
    private static func rawBlockText(header: String, bodyLines: [String]) -> String {
        if bodyLines.isEmpty { return header }
        return ([header] + bodyLines).joined(separator: "\n")
    }

    private static func classifyAndParse(header: String, bodyLines: [String]) throws -> CyStatement {
        var s = Scanner(header)
        s.skipSpaces()

        // Cython-only block heads.
        if s.matchWord("cimport") {
            return .cimport(try CyImportParser.parseCimportTail(after: s))
        }
        if s.matchWord("from") {
            // Could be `from X cimport Y` (Cython) or `from X import Y` (Python).
            if let stmt = try CyImportParser.tryParseFromCimport(after: s) {
                return .cimportFrom(stmt)
            }
            // Plain `from ... import ...` → delegate.
            return try delegateToPython(header: header, bodyLines: bodyLines)
        }
        if s.matchWord("cdef") || s.matchWord("cpdef") {
            // Rewind to grab kind via fresh scan inside the parser.
            return try CyCdefParser.parse(header: header, bodyLines: bodyLines)
        }
        // Anything else: delegate to PySwiftAST.
        return try delegateToPython(header: header, bodyLines: bodyLines)
    }

    /// Joins header + body and parses with PySwiftAST. Returns `.python`
    /// wrapping the single statement plus the verbatim source so the
    /// renderer can emit byte-identical output by default.
    static func delegateToPython(header: String, bodyLines: [String]) throws -> CyStatement {
        let joined = ([header] + bodyLines).joined(separator: "\n")
        let module: Module
        do {
            module = try parsePython(joined)
        } catch {
            throw CythonParseError.python("\(error)")
        }
        let body = module.body
        guard let first = body.first else {
            throw CythonParseError.python("PySwiftAST returned no statements for: \(joined)")
        }
        if body.count > 1 {
            throw CythonParseError.python("Multiple Python statements in one block not yet supported: \(joined)")
        }
        return .python(first, source: joined)
    }
}

/// `cimport` / `from ... cimport ...` parsers. Grammar:
///   import_PY_NAME: ('import' | 'cimport') dotted_as_PY_NAMEs
///   import_from:   'from' dotted_PY_NAME ('import' | 'cimport') (...)
enum CyImportParser {
    /// Caller has already consumed the `cimport` keyword.
    static func parseCimportTail(after sIn: Scanner) throws -> CyCImport {
        var s = sIn
        let names = try parseDottedAsNames(&s)
        return CyCImport(names: names)
    }

    /// Caller has consumed `from`. Returns nil if this turns out to be plain
    /// Python (`from X import Y`) so the caller can delegate.
    static func tryParseFromCimport(after sIn: Scanner) throws -> CyCImportFrom? {
        var s = sIn
        s.skipSpaces()
        guard let module = s.readDottedIdent() else { return nil }
        s.skipSpaces()
        let save = s
        if s.matchWord("cimport") {
            let names = try parseImportAsNames(&s)
            return CyCImportFrom(module: module, names: names)
        }
        _ = save // restore not needed; caller is going to delegate to PySwiftAST anyway
        return nil
    }

    private static func parseDottedAsNames(_ s: inout Scanner) throws -> [CyAlias] {
        var out: [CyAlias] = []
        while true {
            s.skipSpaces()
            guard let name = s.readDottedIdent() else {
                throw CythonParseError.cython("expected name after cimport")
            }
            s.skipSpaces()
            var asName: String? = nil
            if s.matchWord("as") {
                s.skipSpaces()
                guard let a = s.readIdent() else {
                    throw CythonParseError.cython("expected identifier after 'as'")
                }
                asName = a
            }
            out.append(CyAlias(name: name, asName: asName))
            s.skipSpaces()
            if s.match(",") { continue }
            break
        }
        return out
    }

    private static func parseImportAsNames(_ s: inout Scanner) throws -> [CyAlias] {
        s.skipSpaces()
        // Optional parens: 'from X cimport (a, b)'
        let parenthesised = s.match("(")
        var out: [CyAlias] = []
        while true {
            s.skipSpaces()
            guard let name = s.readIdent() else {
                throw CythonParseError.cython("expected name in cimport list")
            }
            s.skipSpaces()
            var asName: String? = nil
            if s.matchWord("as") {
                s.skipSpaces()
                guard let a = s.readIdent() else {
                    throw CythonParseError.cython("expected identifier after 'as'")
                }
                asName = a
            }
            out.append(CyAlias(name: name, asName: asName))
            s.skipSpaces()
            if s.match(",") { continue }
            break
        }
        if parenthesised {
            s.skipSpaces()
            _ = s.match(")")
        }
        return out
    }
}

/// Parsers for `cdef` / `cpdef` blocks: typed function, typed var decl, and
/// extension class. Grammar: cdef_stmt, cclass, cvar_def.
enum CyCdefParser {
    static func parse(header: String, bodyLines: [String]) throws -> CyStatement {
        // Re-scan from start of header to decide kind and what follows.
        var s = Scanner(header)
        s.skipSpaces()
        let kind: CyCFuncKind
        if s.matchWord("cdef") {
            kind = .cdef
        } else if s.matchWord("cpdef") {
            kind = .cpdef
        } else {
            throw CythonParseError.cython("expected 'cdef' or 'cpdef'")
        }
        s.skipSpaces()

        // `cdef class Name ...` — only valid with `cdef`, but be liberal.
        if s.matchWord("class") {
            return .cdefClass(try parseClass(after: s, bodyLines: bodyLines))
        }

        // Need to look ahead to decide func-vs-var: a func has `(` after a
        // name; a var decl has `=` / `,` / end-of-line / NEWLINE. We split
        // header on the first top-level `(` — but if a top-level `=` appears
        // before that `(`, the `(` belongs to the value expression (e.g.
        // `cdef size_t n = a * sizeof(b)`), so this is a var decl.
        let rest = String(s.rest)
        let parenIdx = topLevelChar(rest, char: "(")
        let equalsIdx = topLevelChar(rest, char: "=")
        let isFunc: Bool
        if let p = parenIdx {
            if let e = equalsIdx, e < p {
                isFunc = false
            } else {
                isFunc = true
            }
        } else {
            isFunc = false
        }
        if isFunc, let parenIdx {
            // Function definition.
            let beforeParen = String(rest[..<parenIdx])
            let afterParen = String(rest[parenIdx...])
            return .cdefFunc(try parseFunc(
                kind: kind,
                returnTypeAndName: beforeParen,
                parenAndTail: afterParen,
                bodyLines: bodyLines
            ))
        }
        // Variable declaration (single line; body must be empty).
        if !bodyLines.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) {
            throw CythonParseError.cython("unexpected body after cdef var decl: \(header)")
        }
        return .cdefVar(try parseVarDecl(rest: rest))
    }

    private static func parseClass(after sIn: Scanner, bodyLines: [String]) throws -> CyCClassDef {
        var s = sIn
        s.skipSpaces()
        guard let name = s.readIdent() else {
            throw CythonParseError.cython("expected class name after 'cdef class'")
        }
        s.skipSpaces()
        var bases: [String] = []
        if s.match("(") {
            let restStr = String(s.rest)
            guard let closeOffset = restStr.firstIndex(of: ")") else {
                throw CythonParseError.cython("missing ')' in cdef class bases")
            }
            let inside = String(restStr[..<closeOffset])
            for part in splitTopLevelCommas(inside) {
                let trimmed = part.trimmingCharacters(in: .whitespaces)
                if !trimmed.isEmpty { bases.append(trimmed) }
            }
        }
        // Recurse on the dedented body.
        let bodyAmount = minIndent(bodyLines)
        let body = try CyParser.parseBlocks(dedent(bodyLines, by: bodyAmount).joined(separator: "\n"))
        return CyCClassDef(name: name, bases: bases, body: body)
    }

    private static func parseFunc(
        kind: CyCFuncKind,
        returnTypeAndName: String,
        parenAndTail: String,
        bodyLines: [String]
    ) throws -> CyCFuncDef {
        // Split returnTypeAndName into a sequence of identifier-like tokens.
        let (returnType, name) = try splitReturnTypeAndName(returnTypeAndName)

        // parenAndTail starts with '('. Find matching ')'.
        guard parenAndTail.first == "(" else {
            throw CythonParseError.cython("expected '(' in cdef func header")
        }
        guard let closeOffset = matchingParen(in: parenAndTail) else {
            throw CythonParseError.cython("missing ')' in cdef func header")
        }
        let paramsText = String(parenAndTail[parenAndTail.index(after: parenAndTail.startIndex)..<closeOffset])
        let tailText = String(parenAndTail[parenAndTail.index(after: closeOffset)...])

        let params = try parseParams(paramsText)
        let (gilSpec, exceptionSpec) = parseFuncTail(tailText)

        let bodyAmount = minIndent(bodyLines)
        let body = try CyParser.parseBlocks(dedent(bodyLines, by: bodyAmount).joined(separator: "\n"))

        return CyCFuncDef(
            kind: kind,
            returnType: returnType,
            name: name,
            params: params,
            gilSpec: gilSpec,
            exceptionSpec: exceptionSpec,
            body: body
        )
    }

    /// Splits `[return_type] name` for a func declaration.
    /// Strategy: tokenize on whitespace, stripping isolated `*` / `**` / `&`
    /// and attaching them to the previous token. Last token = name.
    private static func splitReturnTypeAndName(_ text: String) throws -> (CyCType?, String) {
        var tokens: [String] = []
        var cur = ""
        for ch in text {
            if ch == " " || ch == "\t" {
                if !cur.isEmpty { tokens.append(cur); cur = "" }
            } else if ch == "*" || ch == "&" {
                if !cur.isEmpty { tokens.append(cur); cur = "" }
                if var last = tokens.last, (last.last == "*" || last.last == "&" || isIdentTail(last)) {
                    last.append(ch)
                    tokens[tokens.count - 1] = last
                } else {
                    tokens.append(String(ch))
                }
            } else {
                cur.append(ch)
            }
        }
        if !cur.isEmpty { tokens.append(cur) }
        guard let name = tokens.popLast() else {
            throw CythonParseError.cython("expected function name in cdef header")
        }
        if tokens.isEmpty {
            return (nil, name)
        }
        let (isConst, baseTokens) = stripConst(tokens)
        let (baseName, pointers) = splitPointers(baseTokens.joined(separator: " "))
        return (CyCType(isConst: isConst, baseName: baseName, pointers: pointers), name)
    }

    private static func parseParams(_ paramsText: String) throws -> [CyTypedParam] {
        let trimmed = paramsText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return [] }
        var out: [CyTypedParam] = []
        for part in splitTopLevelCommas(trimmed) {
            let raw = part.trimmingCharacters(in: .whitespacesAndNewlines)
            if raw.isEmpty { continue }
            // Split default value off first.
            var typed = raw
            var defaultValue: String? = nil
            if let eqIdx = topLevelChar(raw, char: "=") {
                typed = String(raw[..<eqIdx]).trimmingCharacters(in: .whitespaces)
                let after = raw.index(after: eqIdx)
                defaultValue = String(raw[after...]).trimmingCharacters(in: .whitespaces)
            }
            let (type, name) = try splitReturnTypeAndName(typed)
            out.append(CyTypedParam(type: type, name: name, defaultValue: defaultValue))
        }
        return out
    }

    private static func parseFuncTail(_ text: String) -> (String?, String?) {
        // Strip trailing ':'.
        var t = text.trimmingCharacters(in: .whitespaces)
        if t.hasSuffix(":") { t = String(t.dropLast()).trimmingCharacters(in: .whitespaces) }
        if t.isEmpty { return (nil, nil) }
        var gil: String? = nil
        var exc: String? = nil
        // Order in grammar: [gil_spec] [exception_value] [gil_spec]
        // We scan greedily for known keywords.
        var s = Scanner(t)
        s.skipSpaces()
        while !s.isAtEnd {
            s.skipSpaces()
            if s.matchWord("nogil") {
                gil = (gil == nil) ? "nogil" : gil
                continue
            }
            if s.matchWord("noexcept") {
                // Grammar: `noexcept` is an exception clause synonym
                // for `except *` (no Python exception propagation).
                exc = (exc == nil) ? "noexcept" : exc
                continue
            }
            if s.matchWord("with") {
                s.skipSpaces()
                if s.matchWord("gil") { gil = "with gil"; continue }
                if s.matchWord("nogil") { gil = "with nogil"; continue }
                // unknown `with` — leave verbatim in gil slot
                gil = (gil == nil) ? "with" : gil
                continue
            }
            if s.matchWord("except") {
                // Grammar: 'except' '?'? <test> | 'except' '*' | 'except' '+'
                // Glue an immediately-following `?`/`*`/`+` to the keyword
                // before consuming whitespace, so we don't lose `except?`.
                var captured = "except"
                if !s.isAtEnd {
                    let restNow = s.rest
                    if let first = restNow.first, first == "?" || first == "*" || first == "+" {
                        captured.append(first)
                        s = Scanner(String(restNow.dropFirst()))
                    }
                }
                s.skipSpaces()
                let restStr = String(s.rest)
                let stopRanges = findFirstWord(in: restStr, words: ["nogil", "with"])
                if let stopIdx = stopRanges {
                    captured += " " + restStr[..<stopIdx].trimmingCharacters(in: .whitespaces)
                    s = Scanner(String(restStr[stopIdx...]))
                } else {
                    let trailer = restStr.trimmingCharacters(in: .whitespaces)
                    if !trailer.isEmpty { captured += " " + trailer }
                    exc = captured
                    break
                }
                exc = captured
                continue
            }
            // Unknown content — leave unparsed but don't loop forever.
            break
        }
        return (gil, exc)
    }

    private static func parseVarDecl(rest: String) throws -> CyCVarDecl {
        // Grammar: [visibility] type cname (= test)? (',' cname (= test)?)*
        var s = Scanner(rest)
        s.skipSpaces()
        var visibility: String? = nil
        for vis in ["public", "api", "readonly"] {
            if s.matchWord(vis) { visibility = vis; break }
        }
        s.skipSpaces()
        // Need to split remaining into "type tokens", then names with optional initializers.
        // Strategy: split rest into comma-separated entries; first entry contains the full
        // type + name + optional value; subsequent entries are just name [= value].
        let remaining = String(s.rest).trimmingCharacters(in: .whitespaces)
        let parts = splitTopLevelCommas(remaining)
        guard let firstRaw = parts.first?.trimmingCharacters(in: .whitespaces), !firstRaw.isEmpty else {
            throw CythonParseError.cython("empty cdef var decl")
        }
        // First entry: `<type> <name> [= value]`
        var typed = firstRaw
        var firstDefault: String? = nil
        if let eq = topLevelChar(firstRaw, char: "=") {
            typed = String(firstRaw[..<eq]).trimmingCharacters(in: .whitespaces)
            firstDefault = String(firstRaw[firstRaw.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
        }
        let (maybeType, firstName) = try splitReturnTypeAndName(typed)
        guard let type = maybeType else {
            throw CythonParseError.cython("cdef var decl requires a type: \(rest)")
        }
        var entries: [CyCVarEntry] = [CyCVarEntry(name: firstName, value: firstDefault)]
        for extra in parts.dropFirst() {
            let raw = extra.trimmingCharacters(in: .whitespaces)
            if raw.isEmpty { continue }
            var name = raw
            var value: String? = nil
            if let eq = topLevelChar(raw, char: "=") {
                name = String(raw[..<eq]).trimmingCharacters(in: .whitespaces)
                value = String(raw[raw.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            }
            entries.append(CyCVarEntry(name: name, value: value))
        }
        return CyCVarDecl(visibility: visibility, type: type, entries: entries)
    }
}

// MARK: - small helpers

private func stripConst(_ tokens: [String]) -> (Bool, [String]) {
    if tokens.first == "const" {
        return (true, Array(tokens.dropFirst()))
    }
    return (false, tokens)
}

private func splitPointers(_ text: String) -> (String, String) {
    var base = text
    var pointers = ""
    while let last = base.last, last == "*" || last == "&" {
        pointers = String(last) + pointers
        base.removeLast()
    }
    return (base.trimmingCharacters(in: .whitespaces), pointers)
}

private func isIdentTail(_ s: String) -> Bool {
    guard let last = s.last else { return false }
    return Scanner.isIdentChar(last)
}

/// Index of the first top-level occurrence of `char`, ignoring nesting in
/// (), [], {}.
private func topLevelChar(_ text: String, char target: Character) -> String.Index? {
    var depth = 0
    var i = text.startIndex
    while i < text.endIndex {
        let c = text[i]
        if depth == 0 && c == target { return i }
        if c == "(" || c == "[" || c == "{" { depth += 1 }
        else if c == ")" || c == "]" || c == "}" { depth -= 1 }
        i = text.index(after: i)
    }
    return nil
}

/// Index of the `)` matching the leading `(` of `text`.
private func matchingParen(in text: String) -> String.Index? {
    var depth = 0
    var i = text.startIndex
    while i < text.endIndex {
        let c = text[i]
        if c == "(" { depth += 1 }
        else if c == ")" { depth -= 1; if depth == 0 { return i } }
        i = text.index(after: i)
    }
    return nil
}

/// Split a string on top-level commas (ignoring those inside parens/brackets).
private func splitTopLevelCommas(_ text: String) -> [String] {
    var parts: [String] = []
    var depth = 0
    var start = text.startIndex
    var i = text.startIndex
    while i < text.endIndex {
        let c = text[i]
        if c == "(" || c == "[" || c == "{" { depth += 1 }
        else if c == ")" || c == "]" || c == "}" { depth -= 1 }
        else if depth == 0 && c == "," {
            parts.append(String(text[start..<i]))
            start = text.index(after: i)
        }
        i = text.index(after: i)
    }
    parts.append(String(text[start..<text.endIndex]))
    return parts
}

/// Index of the first standalone occurrence of any of `words`. Used to scan
/// for `nogil`/`with` markers when collecting an `except` clause body.
private func findFirstWord(in text: String, words: [String]) -> String.Index? {
    var i = text.startIndex
    while i < text.endIndex {
        // Skip non-identifier chars.
        if !Scanner.isIdentStart(text[i]) {
            i = text.index(after: i)
            continue
        }
        var j = i
        while j < text.endIndex, Scanner.isIdentChar(text[j]) {
            j = text.index(after: j)
        }
        let word = String(text[i..<j])
        if words.contains(word) {
            return i
        }
        i = j
    }
    return nil
}
