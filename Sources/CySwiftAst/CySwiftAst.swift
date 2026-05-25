import Foundation
import PySwiftAST

/// Top-level Cython module: ordered list of statements.
public struct CythonModule: Sendable {
    public let statements: [CyStatement]

    public init(statements: [CyStatement]) {
        self.statements = statements
    }
}

/// Parse Cython source into a `CythonModule`. Plain-Python statements are
/// delegated to `PySwiftAST`; Cython-only constructs use dedicated parsers.
public func parseCython(_ source: String) throws -> CythonModule {
    let stmts = try CyParser.parseModule(source)
    return CythonModule(statements: stmts)
}

/// Generate Cython source from a `CythonModule`.
public func generateCython(_ module: CythonModule) -> String {
    return CyCodeGen.generate(module.statements)
}

/// Convenience: `parse -> generate`.
public func roundTripCython(_ source: String) throws -> String {
    return generateCython(try parseCython(source))
}
