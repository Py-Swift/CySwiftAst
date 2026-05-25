import Foundation
import Testing
@testable import CySwiftAst

/// Walks the workspace `Samples/` directory and reports, per `.pyx` file:
///   - parse: ok / failed (with reason)
///   - round-trip: byte-identical / differs (with first diff line)
///
/// This is a diagnostic suite, not a correctness gate: it prints a summary
/// table so we can see exactly which Cython constructs still need coverage.
/// The test fails only if literally zero files survive the round-trip.
@Test func samples_parseAndRoundTripDiagnostic() async throws {
    let samplesDir = samplesDirectory()
    let fm = FileManager.default
    guard
        let entries = try? fm.contentsOfDirectory(atPath: samplesDir.path)
    else {
        Issue.record("Samples directory not found at \(samplesDir.path)")
        return
    }

    let pyxFiles = entries.filter { $0.hasSuffix(".pyx") }.sorted()
    guard !pyxFiles.isEmpty else {
        Issue.record("No .pyx files in \(samplesDir.path)")
        return
    }

    var parseOk = 0
    var stableOk = 0       // gen(parse(gen(parse(src)))) == gen(parse(src))
    var byteIdentical = 0  // gen(parse(src)) == src
    var rows: [String] = []

    for name in pyxFiles {
        let url = samplesDir.appendingPathComponent(name)
        guard let source = try? String(contentsOf: url, encoding: .utf8) else {
            rows.append(pad(name, 32) + "READ-FAIL")
            continue
        }
        let lineCount = source.split(separator: "\n", omittingEmptySubsequences: false).count

        do {
            let module1 = try parseCython(source)
            parseOk += 1
            let gen1 = generateCython(module1)
            let isByteIdentical = (gen1 == source)
            if isByteIdentical { byteIdentical += 1 }

            // Stability: a second parse+generate must equal the first.
            var stable = false
            do {
                let module2 = try parseCython(gen1)
                let gen2 = generateCython(module2)
                stable = (gen2 == gen1)
            } catch { stable = false }
            if stable { stableOk += 1 }

            let status: String
            if isByteIdentical {
                status = "BYTE-IDENTICAL"
            } else if stable {
                let diff = firstDiff(source, gen1)
                status = "STABLE @ line \(diff.line): src=\(quote(diff.src)) gen=\(quote(diff.gen))"
            } else {
                // Surface the instability site so we can fix it.
                do {
                    let module2 = try parseCython(gen1)
                    let gen2 = generateCython(module2)
                    let d = firstDiff(gen1, gen2)
                    status = "UNSTABLE @ line \(d.line): g1=\(quote(d.src)) g2=\(quote(d.gen))"
                } catch {
                    status = "UNSTABLE (2nd parse failed: \(summary(error)))"
                }
            }
            rows.append(pad(name, 32) + pad("\(lineCount)L", 8) + status)
        } catch {
            rows.append(pad(name, 32) + pad("\(lineCount)L", 8) + "PARSE-FAIL: \(summary(error))")
        }
    }

    print("\n=== Samples diagnostic ===")
    for row in rows { print(row) }
    print("--------------------------")
    print("parsed:         \(parseOk)/\(pyxFiles.count)")
    print("stable:         \(stableOk)/\(pyxFiles.count)")
    print("byte-identical: \(byteIdentical)/\(pyxFiles.count)")
    print("==========================\n")

    // Strict gate: every sample must round-trip byte-for-byte. If a future
    // change introduces lossy rendering for any covered construct, we'll see
    // it here immediately.
    #expect(byteIdentical == pyxFiles.count, "\(pyxFiles.count - byteIdentical) sample(s) lost byte-identity")
}

// MARK: - helpers

private func samplesDirectory(file: StaticString = #filePath) -> URL {
    // <repo>/Tests/CySwiftAstTests/SamplesDiagnosticTests.swift  -> <repo>/Samples
    let here = URL(fileURLWithPath: "\(file)")
    return here
        .deletingLastPathComponent()    // CySwiftAstTests
        .deletingLastPathComponent()    // Tests
        .deletingLastPathComponent()    // <repo>
        .appendingPathComponent("Samples")
}

private func pad(_ s: String, _ width: Int) -> String {
    if s.count >= width { return s + " " }
    return s + String(repeating: " ", count: width - s.count)
}

private func summary(_ error: Error) -> String {
    let s = "\(error)"
    return s.count > 140 ? String(s.prefix(137)) + "..." : s
}

private struct DiffSite { let line: Int; let src: String; let gen: String }

private func firstDiff(_ a: String, _ b: String) -> DiffSite {
    let aLines = a.split(separator: "\n", omittingEmptySubsequences: false)
    let bLines = b.split(separator: "\n", omittingEmptySubsequences: false)
    let n = max(aLines.count, bLines.count)
    for i in 0..<n {
        let l = i < aLines.count ? String(aLines[i]) : "<EOF>"
        let r = i < bLines.count ? String(bLines[i]) : "<EOF>"
        if l != r { return DiffSite(line: i + 1, src: l, gen: r) }
    }
    return DiffSite(line: 0, src: "", gen: "")
}

private func quote(_ s: String) -> String {
    let trimmed = s.count > 60 ? String(s.prefix(57)) + "..." : s
    return "\"\(trimmed)\""
}
