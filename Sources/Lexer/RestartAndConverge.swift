/// A UTF-16 position at which a restartable lexer is in its normal state.
public struct LexicalPosition: Sendable, Equatable {
    public let offset: Int
    public let line: Int
    public let column: Int

    public init(offset: Int, line: Int, column: Int) {
        precondition(offset >= 0 && line >= 1 && column >= 1)
        self.offset = offset
        self.line = line
        self.column = column
    }

    public static let start = LexicalPosition(offset: 0, line: 1, column: 1)
}

/// One replacement expressed in UTF-16 code units.
public struct IncrementalLexerEdit: Sendable, Equatable {
    public let baseRevision: UInt64?
    public let replacedRange: Range<Int>
    public let replacementLength: Int

    public init(baseRevision: UInt64? = nil, replacedRange: Range<Int>,
                replacementLength: Int) {
        precondition(replacedRange.lowerBound >= 0 && replacementLength >= 0)
        self.baseRevision = baseRevision
        self.replacedRange = replacedRange
        self.replacementLength = replacementLength
    }
}

/// A significant token that can participate in restart-and-converge reuse.
public protocol IncrementalLexicalToken: Sendable {
    associatedtype Kind: Sendable & Equatable

    var incrementalID: String { get }
    var incrementalKind: Kind { get }
    var incrementalLexeme: String { get }
    var incrementalRange: Range<Int> { get }
    var incrementalPosition: LexicalPosition { get }
    /// The scanner's normal-state position immediately after this token.
    var incrementalEndPosition: LexicalPosition { get }
    var incrementalIsEndOfInput: Bool { get }

    func relocated(by delta: Int, from oldAnchor: Self, to newAnchor: Self) -> Self
}

/// Trivia or other lossless lexical evidence retained beside parser tokens.
public protocol IncrementalLexicalElement: Sendable {
    var incrementalID: String { get }
    /// The significant token represented by this element, or `nil` for trivia.
    var incrementalTokenID: String? { get }
    var incrementalRange: Range<Int> { get }

    func relocated(by delta: Int,
                   from oldAnchor: LexicalPosition,
                   to newAnchor: LexicalPosition) -> Self
}

/// A source-located lexer diagnostic that can be shifted with a reused suffix.
public protocol IncrementalLexicalDiagnostic: Sendable {
    var incrementalRange: Range<Int> { get }
    func relocated(by delta: Int) -> Self
}

public struct RestartableLexicalScan<Token: IncrementalLexicalToken,
                                     Element: IncrementalLexicalElement,
                                     Diagnostic: IncrementalLexicalDiagnostic>: Sendable {
    public let tokens: [Token]
    public let elements: [Element]
    public let diagnostics: [Diagnostic]
    public let scannedEnd: Int
    public let stoppedForConvergence: Bool

    public init(tokens: [Token], elements: [Element], diagnostics: [Diagnostic],
                scannedEnd: Int, stoppedForConvergence: Bool) {
        self.tokens = tokens
        self.elements = elements
        self.diagnostics = diagnostics
        self.scannedEnd = scannedEnd
        self.stoppedForConvergence = stoppedForConvergence
    }
}

/// How far before an edit an incremental lexer must re-scan.
///
/// An old token that ends before an edit is only reusable if scanning from its
/// start in the new text would produce the same token. That is not implied by
/// the token ending first: a maximal-munch rule can look past its own lexeme.
/// Typing the final `}` of `\end{abc` turns the three tokens `\end`, `{`,
/// `abc` into one token that starts three tokens before the edit.
public enum LexicalRestartPolicy: Sendable, Equatable {
    /// Restart after the last token that ended strictly before the edit.
    ///
    /// Correct only for scanners whose tokens never depend on text beyond
    /// their own lexeme, other than a single adjacent growing token.
    case tokenBoundary

    /// Restart at the start of the line that holds the edit (or, for an edit
    /// at the start of a line, the previous line, so a line break can also
    /// grow).
    ///
    /// Correct whenever no lexeme and no rule's lookahead crosses a line
    /// break, which holds for most line-oriented languages (LaTeX, Markdown
    /// inline text, DOT statements).
    case lineStart

    /// Rescan the document when matching can depend on unbounded surrounding
    /// text. A matching token alone cannot prove that the suffix is reusable.
    case fullScan
}

public protocol RestartableLexer: Sendable {
    associatedtype Token: IncrementalLexicalToken
    associatedtype Element: IncrementalLexicalElement
    associatedtype Diagnostic: IncrementalLexicalDiagnostic

