import PySwiftAST
import PySwiftCodeGen

/// Cython code generator. Mirrors the small parser surface in `CyParser.swift`.
enum CyCodeGen {
    static func generate(_ statements: [CyStatement]) -> String {
        return render(statements, indent: 0)
    }

    private static func render(_ statements: [CyStatement], indent: Int) -> String {
        var lines: [String] = []
        for stmt in statements {
            switch stmt {
            case .blank:
                lines.append("")
            case .comment(let text):
                lines.append(indentString(indent) + text.trimmingCharacters(in: .whitespaces))
            case .python(let s, let source):
                // Prefer verbatim source (set by the parser) for byte-stable
                // round-trips. Falls back to PySwiftCodeGen for AST-only
                // statements constructed programmatically.
                let code: String
                if let source { code = source }
                else { code = generatePythonCode(from: s).trimmingTrailingNewlines() }
                let prefix = indentString(indent)
                for l in code.components(separatedBy: "\n") {
                    if l.trimmingCharacters(in: .whitespaces).isEmpty {
                        lines.append("")
                    } else {
                        lines.append(prefix + l)
                    }
                }
            case .cimport(let imp):
                lines.append(indentString(indent) + "cimport " + imp.names.map(renderAlias).joined(separator: ", "))
            case .cimportFrom(let imp):
                lines.append(
                    indentString(indent)
                    + "from \(imp.module) cimport "
                    + imp.names.map(renderAlias).joined(separator: ", ")
                )
            case .cdefVar(let decl):
                lines.append(indentString(indent) + renderVarDecl(decl))
            case .cdefFunc(let fn):
                lines.append(indentString(indent) + renderFuncHeader(fn))
                lines.append(render(fn.body, indent: indent + 1))
            case .cdefClass(let cls):
                var head = "cdef class " + cls.name
                if !cls.bases.isEmpty {
                    head += "(" + cls.bases.joined(separator: ", ") + ")"
                }
                head += ":"
                lines.append(indentString(indent) + head)
                lines.append(render(cls.body, indent: indent + 1))
            case .raw(let text):
                // `text` is at the parent frame's indent level (i.e. indent 0
                // for top-level, dedented for nested bodies). Re-indent each
                // line so it sits at our current level. Blank lines stay blank.
                let prefix = indentString(indent)
                for l in text.components(separatedBy: "\n") {
                    if l.trimmingCharacters(in: .whitespaces).isEmpty {
                        lines.append("")
                    } else {
                        lines.append(prefix + l)
                    }
                }
            }
        }
        return lines.joined(separator: "\n")
    }

    private static func renderAlias(_ a: CyAlias) -> String {
        if let asName = a.asName {
            return "\(a.name) as \(asName)"
        }
        return a.name
    }

    private static func renderType(_ t: CyCType) -> String {
        var out = ""
        if t.isConst { out += "const " }
        out += t.baseName
        out += t.pointers
        return out
    }

    private static func renderParam(_ p: CyTypedParam) -> String {
        var out = ""
        if let t = p.type {
            out += renderType(t)
            // Decide spacing: pointer suffixes attach to the type, so write
            // `int* x` (type ends with `*`) but `int x` (no pointer).
            if !out.hasSuffix("*") && !out.hasSuffix("&") {
                out += " "
            } else {
                out += " "
            }
            out += p.name
        } else {
            out += p.name
        }
        if let dv = p.defaultValue {
            out += "=" + dv
        }
        return out
    }

    private static func renderVarDecl(_ d: CyCVarDecl) -> String {
        var out = "cdef "
        if let v = d.visibility { out += v + " " }
        out += renderType(d.type)
        if !out.hasSuffix("*") && !out.hasSuffix("&") {
            out += " "
        } else {
            out += " "
        }
        let entries = d.entries.map { e -> String in
            if let v = e.value { return "\(e.name) = \(v)" }
            return e.name
        }
        out += entries.joined(separator: ", ")
        return out
    }

    private static func renderFuncHeader(_ fn: CyCFuncDef) -> String {
        var head = ""
        switch fn.kind {
        case .cdef: head = "cdef "
        case .cpdef: head = "cpdef "
        }
        if let rt = fn.returnType {
            head += renderType(rt)
            if !head.hasSuffix("*") && !head.hasSuffix("&") {
                head += " "
            } else {
                head += " "
            }
        }
        head += fn.name + "("
        head += fn.params.map(renderParam).joined(separator: ", ")
        head += ")"
        if let exc = fn.exceptionSpec { head += " " + exc }
        if let gil = fn.gilSpec { head += " " + gil }
        head += ":"
        return head
    }

    private static func indentString(_ level: Int) -> String {
        return String(repeating: "    ", count: level)
    }
}

private extension String {
    func trimmingTrailingNewlines() -> String {
        var s = self
        while s.hasSuffix("\n") { s.removeLast() }
        return s
    }
}
