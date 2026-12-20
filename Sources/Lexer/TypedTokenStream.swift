import Grammar

public enum TypedTokenStreamError: Error, Equatable {
    case invalidPosition(Int)
    case invalidRange(token: Int)
    case unorderedRange(token: Int)
}

/// Adapts a language's token values without prescribing its token vocabulary.
/// EOF filtering and lexical-error policy remain with the caller. Source gaps
/// (for trivia) are allowed; token spans must be ordered and non-overlapping.
public struct TypedTokenStream<Token>: TokenStream {
    public let source: String
    public let tokens: [Token]
    private let sourceLength: Int
    private let tokenRange: (Token) -> Range<Int>
    private let tokenTerminal: (Token) throws -> Terminal

    /// Projections must describe stable token values for the lifetime of the stream.
    /// Validate every UTF-16 span, including Unicode-scalar boundaries, in one
    /// forward pass. A token may split a grapheme cluster at a scalar boundary.
    /// No second token array or per-token String.Index table is materialized.
    public init(source: String, tokens: [Token],
                range: @escaping (Token) -> Range<Int>,
                terminal: @escaping (Token) throws -> Terminal) throws {
        self.source = source
        self.tokens = tokens
        self.tokenRange = range
        self.tokenTerminal = terminal
        let utf16 = source.utf16
        sourceLength = utf16.count
        var previousEnd = 0
        var cursor = utf16.startIndex
        for (ordinal, token) in tokens.enumerated() {
            let span = range(token)
            guard span.lowerBound >= 0, span.upperBound <= sourceLength else {
                throw TypedTokenStreamError.invalidRange(token: ordinal)
            }
            guard span.lowerBound >= previousEnd else {
                throw TypedTokenStreamError.unorderedRange(token: ordinal)
            }
            cursor = utf16.index(cursor, offsetBy: span.lowerBound - previousEnd)
            guard cursor.samePosition(in: source.unicodeScalars) != nil else {
                throw TypedTokenStreamError.invalidRange(token: ordinal)
            }
            cursor = utf16.index(cursor, offsetBy: span.count)
            guard cursor.samePosition(in: source.unicodeScalars) != nil else {
                throw TypedTokenStreamError.invalidRange(token: ordinal)
            }
            previousEnd = span.upperBound
        }
    }

    public var count: Int { tokens.count }

    public func terminal(at position: Int) throws -> (terminal: Terminal, range: Range<String.Index>) {
        guard tokens.indices.contains(position) else {
            throw TypedTokenStreamError.invalidPosition(position)
        }
        let token = tokens[position]
        let span = tokenRange(token)
        guard span.lowerBound >= 0, span.upperBound <= sourceLength else {
            throw TypedTokenStreamError.invalidRange(token: position)
        }
        // Resolve against this stream's source, never indices borrowed from another
        // String. Scalar checks also protect against an unstable custom projection.
        guard let lower = String.Index(utf16Offset: span.lowerBound, in: source)
                .samePosition(in: source.unicodeScalars),
              let upper = String.Index(utf16Offset: span.upperBound, in: source)
                .samePosition(in: source.unicodeScalars) else {
            throw TypedTokenStreamError.invalidRange(token: position)
        }
        return (try tokenTerminal(token), lower..<upper)
    }
}
