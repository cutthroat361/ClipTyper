import XCTest
import Carbon.HIToolbox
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

    // MARK: Shortcuts

    func testTheFirstNineSnippetsGetControlOptionDigits() {
        let labels = (0..<9).compactMap { snippetShortcut(at: $0) }.map(shortcutLabel)
        XCTAssertEqual(labels, ["⌃⌥1", "⌃⌥2", "⌃⌥3", "⌃⌥4", "⌃⌥5", "⌃⌥6", "⌃⌥7", "⌃⌥8", "⌃⌥9"])
        XCTAssertEqual(snippetShortcut(at: 0)?.keyCode, UInt32(kVK_ANSI_1))
        XCTAssertEqual(snippetShortcut(at: 8)?.keyCode, UInt32(kVK_ANSI_9))
    }

    func testOnlyNineSnippetsHaveShortcuts() {
        XCTAssertNil(snippetShortcut(at: 9))
        XCTAssertNil(snippetShortcut(at: -1))
    }

    // MARK: Order

    func testMovingASnippetUpAndDown() {
        let a = Snippet(name: "a", text: "1"), b = Snippet(name: "b", text: "2"), c = Snippet(name: "c", text: "3")
        let list = [a, b, c]
        XCTAssertEqual(movingSnippet(id: c.id, by: -1, in: list).map { $0.name }, ["a", "c", "b"])
        XCTAssertEqual(movingSnippet(id: a.id, by: 1, in: list).map { $0.name }, ["b", "a", "c"])
    }

    func testMovingPastEitherEndChangesNothing() {
        let a = Snippet(name: "a", text: "1"), b = Snippet(name: "b", text: "2")
        XCTAssertEqual(movingSnippet(id: a.id, by: -1, in: [a, b]), [a, b])
        XCTAssertEqual(movingSnippet(id: b.id, by: 1, in: [a, b]), [a, b])
        XCTAssertEqual(movingSnippet(id: UUID(), by: 1, in: [a, b]), [a, b])
    }

    // MARK: Backup

    func testBackupSurvivesExportAndImport() throws {
        let list = [Snippet(name: "a", text: "one\ntwo"), Snippet(name: "", text: "привет\t$x / C:\\Temp")]
        let data = try XCTUnwrap(encodeSnippetBackup(list))
        XCTAssertEqual(decodeSnippetBackup(data), list)
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(json.contains("\"format\" : \"ClipTyper snippets\""))
        XCTAssertTrue(json.contains("\"version\" : 1"))
    }

    func testAPlainListOfSnippetsCanBeImported() throws {
        let list = [Snippet(name: "a", text: "1")]
        let data = try XCTUnwrap(encodeSnippets(list))
        XCTAssertEqual(decodeSnippetBackup(data), list)
    }

    func testOtherFilesAreNotReadAsBackups() {
        XCTAssertNil(decodeSnippetBackup(Data("not json".utf8)))
        XCTAssertNil(decodeSnippetBackup(Data("{\"name\": \"package\"}".utf8)))
        let other = #"{"format": "Something else", "version": 1, "snippets": []}"#
        XCTAssertNil(decodeSnippetBackup(Data(other.utf8)))
    }

    func testImportAddsNewUpdatesChangedAndKeepsTheRest() {
        let kept = Snippet(name: "kept", text: "1")
        var changed = Snippet(name: "changed", text: "2")
        let same = Snippet(name: "same", text: "3")
        let list = [kept, changed, same]

        changed.text = "2, edited elsewhere"
        let added = Snippet(name: "new", text: "4")
        let merge = mergingSnippets([changed, same, added], into: list)

        XCTAssertEqual(merge.snippets.map { $0.name }, ["kept", "changed", "same", "new"])
        XCTAssertEqual(merge.snippets[1].text, "2, edited elsewhere")
        XCTAssertEqual(merge.added, 1)
        XCTAssertEqual(merge.updated, 1)
        XCTAssertEqual(merge.unchanged, 1)
        XCTAssertEqual(snippetImportSummary(merge), "Imported 3 snippets: 1 new, 1 updated, 1 already here")
    }

    func testImportSummaryForOneAndForNone() {
        let one = mergingSnippets([Snippet(name: "a", text: "1")], into: [])
        XCTAssertEqual(snippetImportSummary(one), "Imported 1 snippet: 1 new")
        XCTAssertEqual(snippetImportSummary(mergingSnippets([], into: [])), "The file has no snippets")
    }
}
