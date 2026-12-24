import XCTest
import MenubucketCore
@testable import MenubucketApp

/// The approval card must not leave the widest grant out of what it says.
final class PermissionCardNetworkTests: XCTestCase {
    private func request(_ hosts: [String]) throws -> PermissionRequest {
        let manifest = Manifest(schemaVersion: 1, id: "dev.test.network", name: "Network",
                                entry: .init(kind: "workflow"), permissions: .init(network: hosts))
        return try XCTUnwrap(PermissionCardText.requests(for: manifest).first { $0.symbol == "network" })
    }

    func testAnyServerIsSaidWhereverItIsListed() throws {
        let any = try request(["*"]).description
        XCTAssertEqual(any, "Connect to any server on the internet")
        XCTAssertEqual(try request(["a.com", "b.com", "c.com", "d.com", " * "]).description, any)
    }

    func testHostsBeyondTheFirstFourAreCountedAndListedInDetails() throws {
        let hosts = ["a.com", "b.com", "c.com", "d.com", "e.com", "*.f.com"]
        let request = try request(hosts)
        // A wildcard covers more than one host, so it is never the one left out.
        XCTAssertEqual(request.description, "Connect to *.f.com, a.com, b.com, c.com and 2 more")
        XCTAssertEqual(request.details, [hosts.joined(separator: "\n")])
    }

    func testAFewHostsAreAllNamed() throws {
        let request = try request(["a.com", "b.com"])
        XCTAssertEqual(request.description, "Connect to a.com, b.com")
        XCTAssertEqual(request.details, [])
    }

    func testTheSettingsSummarySaysAnyServerToo() {
        let manifest = Manifest(schemaVersion: 1, id: "dev.test.network", name: "Network",
                                entry: .init(kind: "workflow"), permissions: .init(network: ["a.com", "*"]))
        XCTAssertEqual(WidgetPermissionSummary.lines(for: manifest).map(\.text),
                       ["Connect to any server on the internet"])
    }

    func testTheWidestWildcardIsNamedFirst() throws {
        let hosts = ["*.a.example.com", "*.b.example.com", "*.c.example.com", "*.d.example.com", "*.com"]
        XCTAssertTrue(try request(hosts).description.hasPrefix("Connect to *.com, *.a.example.com"))
        // Patterns that match nothing do not push it out.
        XCTAssertTrue(try request(["a*", "b*", "c*", "d*", "*.com"]).description.hasPrefix("Connect to *.com, a*"))
    }

    @MainActor func testTheOtherScreensSayAnyServerToo() {
        let permissions = RegistryWidgetEntry.PermissionsSummary(network: ["a.com", "*"])
        XCTAssertEqual(GalleryPermissionText.lines(for: permissions).map(\.sentence),
                       ["Connects to any server on the internet."])
        XCTAssertEqual(WidgetInstaller.permissionPhrases(permissions), ["connect to any server on the internet"])
    }
}