    /// True when elements have nonempty, nonoverlapping ranges in source order,
    /// and each token's corresponding element, if present, starts at the token.
    static var hasOrderedElementRanges: Bool { get }

    /// Scan from a known-normal boundary. Call `shouldStopBefore` before
    /// appending a token so the matching token can be reused with the suffix.
    func scan(text: String, from position: LexicalPosition, revision: UInt64,
              shouldStopBefore: ((Token) -> Bool)?)
        -> RestartableLexicalScan<Token, Element, Diagnostic>

    /// Where incremental re-scanning may start. Defaults to `.tokenBoundary`.
    var restartPolicy: LexicalRestartPolicy { get }
}

public extension RestartableLexer {
    static var hasOrderedElementRanges: Bool { false }

    /// The conservative-for-existing-scanners default; see `LexicalRestartPolicy`.
    var restartPolicy: LexicalRestartPolicy { .tokenBoundary }
}

/// Internal optimization contract for producers owned by this module. Both
/// diagnostic range bounds are nondecreasing in full and restarted scans.
/// External scanners retain the conservative path and need no new API.
protocol SourceOrderedDiagnosticLexer {}

public struct IncrementalLexicalOutput<Token: IncrementalLexicalToken,
                                      Element: IncrementalLexicalElement,
                                      Diagnostic: IncrementalLexicalDiagnostic>: Sendable {
    public let tokens: [Token]
    public let elements: [Element]
    public let diagnostics: [Diagnostic]

    public init(tokens: [Token], elements: [Element], diagnostics: [Diagnostic]) {
        self.tokens = tokens
        self.elements = elements
        self.diagnostics = diagnostics
    }
}

public struct RestartAndConvergeMetrics: Sendable, Equatable {
    public let scannedUTF16Length: Int
    public let generatedTokenCount: Int
    public let reusedPrefixTokenCount: Int
    public let reusedSuffixTokenCount: Int
    public let converged: Bool
    public let incremental: Bool

    public init(scannedUTF16Length: Int, generatedTokenCount: Int,
                reusedPrefixTokenCount: Int, reusedSuffixTokenCount: Int,
                converged: Bool, incremental: Bool) {
        self.scannedUTF16Length = scannedUTF16Length
        self.generatedTokenCount = generatedTokenCount
        self.reusedPrefixTokenCount = reusedPrefixTokenCount
        self.reusedSuffixTokenCount = reusedSuffixTokenCount
        self.converged = converged
        self.incremental = incremental
    }
}

public struct RestartAndConvergeResult<Token: IncrementalLexicalToken,
                                      Element: IncrementalLexicalElement,
                                      Diagnostic: IncrementalLexicalDiagnostic>: Sendable {
    public let revision: UInt64
    public let output: IncrementalLexicalOutput<Token, Element, Diagnostic>
    public let metrics: RestartAndConvergeMetrics
}

/// Generic incremental tokenization for a single document.
///
/// The coordinator owns reuse policy and state. A language scanner only needs
/// to restart at a supplied normal-state position and honor a stop predicate.
public struct RestartAndConvergeTokenizer<Scanner: RestartableLexer>: Sendable {
    public typealias Token = Scanner.Token
    public typealias Element = Scanner.Element
    public typealias Diagnostic = Scanner.Diagnostic

    private struct State: Sendable {
        let revision: UInt64
        let text: String
        let output: IncrementalLexicalOutput<Token, Element, Diagnostic>
    }

    var scanner: Scanner
    private var previous: State?

    public init(scanner: Scanner) {
        self.scanner = scanner
    }

