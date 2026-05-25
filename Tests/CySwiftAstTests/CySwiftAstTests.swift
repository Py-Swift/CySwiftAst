import Testing
@testable import CySwiftAst

@Test func roundTrip_preservesCythonFunctionAndTypedArgs() async throws {
    let source = """
    cdef int add(int a, int b):
        return a + b
    """

    let firstPass = try roundTripCython(source)
    let secondPass = try roundTripCython(firstPass)

    #expect(firstPass == source)
    #expect(secondPass == source)
}

@Test func roundTrip_preservesCimportAndCdefClass() async throws {
    let source = """
    from libc.math cimport sqrt

    cdef class Vector:
        cdef double magnitude(self):
            return sqrt(1.0)
    """

    let module = try parseCython(source)
    let generated = generateCython(module)

    #expect(generated == source)
}

@Test func parse_rejectsEmptyInput() async throws {
    #expect(throws: CythonParseError.emptyInput) {
        _ = try parseCython("\n\n")
    }
}
