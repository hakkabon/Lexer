import XCTest
import IncrementalParsing
import Lexer

final class RestartAndConvergeEvidenceTests: XCTestCase {
    func testFullScanPublishesOnlyTokenCounts() {
        let metrics = RestartAndConvergeMetrics(scannedUTF16Length: 100,
            generatedTokenCount: 9, reusedPrefixTokenCount: 0, reusedSuffixTokenCount: 0,
            converged: false, incremental: false)
        XCTAssertEqual(metrics.incrementalEvidence, .init(strategy: .full,
            measurements: [.init(dimension: .tokens, reused: 0, rebuilt: 9,
                                 strategy: "full-tokenization")]))
    }

    func testEmptyInputPreservesTheScannerEOFConvention() {
        // A scanner may emit an EOF token for empty input. Do not subtract it
        // here or synthesize it when a producer reports no tokens.
        for count in [0, 1] {
            let metrics = RestartAndConvergeMetrics(scannedUTF16Length: 0,
                generatedTokenCount: count, reusedPrefixTokenCount: 0, reusedSuffixTokenCount: 0,
                converged: false, incremental: false)
            XCTAssertEqual(metrics.incrementalEvidence, .init(strategy: .full,
                measurements: [.init(dimension: .tokens, reused: 0, rebuilt: count,
                                     strategy: "full-tokenization")]))
        }
    }

    func testPrefixAndSuffixReuseShareOneDimension() {
        let metrics = RestartAndConvergeMetrics(scannedUTF16Length: 6,
            generatedTokenCount: 3, reusedPrefixTokenCount: 2, reusedSuffixTokenCount: 4,
            converged: true, incremental: true)
        XCTAssertEqual(metrics.incrementalEvidence, .init(strategy: .incremental,
            measurements: [.init(dimension: .tokens, reused: 6, rebuilt: 3,
                                 strategy: "restart-and-converge")]))
    }

    func testScanningToEOFStillReportsIncrementalPrefixReuse() {
        let metrics = RestartAndConvergeMetrics(scannedUTF16Length: 90,
            generatedTokenCount: 7, reusedPrefixTokenCount: 2, reusedSuffixTokenCount: 0,
            converged: false, incremental: true)
        XCTAssertEqual(metrics.incrementalEvidence, .init(strategy: .incremental,
            measurements: [.init(dimension: .tokens, reused: 2, rebuilt: 7,
                                 strategy: "restart-and-converge")]))
    }
}
