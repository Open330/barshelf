import Carbon.HIToolbox
import AppKit
import JavaScriptCore
import SwiftUI
import XCTest
@testable import MenubucketApp
@testable import BarShelfAutomation

@MainActor
final class AutomationTests: XCTestCase {
    func testTapRecoveryReplacesMissingPortButKeepsHealthyHeldKeys() throws {
        var enabled = false
        var releases = 0
        var replacements = 0
        var enables = 0
        try AutomationTapRecovery.recover(valid: false, enabled: { enabled },
            releaseKeys: { releases += 1 }, replace: { replacements += 1; enabled = true },
            enable: { enables += 1 })
        XCTAssertEqual(replacements, 1)
        XCTAssertEqual(releases, 1)
        try AutomationTapRecovery.recover(valid: true, enabled: { enabled },
            releaseKeys: { releases += 1 }, replace: { replacements += 1 },
            enable: { enables += 1 })
        XCTAssertEqual(releases, 1, "healthy watchdog checks must preserve held key-up routing")
        XCTAssertEqual(replacements, 1)
        XCTAssertEqual(enables, 0)
        enabled = false
        try AutomationTapRecovery.recover(valid: true, enabled: { enabled },
            releaseKeys: { releases += 1 }, replace: { replacements += 1 },
            enable: { enables += 1; enabled = true })
        XCTAssertEqual(releases, 2)
        XCTAssertEqual(replacements, 1)
        XCTAssertEqual(enables, 1)
    }

    func testTapRecoveryReportsReplacementFailureAndUnsuccessfulReenable() {
        XCTAssertThrowsError(try AutomationTapRecovery.recover(valid: false, enabled: { false },
            releaseKeys: {}, replace: { throw AutomationFailure("tap creation failed") }, enable: {}))
        XCTAssertThrowsError(try AutomationTapRecovery.recover(valid: true, enabled: { false },
            releaseKeys: {}, replace: {}, enable: {}))
    }

