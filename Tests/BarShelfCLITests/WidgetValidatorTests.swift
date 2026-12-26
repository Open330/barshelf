import XCTest
import BarShelfKit
import MenubucketCore

/// `barshelf validate` error reporting — broken manifests must surface
/// file:field-level issues.
final class WidgetValidatorTests: XCTestCase {
    private var workDir: URL!

    override func setUpWithError() throws {
        workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("barshelf-validate-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: workDir, withIntermediateDirectories: true
        )
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: workDir)
    }

    private func writeWidget(_ manifest: String, extra: [String: String] = [:]) throws -> URL {
        let dir = workDir.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try manifest.write(
            to: dir.appendingPathComponent("widget.json"),
            atomically: true, encoding: .utf8
        )
        for (name, contents) in extra {
            try contents.write(
                to: dir.appendingPathComponent(name),
                atomically: true, encoding: .utf8
            )
        }
        return dir
    }

    func testMissingManifestFile() throws {
        let dir = workDir.appendingPathComponent("empty", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let report = WidgetValidator.validate(directory: dir)
        XCTAssertFalse(report.isValid)
        XCTAssertEqual(report.issues.first?.file, "widget.json")
    }

    func testMissingRequiredFieldReportsFieldPath() throws {
        // no "entry"
        let dir = try writeWidget("""
        { "schemaVersion": 1, "id": "broken", "name": "Broken" }
        """)
        let report = WidgetValidator.validate(directory: dir)
        XCTAssertFalse(report.isValid)
        let issue = try XCTUnwrap(report.issues.first)
        XCTAssertEqual(issue.file, "widget.json")
        XCTAssertEqual(issue.field, "entry")
        XCTAssertTrue(issue.message.contains("missing"))
    }

    func testNestedMissingFieldReportsDottedPath() throws {
        // entry present but entry.kind missing
        let dir = try writeWidget("""
        { "schemaVersion": 1, "id": "broken", "name": "Broken", "entry": {} }
        """)
        let report = WidgetValidator.validate(directory: dir)
        let issue = try XCTUnwrap(report.issues.first)
        XCTAssertEqual(issue.field, "entry.kind")
    }

    func testTypeMismatchReportsField() throws {
        let dir = try writeWidget("""
        { "schemaVersion": "one", "id": "broken", "name": "Broken",
          "entry": { "kind": "exec" } }
        """)
        let report = WidgetValidator.validate(directory: dir)
        let issue = try XCTUnwrap(report.issues.first)
        XCTAssertEqual(issue.field, "schemaVersion")
        XCTAssertTrue(issue.message.contains("wrong type"))
    }

    func testUnsupportedManifestSchemaVersionReportsActionableFieldIssue() throws {
        let dir = try writeWidget("""
        { "schemaVersion": 2, "id": "future", "name": "Future",
          "entry": { "kind": "exec" } }
        """)

        let report = WidgetValidator.validate(directory: dir)

        XCTAssertFalse(report.isValid)
        XCTAssertTrue(report.validatedWidgets.isEmpty)
        let issue = try XCTUnwrap(report.issues.first)
        XCTAssertEqual(issue.file, "widget.json")
        XCTAssertEqual(issue.field, "schemaVersion")
        XCTAssertTrue(issue.message.contains("unsupported version 2"))
        XCTAssertTrue(issue.message.contains("supported version: 1"))
        XCTAssertTrue(issue.message.contains("update BarShelf"))
    }

    func testLegacyFilesPermissionReportsMigrationField() throws {
        let dir = try writeWidget("""
        { "schemaVersion": 1, "id": "legacy-files", "name": "Legacy Files",
          "entry": { "kind": "workflow" },
          "permissions": { "files": [{ "id": "folder", "access": "read" }] } }
        """)
        let report = WidgetValidator.validate(directory: dir)
        let issue = try XCTUnwrap(report.issues.first)
        XCTAssertEqual(issue.field, "permissions.files")
        XCTAssertTrue(issue.message.contains("permissions.readPaths"))
    }

    func testInvalidJSONSyntax() throws {
        let dir = try writeWidget("{ not json")
        let report = WidgetValidator.validate(directory: dir)
        XCTAssertFalse(report.isValid)
        XCTAssertEqual(report.issues.first?.file, "widget.json")
        XCTAssertTrue(report.issues.first?.message.contains("JSON") == true)
    }

    func testInvalidWidgetID() throws {
        let dir = try writeWidget("""
        { "schemaVersion": 1, "id": "../escape", "name": "Escape",
          "entry": { "kind": "exec" },
          "source": { "kind": "exec", "command": ["./x.sh"] } }
        """)
        let report = WidgetValidator.validate(directory: dir)
        XCTAssertEqual(report.issues.first?.field, "id")
    }

    func testUnknownEntryKind() throws {
        let dir = try writeWidget("""
        { "schemaVersion": 1, "id": "odd", "name": "Odd",
          "entry": { "kind": "binary" } }
        """)
        let report = WidgetValidator.validate(directory: dir)
        XCTAssertTrue(report.issues.contains { $0.field == "entry.kind" })
    }

    func testScriptRuntimeValidationMatchesTheHostForDirectoriesAndArchives() throws {
        for runtime in [nil, "deno-ts@1", "python@3"] as [String?] {
            let runtimeField = runtime.map { ", \"runtime\": \"\($0)\"" } ?? ""
            let directory = try writeWidget("""
            { "schemaVersion": 1, "id": "runtime-check", "name": "Runtime",
              "entry": { "kind": "script"\(runtimeField) } }
            """, extra: ["index.ts": "export default {};"])
            // Use zip directly: pack correctly refuses invalid manifests.
            let archive = workDir.appendingPathComponent(UUID().uuidString + ".mbw")
            let zip = Process()
            zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
            zip.arguments = ["-q", archive.path, "widget.json", "index.ts"]
            zip.currentDirectoryURL = directory
            try zip.run()
            zip.waitUntilExit()
            XCTAssertEqual(zip.terminationStatus, 0)
            for report in [WidgetValidator.validate(directory: directory), try WidgetValidator.validate(path: archive)] {
                XCTAssertEqual(report.isValid, runtime != "python@3")
                if runtime == "python@3" {
                    XCTAssertTrue(report.issues.contains {
                        $0.field == "entry.runtime" && $0.message.contains("deno-ts@1")
                    })
                }
            }
        }
    }

    func testExecWithoutCommand() throws {
        let dir = try writeWidget("""
        { "schemaVersion": 1, "id": "no-cmd", "name": "No Command",
          "entry": { "kind": "exec" } }
        """)
        let report = WidgetValidator.validate(directory: dir)
        XCTAssertTrue(report.issues.contains { $0.field == "source.command" })
    }

    func testExecCommandRequiresMatchingPermission() throws {
        let missing = try writeWidget("""
        { "schemaVersion": 1, "id": "missing-permission", "name": "Missing",
          "entry": { "kind": "exec" },
          "source": { "kind": "exec", "command": ["./widget.sh"] } }
        """)
        XCTAssertTrue(WidgetValidator.validate(directory: missing).issues.contains {
            $0.field == "permissions.exec"
        })

        let mismatch = try writeWidget("""
        { "schemaVersion": 1, "id": "mismatch-permission", "name": "Mismatch",
          "entry": { "kind": "exec" },
          "source": { "kind": "exec", "command": ["./widget.sh"] },
          "permissions": { "exec": [{ "command": "other", "allowedArgs": [] }] } }
        """)
        XCTAssertTrue(WidgetValidator.validate(directory: mismatch).issues.contains {
            $0.field == "permissions.exec"
        })

        let matched = try writeWidget("""
        { "schemaVersion": 1, "id": "matched-permission", "name": "Matched",
          "entry": { "kind": "exec" },
          "source": { "kind": "exec", "command": ["./widget.sh"] },
          "permissions": { "exec": [{ "command": "./widget.sh", "allowedArgs": [] }] } }
        """)
        XCTAssertFalse(WidgetValidator.validate(directory: matched).issues.contains {
            $0.field == "permissions.exec"
        })
    }

    func testWorkflowMainMissing() throws {
        let dir = try writeWidget("""
        { "schemaVersion": 1, "id": "wf", "name": "WF",
          "entry": { "kind": "workflow", "main": "workflow.json" } }
        """)
        let report = WidgetValidator.validate(directory: dir)
        XCTAssertTrue(report.issues.contains {
            $0.file == "workflow.json" && $0.message.contains("not found")
        })
    }

    func testWorkflowExecSourceRequiresExecPermission() throws {
        let workflow = """
        { "schemaVersion": 1,
          "sources": { "data": { "use": "exec", "with": {
            "command": ["/usr/bin/date"] } } },
          "view": { "type": "text", "text": "${sources.data}" } }
        """
        let missing = try writeWidget("""
        { "schemaVersion": 1, "id": "workflow-missing-exec", "name": "Missing",
          "entry": { "kind": "workflow", "main": "workflow.json" } }
        """, extra: ["workflow.json": workflow])
        XCTAssertTrue(WidgetValidator.validate(directory: missing).issues.contains {
            $0.field == "permissions.exec"
        })

        let declared = try writeWidget("""
        { "schemaVersion": 1, "id": "workflow-declared-exec", "name": "Declared",
          "entry": { "kind": "workflow", "main": "workflow.json" },
          "permissions": { "exec": [{ "command": "/usr/bin/date",
            "allowedArgs": [] }] } }
        """, extra: ["workflow.json": workflow])
        XCTAssertFalse(WidgetValidator.validate(directory: declared).issues.contains {
            $0.field == "permissions.exec"
        })
    }

    func testBrokenWorkflowDefinitionReportsFile() throws {
        let dir = try writeWidget("""
        { "schemaVersion": 1, "id": "wf", "name": "WF",
          "entry": { "kind": "workflow", "main": "workflow.json" } }
        """, extra: [
            // sources must be an object keyed by name
            "workflow.json": """
            { "schemaVersion": 1, "sources": [], "view": { "type": "vstack" } }
            """,
        ])
        let report = WidgetValidator.validate(directory: dir)
        XCTAssertFalse(report.isValid)
        XCTAssertTrue(report.issues.contains { $0.file == "workflow.json" },
                      "expected workflow.json issue, got \(report.issues)")
    }

    func testValidatePathRejectsMissingPath() {
        XCTAssertThrowsError(
            try WidgetValidator.validate(
                path: workDir.appendingPathComponent("nope")
            )
        )
    }

    func testBundledWidgetsValidate() throws {
        // The repo's bundled widgets are the reference packages — they must
        // stay green under `barshelf validate`.
        let repoWidgets = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // BarShelfCLITests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repo root
            .appendingPathComponent("widgets", isDirectory: true)
        try XCTSkipUnless(
            FileManager.default.fileExists(atPath: repoWidgets.path),
            "bundled widgets directory not present"
        )
        let names = try FileManager.default.contentsOfDirectory(atPath: repoWidgets.path)
            .filter { name in
                FileManager.default.fileExists(
                    atPath: repoWidgets
                        .appendingPathComponent(name, isDirectory: true)
                        .appendingPathComponent("widget.json")
                        .path
                )
            }
            .sorted()
        XCTAssertGreaterThanOrEqual(names.count, 10)
        for name in names {
            let report = WidgetValidator.validate(
                directory: repoWidgets.appendingPathComponent(name, isDirectory: true)
            )
            XCTAssertTrue(report.isValid, "\(name): \(report.issues)")
        }
    }

    // MARK: - Workflow alerts

    private let alertWorkflow = #"{"schemaVersion":1,"sources":{},"view":{"type":"text","text":"x"},"alerts":{"low":{"when":"${true}","title":"Low"}}}"#

    func testAlertsNeedNotificationsHostVersionAndBackgroundRefresh() throws {
        let dir = try writeWidget("""
        { "schemaVersion": 1, "id": "a", "name": "A", "entry": { "kind": "workflow" } }
        """, extra: ["workflow.json": alertWorkflow])
        let fields = Set(WidgetValidator.validate(directory: dir).issues.map(\.field))
        XCTAssertTrue(fields.isSuperset(of: ["permissions.notifications", "minHostVersion", "refresh"]), "\(fields)")
    }

    func testAWellFormedAlertWidgetIsValid() throws {
        let dir = try writeWidget("""
        { "schemaVersion": 1, "id": "a", "name": "A", "minHostVersion": "0.7.21", "entry": { "kind": "workflow" },
          "refresh": { "interval": 300, "runInBackground": true }, "permissions": { "notifications": true } }
        """, extra: ["workflow.json": alertWorkflow])
        let report = WidgetValidator.validate(directory: dir)
        XCTAssertTrue(report.isValid, "\(report.issues)")
    }

    func testAlertsNeedAPositiveInterval() throws {
        let dir = try writeWidget("""
        { "schemaVersion": 1, "id": "a", "name": "A", "minHostVersion": "0.7.21", "entry": { "kind": "workflow" },
          "refresh": { "interval": 0, "runInBackground": true }, "permissions": { "notifications": true } }
        """, extra: ["workflow.json": alertWorkflow])
        XCTAssertEqual(WidgetValidator.validate(directory: dir).issues.map(\.field), ["refresh"])
    }

    func testAlertWithoutAnExpressionIsReported() throws {
        let workflow = #"{"schemaVersion":1,"sources":{},"view":{"type":"text","text":"x"},"alerts":{"low":{"when":"true","title":" "}}}"#
        let dir = try writeWidget("""
        { "schemaVersion": 1, "id": "a", "name": "A", "minHostVersion": "0.7.21", "entry": { "kind": "workflow" },
          "refresh": { "interval": 300, "runInBackground": true }, "permissions": { "notifications": true } }
        """, extra: ["workflow.json": workflow])
        let fields = WidgetValidator.validate(directory: dir).issues.map(\.field)
        XCTAssertEqual(Set(fields), ["alerts.low.when", "alerts.low.title"])
    }

    // MARK: - menuBarCard

    func testMenuBarCardNeedsItsHostVersion() throws {
        let workflow = #"{"schemaVersion":1,"sources":{},"view":{"type":"vstack","children":[{"switch":"${true}","cases":{"true":{"type":"text","text":"x","menuBarCard":"hide"}}}]}}"#
        let old = try writeWidget("""
        { "schemaVersion": 1, "id": "a", "name": "A", "minHostVersion": "0.7.45", "entry": { "kind": "workflow" } }
        """, extra: ["workflow.json": workflow])
        XCTAssertEqual(WidgetValidator.validate(directory: old).issues.map(\.field), ["minHostVersion"])
        let unset = try writeWidget("""
        { "schemaVersion": 1, "id": "b", "name": "B", "entry": { "kind": "workflow" } }
        """, extra: ["workflow.json": workflow])
        XCTAssertEqual(WidgetValidator.validate(directory: unset).issues.map(\.field), ["minHostVersion"])
        let current = try writeWidget("""
        { "schemaVersion": 1, "id": "c", "name": "C", "minHostVersion": "0.7.46", "entry": { "kind": "workflow" } }
        """, extra: ["workflow.json": workflow])
        XCTAssertTrue(WidgetValidator.validate(directory: current).isValid)
    }

    func testOpenSettingsNeedsItsHostVersion() throws {
        let workflow = #"{"schemaVersion":1,"sources":{},"view":{"type":"text","text":"x"},"empty":{"type":"button","title":"Settings…","action":{"type":"openSettings"}}}"#
        for (minHost, fields) in [("0.7.52", ["minHostVersion"]), ("0.7.53", [])] {
            let directory = try writeWidget("""
            { "schemaVersion": 1, "id": "s", "name": "S", "minHostVersion": "\(minHost)", "entry": { "kind": "workflow" } }
            """, extra: ["workflow.json": workflow])
            XCTAssertEqual(WidgetValidator.validate(directory: directory).issues.map(\.field), fields)
        }
    }

    func testVaultNeedsAKnownProviderAndThePermission() throws {
        let unknown = try writeWidget("""
        { "schemaVersion": 1, "id": "v", "name": "V", "entry": { "kind": "workflow" },
          "permissions": { "vault": { "provider": "lastpass" } } }
        """, extra: ["workflow.json": #"{"schemaVersion":1,"sources":{"v":{"use":"vault.items"}},"view":{"type":"text","text":"x"}}"#])
        XCTAssertEqual(WidgetValidator.validate(directory: unknown).issues.map(\.field), ["permissions.vault.provider"])
        let missing = try writeWidget("""
        { "schemaVersion": 1, "id": "v", "name": "V", "entry": { "kind": "workflow" } }
        """, extra: ["workflow.json": #"{"schemaVersion":1,"sources":{"v":{"use":"vault.items"}},"view":{"type":"text","text":"x"}}"#])
        XCTAssertEqual(WidgetValidator.validate(directory: missing).issues.map(\.field), ["permissions.vault"])
    }

    func testRemindersNeedThePermissionAndANewEnoughHost() throws {
        let workflow = #"{"schemaVersion":1,"sources":{"r":{"use":"reminders"}},"view":{"type":"text","text":"x"}}"#
        let missing = try writeWidget("""
        { "schemaVersion": 1, "id": "r", "name": "R", "minHostVersion": "0.7.48", "entry": { "kind": "workflow" } }
        """, extra: ["workflow.json": workflow])
        XCTAssertEqual(WidgetValidator.validate(directory: missing).issues.map(\.field), ["permissions.reminders"])
        let old = try writeWidget("""
        { "schemaVersion": 1, "id": "r", "name": "R", "minHostVersion": "0.7.47", "entry": { "kind": "workflow" },
          "permissions": { "reminders": true } }
        """, extra: ["workflow.json": workflow])
        XCTAssertEqual(WidgetValidator.validate(directory: old).issues.map(\.field), ["minHostVersion"])
        let good = try writeWidget("""
        { "schemaVersion": 1, "id": "r", "name": "R", "minHostVersion": "0.7.48", "entry": { "kind": "workflow" },
          "permissions": { "reminders": true } }
        """, extra: ["workflow.json": workflow])
        XCTAssertTrue(WidgetValidator.validate(directory: good).isValid)
    }

    func testCalendarNeedsItsOwnPermission() throws {
        let workflow = #"{"schemaVersion":1,"sources":{"c":{"use":"calendar"}},"view":{"type":"text","text":"x"}}"#
        let remindersOnly = try writeWidget("""
        { "schemaVersion": 1, "id": "c", "name": "C", "minHostVersion": "0.7.48", "entry": { "kind": "workflow" },
          "permissions": { "reminders": true } }
        """, extra: ["workflow.json": workflow])
        XCTAssertEqual(WidgetValidator.validate(directory: remindersOnly).issues.map(\.field), ["permissions.calendar"])
        let good = try writeWidget("""
        { "schemaVersion": 1, "id": "c", "name": "C", "minHostVersion": "0.7.48", "entry": { "kind": "workflow" },
          "permissions": { "calendar": true } }
        """, extra: ["workflow.json": workflow])
        XCTAssertTrue(WidgetValidator.validate(directory: good).isValid)
    }
}
