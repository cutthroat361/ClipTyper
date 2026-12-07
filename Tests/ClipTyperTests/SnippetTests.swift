import XCTest
@testable import ClipTyper

final class SnippetTests: XCTestCase {
    func testDisplayNameUsesTheNameWhenSet() {
        XCTAssertEqual(snippetDisplayName(Snippet(name: "  Restart spooler ", text: "x")),
                       "Restart spooler")
    }

    func testDisplayNameFallsBackToTheFirstLine() {
        let snippet = Snippet(name: "", text: "\n  Get-Service spooler  \nRestart-Service spooler")
        XCTAssertEqual(snippetDisplayName(snippet), "Get-Service spooler")
    }

    func testDisplayNameOfAnEmptySnippet() {
        XCTAssertEqual(snippetDisplayName(Snippet(name: " ", text: " \n ")), "Untitled")
    }

    func testSnippetsSurviveSavingAndLoading() {
        let list = [Snippet(name: "a", text: "one\ntwo"), Snippet(name: "", text: "привет\t$x")]
        XCTAssertEqual(decodeSnippets(encodeSnippets(list)), list)
    }

    func testUnreadableDataGivesNoSnippets() {
        XCTAssertEqual(decodeSnippets(nil), [])
        XCTAssertEqual(decodeSnippets(Data("not json".utf8)), [])
    }

    func testSavingAddsNewSnippetsAndReplacesExistingOnes() {
        var first = Snippet(name: "a", text: "1")
        let second = Snippet(name: "b", text: "2")
        var list = upserting(first, into: [])
        list = upserting(second, into: list)
        first.text = "changed"
        list = upserting(first, into: list)
        XCTAssertEqual(list.map { $0.name }, ["a", "b"])
        XCTAssertEqual(list[0].text, "changed")
    }
}
