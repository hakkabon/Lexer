import Foundation
import Grammar
import IncrementalParsing
import Testing
@testable import Lexer

@Suite("Grammar-driven lexer")
struct GrammarDrivenLexerTests {
    private var specification: LexicalSpecification {
        LexicalSpecification(rules: [
            .init(name: "IF", matcher: .caseInsensitiveLiteral("if"), priority: 0),
            .init(name: "ASSIGN", matcher: .literal(":="), priority: 1),
            .init(name: "IDENTIFIER",
                  matcher: .regularExpression("[A-Za-z_][A-Za-z0-9_]*"), priority: 2),
            .init(name: "NUMBER", matcher: .regularExpression("[0-9]+"), priority: 2),
            .init(name: "WHITESPACE", matcher: .regularExpression("\\s+"),
                  channel: .trivia, priority: 3),
            .init(name: "BLOCK_COMMENT", matcher: .blockComment(open: "/*", close: "*/"),
                  channel: .trivia, priority: 3),
        ])
    }

    @Test func maximalMunchRetainsLosslessTriviaAndUsesUTF16() throws {
        let scanner = try GrammarDrivenLexer(specification: specification)
        let source = "IF iffy /* note */ := 2"
        let result = scanner.scan(
            text: source, from: .start, revision: 1, shouldStopBefore: nil)

        #expect(result.tokens.map(\.kind) == [
            "IF", "IDENTIFIER", "ASSIGN", "NUMBER", "$EOF",
        ])
        #expect(result.elements.map(\.lexeme).joined() == source)
        #expect(result.elements.contains {
            if case .trivia("BLOCK_COMMENT") = $0.kind { true } else { false }
        })

        let invalid = scanner.scan(
            text: "🙂", from: .start, revision: 2, shouldStopBefore: nil)
        #expect(invalid.tokens.first?.range == 0..<2)
        #expect(invalid.diagnostics.first?.range == 0..<2)
    }

    @Test func artifactScannerParticipatesInRestartAndConverge() throws {
        var tokenizer = RestartAndConvergeTokenizer(
            scanner: try GrammarDrivenLexer(specification: specification))
        let first = tokenizer.tokenize(revision: 1, text: "if alpha := 1")
        let second = tokenizer.tokenize(
            revision: 2, text: "if beta := 1",
            edit: IncrementalLexerEdit(
                baseRevision: 1, replacedRange: 3..<8, replacementLength: 4))

        #expect(second.metrics.incremental)
        #expect(second.metrics.converged)
        #expect(second.metrics.reusedPrefixTokenCount == 1)
        #expect(second.metrics.reusedSuffixTokenCount > 0)
        #expect(second.output.tokens.last { $0.kind == "NUMBER" }?.id
            == first.output.tokens.last { $0.kind == "NUMBER" }?.id)
    }

    @Test func retainedElementBoundariesAgreeWithFreshScan() throws {
        let scanner = try GrammarDrivenLexer(specification: specification)
        let source = "if /* note */ @ 42 "
        for offset in 0...source.utf16.count {
            var tokenizer = RestartAndConvergeTokenizer(scanner: scanner)
            let original = tokenizer.tokenize(revision: 1, text: source)
            var edited = source
            edited.insert("x", at: edited.index(edited.startIndex, offsetBy: offset))
            let result = tokenizer.tokenize(revision: 2, text: edited, edit: .init(
                replacedRange: offset..<offset, replacementLength: 1))
            let fresh = scanner.scan(text: edited, from: .start, revision: 2, shouldStopBefore: nil)
            #expect(result.output.elements.map(\.range) == fresh.elements.map(\.range))
            #expect(result.output.elements.map(\.lexeme) == fresh.elements.map(\.lexeme))
            #expect(result.output.elements.map(\.kind) == fresh.elements.map(\.kind))
            if offset == 0 {
                #expect(result.output.elements.last?.id == original.output.elements.last?.id)
            }
        }
    }

    @Test func unicodeLexemesKeepCoordinatesAndIdentityAcrossRelocation() throws {
        let scanner = try GrammarDrivenLexer(specification: .init(rules: [
            .init(name: "TEXT", matcher: .regularExpression("[^\\r\\n@]+"), priority: 0),
            .init(name: "NL", matcher: .regularExpression("\\r\\n|[\\r\\n]"), channel: .trivia, priority: 1)
        ]), restartPolicy: .lineStart)
        let source = "é e\u{301} 👩🏽‍💻\r\n漢字@\nend"
        var tokenizer = RestartAndConvergeTokenizer(scanner: scanner)
        let original = tokenizer.tokenize(revision: 1, text: source)
        #expect(original.output.elements.map(\.lexeme).joined().utf8.elementsEqual(source.utf8))
        for element in original.output.elements {
            let literal = (source as NSString).substring(with: NSRange(element.range))
            #expect(element.lexeme.utf16.elementsEqual(literal.utf16))
        }
        let prefix = "prefix\n"
        let changed = tokenizer.tokenize(revision: 2, text: prefix + source,
            edit: .init(baseRevision: 1, replacedRange: 0..<0, replacementLength: prefix.utf16.count))
        let fresh = scanner.scan(text: prefix + source, from: .start, revision: 2, shouldStopBefore: nil)
        #expect(changed.metrics.converged)
        #expect(changed.metrics.reusedSuffixTokenCount > 0)
        #expect(changed.output.tokens.count == fresh.tokens.count)
        for (retained, expected) in zip(changed.output.tokens, fresh.tokens) {
            #expect(retained.kind == expected.kind)
            #expect(retained.range == expected.range)
            #expect(retained.position == expected.position)
            #expect(retained.endPosition == expected.endPosition)
            #expect(retained.lexeme.utf8.elementsEqual(expected.lexeme.utf8))
        }
        #expect(changed.output.tokens.last?.id == original.output.tokens.last?.id)
        #expect(changed.output.diagnostics.map(\.range) == fresh.diagnostics.map(\.range))
        #expect(changed.output.elements.map(\.lexeme).joined().utf16.elementsEqual((prefix + source).utf16))
    }

    @Test func unterminatedDelimitedTriviaProducesBoundedDiagnostic() throws {
        let scanner = try GrammarDrivenLexer(specification: specification)
        let result = scanner.scan(
            text: "if /* open", from: .start, revision: 1,
            shouldStopBefore: nil)

        #expect(result.diagnostics.map(\.message) == ["Unterminated BLOCK_COMMENT"])
        #expect(result.diagnostics[0].range == 3..<10)
    }

    @Test func productionOnlyGrammarChangeRetainsLexicalCache() throws {
        let old = grammar(identifierPattern: "[a-z]+", extraProduction: false)
        let changed = grammar(identifierPattern: "[a-z]+", extraProduction: true)
        var tokenizer = RestartAndConvergeTokenizer(
            scanner: try GrammarDrivenLexer(grammar: old, restartPolicy: .lineStart))
        let initial = tokenizer.tokenize(revision: 1, text: "alpha")

        let evidence = try tokenizer.apply(
            grammarChange: old.changeSet(to: changed),
            targetGrammar: changed)

        #expect(tokenizer.scanner.restartPolicy == .lineStart)
        #expect(evidence.strategy == .incremental)
        #expect(evidence.measurements.first { $0.dimension == .tokens }?.reused
            == initial.output.tokens.count)
        #expect(evidence.measurements.first {
            $0.dimension == .grammarProductions
        } != nil)
    }

    @Test func lexicalGrammarChangeDiscardsCachedTokenization() throws {
        let old = grammar(identifierPattern: "[a-z]+", extraProduction: false)
        let changed = grammar(identifierPattern: "[A-Za-z]+", extraProduction: false)
        var tokenizer = RestartAndConvergeTokenizer(
            scanner: try GrammarDrivenLexer(grammar: old))
        _ = tokenizer.tokenize(revision: 1, text: "alpha")

        let evidence = try tokenizer.apply(
            grammarChange: old.changeSet(to: changed),
            targetGrammar: changed)
        let next = tokenizer.tokenize(revision: 2, text: "Alpha")

        #expect(evidence.strategy == .fallback)
        #expect(evidence.fallback?.code == "lexer.grammarChange")
        #expect(evidence.measurements.first {
            $0.dimension == .tokens
        }?.removed ?? 0 > 0)
        #expect(!next.metrics.incremental)
    }

    private func grammar(
        identifierPattern: String,
        extraProduction: Bool
    ) -> Grammar {
        var productions = [Production(
            goal: "S", rule: [.terminal("IDENTIFIER")])]
        if extraProduction {
            productions.append(.init(goal: "Unused", rule: [.terminal("unused")]))
        }
        var grammar = Grammar(
            productions: productions, start: "S", lexicalTokens: [:])
        grammar.lexicalSpecification = .init(rules: [
            .init(name: "IDENTIFIER", matcher: .regularExpression(identifierPattern)),
        ])
        return grammar
    }
}
