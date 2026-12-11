import Foundation
import Grammar
import Testing
@testable import Lexer

struct RegexArrayRegressionTests {
    @Test func preparedRegexInputPreservesAnchorsLookaroundAndUTF16() throws {
        let native = "prefix café e\u{301} 😀\r\nab 42\nend"
        let source = native as NSString
        let starts = [0, source.range(of: "café").location, source.range(of: "ab").location]
        for pattern in [#"(?m)^ab"#, #"(?<= )café"#, #"prefix (?<=prefix )café"#,
                        #"\p{L}[\p{L}\p{M}]*"#, #"😀"#, #"e\u0301"#] {
            let reference = try NSRegularExpression(pattern: pattern)
            let scanner = try GrammarDrivenLexer(specification: .init(rules: [
                .init(name: "R", matcher: .regularExpression(pattern), priority: 0)]))
            for input in [native, NSString(string: native) as String] {
                for start in starts {
                    let prefix = source.substring(to: start)
                    let position = LexicalPosition(offset: start,
                        line: prefix.utf16.filter { $0 == 10 }.count + 1,
                        column: start - source.lineRange(for: NSRange(location: start, length: 0)).location + 1)
                    let result = scanner.scan(text: input, from: position, revision: 1, shouldStopBefore: nil)
                    let expected = reference.firstMatch(in: input, options: [.anchored],
                        range: NSRange(location: start, length: source.length - start))
                    if let expected {
                        #expect(result.tokens.first?.kind == "R")
                        #expect(result.tokens.first?.range == expected.range.location..<NSMaxRange(expected.range))
                    } else { #expect(result.tokens.first?.kind == "$INVALID") }
                    #expect(result.elements.map(\.lexeme).joined().utf16.elementsEqual(source.substring(from: start).utf16))
                }
            }
        }
    }

    @Test func orderedFallbackAndUnconvergedAssemblyMatchFreshSnapshots() throws {
        let scanner = try GrammarDrivenLexer(specification: .init(rules: [
            .init(name: "WORD", matcher: .regularExpression("[a-z]+"), priority: 0),
            .init(name: "WS", matcher: .regularExpression("\\s+"), channel: .trivia, priority: 1),
            .init(name: "COMMENT", matcher: .blockComment(open: "/*", close: "*/"), channel: .trivia, priority: 2)
        ]), restartPolicy: .lineStart)
        try exercise(scanner)
        try exercise(FallbackScanner(scanner: scanner, honorsStop: true))
        try exercise(FallbackScanner(scanner: scanner, honorsStop: false))
    }

    private func exercise<S: RestartableLexer>(_ scanner: S) throws
    where S.Token == GrammarLexicalToken, S.Element == GrammarLexicalElement,
          S.Diagnostic == GrammarLexicalDiagnostic {
        let initial = "one @ two\r\nthree @ four\nfive @ six /* open"
        var source = initial
        var tokenizer = RestartAndConvergeTokenizer(scanner: scanner)
        let original = tokenizer.tokenize(revision: 1, text: initial)
        for (step, operation) in [("@", "word"), ("four", "four\nnew"), ("three", "@"),
                                  ("five @ six", "end"), ("", "")].enumerated() {
            let range = operation.0.isEmpty ? NSRange(location: 0, length: (source as NSString).length)
                : (source as NSString).range(of: operation.0)
            source = (source as NSString).replacingCharacters(in: range, with: operation.1)
            let result = tokenizer.tokenize(revision: UInt64(step + 2), text: source,
                edit: .init(baseRevision: UInt64(step + 1), replacedRange: range.location..<NSMaxRange(range),
                            replacementLength: operation.1.utf16.count))
            let fresh = scanner.scan(text: source, from: .start, revision: result.revision, shouldStopBefore: nil)
            #expect(result.output.tokens.count == fresh.tokens.count)
            for (actual, expected) in zip(result.output.tokens, fresh.tokens) {
                #expect(actual.kind == expected.kind)
                #expect(actual.lexeme.utf16.elementsEqual(expected.lexeme.utf16))
                #expect(actual.range == expected.range)
                #expect(actual.position == expected.position)
                #expect(actual.endPosition == expected.endPosition)
            }
            #expect(result.output.elements.map(\.range) == fresh.elements.map(\.range))
            #expect(result.output.elements.map(\.kind) == fresh.elements.map(\.kind))
            #expect(result.output.elements.map(\.position) == fresh.elements.map(\.position))
            #expect(result.output.elements.map(\.lexeme).joined() == source)
            #expect(result.output.diagnostics == fresh.diagnostics)
            #expect(original.output.elements.map(\.lexeme).joined() == initial)
            if source.isEmpty {
                #expect(result.output.elements.capacity < 128)
                #expect(result.output.diagnostics.capacity < 128)
            }
        }
    }

    /// Existing scanners may omit the ordered-range guarantee or decline a
    /// convergence stop. Exercise both contracts through the same edit corpus.
    private struct FallbackScanner: RestartableLexer {
        let scanner: GrammarDrivenLexer
        let honorsStop: Bool
        var restartPolicy: LexicalRestartPolicy { scanner.restartPolicy }
        func scan(text: String, from position: LexicalPosition, revision: UInt64,
                  shouldStopBefore: ((GrammarLexicalToken) -> Bool)?)
            -> RestartableLexicalScan<GrammarLexicalToken, GrammarLexicalElement, GrammarLexicalDiagnostic> {
            scanner.scan(text: text, from: position, revision: revision,
                         shouldStopBefore: honorsStop ? shouldStopBefore : nil)
        }
    }
}
