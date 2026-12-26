import XCTest
@testable import MenubucketApp
import MenubucketCore

final class GalleryTextTests: XCTestCase {
    func testEveryPermissionBecomesASentenceWithAnIcon() {
        let lines = GalleryPermissionText.lines(for: .init(
            exec: ["git", "ssh"],
            keychain: true,
            notifications: true,
            network: ["api.example.com"],
            readPaths: ["~/Downloads"],
            system: ["cpu"]
        ))
        XCTAssertEqual(lines.count, 6)
        XCTAssertEqual(Set(lines.map(\.symbol)).count, 6)
        XCTAssertTrue(lines.allSatisfy { $0.sentence.hasSuffix(".") && !$0.short.isEmpty })
        XCTAssertTrue(lines[0].sentence.contains("git"))
        XCTAssertTrue(lines[0].sentence.contains("ssh"))
    }

    func testNoPermissionsMeansNoLines() {
        XCTAssertTrue(GalleryPermissionText.lines(for: nil).isEmpty)
        XCTAssertTrue(GalleryPermissionText.lines(for: .init(
            exec: [" "], keychain: false, notifications: false
        )).isEmpty)
    }

    func testDesktopIsRuledOutOnlyWhenTheSummaryShowsCalendarsOrReminders() {
        XCTAssertEqual(GalleryDesktopText.reason(for: .init(calendar: true)), .personalData)
        XCTAssertEqual(GalleryDesktopText.reason(for: .init(reminders: true)), .personalData)
        // Anything else is not settled by the summary (sensitive output, the
        // vault and `desktop.offer` are not in it), so nothing is claimed.
        XCTAssertNil(GalleryDesktopText.reason(for: nil as RegistryWidgetEntry.PermissionsSummary?))
        XCTAssertNil(GalleryDesktopText.reason(for: .init(
            exec: ["gh"], keychain: true, notifications: true, network: ["api.github.com"],
            reminders: false, calendar: false
        )))
    }

