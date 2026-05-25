import Testing
@testable import CySwiftAst

// Grammar reference (Cython):
// https://github.com/cython/cython/blob/master/Cython/Parser/Grammar
// Plain-Python statements are delegated to PySwiftAST.

@Test func parse_rejectsEmptyInput() async throws {
    #expect(throws: CythonParseError.emptyInput) {
        _ = try parseCython("\n\n")
    }
}

// Grammar: import_PY_NAME (with 'cimport')
@Test func roundTrip_cimport_simple() async throws {
    let source = "cimport numpy"
    #expect(try roundTripCython(source) == source)
    #expect(try roundTripCython(roundTripCython(source)) == source)
}

@Test func roundTrip_cimport_dotted_with_as() async throws {
    let source = "cimport numpy.linalg as la"
    #expect(try roundTripCython(source) == source)
}

// Grammar: import_from (with 'cimport')
@Test func roundTrip_from_cimport_multi() async throws {
    let source = "from libc.math cimport sqrt, pow as p"
    #expect(try roundTripCython(source) == source)
    #expect(try roundTripCython(roundTripCython(source)) == source)
}

// Grammar: cdef_stmt -> cvar_def -> cfunc (typed params, body).
// Byte-preserving round-trip: original source text is stored alongside the
// PySwiftAST `Statement` for delegated Python blocks, so natural Python
// (e.g. `a + b`, not the codegen-canonical `(a + b)`) round-trips exactly.
@Test func roundTrip_cdef_func_typed_args() async throws {
    let source = """
    cdef int add(int a, int b):
        return a + b
    """
    let first = try roundTripCython(source)
    let second = try roundTripCython(first)
    #expect(first == source)
    #expect(second == source)
}

// Grammar: cfunc with gil_spec
@Test func roundTrip_cpdef_func_with_nogil() async throws {
    let source = """
    cpdef double compute(double x) nogil:
        return x * x
    """
    #expect(try roundTripCython(source) == source)
    #expect(try roundTripCython(roundTripCython(source)) == source)
}

// Grammar: cvar_def (single-line var decl)
@Test func roundTrip_cdef_var_single() async throws {
    let source = "cdef int counter = 0"
    #expect(try roundTripCython(source) == source)
}

@Test func roundTrip_cdef_var_multi() async throws {
    let source = "cdef double a = 1.0, b = 2.0, c"
    #expect(try roundTripCython(source) == source)
}

// Grammar: cclass — extension class with cdef method
@Test func roundTrip_cdef_class_with_cdef_method() async throws {
    let source = """
    from libc.math cimport sqrt

    cdef class Vector:
        cdef double magnitude(self):
            return sqrt(1.0)
    """
    let module = try parseCython(source)
    let generated = generateCython(module)
    #expect(generated == source)
    #expect(try roundTripCython(generated) == source)
}

// Mixed: plain Python `def` next to Cython block
@Test func roundTrip_mixed_python_and_cython() async throws {
    let source = """
    cimport numpy

    cdef int add(int a, int b):
        return a + b

    def greet(name):
        return name
    """
    let out = try roundTripCython(source)
    #expect(out == source)
}

