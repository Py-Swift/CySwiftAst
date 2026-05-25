import PySwiftAST

/// Cython statement variant. Plain-Python statements are delegated to
/// `PySwiftAST.Statement` via `.python`; Cython-only constructs use the
/// dedicated cases below.
public enum CyStatement: Sendable {
    /// Python statement delegated to PySwiftAST. `source`, when present,
    /// is the verbatim source text of the block (dedented to the parent
    /// frame, so it re-indents cleanly during codegen). If `source` is nil
    /// the renderer falls back to `PySwiftCodeGen.generatePythonCode`.
    case python(Statement, source: String?)
    case blank
    case comment(String)               // raw line text including leading "#"
    case cimport(CyCImport)            // Grammar: import_PY_NAME (with 'cimport')
    case cimportFrom(CyCImportFrom)    // Grammar: import_from (with 'cimport')
    case cdefVar(CyCVarDecl)           // Grammar: cvar_def (no cfunc tail)
    case cdefFunc(CyCFuncDef)          // Grammar: cdef_stmt -> cvar_def -> cfunc
    case cdefClass(CyCClassDef)        // Grammar: cclass
    /// Block we couldn't classify or whose body PySwiftAST rejected. The stored
    /// string is the original block text (dedented to its parent frame so
    /// re-indentation works during codegen). Preserves source byte-for-byte.
    case raw(String)
}

/// C-style type reference used in Cython declarations.
/// Grammar: type / maybe_typed_name (subset).
public struct CyCType: Sendable {
    public let isConst: Bool
    /// Base name, possibly dotted (e.g. "libc.math.sqrt_t") or multi-word
    /// int_type (e.g. "unsigned long long").
    public let baseName: String
    /// Trailing pointer/reference qualifiers ("*", "**", "&").
    public let pointers: String

    public init(isConst: Bool = false, baseName: String, pointers: String = "") {
        self.isConst = isConst
        self.baseName = baseName
        self.pointers = pointers
    }
}

public struct CyTypedParam: Sendable {
    /// `nil` for untyped params (e.g. `self`).
    public let type: CyCType?
    public let name: String
    /// Expression source text for default value, if any.
    public let defaultValue: String?

    public init(type: CyCType?, name: String, defaultValue: String? = nil) {
        self.type = type
        self.name = name
        self.defaultValue = defaultValue
    }
}

public enum CyCFuncKind: Sendable {
    case cdef
    case cpdef
}

public struct CyCFuncDef: Sendable {
    public let kind: CyCFuncKind
    public let returnType: CyCType?
    public let name: String
    public let params: [CyTypedParam]
    /// Raw text of any `nogil`, `with gil`, or `with nogil` clause, or `nil`.
    public let gilSpec: String?
    /// Raw text of any `except ...` clause, or `nil`.
    public let exceptionSpec: String?
    public let body: [CyStatement]

    public init(
        kind: CyCFuncKind,
        returnType: CyCType?,
        name: String,
        params: [CyTypedParam],
        gilSpec: String? = nil,
        exceptionSpec: String? = nil,
        body: [CyStatement]
    ) {
        self.kind = kind
        self.returnType = returnType
        self.name = name
        self.params = params
        self.gilSpec = gilSpec
        self.exceptionSpec = exceptionSpec
        self.body = body
    }
}

public struct CyCVarEntry: Sendable {
    public let name: String
    /// Expression source text for initializer, if any.
    public let value: String?

    public init(name: String, value: String? = nil) {
        self.name = name
        self.value = value
    }
}

public struct CyCVarDecl: Sendable {
    /// Optional `public`, `api`, or `readonly` visibility keyword.
    public let visibility: String?
    public let type: CyCType
    public let entries: [CyCVarEntry]

    public init(visibility: String? = nil, type: CyCType, entries: [CyCVarEntry]) {
        self.visibility = visibility
        self.type = type
        self.entries = entries
    }
}

public struct CyCClassDef: Sendable {
    public let name: String
    /// Base class names as raw expression text (dotted names are joined).
    public let bases: [String]
    public let body: [CyStatement]

    public init(name: String, bases: [String], body: [CyStatement]) {
        self.name = name
        self.bases = bases
        self.body = body
    }
}

public struct CyAlias: Sendable {
    public let name: String        // dotted name allowed
    public let asName: String?

    public init(name: String, asName: String? = nil) {
        self.name = name
        self.asName = asName
    }
}

public struct CyCImport: Sendable {
    public let names: [CyAlias]
    public init(names: [CyAlias]) { self.names = names }
}

public struct CyCImportFrom: Sendable {
    public let module: String   // dotted name
    public let names: [CyAlias]

    public init(module: String, names: [CyAlias]) {
        self.module = module
        self.names = names
    }
}
