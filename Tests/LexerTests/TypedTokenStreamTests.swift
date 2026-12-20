import XCTest
import Grammar
import Lexer

final class TypedTokenStreamTests: XCTestCase {
    private func stream(_ source: String, _ spans: [Range<Int>]) throws -> TypedTokenStream<Range<Int>> {
        try TypedTokenStream(source: source, tokens: spans, range: { $0 },
                             terminal: { _ in Terminal(string: "CATEGORY") })
    }

    func testScalarBoundariesTriviaGapsAndCRLF() throws {
        let source = "😀\r\ne\u{301} x"
        let stream = try self.stream(source, [0..<2, 4..<5, 5..<6, 7..<8])
        XCTAssertEqual(stream.count, 4)
        let projected = try stream.terminals()
        XCTAssertEqual(projected.map { String(source[$0.range]) }, ["😀", "e", "\u{301}", "x"])
        XCTAssertTrue(projected.allSatisfy { $0.terminal == Terminal(string: "CATEGORY") })
    }

    func testRejectsInvalidBoundsSurrogateSplitsAndOrdering() {
        for spans in [[-1..<0], [0..<4], [0..<1], [1..<2], [2..<3, 0..<2], [0..<2, 0..<2]] {
            XCTAssertThrowsError(try stream("😀x", spans))
        }
        // Validate all tokens, not just the last one's endpoint.
        XCTAssertThrowsError(try stream("😀x", [0..<1, 2..<3]))
    }

    func testEmptyStreamsAndExplicitZeroWidthEOF() throws {
        XCTAssertEqual(try stream("", []).count, 0)
        let stream = try self.stream("x", [0..<1, 1..<1])
        XCTAssertTrue(try stream.terminal(at: 1).range.isEmpty)
        XCTAssertThrowsError(try stream.terminal(at: -1))
        XCTAssertThrowsError(try stream.terminal(at: 2))
    }

    func testPreservesTheCallersDeferredLexicalError() throws {
        enum Failure: Error { case invalidToken }
        let stream = try TypedTokenStream(source: "?", tokens: [0..<1], range: { $0 },
            terminal: { _ -> Terminal in throw Failure.invalidToken })
        XCTAssertEqual(stream.count, 1)
        XCTAssertThrowsError(try stream.terminal(at: 0)) { error in
            XCTAssertTrue(error is Failure)
        }
    }
}