    func testRuntimeFailureClearsActiveIndicatorAndPreservesSavedEnabledIntent() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("automation.json")
        let engine = StubEngine()
        let controller = AutomationController(fileURL: url, makeEngine: { _ in engine },
            isTrusted: { true }, hammerspoonRunning: { false })
        XCTAssertTrue(controller.apply(source: AutomationScript.example, enabled: true))
        engine.runtimeFailed?("tap recovery failed")
        XCTAssertFalse(controller.isRunning)
        XCTAssertEqual(controller.message, "tap recovery failed")
        XCTAssertTrue(controller.stoppedByItself)
        let config = try JSONDecoder().decode(AutomationController.Configuration.self, from: Data(contentsOf: url))
        XCTAssertTrue(config.enabled)
        controller.startAtLaunch()
        XCTAssertTrue(controller.isRunning)
        XCTAssertNil(controller.message)
        XCTAssertFalse(controller.stoppedByItself, "it runs again")
        engine.runtimeFailed?("tap recovery failed")
        XCTAssertTrue(controller.stoppedByItself)
        controller.disable()
        XCTAssertFalse(controller.stoppedByItself, "turned off by hand")
    }

    /// Fixing the script of an extension that stopped starts it again; if it
    /// still cannot start, the edit is kept and it still says it stopped.
    func testSavingTheScriptOfAStoppedExtension() throws {
        let url = try savedExtension(enabled: true)
        var trusted = false
        let controller = AutomationController(fileURL: url, makeEngine: { _ in StubEngine() },
                                              isTrusted: { trusted }, hammerspoonRunning: { false })
        controller.startAtLaunch()
        let edited = AutomationScript.example + "\n// edited"
        XCTAssertTrue(controller.saveScript(edited))
        XCTAssertTrue(controller.stoppedByItself)
        let saved = try JSONDecoder().decode(AutomationController.Configuration.self, from: Data(contentsOf: url))
        XCTAssertEqual(saved.source, edited)
        XCTAssertTrue(saved.enabled)
        trusted = true
        XCTAssertTrue(controller.saveScript(edited + "!"))
        XCTAssertTrue(controller.isRunning)
        XCTAssertFalse(controller.stoppedByItself)
        controller.disable()
    }

    /// A first try without permission is not something that stopped.
    func testAnExtensionThatNeverRanDidNotStop() throws {
        let controller = AutomationController(fileURL: try savedExtension(enabled: false), makeEngine: { _ in StubEngine() },
                                              isTrusted: { false }, hammerspoonRunning: { false })
        XCTAssertFalse(controller.apply(source: AutomationScript.example, enabled: true))
        XCTAssertNotNil(controller.message)
        XCTAssertFalse(controller.stoppedByItself)
    }

    /// Saved as on, but macOS does not allow it at launch.
    func testASavedExtensionThatCannotStartReportsIt() throws {
        let controller = AutomationController(fileURL: try savedExtension(enabled: true), makeEngine: { _ in StubEngine() },
                                              isTrusted: { false }, hammerspoonRunning: { false })
        XCTAssertFalse(controller.stoppedByItself)
        controller.startAtLaunch()
        XCTAssertTrue(controller.stoppedByItself)
    }

    func testExampleCompilesAndCallbacksPreserveScreenAndDirection() throws {
        let script = try AutomationScript(source: AutomationScript.example)
        XCTAssertEqual(script.bindings.count, 6)
        XCTAssertEqual(script.remap?.keyboardTypes, [91])
        XCTAssertEqual(script.remap?.keys, [34: 126, 38: 123, 40: 125, 37: 124])
        var commands: [String] = []
        script.command = { name, value in commands.append("\(name):\(value.toString()!)") }
        for index in script.bindings.indices { script.invoke(index) }
        XCTAssertEqual(commands, ["mouse:2", "mouse:1", "window:2", "window:1", "rotate:backward", "rotate:forward"])
    }

    func testJavaScriptClosuresRetainStateAcrossPresses() throws {
        let script = try AutomationScript(source: """
        let n = 0;
        barshelf.bind(["ctrl"], "i", () => barshelf.moveMouseToScreen(++n));
        """)
        var targets: [Int32] = []
        script.command = { _, value in targets.append(value.toInt32()) }
        script.invoke(0)
        script.invoke(0)
        XCTAssertEqual(targets, [1, 2])
    }

    func testInvalidScriptsAndTopLevelEffectsAreRejected() {
        for source in [
            "barshelf.bind([", "hs.window.focusedWindow()", "barshelf.moveMouseToScreen(2)",
            "barshelf.bind(['alt'], 'i', 'not a function')",
            "barshelf.bind(['alt'], 'i', () => {}); barshelf.bind(['opt'], 'i', () => {});",
            "barshelf.remapFn({keyboardTypes: [], keys: {i:'up'}})",
            "barshelf.remapFn({keyboardTypes: [91], keys: {i:'up', 'ㅑ':'down'}})",
            "barshelf.remapFn({keyboardTypes: [91.5], keys: {i:'up'}})",
            "barshelf.remapFn({keyboardTypes: [91], keys: {i:'banana'}})",
            "// no registrations"
        ] { XCTAssertThrowsError(try AutomationScript(source: source), source) }
    }

    func testCallbackErrorIsReportedAndNextPressStillWorks() throws {
        let script = try AutomationScript(source: """
        let first = true;
        barshelf.bind(["alt"], "i", () => {
          if (first) { first = false; throw new Error('deliberate'); }
          barshelf.moveMouseToScreen(2);
        });
        """)
        var message: String?
        var called = false
        script.report = { message = $0 }
        script.command = { _, _ in called = true }
        script.invoke(0)
        XCTAssertTrue(message?.contains("deliberate") == true)
        script.invoke(0)
        XCTAssertTrue(called)
    }

    func testSelectNextInputSourceDispatchesOnlyInsideCallback() throws {
        let script = try AutomationScript(source: "barshelf.bind(['cmd'], 'space', () => barshelf.selectNextInputSource());")
        var commands: [String] = []
        script.command = { name, _ in commands.append(name) }
        script.invoke(0)
        XCTAssertEqual(commands, ["inputSource"])
        XCTAssertThrowsError(try AutomationScript(source: "barshelf.selectNextInputSource()"))
    }

    func testNextInputSourceWrapsAndRecoversFromUnlistedCurrent() {
        let ids = ["com.apple.keylayout.ABC", "com.apple.inputmethod.Korean.2SetKorean"]
        XCTAssertEqual(AutomationInputSource.next(after: ids[0], in: ids), ids[1])
        XCTAssertEqual(AutomationInputSource.next(after: ids[1], in: ids), ids[0])
        XCTAssertEqual(AutomationInputSource.next(after: "com.apple.CharacterPaletteIM", in: ids), ids[0])
        XCTAssertNil(AutomationInputSource.next(after: ids[0], in: [ids[0]]))
    }

    func testNativeActionFailureReachesJavaScriptErrorHandler() throws {
        let script = try AutomationScript(source: "barshelf.bind(['alt'], 'i', () => barshelf.moveMouseToScreen(2));")
        script.command = { _, _ in throw AutomationFailure("Native operation failed") }
        var message: String?
        script.report = { message = $0 }
        script.invoke(0)
        XCTAssertTrue(message?.contains("Native operation failed") == true)
    }

    func testCurrentLuaProfileImportsWithoutChangingBindings() throws {
        let result = try HammerspoonImporter.convert(HammerspoonImporter.referenceSource)
        let script = try AutomationScript(source: result.script)
        let expected = try AutomationScript(source: AutomationScript.example)
        XCTAssertEqual(script.bindings.map(\.combination), expected.bindings.map(\.combination))
        XCTAssertEqual(script.remap, expected.remap)
        XCTAssertTrue(result.summary.contains("6 shortcuts"))
    }

    func testLuaImportPreservesCustomShortcutsKeyboardTypesAndTargets() throws {
        let lua = HammerspoonImporter.referenceSource
            .replacingOccurrences(of: "{ 91 }", with: "{ 91, 40 }")
            .replacingOccurrences(of: "moveMouseToScreen(2)", with: "moveMouseToScreen(3)")
            .replacingOccurrences(of: "{\"alt\", \"shift\"}, \"i\"", with: "{'ctrl', 'shift'}, 'o'")
        let script = try AutomationScript(source: HammerspoonImporter.convert(lua).script)
        XCTAssertEqual(script.remap?.keyboardTypes, [91, 40])
        XCTAssertEqual(script.bindings[0].combination, try HotkeyGrammar.parse("ctrl+shift+o").get())
        var screen: Int32?
        script.command = { _, value in screen = value.toInt32() }
        script.invoke(0)
        XCTAssertEqual(screen, 3)
    }

    func testLuaImportAcceptsCommentsAndWhitespace() throws {
        let lua = "--[[ a block comment ]]\n" + HammerspoonImporter.referenceSource
            .replacingOccurrences(of: "\n", with: "\n-- a comment\n  ")
        XCTAssertNoThrow(try HammerspoonImporter.convert(lua))
    }

    func testLuaImportRejectsExtraCodeAndModifiedHelpers() {
        let original = HammerspoonImporter.referenceSource
        for lua in [
            original + "\nhs.alert.show('extra behavior')",
            original.replacingOccurrences(of: "window:focus()", with: "window:close()"),
            original.replacingOccurrences(of: "moveMouseToScreen(2)", with: "moveMouseToScreen(2) hs.alert.show('extra')"),
            original.replacingOccurrences(of: "{ 91 }", with: "{ getKeyboardType() }"),
            original.replacingOccurrences(of: "i = \"up\"", with: "i = \"down\"") // conflicting Hangul alias
        ] { XCTAssertThrowsError(try HammerspoonImporter.convert(lua)) }
    }

    func testPhysicalFnMappingRetainsKeyUpAfterFnReleaseAndRepeat() throws {
        let config = try XCTUnwrap(AutomationScript(source: AutomationScript.example).remap)
        var state = AutomationRemapState()
        XCTAssertEqual(state.target(code: 34, keyboard: 91, down: true, fn: true, configuration: config), 126)
        XCTAssertEqual(state.target(code: 34, keyboard: 91, down: true, fn: false, configuration: config), 126)
        XCTAssertEqual(state.target(code: 34, keyboard: 91, down: false, fn: false, configuration: config), 126)
        XCTAssertTrue(state.held.isEmpty)
        XCTAssertNil(state.target(code: 34, keyboard: 91, down: true, fn: false, configuration: config))
    }

    func testExternalKeyboardDoesNotConsumeInternalKeyUp() throws {
        let config = try XCTUnwrap(AutomationScript(source: AutomationScript.example).remap)
        var state = AutomationRemapState()
        XCTAssertEqual(state.target(code: 38, keyboard: 91, down: true, fn: true, configuration: config), 123)
        XCTAssertNil(state.target(code: 38, keyboard: 40, down: false, fn: true, configuration: config))
        XCTAssertNil(state.target(code: 38, keyboard: 40, down: true, fn: true, configuration: config))
        XCTAssertEqual(state.target(code: 38, keyboard: 91, down: false, fn: false, configuration: config), 123)
    }

    func testScreenCoordinatesIncludeDisplaysAboveAndLeftOfPrimary() {
        XCTAssertEqual(AutomationGeometry.quartz(CGRect(x: -1920, y: 1080, width: 1920, height: 1080), primaryHeight: 1080),
                       CGRect(x: -1920, y: -1080, width: 1920, height: 1080))
    }

    func testMovingWindowPreservesProportionsAndClampsToUsableArea() {
        let source = CGRect(x: 0, y: 25, width: 1000, height: 800)
        let target = CGRect(x: -2000, y: -1000, width: 2000, height: 1600)
        XCTAssertEqual(AutomationGeometry.movedFrame(CGRect(x: 100, y: 125, width: 400, height: 300), from: source, to: target),
                       CGRect(x: -1800, y: -800, width: 800, height: 600))
        XCTAssertEqual(AutomationGeometry.movedFrame(CGRect(x: -100, y: -100, width: 1500, height: 1200), from: source, to: target), target)
    }

    /// Two displays of different sizes, the second below or left of the first.
    func testWindowMovedToAnotherDisplayAndBackEndsWhereItWas() {
        let laptop = CGRect(x: 0, y: 33, width: 1470, height: 923)
        for other in [CGRect(x: 1470, y: -400, width: 2560, height: 1415), CGRect(x: -1080, y: 200, width: 1080, height: 1895)] {
            for window in [CGRect(x: 100, y: 133, width: 700, height: 500),
                           CGRect(x: 770, y: 456, width: 700, height: 500), laptop] {
                let there = AutomationGeometry.movedFrame(window, from: laptop, to: other)
                XCTAssertTrue(other.insetBy(dx: -0.01, dy: -0.01).contains(there), "\(there) leaves \(other)")
                XCTAssertEqual(AutomationGeometry.screenIndex(for: there, screens: [laptop, other]), 1)
                let back = AutomationGeometry.movedFrame(there, from: other, to: laptop)
                XCTAssertEqual(back.minX, window.minX, accuracy: 0.01)
                XCTAssertEqual(back.minY, window.minY, accuracy: 0.01)
                XCTAssertEqual(back.width, window.width, accuracy: 0.01)
                XCTAssertEqual(back.height, window.height, accuracy: 0.01)
            }
        }
    }

    func testSpanningWindowBelongsToDisplayWithLargestIntersection() {
        XCTAssertEqual(AutomationGeometry.screenIndex(for: CGRect(x: 800, y: 100, width: 900, height: 600), screens: [
            CGRect(x: 0, y: 0, width: 1000, height: 800), CGRect(x: 1000, y: 0, width: 1000, height: 800)
        ]), 1)
    }

    func testWindowCycleWrapsBothDirections() {
        XCTAssertEqual(AutomationGeometry.nextWindow(current: 2, count: 3, forward: true), 0)
        XCTAssertEqual(AutomationGeometry.nextWindow(current: 0, count: 3, forward: false), 2)
        XCTAssertEqual(AutomationGeometry.nextWindow(current: nil, count: 3, forward: true), 0)
        XCTAssertNil(AutomationGeometry.nextWindow(current: 0, count: 1, forward: true))
    }

    func testDisabledScriptPersistsAndInvalidReplacementPreservesIt() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("automation.json")
        let controller = AutomationController(fileURL: url)
        let script = "barshelf.bind(['ctrl'], 'i', () => moveMouseToScreen(1));"
        XCTAssertTrue(controller.apply(source: script, enabled: false))
        XCTAssertFalse(controller.apply(source: "invalid !!!", enabled: false))
        XCTAssertEqual(controller.source, script)
        let restored = AutomationController(fileURL: url)
        XCTAssertEqual(restored.source, script)
        XCTAssertFalse(restored.isRunning)
    }

    func testUnsavedDraftOutlivesTheEditorAndClearsWhenItMatchesTheSavedScript() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let controller = AutomationController(fileURL: folder.appendingPathComponent("automation.json"))
        let saved = "barshelf.bind(['ctrl'], 'i', () => moveMouseToScreen(1));"
        XCTAssertTrue(controller.apply(source: saved, enabled: false))
        XCTAssertNil(controller.draft)

        // An edit is held by the controller, so a settings page that is left
        // and rebuilt shows it again instead of the saved script.
        controller.setDraft(saved + "\n// edit")
        XCTAssertEqual(controller.draft, saved + "\n// edit")
        XCTAssertEqual(controller.source, saved, "a draft is not saved")

        controller.setDraft(saved)
        XCTAssertNil(controller.draft, "text equal to the saved script is no draft")
    }

    func testImportIsOnlyADraftAndDoesNotOverwriteSavedSourceOrOriginal() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("init.lua")
        try HammerspoonImporter.referenceSource.write(to: url, atomically: true, encoding: .utf8)
        let controller = AutomationController(fileURL: folder.appendingPathComponent("automation.json"))
        let original = controller.source
        XCTAssertNotNil(controller.importFile(url))
        XCTAssertEqual(controller.source, original)
        XCTAssertEqual(try String(contentsOf: url), HammerspoonImporter.referenceSource)
        XCTAssertFalse(controller.isRunning)
    }

    private final class StubEngine: AutomationRunning {
        var report: ((String) -> Void)?
        var permissionLost: (() -> Void)?
        var runtimeFailed: ((String) -> Void)?
        var inputSourceStatusChanged: ((AutomationInputSource.Status) -> Void)?
        var starts = 0
        var stops = 0
        var failure = false
        func start() throws {
            starts += 1
            if failure { throw AutomationFailure("Shortcut conflict") }
        }
        func stop() { stops += 1 }
    }

    func testRegistrationFailureRestoresPreviousRuntimeAndSavedSource() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = StubEngine()
        let second = StubEngine()
        second.failure = true
        var engines = [first, second]
        let url = folder.appendingPathComponent("automation.json")
        let controller = AutomationController(fileURL: url, makeEngine: { _ in engines.removeFirst() },
                                              isTrusted: { true }, hammerspoonRunning: { false })
        XCTAssertTrue(controller.apply(source: AutomationScript.example, enabled: true))
        let saved = try Data(contentsOf: url)
        XCTAssertFalse(controller.apply(source: "barshelf.bind(['ctrl'], 'i', () => moveMouseToScreen(1));", enabled: true))
        XCTAssertTrue(controller.isRunning)
        XCTAssertEqual(first.starts, 2)
        XCTAssertEqual(first.stops, 1)
        XCTAssertEqual(second.stops, 1)
        XCTAssertEqual(try Data(contentsOf: url), saved)
        XCTAssertEqual(controller.source, AutomationScript.example)
        controller.disable()
        XCTAssertFalse(controller.isRunning)
    }

    func testRevokingPermissionStopsRuntimeAndPersistsDisabledState() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let engine = StubEngine()
        let url = folder.appendingPathComponent("automation.json")
        let controller = AutomationController(fileURL: url, makeEngine: { _ in engine },
                                              isTrusted: { true }, hammerspoonRunning: { false })
        XCTAssertTrue(controller.apply(source: AutomationScript.example, enabled: true))
        engine.permissionLost?()
        XCTAssertFalse(controller.isRunning)
        XCTAssertTrue(controller.stoppedByItself)
        XCTAssertEqual(engine.stops, 1)
        let config = try JSONDecoder().decode(AutomationController.Configuration.self, from: Data(contentsOf: url))
        XCTAssertFalse(config.enabled)
        // A restart still says so, until it is turned off by hand.
        func relaunched() -> AutomationController {
            AutomationController(fileURL: url, makeEngine: { _ in engine }, isTrusted: { false }, hammerspoonRunning: { false })
        }
        XCTAssertTrue(relaunched().stoppedByItself)
        XCTAssertEqual(relaunched().message, AutomationController.permissionLostMessage)
        relaunched().disable()
        XCTAssertFalse(relaunched().stoppedByItself)
    }

    private func savedExtension(enabled: Bool) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("automation.json")
        try JSONEncoder().encode(AutomationController.Configuration(source: AutomationScript.example, enabled: enabled)).write(to: url)
        return url
    }

    /// The panel stays open after macOS allowed BarShelf; the person can take
    /// the permission away again right beside it.
    func testThePanelNoticesThePermissionBeingTakenAwayAndGivenBack() {
        var trusted = false
        var heard: [Bool] = []
        let panel = AccessibilityHelper(isTrusted: { trusted }, allowsRemapping: { trusted })
        panel.startWatching { heard.append($0) }
        defer { panel.close() }
        trusted = true
        panel.check()
        XCTAssertTrue(panel.isTrusted)
        XCTAssertTrue(panel.allowsRemapping)
        XCTAssertEqual(heard, [true])
        XCTAssertTrue(panel.isWatching, "a panel that stopped looking would go on saying BarShelf is allowed")
        trusted = false
        panel.check()
        XCTAssertFalse(panel.isTrusted)
        XCTAssertFalse(panel.allowsRemapping)
        XCTAssertEqual(heard, [true, false])
        trusted = true
        panel.check()
        panel.check()
        XCTAssertTrue(panel.isTrusted)
        XCTAssertEqual(heard, [true, false, true], "each change is told once")
    }

    /// Opened while allowed, the panel is short; losing the permission makes
    /// it taller, and its buttons went under the Dock.
    func testAPanelThatGrowsStaysAboveTheDock() {
        let visible = NSRect(x: 0, y: 70, width: 1024, height: 668)
        XCTAssertEqual(AccessibilityHelper.origin(keeping: NSRect(x: 600, y: 0, width: 400, height: 315), inside: visible),
                       NSPoint(x: 600, y: 70))
        XCTAssertEqual(AccessibilityHelper.origin(keeping: NSRect(x: 900, y: 300, width: 400, height: 200), inside: visible),
                       NSPoint(x: 624, y: 300))
        let moved = NSRect(x: 100, y: 200, width: 400, height: 300)
        XCTAssertEqual(AccessibilityHelper.origin(keeping: moved, inside: visible), moved.origin, "left where the person put it")
        XCTAssertEqual(AccessibilityHelper.origin(keeping: NSRect(x: 0, y: 0, width: 400, height: 900), inside: visible).y, -162,
                       "too tall: the title bar stays in reach")
    }

    /// "Could not move window" is not a mistake in the script. It said
    /// "Error: … (line 27)" for a script of five lines.
    func testWhatBarShelfCouldNotDoIsNotReportedAsAScriptError() throws {
        let script = try AutomationScript(source: "barshelf.bind(['alt'], 'u', () => moveWindowToScreen(1)); barshelf.bind(['alt'], 'i', () => { throw new Error('mine'); });")
        var reports: [String] = []
        script.report = { reports.append($0) }
        script.command = { _, _ in throw AutomationFailure("Could not move window.") }
        script.invoke(0)
        XCTAssertEqual(reports, ["Could not move window."])
        script.invoke(1)
        XCTAssertEqual(reports.count, 2)
        XCTAssertTrue(reports[1].contains("Error: mine"), "a script's own error keeps its kind and line")
    }

    func testAPanelOpenedWhileAllowedKeepsWatching() {
        var trusted = true
        let panel = AccessibilityHelper(isTrusted: { trusted }, allowsRemapping: { trusted })
        panel.startWatching()
        defer { panel.close() }
        XCTAssertTrue(panel.isWatching)
        trusted = false
        panel.check()
        XCTAssertFalse(panel.isTrusted)
        panel.close()
        XCTAssertFalse(panel.isWatching)
    }

    /// Losing the permission turns the extension off. Once it is back, "no
    /// longer allows" is wrong, and saying nothing leaves it off unexplained.
    func testPermissionGivenBackAfterALossSaysToTurnTheExtensionOn() throws {
        var trusted = true
        let engine = StubEngine()
        let controller = AutomationController(fileURL: try savedExtension(enabled: true), makeEngine: { _ in engine },
                                              isTrusted: { trusted }, hammerspoonRunning: { false })
        controller.startAtLaunch()
        trusted = false
        engine.permissionLost?()
        let lost = try XCTUnwrap(controller.message)
        controller.permissionMayHaveChanged()
        XCTAssertEqual(controller.message, lost, "still not allowed: the message is still right")
        controller.presentAccessibilityHelper = { allowed in trusted = true; allowed(true) }
        controller.requestAccessibility()
        XCTAssertFalse(controller.isRunning, "it was turned off; the person turns it on")
        let back = try XCTUnwrap(controller.message, "the extension is off and nothing says so")
        XCTAssertNotEqual(back, lost)
        trusted = false
        controller.permissionMayHaveChanged()
        XCTAssertEqual(controller.message, lost)
        trusted = true
        XCTAssertTrue(controller.apply(source: controller.source, enabled: true))
        XCTAssertNil(controller.message)
    }

    /// A launch with the permission kept, as after an app update.
    func testALaunchWithThePermissionKeptAsksForNothing() throws {
        let engine = StubEngine()
        let controller = AutomationController(fileURL: try savedExtension(enabled: true), makeEngine: { _ in engine },
                                              isTrusted: { true }, hammerspoonRunning: { false })
        controller.presentAccessibilityHelper = { _ in XCTFail("nothing to allow") }
        controller.startAtLaunch()
        controller.permissionMayHaveChanged()
        XCTAssertTrue(controller.isRunning)
        XCTAssertEqual(engine.starts, 1)
        XCTAssertNil(controller.message)
    }

    /// macOS said no when the new version started, and yes since, without
    /// BarShelf's panel: "Allow BarShelf below" must not stay.
    func testPermissionThatCameBackAfterLaunchStartsTheSavedExtension() throws {
        var trusted = false
        let engine = StubEngine()
        let controller = AutomationController(fileURL: try savedExtension(enabled: true), makeEngine: { _ in engine },
                                              isTrusted: { trusted }, hammerspoonRunning: { false })
        controller.startAtLaunch()
        XCTAssertNotNil(controller.message)
        controller.permissionMayHaveChanged()
        XCTAssertFalse(controller.isRunning)
        XCTAssertNotNil(controller.message)
        trusted = true
        controller.permissionMayHaveChanged()
        XCTAssertTrue(controller.isRunning)
        XCTAssertNil(controller.message)
    }

    /// Importing a file or a script that does not compile replaces the
    /// message, not the fact that the extension is waiting.
    func testAWaitingExtensionStartsEvenAfterItsMessageWasReplaced() throws {
        var trusted = false
        let controller = AutomationController(fileURL: try savedExtension(enabled: true), makeEngine: { _ in StubEngine() },
                                              isTrusted: { trusted }, hammerspoonRunning: { false })
        controller.startAtLaunch()
        XCTAssertFalse(controller.apply(source: "this is not a script(", enabled: true))
        XCTAssertNotEqual(controller.message, AutomationController.permissionNeededMessage)
        trusted = true
        controller.permissionMayHaveChanged()
        XCTAssertTrue(controller.isRunning)
        XCTAssertNil(controller.message)
    }

    /// "Add Safari to BarShelf's apps" goes when the person opens the panel to
    /// do that, and a loss seen by the panel reaches Settings.
    func testThePanelClearsAnAppRefusalAndReportsALoss() throws {
        var trusted = true
        let engine = StubEngine()
        let controller = AutomationController(fileURL: try savedExtension(enabled: true), makeEngine: { _ in engine },
                                              isTrusted: { trusted }, hammerspoonRunning: { false })
        controller.startAtLaunch()
        engine.report?("macOS doesn’t let BarShelf control Safari.")
        var tell: ((Bool) -> Void)?
        controller.presentAccessibilityHelper = { tell = $0 }
        controller.requestAccessibility()
        tell?(true)
        XCTAssertNil(controller.message)
        XCTAssertEqual(engine.starts, 1, "already running")
        trusted = false
        tell?(false)
        XCTAssertEqual(controller.message, AutomationController.permissionLostMessage)
        trusted = true
        tell?(true)
        XCTAssertNil(controller.message)
        XCTAssertTrue(controller.isRunning)
    }

    /// The panel's timer can fire while a start waits for the helper.
    func testAStartInProgressIsNotStartedAgain() throws {
        var trusted = false
        var controller: AutomationController!
        var made = 0
        var tell: ((Bool) -> Void)?
        controller = AutomationController(fileURL: try savedExtension(enabled: true), makeEngine: { _ in
            made += 1
            if made == 1 { tell?(true); controller.permissionMayHaveChanged() }
            return StubEngine()
        }, isTrusted: { trusted }, hammerspoonRunning: { false })
        controller.presentAccessibilityHelper = { tell = $0 }
        controller.startAtLaunch()
        controller.requestAccessibility()
        trusted = true
        controller.permissionMayHaveChanged()
        XCTAssertEqual(made, 1)
        XCTAssertTrue(controller.isRunning)
    }

    /// macOS allows BarShelf just after a start was refused. The panel tells
    /// that only once, so it must not be lost.
    func testAPermissionGivenDuringAStartIsNotMissed() throws {
        var trusted = false
        var givenHalfway = false
        var controller: AutomationController!
        let engine = StubEngine()
        controller = AutomationController(fileURL: try savedExtension(enabled: true), makeEngine: { _ in engine }, isTrusted: {
            guard givenHalfway else { return trusted }
            givenHalfway = false
            trusted = true
            controller.permissionMayHaveChanged()
            return false
        }, hammerspoonRunning: { false })
        givenHalfway = true
        controller.startAtLaunch()
        let limit = Date().addingTimeInterval(5)
        while !controller.isRunning, Date() < limit { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertTrue(controller.isRunning)
        XCTAssertEqual(engine.starts, 1)
        XCTAssertNil(controller.message)
    }

    /// Saving an edit while the permission is away leaves the old script
    /// running, with a message that must go when the permission is back.
    func testARefusedEditStopsAskingOnceThePermissionIsBack() throws {
        var trusted = true
        let controller = AutomationController(fileURL: try savedExtension(enabled: true), makeEngine: { _ in StubEngine() },
                                              isTrusted: { trusted }, hammerspoonRunning: { false })
        controller.startAtLaunch()
        trusted = false
        XCTAssertFalse(controller.apply(source: AutomationScript.example, enabled: true))
        XCTAssertEqual(controller.message, AutomationController.permissionNeededMessage)
        XCTAssertTrue(controller.isRunning)
        trusted = true
        controller.permissionMayHaveChanged()
        XCTAssertNil(controller.message)
    }

    /// An extension the person turned off stays off, whatever macOS allows.
    func testPermissionNeverTurnsOnAnExtensionThatWasTurnedOff() throws {
        let controller = AutomationController(fileURL: try savedExtension(enabled: false),
                                              makeEngine: { _ in XCTFail("turned off"); return StubEngine() },
                                              isTrusted: { true }, hammerspoonRunning: { false })
        controller.startAtLaunch()
        controller.permissionMayHaveChanged()
        controller.presentAccessibilityHelper = { $0(true) }
        controller.requestAccessibility()
        XCTAssertFalse(controller.isRunning)
        XCTAssertNil(controller.message)
    }

    /// The running extension notices a loss within half a minute. Until then
    /// Settings must not show it as fine, nor keep the message once it is back.
    func testALossSeenBeforeTheExtensionNoticesItIsSaidAndTakenBack() throws {
        var trusted = true
        let controller = AutomationController(fileURL: try savedExtension(enabled: true), makeEngine: { _ in StubEngine() },
                                              isTrusted: { trusted }, hammerspoonRunning: { false })
        controller.startAtLaunch()
        trusted = false
        controller.permissionMayHaveChanged()
        XCTAssertNotNil(controller.message)
        trusted = true
        controller.permissionMayHaveChanged()
        XCTAssertTrue(controller.isRunning)
        XCTAssertNil(controller.message)
    }

    func testPermissionAndHammerspoonConflictsNeverStartRuntime() {
        for (trusted, running) in [(false, false), (true, true)] {
            var created = false
            let controller = AutomationController(fileURL: URL(fileURLWithPath: "/nonexistent/automation.json"),
                makeEngine: { _ in created = true; return StubEngine() },
                isTrusted: { trusted }, hammerspoonRunning: { running })
            XCTAssertFalse(controller.apply(source: AutomationScript.example, enabled: true))
            XCTAssertFalse(created)
            XCTAssertFalse(controller.isRunning)
            XCTAssertNotNil(controller.message)
        }
    }

    func testActualHammerspoonFileWhenRequested() throws {
        guard let path = ProcessInfo.processInfo.environment["BARSHELF_IMPORT_LUA"] else {
            throw XCTSkip("Set BARSHELF_IMPORT_LUA to verify a local profile")
        }
        let result = try HammerspoonImporter.convert(String(contentsOfFile: path, encoding: .utf8))
        let script = try AutomationScript(source: result.script)
        XCTAssertEqual(script.bindings.count, 6)
        XCTAssertEqual(script.remap?.keyboardTypes, [91])
    }

    @MainActor
    func testRenderExtensionSettingsWhenRequested() throws {
        guard let folder = ProcessInfo.processInfo.environment["BARSHELF_SHOT_DIR"] else {
            throw XCTSkip("Set BARSHELF_SHOT_DIR to inspect the extension settings")
        }
        func render(_ controller: AutomationController, name: String) throws {
            let view = Form { AutomationSettingsView(controller: controller) }
                .formStyle(.grouped).frame(width: 740, height: 1000)
            let hosting = NSHostingView(rootView: view)
            hosting.frame = NSRect(x: 0, y: 0, width: 740, height: 1000)
            hosting.layoutSubtreeIfNeeded()
            let image = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
            hosting.cacheDisplay(in: hosting.bounds, to: image)
            let png = try XCTUnwrap(image.representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
        }
        let controller = AutomationController(fileURL: URL(fileURLWithPath: folder).appendingPathComponent("automation-shot.json"))
        try render(controller, name: "automation-settings")
        for (name, status): (String, AutomationInputSource.Status) in [
            ("input-settings-unreadable", .needsAttention(AutomationInputSourceMonitor.settingsUnavailable)),
            ("input-switch-unchanged", .needsAttention(AutomationInputSourceMonitor.noChangeDetected)),
            ("input-switch-changed", .changed)
        ] {
            let engine = StubEngine()
            let preview = AutomationController(fileURL: URL(fileURLWithPath: folder).appendingPathComponent(name + ".json"),
                makeEngine: { _ in engine }, isTrusted: { true }, hammerspoonRunning: { false })
            XCTAssertTrue(preview.apply(source: AutomationScript.example, enabled: true))
            engine.inputSourceStatusChanged?(status)
            try render(preview, name: name)
            preview.disable()
        }
    }

    func testSaveFailureDoesNotCommitDraft() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data().write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let controller = AutomationController(fileURL: url.appendingPathComponent("automation.json"))
        let original = controller.source
        XCTAssertFalse(controller.apply(source: "barshelf.bind(['alt'], 'u', () => moveMouseToScreen(1));", enabled: false))
        XCTAssertEqual(controller.source, original)
        XCTAssertNotNil(controller.message)
    }

    // MARK: System shortcut conflicts

    private func systemTable(_ entries: [Int: (enabled: Bool, keyCode: Int, modifiers: Int)]) -> [String: Any] {
        Dictionary(uniqueKeysWithValues: entries.map { id, entry in
            (String(id), ["enabled": entry.enabled,
                          "value": ["parameters": [32, entry.keyCode, entry.modifiers], "type": "standard"]] as [String: Any])
        })
    }

    /// ⌘Space bound in Automation while the system's "Select next source"
    /// (61) is on: both fire, so it is reported; with 61 off, nothing is.
    func testCommandSpaceConflictsOnlyWhileTheSystemShortcutIsOn() throws {
        let script = try AutomationScript(source: "barshelf.bind(['cmd'], 'space', () => barshelf.selectNextInputSource());")
        let bindings = script.bindings.map(\.combination)
        let on = systemTable([61: (true, 49, 0x100000), 64: (true, 49, 0x80000)])
        let conflicts = SystemShortcutConflicts.find(bindings: bindings, symbolicHotKeys: on)
        XCTAssertEqual(conflicts.map(\.systemID), [61], "⌥Space (Spotlight) is a different shortcut")
        XCTAssertEqual(conflicts.first?.displayBinding, "⌘Space")
        let off = systemTable([61: (false, 49, 0x100000)])
        XCTAssertTrue(SystemShortcutConflicts.find(bindings: bindings, symbolicHotKeys: off).isEmpty)
    }

    /// The notice that BarShelf did not switch ends when the whole Mac is
    /// allowed. Another problem stays until the next switch.
    func testTheInputSourceNoticeEndsWhenTheWholeMacIsAllowed() {
        let notice = AutomationInputSource.Status.needsAttention(AutomationInputSourceMonitor.keysNotAllowed)
        XCTAssertFalse(AutomationController.noticeIsOver(notice, allowsRemapping: false))
        XCTAssertTrue(AutomationController.noticeIsOver(notice, allowsRemapping: true))
        XCTAssertFalse(AutomationController.noticeIsOver(.needsAttention(AutomationInputSourceMonitor.noChangeDetected),
                                                         allowsRemapping: true))
    }

    /// Only macOS's two input source shortcuts, and only while they are on.
    func testMacOSSwitchesTheInputSourceOnlyWithItsOwnShortcuts() throws {
        let script = try AutomationScript(source: "barshelf.bind(['cmd'], 'space', () => {});")
        func switches(_ id: Int, on: Bool = true) -> Bool {
            SystemShortcutConflicts.find(bindings: script.bindings.map(\.combination),
                                         symbolicHotKeys: systemTable([id: (on, 49, 0x100000)]))
                .contains(where: \.switchesInputSource)
        }
        XCTAssertTrue(switches(60))
        XCTAssertTrue(switches(61))
        XCTAssertFalse(switches(61, on: false))
        XCTAssertFalse(switches(64), "Spotlight")
    }

    func testConflictsCompareAllFourModifiers() throws {
        let script = try AutomationScript(source: "barshelf.bind(['ctrl', 'alt', 'shift', 'cmd'], 'k', () => {});")
        let bindings = script.bindings.map(\.combination)
        let all = 0x100000 | 0x20000 | 0x80000 | 0x40000
        // Key code 40 is K. The fn bit (0x800000) some entries carry is ignored.
        XCTAssertEqual(SystemShortcutConflicts.find(bindings: bindings,
            symbolicHotKeys: systemTable([999: (true, 40, all | 0x800000)])).count, 1)
        XCTAssertTrue(SystemShortcutConflicts.find(bindings: bindings,
            symbolicHotKeys: systemTable([999: (true, 40, 0x100000)])).isEmpty)
        XCTAssertEqual(SystemShortcutConflicts.cocoaModifiers(fromCarbon: UInt32(cmdKey | shiftKey)), 0x100000 | 0x20000)
    }

    // MARK: Input source relay

    /// Hot key 61 set to F18 (key code 79, function flag only): the switch is
    /// relayed to the system. With a modifier, or off, it is not.
    func testInputSourceRelaysOnlyToAModifierlessSystemShortcut() {
        let f18 = systemTable([61: (true, 79, 0x800000)])
        XCTAssertEqual(AutomationInputSource.systemTrigger(in: f18),
                       AutomationInputSource.SystemTrigger(keyCode: 79, flags: .maskSecondaryFn))
        XCTAssertEqual(AutomationInputSource.systemTrigger(in: systemTable([61: (true, 79, 0)]))?.keyCode, 79)
        XCTAssertNil(AutomationInputSource.systemTrigger(in: systemTable([61: (true, 49, 0x100000)])), "⌘Space commits on release")
        XCTAssertNil(AutomationInputSource.systemTrigger(in: systemTable([61: (false, 79, 0x800000)])))
        XCTAssertNil(AutomationInputSource.systemTrigger(in: [:]))
    }

    /// The relay key is not a conflict: ⌘Space no longer matches 61 once 61
    /// is F18.
    func testF18RelayIsNotReportedAsAConflict() throws {
        let script = try AutomationScript(source: "barshelf.bind(['cmd'], 'space', () => barshelf.selectNextInputSource());")
        XCTAssertTrue(SystemShortcutConflicts.find(bindings: script.bindings.map(\.combination),
                      symbolicHotKeys: systemTable([61: (true, 79, 0x800000)])).isEmpty)
    }
    func testInputSwitchFailureKeepsOtherShortcutsRunningAndClearsOnlyItsOwnMessage() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let engine = StubEngine()
        let controller = AutomationController(fileURL: folder.appendingPathComponent("automation.json"),
            makeEngine: { _ in engine }, isTrusted: { true }, hammerspoonRunning: { false })
        XCTAssertTrue(controller.apply(source: AutomationScript.example, enabled: true))
        engine.inputSourceStatusChanged?(.needsAttention("input failed"))
        engine.report?("input failed")
        XCTAssertTrue(controller.isRunning)
        XCTAssertEqual(controller.inputSourceStatus, .needsAttention("input failed"))
        engine.inputSourceStatusChanged?(.checking)
        XCTAssertNil(controller.message)
        engine.report?("unrelated script log")
        engine.inputSourceStatusChanged?(.changed)
        XCTAssertEqual(controller.message, "unrelated script log")
        controller.disable()
        XCTAssertEqual(controller.inputSourceStatus, .idle)
        engine.inputSourceStatusChanged?(.needsAttention("late input failure"))
        engine.report?("late message")
        XCTAssertEqual(controller.inputSourceStatus, .idle)
        XCTAssertNil(controller.message)
    }

    func testReplacedOrRolledBackEnginesCannotOverwriteInputStatus() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = StubEngine(), failed = StubEngine(), replacement = StubEngine()
        failed.failure = true
        var engines = [first, failed, replacement]
        let controller = AutomationController(fileURL: folder.appendingPathComponent("automation.json"),
            makeEngine: { _ in engines.removeFirst() }, isTrusted: { true }, hammerspoonRunning: { false })
        XCTAssertTrue(controller.apply(source: AutomationScript.example, enabled: true))
        first.inputSourceStatusChanged?(.needsAttention("first"))
        XCTAssertFalse(controller.apply(source: AutomationScript.example, enabled: true))
        failed.inputSourceStatusChanged?(.needsAttention("failed replacement"))
        XCTAssertEqual(controller.inputSourceStatus, .needsAttention("first"))
        first.inputSourceStatusChanged?(.changed)
        XCTAssertEqual(controller.inputSourceStatus, .changed)
        XCTAssertTrue(controller.apply(source: AutomationScript.example, enabled: true))
        XCTAssertEqual(controller.inputSourceStatus, .idle)
        first.inputSourceStatusChanged?(.needsAttention("superseded"))
        first.runtimeFailed?("superseded failure")
        first.permissionLost?()
        XCTAssertTrue(controller.isRunning)
        XCTAssertEqual(controller.inputSourceStatus, .idle)
        replacement.inputSourceStatusChanged?(.needsAttention("current"))
        replacement.runtimeFailed?("current failure")
        XCTAssertFalse(controller.isRunning)
        XCTAssertEqual(controller.inputSourceStatus, .idle)
    }

    func testInputFailureIsNotDuplicatedByTheRealJavaScriptErrorBridge() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let engine = StubEngine()
        let controller = AutomationController(fileURL: folder.appendingPathComponent("automation.json"),
            makeEngine: { _ in engine }, isTrusted: { true }, hammerspoonRunning: { false })
        XCTAssertTrue(controller.apply(source: AutomationScript.example, enabled: true))
        let script = try AutomationScript(source: "barshelf.bind(['cmd'], 'space', () => barshelf.selectNextInputSource()); barshelf.bind(['alt'], 'i', () => { throw new Error('unrelated'); });")
        script.command = { name, _ in
            if name == "inputSource" {
                engine.inputSourceStatusChanged?(.needsAttention("input failed"))
                throw AutomationInputSource.ReportedFailure(message: "input failed")
            }
        }
        script.report = { engine.report?($0) }
        script.invoke(0)
        XCTAssertEqual(controller.inputSourceStatus, .needsAttention("input failed"))
        XCTAssertNil(controller.message, "the exact already-reported native exception must not be duplicated with an Error prefix or line suffix")
        engine.inputSourceStatusChanged?(.checking)
        engine.inputSourceStatusChanged?(.changed)
        XCTAssertNil(controller.message)
        script.invoke(1)
        XCTAssertTrue(controller.message?.contains("unrelated") == true)
        engine.inputSourceStatusChanged?(.checking)
        engine.inputSourceStatusChanged?(.changed)
        XCTAssertTrue(controller.message?.contains("unrelated") == true)
        controller.disable()
    }

    func testCatchingAnInputFailureAndThrowingAnotherErrorStillReportsTheNewError() throws {
        let script = try AutomationScript(source: "barshelf.bind(['cmd'], 'space', () => { try { barshelf.selectNextInputSource(); } catch (e) { throw new Error('custom recovery failed'); } });")
        script.command = { _, _ in throw AutomationInputSource.ReportedFailure(message: "input failed") }
        var messages: [String] = []
        script.report = { messages.append($0) }
        script.invoke(0)
        XCTAssertEqual(messages.count, 1)
        XCTAssertTrue(messages[0].contains("custom recovery failed"))
    }

    /// Observers of the Automation keys are dropped by releasing what
    /// `observe` returned; there is no call to make from a deinit.
    func testInAppHotkeysStopsCallingAnObserverWhoseTokenWasReleased() {
        let hotkeys = InAppHotkeys()
        var calls = 0
        var observation: InAppHotkeys.Observation? = hotkeys.observe { calls += 1 }
        hotkeys.setAutomationKeys([.init(keyCode: 18, modifiers: 0)])
        XCTAssertEqual(calls, 1)
        hotkeys.setAutomationKeys([.init(keyCode: 18, modifiers: 0)])
        XCTAssertEqual(calls, 1, "unchanged keys are not announced")
        observation = nil
        hotkeys.setAutomationKeys([])
        XCTAssertEqual(calls, 1, "a released observer is not called")
        XCTAssertNil(observation)
    }

    func testUnusedAutomationEngineDeallocatesWithoutCreatingAnInputMonitor() throws {
        let script = try AutomationScript(source: "barshelf.bind(['cmd'], 'space', () => barshelf.selectNextInputSource());")
        weak var released: AutomationEngine?
        do {
            let engine = AutomationEngine(script: script)
            released = engine
        }
        XCTAssertNil(released)
    }


    /// Import and Load Example ask before replacing edits that were never saved.
    func testReplacingAnUnsavedDraftNeedsConfirmation() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let controller = AutomationController(fileURL: folder.appendingPathComponent("automation.json"))
        XCTAssertFalse(controller.replacingDraftLosesChanges(with: "anything"), "nothing unsaved")
        controller.setDraft("// my edits")
        XCTAssertTrue(controller.replacingDraftLosesChanges(with: AutomationScript.example))
        XCTAssertFalse(controller.replacingDraftLosesChanges(with: "// my edits"), "same text loses nothing")
    }

    /// A failed window action says what to do, not an Accessibility error code.
    func testWindowActionFailuresAreExplained() {
        let untrusted = AutomationWindows.failureMessage(.cannotComplete, action: "move window", trusted: false, perApp: false)
        XCTAssertTrue(untrusted.contains("Accessibility"))
        XCTAssertFalse(untrusted.contains("-25204"))
        let busy = AutomationWindows.failureMessage(.cannotComplete, action: "move window", trusted: true)
        XCTAssertNotEqual(busy, untrusted)
        XCTAssertFalse(AutomationWindows.failureMessage(.attributeUnsupported, action: "move window", trusted: true).contains("error"))
    }

    /// macOS 27.3 allows BarShelf app by app: the failure names the app and
    /// the renamed page. Earlier versions keep their own.
    func testAnAppMacOSWithholdsIsNamed() {
        func message(_ error: AXError, trusted: Bool, perApp: Bool) -> String {
            AutomationWindows.failureMessage(error, action: "move window", app: "TextEdit", trusted: trusted, perApp: perApp)
        }
        let refused = message(.apiDisabled, trusted: true, perApp: true)
        XCTAssertTrue(refused.contains("TextEdit"))
        XCTAssertTrue(refused.contains(AppControl.settingsPath(perApp: true)))
        for (trusted, perApp) in [(false, true), (true, false), (false, false)] {
            let general = message(.apiDisabled, trusted: trusted, perApp: perApp)
            XCTAssertFalse(general.contains("TextEdit"))
            XCTAssertTrue(general.contains(AppControl.settingsPath(perApp: perApp)))
        }
        XCTAssertNotEqual(AppControl.settingsPath(perApp: true), AppControl.settingsPath(perApp: false))
        let own = AutomationWindows.ownWindowMessage("move window")
        XCTAssertFalse(own.contains(AppControl.settingsPath(perApp: true)), "System Settings does not offer BarShelf to itself")
    }

    func testAnAppIsAskedAboutOnceUntilItIsAllowed() {
        var allowed: Set<String> = ["a"]
        var gate = AppControlGate(perApp: true, isAllowed: { $0.map { allowed.contains($0) } ?? false })
        XCTAssertTrue(gate.mayRead("a"))
        XCTAssertFalse(gate.mayRead("b"))
        XCTAssertFalse(gate.mayRead(nil), "an app without an identifier needs every app allowed")
        XCTAssertTrue(gate.mayAsk("a"))
        XCTAssertTrue(gate.mayAsk("a"), "an allowed app is never held back")
        XCTAssertTrue(gate.mayAsk("b"))
        XCTAssertFalse(gate.mayAsk("b"), "macOS must not ask again on every press")
        allowed.insert("b")
        XCTAssertTrue(gate.mayAsk("b"))
        allowed.remove("b")
        XCTAssertTrue(gate.mayAsk("b"), "taken away again, it may be asked about once more")
    }

    /// Chosen apps are not enough for remapping: macOS then makes the key tap
    /// but sends it nothing, so it must not count as working.
    func testRemappingNeedsEveryAppAllowed() {
        XCTAssertFalse(AppControl.allowsRemapping(perApp: true, isAllowed: { $0 != nil }))
        XCTAssertTrue(AppControl.allowsRemapping(perApp: true, isAllowed: { _ in true }))
        XCTAssertTrue(AppControl.allowsRemapping(perApp: false, isAllowed: { _ in XCTFail("not checked"); return false }))
    }

    func testBeforeMacOS273NoAppIsHeldBack() {
        var gate = AppControlGate(perApp: false, isAllowed: { _ in XCTFail("not checked"); return false })
        XCTAssertTrue(gate.mayRead("a"))
        XCTAssertTrue(gate.mayAsk("a"))
        XCTAssertTrue(gate.mayAsk("a"))
    }
}
