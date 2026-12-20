import IncrementalParsing

public extension RestartAndConvergeMetrics {
    /// Shared operational evidence for one lexical run. Prefix and suffix reuse
    /// cover disjoint regions of the same token stream, so their counts add.
    /// Counts retain the scanner's EOF convention; trivia and scanned UTF-16
    /// units are not mixed into the token dimension.
    ///
    /// An incremental run need not converge: it may scan to EOF while retaining
    /// a prefix. The execution strategy therefore follows `incremental`, not
    /// `converged`, preserving evidence from both successful and malformed edits.
    var incrementalEvidence: IncrementalExecutionEvidence {
        .init(
            strategy: incremental ? .incremental : .full,
            measurements: [.init(
                dimension: .tokens,
                reused: reusedPrefixTokenCount + reusedSuffixTokenCount,
                rebuilt: generatedTokenCount,
                strategy: incremental ? "restart-and-converge" : "full-tokenization")])
    }
}
