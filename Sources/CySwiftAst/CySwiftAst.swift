import Foundation

public struct CythonModule: Equatable, Sendable {
    public let source: String

    public init(source: String) {
        self.source = source
    }
}

public enum CythonParseError: Error, Equatable {
    case emptyInput
}

public func parseCython(_ source: String) throws -> CythonModule {
    if source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        throw CythonParseError.emptyInput
    }

    return CythonModule(source: source)
}

public func generateCython(_ module: CythonModule) -> String {
    module.source
}

public func roundTripCython(_ source: String) throws -> String {
    generateCython(try parseCython(source))
}
