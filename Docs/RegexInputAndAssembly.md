# Regex input and output assembly

GrammarDrivenLexer prepares an immutable Foundation input with
`NSString(string:)` for scans starting at source offset zero. Restarted scans
retain the direct bridge: their short windows do not justify preparing the whole
input. A direct Swift String bridge can leave regex
ICU callbacks translating UTF-16 positions through native UTF-8 storage on each
match. The prepared value retains the whole source: the matcher still uses the
same absolute ranges, anchoring options and lookaround context. There is no source
slice or offset rebasing. Already-prepared immutable Cocoa inputs can reuse their
backing value; native inputs may require a transient materialization.

GrammarDrivenLexer's diagnostics have nondecreasing start/end bounds: each
consumed token or trivia range emits at most one diagnostic. An internal producer
contract allows
binary-boundary assembly for those diagnostics. External scanners retain the
conservative diagnostic policy and need no new public conformance or API.

Tokens, elements and diagnostics remain flat arrays. Reused suffix values still
relocate, including edits with no UTF-16 length change. Earlier output snapshots
remain immutable. Diagnostic assembly reduces intermediate buffers and prefix copies;
it does not make output construction sublinear or remove all allocation. An
element-buffer rewrite was evaluated and dropped because the consumer timings
did not establish a steady-update benefit.

## Validation

Run `swift test`. RegexArrayRegressionTests compares matching with Foundation's
original full-source regex API, including anchors, lookaround, decomposed Unicode,
emoji, CRLF and nonzero restart positions. The edit campaign checks ordered and
fallback scanners, scanners declining convergence, unterminated trivia, diagnostics,
source positions, retained snapshots and clearing the output.

## Component benchmark

```sh
LEXER_REGEX_ARRAY_BENCHMARK=1 \
LEXER_REGEX_ARRAY_LABEL=local \
LEXER_REGEX_ARRAY_OUTPUT=/tmp/regex-arrays.json \
swift test -c release --filter RegexArrayBenchmarkTests
```

Full scans compare native/Cocoa ASCII and Unicode inputs at approximately 64 and
256 KiB. Six scans discard the first observation. Incremental assembly uses
trivia-rich and diagnostic-rich ASCII fixtures, with alternating insert/delete
edits at 10% and 90%; nine updates discard the first observation. The output
records source sizes, stream counts and scanned UTF-16 lengths as well as samples.
Fresh-scan and retained-snapshot checks run outside the timing interval.

These are component timings, not whole-editor latency. Native input preparation
can allocate additional transient storage; peak memory has not been profiled.
ModEdit's projection campaign also measures cold initial construction and steady
updates through the language-kit consumer.