    public mutating func tokenize(revision: UInt64, text: String,
                                  edit: IncrementalLexerEdit? = nil)
        -> RestartAndConvergeResult<Token, Element, Diagnostic> {
        guard let old = previous,
              let edit,
              revision > old.revision,
              edit.baseRevision == nil || edit.baseRevision == old.revision,
              isConsistent(edit: edit, oldText: old.text, newText: text) else {
            return fullTokenize(revision: revision, text: text)
        }

        let oldTokens = old.output.tokens
        // The text before the edit is identical in the old and new documents,
        // so the policy's boundary can be found in the new text.
        let reusableEnd: Int
        let strict: Bool
        switch scanner.restartPolicy {
        case .fullScan:
            return fullTokenize(revision: revision, text: text)
        case .tokenBoundary:
            // Rescan a token ending exactly at the edit because it can grow.
            reusableEnd = edit.replacedRange.lowerBound
            strict = true
        case .lineStart:
            reusableEnd = Self.lineStart(before: edit.replacedRange.lowerBound, in: text)
            strict = false
        }
        let prefixCount = oldTokens.endOfOrderedPrefix {
            guard !$0.incrementalIsEndOfInput else { return false }
            return strict ? $0.incrementalRange.upperBound < reusableEnd
                          : $0.incrementalRange.upperBound <= reusableEnd
        }
        let prefix = oldTokens.prefix(prefixCount)
        let restart = prefix.last?.incrementalEndPosition ?? .start

        let delta = edit.replacementLength - edit.replacedRange.count
        let newEditEnd = edit.replacedRange.lowerBound + edit.replacementLength
        // Both streams are ordered by source offset. Each candidate advances
        // this cursor, so a small edit need not index the entire document.
        var oldIndex = prefixCount
        var convergedOldIndex: Int?
        var convergencePair: (new: Token, old: Token)?

        let scanned = scanner.scan(
            text: text, from: restart, revision: revision
        ) { newToken in
            guard newToken.incrementalRange.lowerBound >= newEditEnd else { return false }
            let oldLocation = newToken.incrementalRange.lowerBound - delta
            while oldIndex < oldTokens.count,
                  oldTokens[oldIndex].incrementalRange.lowerBound < oldLocation {
                oldIndex += 1
            }
            guard oldIndex < oldTokens.count,
                  oldTokens[oldIndex].incrementalRange.lowerBound == oldLocation else { return false }
            let oldToken = oldTokens[oldIndex]
            guard oldToken.incrementalKind == newToken.incrementalKind,
                  oldToken.incrementalLexeme == newToken.incrementalLexeme else {
                return false
            }
            convergedOldIndex = oldIndex
            convergencePair = (newToken, oldToken)
            return true
        }

        // Keep one destination buffer per stream. Relocation still runs for
        // every retained suffix item, including edits that only change lines.
        let suffixCount = convergedOldIndex.map { oldTokens.count - $0 } ?? 0
        var tokens: [Token] = []
        tokens.reserveCapacity(prefixCount + scanned.tokens.count + suffixCount)
        tokens.append(contentsOf: prefix)
        tokens.append(contentsOf: scanned.tokens)

        let oldElements = old.output.elements
        var elements: [Element]
        if Scanner.hasOrderedElementRanges {
            let end = oldElements.endOfOrderedPrefix { $0.incrementalRange.upperBound <= restart.offset }
            elements = Array(oldElements[..<end])
        } else {
            elements = oldElements.filter { $0.incrementalRange.upperBound <= restart.offset }
        }
        if let oldIndex = convergedOldIndex, let pair = convergencePair {
            for token in oldTokens[oldIndex...] {
                tokens.append(token.relocated(by: delta, from: pair.old, to: pair.new))
            }

            let oldPosition = pair.old.incrementalPosition
            let newPosition = pair.new.incrementalPosition
            let anchorOffset = pair.old.incrementalRange.lowerBound
            let elementIndex: Int
            if Scanner.hasOrderedElementRanges {
                // At EOF this returns endIndex when the scanner omits an EOF element.
                elementIndex = oldElements.endOfOrderedPrefix { $0.incrementalRange.lowerBound < anchorOffset }
            } else {
                let anchorID = pair.old.incrementalID
                elementIndex = oldElements.firstIndex { $0.incrementalTokenID == anchorID }
                    ?? oldElements.firstIndex { $0.incrementalRange.lowerBound >= anchorOffset }
                    ?? oldElements.endIndex
            }
            elements.reserveCapacity(elements.count + scanned.elements.count
                                     + (oldElements.count - elementIndex))
            elements.append(contentsOf: scanned.elements)
            for element in oldElements[elementIndex...] {
                elements.append(element.relocated(by: delta, from: oldPosition, to: newPosition))
            }
        } else {
            elements.append(contentsOf: scanned.elements)
        }

        let oldDiagnostics = old.output.diagnostics
        var diagnostics: [Diagnostic]
        if Scanner.self is SourceOrderedDiagnosticLexer.Type {
            let prefixEnd = oldDiagnostics.endOfOrderedPrefix {
                $0.incrementalRange.upperBound <= restart.offset
            }
            let suffixStart = convergencePair.map { pair in
                oldDiagnostics.endOfOrderedPrefix {
                    $0.incrementalRange.lowerBound < pair.old.incrementalRange.lowerBound
                }
            } ?? oldDiagnostics.endIndex
            diagnostics = []
            diagnostics.reserveCapacity(prefixEnd + scanned.diagnostics.count
                                        + oldDiagnostics.count - suffixStart)
            diagnostics.append(contentsOf: oldDiagnostics.prefix(prefixEnd))
            diagnostics.append(contentsOf: scanned.diagnostics)
            for diagnostic in oldDiagnostics[suffixStart...] {
                diagnostics.append(diagnostic.relocated(by: delta))
            }
        } else {
            // No ordering assumption for external scanners. Keep their existing
            // prefix/new/suffix policy, including the original provider order.
            let prefix = oldDiagnostics.filter { $0.incrementalRange.upperBound <= restart.offset }
            diagnostics = prefix + scanned.diagnostics
            if let pair = convergencePair {
                diagnostics.append(contentsOf: oldDiagnostics
                    .filter { $0.incrementalRange.lowerBound >= pair.old.incrementalRange.lowerBound }
                    .map { $0.relocated(by: delta) })
            }
        }

        let output = IncrementalLexicalOutput(
            tokens: tokens, elements: elements, diagnostics: diagnostics)
        previous = State(revision: revision, text: text, output: output)
        return RestartAndConvergeResult(
            revision: revision,
            output: output,
            metrics: RestartAndConvergeMetrics(
                scannedUTF16Length: max(0, scanned.scannedEnd - restart.offset),
                generatedTokenCount: scanned.tokens.count,
                reusedPrefixTokenCount: prefix.count,
                reusedSuffixTokenCount: suffixCount,
                converged: scanned.stoppedForConvergence,
                incremental: true))
    }

