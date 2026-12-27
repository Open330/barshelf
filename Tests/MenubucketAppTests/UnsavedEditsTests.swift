import AppKit
import SwiftUI
import XCTest
import MenubucketCore
@testable import BarShelfDock
@testable import MenubucketApp

/// What is typed into a settings field and not yet saved survives quitting,
/// which closes no view and moves no focus. Requires a disposable home.
@MainActor
final class UnsavedEditsTests: XCTestCase {
    private final class NoDefaults: AppleDockDefaults {
        func value(forKey key: String) -> Any? { nil }
        func set(_ value: Any?, forKey key: String) {}
        func synchronize() {}
        func synchronizeChanges() throws {}
    }

    private static let widgetID = "dev.test.unsaved-edits"
    private var root: URL!

    override func setUp() async throws {
        guard let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"],
              URL(fileURLWithPath: home).lastPathComponent.hasPrefix("barshelf-quality-home-")
        else { throw XCTSkip("needs a disposable home") }
        root = URL(fileURLWithPath: home).appendingPathComponent("unsaved-edits-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        guard let root else { return }
        // Every runtime shares the home's widget prefs.
        WidgetPrefs().setSettings(widgetID: Self.widgetID, ["note": nil, "app": nil, "appName": nil])
        try? FileManager.default.removeItem(at: root)
    }

    private func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }

    private func host<V: View>(_ view: V) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 1600),
                              styleMask: [.titled], backing: .buffered, defer: true)
        window.contentView = NSHostingView(rootView: view)
        window.contentView?.layoutSubtreeIfNeeded()
        settle()
        return window
    }

    /// Replaces the text of the field now showing `shown`, as typing does.
    @discardableResult
    private func type(_ text: String, over shown: String, in window: NSWindow) throws -> NSTextView {
        func fields(_ view: NSView) -> [NSTextField] {
            (view as? NSTextField).map { [$0] } ?? view.subviews.flatMap(fields)
        }
        let content = try XCTUnwrap(window.contentView)
        let field = try XCTUnwrap(fields(content).first { $0.isEditable && $0.stringValue == shown }, "no field shows \(shown)")
        XCTAssertTrue(window.makeFirstResponder(field))
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.selectAll(nil)
        editor.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
        return editor
    }

    private func pane() throws -> (NSWindow, WidgetRuntime, String) {
        let manifest = try Manifest.decode(from: Data(#"""
        {"schemaVersion":1,"id":"dev.test.unsaved-edits","name":"Unsaved","entry":{"kind":"exec"},"source":{"command":["/usr/bin/true"]},
         "settings":[
           {"key":"note","type":"string","title":"Note","default":"first note"},
           {"key":"app","type":"string","title":"App","lookup":"app","labelKey":"appName","default":"com.apple.finder"},
           {"key":"appName","type":"string","title":"App name","default":"App"}]}
        """#.utf8))
        let runtime = WidgetRuntime(appPrefs: AppPrefs(fileURL: root.appendingPathComponent("prefs.json")))
        runtime.prefs.setSettings(widgetID: manifest.id, ["appName": .string("My Files")])
        let widget = LoadedWidget(manifest: manifest, directory: root)
        return (host(WidgetSettingsView(widget: widget, runtime: runtime, page: .general)), runtime, manifest.id)
    }

    func testAChangeStillWaitingToBeSavedIsSaved() throws {
        let (window, runtime, id) = try pane()
        try type("second note", over: "first note", in: window)
        UnsavedEdits.save()
        XCTAssertEqual(runtime.prefs.settings[id]?["note"], .string("second note"))
    }

    func testACustomNameStillBeingTypedIsSaved() throws {
        let (window, runtime, id) = try pane()
        try type("Work Files", over: "My Files", in: window)
        settle()
        XCTAssertEqual(runtime.prefs.settings[id]?["appName"], .string("My Files"), "saved only when the field is left")
        UnsavedEdits.save()
        XCTAssertEqual(runtime.prefs.settings[id]?["appName"], .string("Work Files"))
    }

    /// "메모" with its last syllable not yet ended by the input method.
    func testASyllableStillBeingComposedIsSaved() throws {
        let (window, runtime, id) = try pane()
        let editor = try type("메", over: "My Files", in: window)
        editor.setMarkedText("모", selectedRange: NSRange(location: 1, length: 0),
                             replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(editor.hasMarkedText())
        UnsavedEdits.save()
        XCTAssertEqual(runtime.prefs.settings[id]?["appName"], .string("메모"))
    }

    func testADockProfileNameStillBeingTypedIsSaved() throws {
        let file = root.appendingPathComponent("dock.json")
        var config = DockConfiguration()
        config.profiles[0].name = "Morning"
        try config.save(to: file)
        let store = DockStore(fileURL: file, appleDock: AppleDock(defaults: NoDefaults()) {})
        let runtime = WidgetRuntime(appPrefs: AppPrefs(fileURL: root.appendingPathComponent("prefs.json")))
        let window = host(DockSettingsPage(store: store, runtime: runtime))
        try type("Evening Work", over: "Morning", in: window)
        settle()
        UnsavedEdits.save()
        XCTAssertEqual(try DockConfiguration.read(from: file).profiles[0].name, "Evening Work")
    }

    /// Nothing typed, nothing written.
    func testAnUntouchedPaneSavesNothing() throws {
        let (window, runtime, id) = try pane()
        let before = runtime.prefs.settings[id]
        UnsavedEdits.save()
        XCTAssertEqual(runtime.prefs.settings[id], before)
        withExtendedLifetime(window) {}
    }

    private func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    func testQuittingAsksForItBeforeAnythingElse() throws {
        let text = try source("Sources/MenubucketApp/AppMain.swift")
        let start = try XCTUnwrap(text.range(of: "func applicationWillTerminate(_ notification: Notification) {"))
        let first = text[start.upperBound...].split(separator: "\n").first
        XCTAssertEqual(first?.trimmingCharacters(in: .whitespaces), "UnsavedEdits.save()")
    }

    /// The new copy reads the settings files as it starts, before the old one
    /// quits: saved only then, the text would be written over by the new copy.
    func testAnUpdateSavesBeforeItStartsTheNewCopy() throws {
        let text = try source("Sources/MenubucketApp/UpdateChecker.swift")
        let start = try XCTUnwrap(text.range(of: "private static func relaunch("))
        let body = text[start.upperBound...]
        let save = try XCTUnwrap(body.range(of: "UnsavedEdits.save()"), "never saved")
        let open = try XCTUnwrap(body.range(of: "openApplication(at:"))
        XCTAssertLessThan(save.lowerBound, open.lowerBound)
    }

    func testMovingToApplicationsSavesBeforeItStartsTheCopyAndQuitsAfter() throws {
        let text = try source("Sources/MenubucketApp/MoveToApplicationsBanner.swift")
        var rest = text[...]
        for step in ["func moveAndRelaunch(", "UnsavedEdits.save()", "openApplication(at:", "waitForRelaunch(", "if receipt != nil", "handOver(to:", "NSApp.terminate(nil)"] {
            let found = try XCTUnwrap(rest.range(of: step), "\(step) is missing or out of order")
            rest = rest[found.upperBound...]
        }
    }
}