    func testDesktopReasonFromAManifestFollowsTheMirrorsRule() throws {
        func manifest(_ extra: String) throws -> Manifest {
            try Manifest.decode(from: Data("""
            {"schemaVersion": 1, "id": "dev.test.desktop", "name": "T", "version": "1.0",
             "entry": {"kind": "workflow", "main": "workflow.json"} \(extra)}
            """.utf8))
        }
        XCTAssertNil(GalleryDesktopText.reason(for: try manifest("")))
        XCTAssertEqual(GalleryDesktopText.reason(for: try manifest(
            #", "permissions": {"exec": [{"command": "echo", "sensitiveOutput": true}]}"#
        )), .sensitive)
        XCTAssertNil(GalleryDesktopText.reason(for: try manifest(
            #", "permissions": {"exec": [{"command": "echo", "sensitiveOutput": false}]}"#
        )))
        XCTAssertEqual(GalleryDesktopText.reason(for: try manifest(
            #", "permissions": {"vault": {"provider": "bitwarden"}}"#
        )), .sensitive)
        XCTAssertEqual(GalleryDesktopText.reason(for: try manifest(
            #", "permissions": {"calendar": true}"#
        )), .personalData)
        XCTAssertEqual(GalleryDesktopText.reason(for: try manifest(
            #", "desktop": {"offer": false}"#
        )), .notOffered)
        XCTAssertNil(GalleryDesktopText.reason(for: try manifest(#", "desktop": {"offer": true}"#)))
        for reason in [GalleryDesktopText.Reason.personalData, .sensitive, .notOffered] {
            XCTAssertFalse(GalleryDesktopText.sentence(for: reason).isEmpty)
        }
    }

    @MainActor
    func testModelPrefersTheBundledManifestAndFallsBackToTheSummary() {
        let bundled = RegistryWidgetEntry(
            id: "dev.barshelf.tailscale", name: "Tailscale",
            install: .init(url: "https://example.invalid/tailscale", bundled: "tailscale")
        )
        let external = RegistryWidgetEntry(
            id: "dev.example.agenda", name: "Agenda", install: .init(url: "https://example.invalid/agenda"),
            permissions: .init(calendar: true)
        )
        let plain = RegistryWidgetEntry(
            id: "dev.example.plain", name: "Plain", install: .init(url: "https://example.invalid/plain"),
            permissions: .init(exec: ["gh"])
        )
        let model = GalleryModel(widgetsDirectory: FileManager.default.temporaryDirectory
            .appendingPathComponent("barshelf-gallery-unused-\(UUID().uuidString)", isDirectory: true))
        model.setEntries(forPreview: [bundled, external, plain])
        XCTAssertEqual(model.desktopUnavailableReason(for: bundled), .sensitive)
        XCTAssertEqual(model.desktopUnavailableReason(for: external), .personalData)
        XCTAssertNil(model.desktopUnavailableReason(for: plain), "unsettled: no claim either way")
    }

    /// Every bundled widget the app keeps off the desktop gets the line on
    /// its gallery page, and no other does — checked against the real
    /// manifests and the shipped catalog.
    func testBundledEntriesFlagExactlyTheWidgetsKeptOffTheDesktop() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let registry = try RegistryIndex.parse(
            Data(contentsOf: root.appendingPathComponent("registry/preview.json"))
        ).index
        let reasons = GalleryModel.bundledDesktopReasons(for: registry.widgets)
        var expected: [String: GalleryDesktopText.Reason] = [:]
        for entry in registry.widgets {
            guard let bundled = entry.install.bundled else { continue }
            let manifest = try Manifest.decode(
                from: Data(contentsOf: root.appendingPathComponent("widgets/\(bundled)/widget.json"))
            )
            let permissions = manifest.permissions
            let sensitive = (permissions?.exec?.contains { $0.sensitiveOutput == true } ?? false)
                || permissions?.vault != nil
            let personal = permissions?.calendar == true || permissions?.reminders == true
            if personal { expected[entry.id] = .personalData }
            else if sensitive { expected[entry.id] = .sensitive }
            else if manifest.desktop?.offer == false { expected[entry.id] = .notOffered }
        }
        XCTAssertEqual(reasons, expected)
        let slugs = Set(reasons.keys.map { $0.replacingOccurrences(of: "dev.barshelf.", with: "") })
        XCTAssertEqual(slugs, [
            "bitwarden", "clipboard-shelf", "developer-inbox", "github-actions", "kubernetes",
            "next-meeting", "project-status", "reminders", "site-monitor", "tailscale",
        ])
    }

    func testRequirementsSplitAndKnownToolsGetAnInstallCommand() {
        let requirements = GalleryRequirementText.requirements(from: "gh CLI + Deno")
        XCTAssertEqual(requirements.map(\.name), ["gh CLI", "Deno"])
        XCTAssertEqual(requirements.map(\.command), ["gh", "deno"])
        XCTAssertEqual(requirements.map(\.installCommand), ["brew install gh", "brew install deno"])

        let unknown = GalleryRequirementText.requirements(from: "muxa CLI")
        XCTAssertEqual(unknown.first?.command, "muxa")
        XCTAssertNil(unknown.first?.installCommand)
        XCTAssertNil(unknown.first?.downloadPage)
        XCTAssertTrue(GalleryRequirementText.requirements(from: nil).isEmpty)
    }

    /// A Mac without Homebrew cannot run any of the commands.
    func testEveryBrewCommandHasADownloadPageToo() {
        for tool in GalleryRequirementText.knownInstallCommands.keys {
            XCTAssertEqual(GalleryRequirementText.knownDownloadPages[tool]?.scheme, "https", tool)
        }
        let homebrew = GalleryRequirementText.requirements(from: "Homebrew").first
        XCTAssertNil(homebrew?.installCommand)
        XCTAssertEqual(homebrew?.downloadPage?.host(), "brew.sh")
    }
}