    public mutating func reset() { previous = nil }

    /// Replaces lexical semantics and discards cached tokens. Returns the
    /// number of significant tokens that were invalidated.
    @discardableResult
    public mutating func replaceScanner(_ scanner: Scanner) -> Int {
        let removed = previous?.output.tokens.count ?? 0
        self.scanner = scanner
        previous = nil
        return removed
    }

    var cachedTokenCount: Int { previous?.output.tokens.count ?? 0 }

    mutating func replaceScannerPreservingCache(_ scanner: Scanner) {
        self.scanner = scanner
    }

    private mutating func fullTokenize(revision: UInt64, text: String)
        -> RestartAndConvergeResult<Token, Element, Diagnostic> {
        let scanned = scanner.scan(
            text: text, from: .start, revision: revision, shouldStopBefore: nil)
        let output = IncrementalLexicalOutput(
            tokens: scanned.tokens,
            elements: scanned.elements,
            diagnostics: scanned.diagnostics)
        previous = State(revision: revision, text: text, output: output)
        return RestartAndConvergeResult(
            revision: revision,
            output: output,
            metrics: RestartAndConvergeMetrics(
                scannedUTF16Length: text.utf16.count,
                generatedTokenCount: scanned.tokens.count,
                reusedPrefixTokenCount: 0,
                reusedSuffixTokenCount: 0,
                converged: false,
                incremental: false))
    }

    /// The UTF-16 offset of the start of the line containing the character
    /// before `offset` (offset 0 when there is none).
    static func lineStart(before offset: Int, in text: String) -> Int {
        guard offset > 0 else { return 0 }
        let utf16 = text.utf16
        guard offset <= utf16.count else { return 0 }
        var index = utf16.index(utf16.startIndex, offsetBy: offset - 1)
        var position = offset - 1
        // `index` is on the character before the edit. Walk back to just
        // after the previous line break (CR, LF or the CRLF pair).
        while position > 0 {
            let previous = utf16.index(before: index)
            let unit = utf16[previous]
            if unit == 0x0A || unit == 0x0D { break }
            index = previous
            position -= 1
        }
        return position
    }

    private func isConsistent(edit: IncrementalLexerEdit,
                              oldText: String, newText: String) -> Bool {
        let oldLength = oldText.utf16.count
        return edit.replacedRange.upperBound <= oldLength
            && oldLength - edit.replacedRange.count + edit.replacementLength
                == newText.utf16.count
    }
}

private extension Array {
    /// Binary search for the first item after the contiguous matching prefix.
    func endOfOrderedPrefix(where matches: (Element) -> Bool) -> Int {
        var lower = startIndex
        var upper = endIndex
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if matches(self[middle]) {
                lower = middle + 1
            } else {
                upper = middle
            }
        }
        return lower
    }
}
