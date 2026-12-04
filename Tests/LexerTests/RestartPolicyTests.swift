import Foundation
import Grammar
import Testing
@testable import Lexer

/// A maximal-munch rule can look past its own lexeme: `\end{abc` lexes as
/// `\end`, `{`, `abc`, but typing the final `}` makes it one token that starts
/// three tokens before the edit. Restarting at the last token that ended
/// before the edit then yields a different stream from a fresh scan.
struct RestartPolicyTests {
    private var specification: LexicalSpecification {
        LexicalSpecification(rules: [
            .init(name: "env", matcher: .regularExpression(#"\\(?:begin|end)\{[A-Za-z*]+\}"#), priority: 0),
            .init(name: "command", matcher: .regularExpression(#"\\[A-Za-z]+"#), priority: 1),
            .init(name: "open", matcher: .literal("{"), priority: 2),
            .init(name: "close", matcher: .literal("}"), priority: 2),
            .init(name: "word", matcher: .regularExpression(#"[A-Za-z0-9]+"#), priority: 3),
            .init(name: "break", matcher: .regularExpression(#"\r\n|\n|\r"#), priority: 3),
            .init(name: "space", matcher: .regularExpression(#"[ \t]+"#), channel: .trivia, priority: 4),
            .init(name: "other", matcher: .regularExpression(#"[^\sA-Za-z0-9{}\\]"#), priority: 5),
        ])
    }

    private func stream(_ result: RestartAndConvergeResult<GrammarLexicalToken, GrammarLexicalElement, GrammarLexicalDiagnostic>) -> [String] {
        result.output.tokens.map {
            "\($0.incrementalKind)|\($0.incrementalLexeme)|\($0.incrementalRange)"
        }
    }

    private func incremental(_ policy: LexicalRestartPolicy, _ source: String, edit range: Range<Int>,
                             with replacement: String) throws -> (incremental: [String], fresh: [String], reusedPrefix: Int) {
        var tokenizer = RestartAndConvergeTokenizer(
            scanner: try GrammarDrivenLexer(specification: specification, restartPolicy: policy))
        _ = tokenizer.tokenize(revision: 1, text: source)
        let edited = (source as NSString).replacingCharacters(
            in: NSRange(location: range.lowerBound, length: range.count), with: replacement)
        let result = tokenizer.tokenize(revision: 2, text: edited, edit: .init(
            baseRevision: 1, replacedRange: range, replacementLength: replacement.utf16.count))
        var reference = RestartAndConvergeTokenizer(
            scanner: try GrammarDrivenLexer(specification: specification))
        let fresh = reference.tokenize(revision: 2, text: edited)
        return (stream(result), stream(fresh), result.metrics.reusedPrefixTokenCount)
    }

    @Test func tokenBoundaryRestartRequiresLocalTokenRules() throws {
        let source = "x \\end{abc"
        let end = source.utf16.count
        let outcome = try incremental(.tokenBoundary, source, edit: end..<end, with: "}")
        // This grammar deliberately violates tokenBoundary's precondition.
        // Keep the counterexample alongside the passing lineStart case.
        #expect(outcome.incremental != outcome.fresh)
    }

    @Test func unboundedLookaheadCanRequestAFullScan() throws {
        // Completing the second line changes how the first line tokenizes.
        let rules = LexicalSpecification(rules: [
            .init(name: "pair", matcher: .regularExpression("open\nclose"), priority: 0),
            .init(name: "word", matcher: .regularExpression("[a-z]+"), priority: 1),
            .init(name: "break", matcher: .literal("\n"), priority: 2),
        ])
        let scanner = try GrammarDrivenLexer(specification: rules, restartPolicy: .fullScan)
        var tokenizer = RestartAndConvergeTokenizer(scanner: scanner)
        _ = tokenizer.tokenize(revision: 1, text: "open\nclos")
        let edited = tokenizer.tokenize(revision: 2, text: "open\nclose",
            edit: .init(baseRevision: 1, replacedRange: 9..<9, replacementLength: 1))
        var reference = RestartAndConvergeTokenizer(scanner: scanner)
        #expect(stream(edited) == stream(reference.tokenize(revision: 2, text: "open\nclose")))
        #expect(edited.output.tokens.first?.kind == "pair")
        #expect(!edited.metrics.incremental)
    }

    @Test func lineStartRestartCatchesIt() throws {
        let source = "x \\end{abc"
        let end = source.utf16.count
        let outcome = try incremental(.lineStart, source, edit: end..<end, with: "}")
        #expect(outcome.incremental == outcome.fresh)
    }

    @Test func lineStartRestartStillReusesEarlierLines() throws {
        let source = (0..<50).map { "line \($0) \\textbf{x} \\end{abc}\n" }.joined()
        let at = (source as NSString).range(of: "line 40").location + 3
        let outcome = try incremental(.lineStart, source, edit: at..<at, with: "z")
        #expect(outcome.incremental == outcome.fresh)
        #expect(outcome.reusedPrefix > 100)
    }

    @Test func lineStartRestartMatchesAFreshScanForEveryEdit() throws {
        let source = "a \\begin{x}\r\n\\end{x} \\foo{\n{\\bar}\r\nlast \\end{abc\n"
        let replacements = ["}", "{", "\n", "\r", "\\", "x", "", "\\end{q}"]
        let length = source.utf16.count
        for lower in 0...length {
            for width in [0, 1, 2] where lower + width <= length {
                for replacement in replacements {
                    let outcome = try incremental(.lineStart, source, edit: lower..<(lower + width),
                                                  with: replacement)
                    #expect(outcome.incremental == outcome.fresh,
                            "edit \(lower)..<\(lower + width) with \(replacement.debugDescription)")
                }
            }
        }
    }

    @Test func lineStartHelperHandlesTheDocumentEdges() {
        #expect(RestartAndConvergeTokenizer<GrammarDrivenLexer>.lineStart(before: 0, in: "abc") == 0)
        #expect(RestartAndConvergeTokenizer<GrammarDrivenLexer>.lineStart(before: 2, in: "abc") == 0)
        #expect(RestartAndConvergeTokenizer<GrammarDrivenLexer>.lineStart(before: 5, in: "ab\ncd") == 3)
        // An edit at the start of a line also rescans the previous line.
        #expect(RestartAndConvergeTokenizer<GrammarDrivenLexer>.lineStart(before: 3, in: "ab\ncd") == 0)
        // Between the CR and LF of a CRLF pair: the pair itself is rescanned.
        #expect(RestartAndConvergeTokenizer<GrammarDrivenLexer>.lineStart(before: 4, in: "ab\r\ncd") == 3)
    }
}
