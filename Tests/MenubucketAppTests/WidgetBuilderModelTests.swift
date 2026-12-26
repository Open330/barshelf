import BarShelfBuilder
import MenubucketCore
import XCTest
@testable import MenubucketApp

/// Create follows the data it is shown, and forgets results of text that has
/// since changed.
@MainActor
final class WidgetBuilderModelTests: XCTestCase {
    private func model() -> WidgetBuilderModel { WidgetBuilderModel(existingGroups: []) }

    private func waitForTest(_ model: WidgetBuilderModel) async throws {
        for _ in 0 ..< 1_000 where model.testRunning {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertFalse(model.testRunning)
    }

    func testDisplayFollowsTheData() {
        let model = model()
        model.selectSource(.pastedJSON)
        model.setPastedJSON(#"{"value": 42}"#)
        XCTAssertEqual(model.displayKind, .value)
        XCTAssertEqual(model.valuePath, "value")
        model.setPastedJSON(#"[{"name": "a"}]"#)
        XCTAssertEqual(model.displayKind, .list)
        model.setPastedJSON("42")
        XCTAssertEqual(model.displayKind, .text)
    }

    func testAChosenDisplayStays() {
        let model = model()
        model.selectSource(.pastedJSON)
        model.displayKind = .table
        model.setPastedJSON(#"{"value": 42}"#)
        XCTAssertEqual(model.displayKind, .table)
        // A source that cannot show it ends the choice.
        model.selectSource(.staticText)
        XCTAssertEqual(model.displayKind, .text)
        model.selectSource(.pastedJSON)
        XCTAssertEqual(model.displayKind, .value)
    }

    func testNewDataReplacesFilledFieldsButNotChosenOnes() {
        let model = model()
        model.selectSource(.pastedJSON)
        model.setPastedJSON(#"[{"name": "a", "state": "ok"}]"#)
        XCTAssertEqual(model.listField, "name")
        model.setPastedJSON(#"[{"title": "a"}]"#)
        XCTAssertEqual(model.listField, "title")
        XCTAssertEqual(model.tableColumns.map(\.field), ["title"])
        model.listField = "nested.path"
        model.setPastedJSON(#"[{"other": "a"}]"#)
        XCTAssertEqual(model.listField, "nested.path")
    }

    func testAPlainObjectFromAScriptShowsAsAValue() async throws {
        let model = model()
        model.selectSource(.shellScript)
        model.runTest()
        XCTAssertTrue(model.testRunning)
        try await waitForTest(model)
        XCTAssertEqual(model.displayKind, .value)
        XCTAssertEqual(model.valuePath, "value")
    }

    /// macOS words a failed connection in the user's language, so the code has
    /// to come along for the explanation to recognise it. Port 1 on this Mac
    /// refuses the connection.
    func testAFailedFetchSaysTheServerWasNotReached() async throws {
        let model = model()
        model.selectSource(.httpJSON)
        model.httpURL = "https://127.0.0.1:1/x?key=not-a-real-key"
        model.fetchHTTPPreview()
        try await waitForTest(model)
        let error = try XCTUnwrap(model.testError)
        XCTAssertTrue(error.contains("NSURLErrorDomain -1004"), error)
        XCTAssertFalse(error.contains("not-a-real-key"), error)
        XCTAssertEqual(ErrorExplainer.explain(error, context: .test).kind, .networkUnreachable)
    }

    func testATableWithoutColumnsSaysHowToAddOne() {
        let model = model()
        model.selectSource(.command)
        model.commandText = "/usr/bin/true"
        model.displayKind = .table
        model.name = "Table without columns"
        let hint = "The table has no columns yet. Choose Add column, then pick a field for it."
        guard case let .failure(preview) = model.previewTree() else { return XCTFail("no hint in the preview") }
        XCTAssertEqual(preview, hint)
        XCTAssertTrue(model.canCreate)
        model.create()
        XCTAssertNil(model.createdPath)
        XCTAssertEqual(model.createError, hint)
    }

    func testEditingTheScriptDropsItsResult() async throws {
        let model = model()
        model.selectSource(.shellScript)
        model.runTest()
        try await waitForTest(model)
        XCTAssertFalse(model.testOutput.isEmpty)
        model.scriptText = "echo changed"
        XCTAssertTrue(model.testOutput.isEmpty)
        XCTAssertFalse(model.isCommandJSON)

        // A run still going when the text changes reports nothing.
        model.scriptText = "sleep 0.3; echo old"
        model.runTest()
        model.scriptText = "sleep 1; echo new"
        XCTAssertFalse(model.testRunning)
        model.runTest()
        try await waitForTest(model)
        XCTAssertEqual(model.testOutput.trimmingCharacters(in: .whitespacesAndNewlines), "new")
    }

    func testAnotherSourceStartsItsFieldChoicesAfresh() {
        let model = model()
        model.selectSource(.pastedJSON)
        model.setPastedJSON(#"[{"name": "a"}]"#)
        model.listSecondaryField = "name"
        model.filterEnabled = true
        model.sortField = "name"
        model.rowActionKind = .copy
        model.selectSource(.command)
        XCTAssertEqual(model.listField, "")
        XCTAssertEqual(model.listSecondaryField, "")
        XCTAssertFalse(model.filterEnabled)
        XCTAssertEqual(model.sortField, "")
        XCTAssertEqual(model.rowActionKind, .none)
    }

    func testAnotherTemplateStartsTheDisplayAfresh() throws {
        let model = model()
        model.applyCommandTemplate(try XCTUnwrap(WidgetBuilderModel.commandTemplates.first))
        model.displayKind = .meter
        model.applyCommandTemplate(try XCTUnwrap(WidgetBuilderModel.commandTemplates.last))
        XCTAssertEqual(model.displayKind, .list)
        model.useSampleJSON()
        XCTAssertEqual(model.displayKind, .list)
    }

    func testAnEmptyHeaderRowKeepsTheResult() {
        let model = model()
        model.selectSource(.httpJSON)
        model.useSampleJSON()
        model.httpHeaders.append(.init())
        XCTAssertFalse(model.testOutput.isEmpty)
        model.httpHeaders[0].key = "Accept"
        XCTAssertTrue(model.testOutput.isEmpty)
    }

    func testCreateOffersNoActionThatCannotWork() {
        XCTAssertFalse(WidgetBuilderModel.RowActionKind.offered.contains(.openFile))
    }

    func testAnUnfinishedWidgetIsKeptUntilDiscarded() {
        let draft = CreateDraft()
        let untouched = draft.current(existingGroups: [])
        XCTAssertFalse(draft.current(existingGroups: []) === untouched)

        let begun = draft.current(existingGroups: ["One"])
        begun.commandText = "uptime"
        let kept = draft.current(existingGroups: ["One", "Two"])
        XCTAssertTrue(kept === begun)
        XCTAssertEqual(kept.existingGroups, ["One", "Two"])
        draft.discard()
        XCTAssertFalse(draft.current(existingGroups: []) === begun)
    }

    func testRowsNamingTheSameIDStayApart() throws {
        let json = #"""
        [{"type":"text","id":"row"},{"type":"text","id":"row"},{"type":"text","id":"row#2"},
         {"type":"text"},{"type":"text","id":"row"}]
        """#
        let nodes = try JSONDecoder().decode([UINode].self, from: Data(json.utf8))
        let ids = siblingIDs(nodes)
        XCTAssertEqual(Set(ids).count, nodes.count)
        XCTAssertEqual(ids.first, "row")
        XCTAssertEqual(ids[3], "#3")
    }
}
