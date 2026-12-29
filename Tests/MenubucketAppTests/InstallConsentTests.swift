import XCTest
@testable import MenubucketApp
import MenubucketCore

final class InstallConsentTests: XCTestCase {
    private func manifest(_ permissions: String) throws -> Manifest {
        try JSONDecoder().decode(Manifest.self, from: Data("""
        {"schemaVersion":1,"id":"dev.test.consent","name":"Consent","version":"1.0.0",
         "entry":{"type":"workflow","path":"workflow.json"},"permissions":\(permissions)}
        """.utf8))
    }

    private func lines(_ manifest: Manifest, bundled: Bool = true, installed: Bool = false) -> [String]? {
        InstallConsent.lines(for: manifest, workflow: nil, isBundled: bundled, isInstalled: installed)?.map(\.text)
    }

    func testOnlyANewBundledWidgetIsAllowedByItsInstallWindow() throws {
        let manifest = try manifest(#"{"readPaths":["~/Downloads"],"notifications":true}"#)
        XCTAssertEqual(lines(manifest)?.count, 2)
        XCTAssertNil(lines(manifest, bundled: false), "a widget from elsewhere still asks before it runs")
        XCTAssertNil(lines(manifest, installed: true), "an update or a replaced copy still asks")
        XCTAssertNil(lines(try self.manifest("{}")), "nothing to allow")
    }

    func testAPackAnswerCountsOnlyForThePermissionsItShowed() throws {
        let shown = try manifest(#"{"notifications":true}"#)
        let answer = InstallConsent.Shown(permissions: shown.permissions, phrases: ["x"])
        XCTAssertTrue(answer.covers(shown))
        XCTAssertFalse(answer.covers(try manifest(#"{"notifications":true,"network":["example.com"]}"#)))
    }

    func testACommandsEnvironmentIsListed() throws {
        let manifest = try manifest(#"{"exec":[{"command":"/bin/date","env":["MY_TOKEN"]}]}"#)
        XCTAssertTrue(try XCTUnwrap(lines(manifest)).contains { $0.contains("MY_TOKEN") })
    }

    func testOnlyWidgetsInsideTheAppCount() {
        let resources = URL(fileURLWithPath: "/Applications/BarShelf.app/Contents/Resources")
        XCTAssertTrue(InstallConsent.isInsideApp(resources.appendingPathComponent("widgets/today"), resources: resources))
        XCTAssertFalse(InstallConsent.isInsideApp(URL(fileURLWithPath: "/src/barshelf/widgets/today"), resources: resources))
        XCTAssertFalse(InstallConsent.isInsideApp(resources.appendingPathComponent("widgets/today"), resources: nil))
    }

    /// Every permission that needs an approval must be readable in the
    /// window, or the answer would allow something it did not say.
    func testEveryPermissionThatNeedsApprovalIsListed() throws {
        for permissions in [
            #"{"exec":[{"command":"/bin/date"}]}"#, #"{"network":["example.com"]}"#, #"{"readPaths":["~/x"]}"#, #"{"env":["HOME"]}"#,
            #"{"keychain":true}"#, #"{"notifications":true}"#, #"{"reminders":true}"#, #"{"calendar":true}"#,
            #"{"storage":true}"#, #"{"vault":{"provider":"bitwarden"}}"#,
        ] {
            let manifest = try manifest(permissions)
            XCTAssertTrue(PermissionStore.requiresApproval(for: manifest), permissions)
            XCTAssertEqual(lines(manifest)?.isEmpty, false, permissions)
        }
    }
}
