import Foundation
import Grammar
import Testing
@testable import Lexer

/// Opt-in component campaign; normal test runs do not perform timing work.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["LEXER_REGEX_ARRAY_BENCHMARK"] == "1"))
struct RegexArrayBenchmarkTests {
    private struct Row: Codable {
        let mode: String
        let input: String
        let kibibytes: Int
        let editPercent: Int?
        let sourceUTF16: Int
        let tokenCount: Int
        let elementCount: Int
        let diagnosticCount: Int
        let scannedUTF16: [Int]
        let samplesMS: [Double]
    }
    private struct Report: Codable {
        let label: String
        let operatingSystem: String
        let rows: [Row]
    }

    @Test func measureRegexAndAssembly() throws {
        var rows: [Row] = []
        let lineScanner = try GrammarDrivenLexer(specification: .init(rules: [
            .init(name: "TEXT", matcher: .regularExpression("[^\\r\\n]+"), priority: 0),
            .init(name: "NL", matcher: .regularExpression("\\r\\n|[\\r\\n]"), priority: 1)
        ]), restartPolicy: .lineStart)
        for size in [64, 256] {
            for unicode in [false, true] {
                let line = unicode ? "A café e\u{301} 👩🏽‍💻 and 漢字 in a paragraph.\r\n"
                    : "An ASCII paragraph with several ordinary words.\r\n"
                let native = String(repeating: line, count: size * 1024 / line.utf8.count)
                let cocoa = NSString(string: native) as String
                let reference = lineScanner.scan(text: cocoa, from: .start, revision: 1, shouldStopBefore: nil)
                for (name, source) in [("native-" + (unicode ? "unicode" : "ascii"), native),
                                       ("cocoa-" + (unicode ? "unicode" : "ascii"), cocoa)] {
                    var samples: [Double] = []
                    for _ in 0..<6 {
                        let start = DispatchTime.now().uptimeNanoseconds
                        let result = lineScanner.scan(text: source, from: .start, revision: 1, shouldStopBefore: nil)
                        samples.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
                        #expect(result.tokens == reference.tokens)
                        #expect(result.elements == reference.elements)
                        #expect(result.elements.map(\.lexeme).joined().utf8.elementsEqual(native.utf8))
                    }
                    rows.append(.init(mode: "full-regex-scan", input: name, kibibytes: size,
                        editPercent: nil, sourceUTF16: native.utf16.count, tokenCount: reference.tokens.count,
                        elementCount: reference.elements.count, diagnosticCount: reference.diagnostics.count,
                        scannedUTF16: [], samplesMS: Array(samples.dropFirst())))
                }
            }
        }
        let wordScanner = try GrammarDrivenLexer(specification: .init(rules: [
            .init(name: "WORD", matcher: .regularExpression("[a-z]+"), priority: 0),
            .init(name: "WS", matcher: .regularExpression("\\s+"), channel: .trivia, priority: 1)
        ]), restartPolicy: .lineStart)
        for size in [64, 256] {
            for invalid in [false, true] {
                let line = invalid ? "one @ two three @ four\n" : "one two three four five six seven eight nine ten\n"
                let initial = String(repeating: line, count: size * 1024 / line.utf8.count)
                for percent in [10, 90] {
                    var tokenizer = RestartAndConvergeTokenizer(scanner: wordScanner)
                    let original = tokenizer.tokenize(revision: 1, text: initial)
                    let offset = (initial as NSString).lineRange(for:
                        NSRange(location: initial.utf16.count * percent / 100, length: 0)).location + 1
                    var source = initial
                    var result = original
                    var samples: [Double] = [], scanned: [Int] = []
                    for step in 0..<9 {
                        let length = step % 2
                        let replacement = step.isMultiple(of: 2) ? "x" : ""
                        source = (source as NSString).replacingCharacters(
                            in: NSRange(location: offset, length: length), with: replacement)
                        let start = DispatchTime.now().uptimeNanoseconds
                        result = tokenizer.tokenize(revision: UInt64(step + 2), text: source,
                            edit: .init(baseRevision: UInt64(step + 1), replacedRange: offset..<(offset + length),
                                        replacementLength: replacement.utf16.count))
                        samples.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
                        scanned.append(result.metrics.scannedUTF16Length)
                        #expect(result.metrics.incremental && result.metrics.converged)
                    }
                    let fresh = wordScanner.scan(text: source, from: .start, revision: result.revision, shouldStopBefore: nil)
                    #expect(result.output.tokens.map(\.range) == fresh.tokens.map(\.range))
                    #expect(result.output.tokens.map(\.lexeme) == fresh.tokens.map(\.lexeme))
                    #expect(result.output.elements.map(\.range) == fresh.elements.map(\.range))
                    #expect(result.output.elements.map(\.lexeme) == fresh.elements.map(\.lexeme))
                    #expect(result.output.diagnostics.map(\.range) == fresh.diagnostics.map(\.range))
                    #expect(original.output.elements.map(\.lexeme).joined() == initial)
                    rows.append(.init(mode: "incremental-assembly", input: invalid ? "diagnostic-rich" : "trivia-rich",
                        kibibytes: size, editPercent: percent, sourceUTF16: source.utf16.count,
                        tokenCount: result.output.tokens.count, elementCount: result.output.elements.count,
                        diagnosticCount: result.output.diagnostics.count, scannedUTF16: Array(scanned.dropFirst()),
                        samplesMS: Array(samples.dropFirst())))
                }
            }
        }
        for row in rows {
            let values = row.samplesMS.sorted()
            let median = (values[(values.count - 1) / 2] + values[values.count / 2]) / 2
            print(String(format: "LEXER %@ %@ %d KiB @%d median %.3f ms", row.mode, row.input,
                         row.kibibytes, row.editPercent ?? 0, median))
        }
        let env = ProcessInfo.processInfo.environment
        if let path = env["LEXER_REGEX_ARRAY_OUTPUT"] {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(Report(label: env["LEXER_REGEX_ARRAY_LABEL"] ?? "unlabelled",
                operatingSystem: ProcessInfo.processInfo.operatingSystemVersionString, rows: rows))
                .write(to: URL(fileURLWithPath: path), options: .atomic)
        }
    }
}
