import XCTest
@testable import SmartCode

/// A growing answer replaces only its end; the result must be the same as building the whole text again.
@MainActor
final class StreamingTextTests: XCTestCase {
    private let answer = """
    # Titel

    Ein Absatz mit **fettem Text** und `Code`, der über mehrere Zeilen läuft.

    - erster Punkt
    - zweiter *Punkt*
    - dritter Punkt

    ## Weiter

    1. eins
    2. zwei

    > Zitat

    Letzter Absatz mit einem [Link](https://example.org) und Schluss.
    """

    func testEveryStepEqualsTheFullText() {
        let style = MarkdownAttributed.Style()
        let storage = NSMutableAttributedString()
        var partial = 0, steps = 0
        for end in stride(from: 3, through: answer.count, by: 3) {
            let blocks = MarkdownParser.parse(String(answer.prefix(end)))
            guard !blocks.isEmpty else { continue }
            let quick = MarkdownAttributed.text(blocks, style: style, keep: false)
            let full = MarkdownAttributed.build(blocks, style: style)
            XCTAssertTrue(quick.isEqual(to: full), "built in parts, \(end) characters")
            steps += 1
            if let start = SelectableTextView.changedFrom(storage, quick) {
                partial += 1
                XCTAssertGreaterThan(start, 0)
                storage.replaceCharacters(in: NSRange(location: start, length: storage.length - start),
                                          with: quick.attributedSubstring(from: NSRange(location: start, length: quick.length - start)))
            } else {
                storage.setAttributedString(quick)
            }
            XCTAssertTrue(storage.isEqual(to: full), "replaced in parts, \(end) characters")
        }
        XCTAssertGreaterThan(partial, steps / 2, "most steps touch only the end")
    }

    func testDifferentTextsAreReplacedCompletely() {
        XCTAssertNil(SelectableTextView.changedFrom(NSAttributedString(string: "eins\nzwei"), NSAttributedString(string: "drei\nvier")))
        XCTAssertNil(SelectableTextView.changedFrom(NSAttributedString(), NSAttributedString(string: "neu")))
    }
}
