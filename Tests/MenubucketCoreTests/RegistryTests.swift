import XCTest
@testable import MenubucketCore

final class RegistryTests: XCTestCase {
    // MARK: Fixtures

    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("registry-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: tempDir, withIntermediateDirectories: true
        )
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    private static let validIndexJSON = """
    {
      "schemaVersion": 1,
      "name": "test registry",
      "updatedAt": "2026-07-08T00:00:00Z",
      "widgets": [
        {
          "id": "dev.example.one",
          "name": "One",
          "description": "First widget",
          "version": "1.2.3",
          "author": "tester",
          "icon": "gauge",
          "kind": "exec",
          "tags": ["dev", "ai"],
          "screenshot": "https://example.com/one.png",
          "readme": "https://github.com/owner/repo/blob/main/widgets/one/README.md",
          "install": { "url": "https://github.com/owner/repo/tree/main/widgets/one", "bundled": "one" },
          "permissions": { "exec": ["one-cli"], "keychain": true, "notifications": false },
          "homepage": "https://example.com"
        },
        {
          "id": "dev.example.two",
          "name": "Two",
          "kind": "script",
          "install": { "url": "https://example.com/two.mbw" }
        }
      ]
    }
    """

    private func write(_ json: String, name: String = "index.json") throws -> URL {
        let url = tempDir.appendingPathComponent(name)
        try Data(json.utf8).write(to: url)
        return url
    }

    private func makeClient(
        env: [String: String] = [:],
        remote: URL? = nil,
        bundled: [URL] = [],
        useBundledCatalogForPackagedWidgets: Bool = false,
        cacheMaxAge: TimeInterval = 24 * 60 * 60,
        fetch: @escaping RegistryClient.Fetcher = { _ in
            throw RegistryError.fileNotFound("no fetcher configured")
        }
    ) -> RegistryClient {
        RegistryClient(configuration: RegistryClient.Configuration(
            environment: env,
            defaultRemoteURL: remote,
            bundledFallbacks: bundled,
            useBundledCatalogForPackagedWidgets: useBundledCatalogForPackagedWidgets,
            cacheDirectory: tempDir.appendingPathComponent("cache", isDirectory: true),
            cacheMaxAge: cacheMaxAge,
            fetch: fetch
        ))
    }

    // MARK: Parsing

    func testOversizedValidLocalRegistryFallsBackWithoutLoadingTheWholeFile() async throws {
        let oversized = tempDir.appendingPathComponent("oversized.json")
        var data = Data(Self.validIndexJSON.utf8)
        data.append(Data(repeating: UInt8(ascii: " "), count: RegistryClient.maxResponseBytes))
        try data.write(to: oversized)
        let fallback = try write(Self.validIndexJSON, name: "fallback.json")
        let result = try await makeClient(env: ["BARSHELF_REGISTRY": oversized.path],
                                          bundled: [fallback]).load()
        XCTAssertEqual(result.source, .bundled(fallback))
        XCTAssertFalse(result.warnings.isEmpty)
    }

    func testParsesValidIndex() throws {
        let (index, warnings) = try RegistryIndex.parse(Data(Self.validIndexJSON.utf8))

        XCTAssertTrue(warnings.isEmpty)
        XCTAssertEqual(index.schemaVersion, 1)
        XCTAssertEqual(index.name, "test registry")
        XCTAssertEqual(index.updatedAt, "2026-07-08T00:00:00Z")
        XCTAssertEqual(index.widgets.count, 2)

        let first = index.widgets[0]
        XCTAssertEqual(first.id, "dev.example.one")
        XCTAssertEqual(first.name, "One")
        XCTAssertEqual(first.description, "First widget")
        XCTAssertEqual(first.version, "1.2.3")
        XCTAssertEqual(first.icon, "gauge")
        XCTAssertEqual(first.kind, "exec")
        XCTAssertEqual(first.tags, ["dev", "ai"])
        XCTAssertEqual(first.screenshot, "https://example.com/one.png")
        XCTAssertEqual(
            first.readme,
            "https://github.com/owner/repo/blob/main/widgets/one/README.md"
        )
        XCTAssertEqual(first.install.url, "https://github.com/owner/repo/tree/main/widgets/one")
        XCTAssertEqual(first.install.bundled, "one")
        XCTAssertEqual(first.permissions?.exec, ["one-cli"])
        XCTAssertEqual(first.permissions?.keychain, true)
        XCTAssertEqual(first.permissions?.notifications, false)
        XCTAssertEqual(first.homepage, "https://example.com")

        // Optional fields absent on a minimal entry.
        let second = index.widgets[1]
        XCTAssertEqual(second.id, "dev.example.two")
        XCTAssertNil(second.description)
        XCTAssertNil(second.permissions)
    }

    func testSkipsBrokenEntriesWithWarnings() throws {
        let json = """
        {
          "schemaVersion": 1,
          "widgets": [
            { "id": "dev.ok.a", "name": "A", "install": { "url": "https://example.com/a.zip" } },
            { "id": "dev.broken.no-name", "install": { "url": "https://example.com/b.zip" } },
            { "id": "dev.broken.no-install", "name": "C" },
            "not-an-object",
            { "id": "", "name": "EmptyID", "install": { "url": "https://example.com/d.zip" } },
            { "id": "dev.broken.empty-url", "name": "E", "install": { "url": "  " } },
            { "id": "dev.ok.f", "name": "F", "install": { "url": "https://example.com/f.zip" } }
          ]
        }
        """
        let (index, warnings) = try RegistryIndex.parse(Data(json.utf8))

        XCTAssertEqual(index.widgets.map(\.id), ["dev.ok.a", "dev.ok.f"])
        // 5 broken entries → 5 warnings.
        XCTAssertEqual(warnings.count, 5)
        XCTAssertTrue(warnings.contains { $0.contains("name") })
        XCTAssertTrue(warnings.contains { $0.contains("install") })
        XCTAssertTrue(warnings.contains { $0.contains("empty id") })
        XCTAssertTrue(warnings.contains { $0.contains("empty install.url") })
    }

    func testRejectsWrongSchemaVersion() {
        let json = """
        { "schemaVersion": 2, "widgets": [] }
        """
        XCTAssertThrowsError(try RegistryIndex.parse(Data(json.utf8))) { error in
            XCTAssertEqual(
                error as? RegistryError, .unsupportedSchemaVersion(2)
            )
        }
    }

    func testRejectsMalformedJSON() {
        XCTAssertThrowsError(try RegistryIndex.parse(Data("not json".utf8)))
        XCTAssertThrowsError(try RegistryIndex.parse(Data("{}".utf8))) // no schemaVersion
    }

    func testShippedSampleIndexParses() throws {
        // repo-root registry/preview.json — the catalog shipped with the app.
        let sample = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()  // MenubucketCoreTests
            .deletingLastPathComponent()  // Tests
            .deletingLastPathComponent()  // repo root
            .appendingPathComponent("registry/preview.json")
        let (index, warnings) = try RegistryIndex.parse(Data(contentsOf: sample))
        XCTAssertEqual(index.schemaVersion, 1)
        XCTAssertEqual(index.widgets.count, 45)
        XCTAssertTrue(warnings.isEmpty, "\(warnings)")
        XCTAssertEqual(
            Set(index.widgets.compactMap(\.kind)),
            ["exec", "script", "workflow"]
        )
        // Only actual PATH-resolvable CLI/runtime dependencies carry the
        // display-only `requires` badge; platform capabilities do not.
        let byID = Dictionary(uniqueKeysWithValues: index.widgets.map { ($0.id, $0) })
        XCTAssertEqual(byID["dev.barshelf.aas-usage"]?.requires, "aas CLI")
        XCTAssertEqual(byID["dev.barshelf.otpeek"]?.requires, "otpeek CLI")
        XCTAssertEqual(byID["dev.barshelf.tend-watch"]?.requires, "tend CLI + Deno")
        XCTAssertNil(byID["dev.barshelf.battery-meter"]?.requires)
        XCTAssertNil(byID["dev.barshelf.today"]?.requires)
        XCTAssertNil(byID["dev.barshelf.recent-files-grid"]?.requires)
        // Reaches its feed over HTTP, so it needs no CLI on PATH.
        XCTAssertNil(byID["dev.barshelf.codex-reset"]?.requires)
        XCTAssertNil(byID["dev.barshelf.quick-shelf"]?.requires)
        XCTAssertEqual(
            byID["dev.barshelf.next-meeting"]?.readme,
            "https://github.com/Open330/barshelf/blob/main/widgets/next-meeting/README.md"
        )
        XCTAssertEqual(
            byID["dev.barshelf.developer-inbox"]?.screenshot,
            "https://raw.githubusercontent.com/Open330/barshelf/main/assets/widget-previews/tile-developer-inbox.png"
        )
        // Origin-project links surfaced per user feedback (Stashbar / aas / otpeek).
        XCTAssertEqual(
            byID["dev.barshelf.recent-files-grid"]?.homepage,
            "https://github.com/jiunbae/stashbar"
        )
        XCTAssertEqual(
            byID["dev.barshelf.aas-usage"]?.homepage,
            "https://github.com/Open330/aas"
        )
        XCTAssertEqual(
            byID["dev.barshelf.otpeek"]?.homepage,
            "https://github.com/jiunbae/otpeek"
        )
        XCTAssertEqual(
            byID["dev.barshelf.tend-watch"]?.homepage,
            "https://github.com/Open330/tend"
        )
        // Built-in widgets bundle for offline install…
        XCTAssertEqual(byID["dev.barshelf.today"]?.install.bundled, "today")
        XCTAssertEqual(byID["dev.barshelf.battery-meter"]?.install.bundled, "battery-meter")
        // …while custom widgets are owned by their tool's repo and install
        // over the network from a GitHub URL (no bundled copy in this app).
        XCTAssertNil(byID["dev.barshelf.otpeek"]?.install.bundled)
        XCTAssertNil(byID["dev.barshelf.tend-watch"]?.install.bundled)
        XCTAssertNil(byID["dev.barshelf.aas-usage"]?.install.bundled)
        XCTAssertEqual(
            byID["dev.barshelf.aas-usage"]?.install.url,
            "https://github.com/Open330/aas/tree/main/widgets/barshelf-aas-usage"
        )
        XCTAssertEqual(
            byID["dev.barshelf.tend-watch"]?.install.url,
            "https://github.com/Open330/tend/tree/main/widgets/tend-watch"
        )
        XCTAssertEqual(
            byID["dev.barshelf.otpeek"]?.install.url,
            "https://github.com/jiunbae/otpeek/tree/main/widgets/otpeek"
        )
        XCTAssertEqual(
            byID["dev.barshelf.recent-files-grid"]?.install.url,
            "https://github.com/jiunbae/stashbar"
        )
        // Stashbar's own bundled widget installs straight from its repo —
        // no local bundled copy in this app.
        XCTAssertEqual(
            byID["dev.menubucket.stashbar-recent-files"]?.install.url,
            "https://github.com/jiunbae/stashbar"
        )
        XCTAssertNil(byID["dev.menubucket.stashbar-recent-files"]?.install.bundled)
    }

    // MARK: Resolution order

    func testOfficialGalleryPairsBundledEntriesOnFreshAndCachedLoads() async throws {
        let stable = URL(string: "https://official.example/index.json")!
        let offline = Self.validIndexJSON
        let published = offline
            .replacingOccurrences(of: "\"1.2.3\"", with: "\"0.9.0\"")
            .replacingOccurrences(of: "First widget", with: "Retired metadata")
            .replacingOccurrences(of: "https://example.com/two.mbw", with: "https://example.com/new.mbw")
        let fallback = try write(offline)
        let client = makeClient(
            remote: stable, bundled: [fallback], useBundledCatalogForPackagedWidgets: true
        ) { _ in Data(published.utf8) }

        let fresh = try await client.load()
        let cached = try await client.load()
        XCTAssertEqual(fresh.source, .remote(stable))
        XCTAssertEqual(cached.source, .cache(stable))
        XCTAssertEqual(fresh.index, cached.index)
        let bundled = try RegistryIndex.parse(Data(offline.utf8)).index.widgets[0]
        XCTAssertEqual(fresh.index.widgets.first, bundled)
        XCTAssertEqual(fresh.index.widgets.last?.install.url, "https://example.com/new.mbw")
    }

    func testOfficialGalleryLeavesExplicitRemoteOverrideIntact() async throws {
        let override = URL(string: "https://override.example/index.json")!
        let remoteJSON = Self.validIndexJSON.replacingOccurrences(of: "\"1.2.3\"", with: "\"5.0.0\"")
        let client = makeClient(
            env: [RegistryClient.environmentVariable: override.absoluteString],
            remote: URL(string: "https://official.example/index.json"),
            bundled: [try write(Self.validIndexJSON)], useBundledCatalogForPackagedWidgets: true
        ) { _ in Data(remoteJSON.utf8) }
        let result = try await client.load()
        XCTAssertEqual(result.source, .remote(override))
        XCTAssertEqual(result.index.widgets.first?.version, "5.0.0")
    }

    @MainActor // XCTest left some of its failures out of the count off it
    func testLegacyGalleryFallbackArchivesInstallOn0745() async throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let stable = try RegistryIndex.parse(Data(contentsOf: root.appendingPathComponent("registry/index.json")))
        XCTAssertTrue(stable.warnings.isEmpty)
        let preview = try RegistryIndex.parse(Data(contentsOf: root.appendingPathComponent("registry/preview.json"))).index
        for slug in ["weather", "system", "network"] {
            let id = "dev.barshelf.\(slug)"
            let entry = try XCTUnwrap(stable.index.widgets.first { $0.id == id })
            XCTAssertEqual(entry.install.bundled, slug)
            XCTAssertEqual(try WidgetInstallSource.parse(entry.install.downloadURL).kind, .archive)
            XCTAssertEqual(entry.install.downloadURL, entry.install.archiveURL)
            XCTAssertNotEqual(entry.install.url, entry.install.downloadURL)
            XCTAssertFalse(SemanticVersionOrder.isNewer(entry.minHostVersion, than: "0.7.45"))

            let archive = root.appendingPathComponent("registry/packages/v0.7.45/\(slug).mbw")
            let session = try await HeadlessInstaller.fetchSession(input: archive.path)
            defer { try? FileManager.default.removeItem(at: session.stagingRoot) }
            XCTAssertEqual(session.discovery.candidates.count, 1)
            let candidate = InstallCandidate(try XCTUnwrap(session.discovery.candidates.first))
            XCTAssertEqual(candidate.manifest.id, entry.id)
            XCTAssertEqual(candidate.displayVersion, entry.version)
            XCTAssertEqual(candidate.manifest.minHostVersion, entry.minHostVersion)
            _ = try HeadlessInstaller.install(candidate, into: tempDir, hostVersion: "0.7.45")

            let previewEntry = try XCTUnwrap(preview.widgets.first { $0.id == id })
            let sourceDirectory = root.appendingPathComponent("widgets/\(slug)")
            let newer = try HeadlessInstaller.fetchSession(directory: sourceDirectory)
            defer { try? FileManager.default.removeItem(at: newer.stagingRoot) }
            let newerCandidate = InstallCandidate(try XCTUnwrap(newer.discovery.candidates.first))
            XCTAssertEqual(newerCandidate.displayVersion, previewEntry.version)
            XCTAssertEqual(newerCandidate.manifest.minHostVersion, previewEntry.minHostVersion)
            XCTAssertTrue(SemanticVersionOrder.isNewer(previewEntry.minHostVersion, than: "0.7.45"))
            XCTAssertThrowsError(try HeadlessInstaller.install(newerCandidate, into: tempDir, hostVersion: "0.7.45"))
            let required = try XCTUnwrap(previewEntry.minHostVersion)
            _ = try HeadlessInstaller.install(newerCandidate, into: tempDir, hostVersion: required)
        }
    }

    func testEnvironmentLocalPathWins() async throws {
        let file = try write(Self.validIndexJSON, name: "env-index.json")
        let client = makeClient(
            env: ["BARSHELF_REGISTRY": file.path],
            remote: URL(string: "https://unreachable.example/index.json"),
            fetch: { _ in
                XCTFail("remote must not be fetched when env path works")
                throw RegistryError.fileNotFound("unexpected")
            }
        )
        let result = try await client.load()
        XCTAssertEqual(result.source, .environmentFile(file.path))
        XCTAssertEqual(result.index.widgets.count, 2)
    }

    func testEnvironmentRemoteURLIsFetched() async throws {
        let envURL = URL(string: "https://env.example/index.json")!
        let client = makeClient(
            env: ["BARSHELF_REGISTRY": envURL.absoluteString],
            remote: URL(string: "https://default.example/index.json"),
            fetch: { url in
                XCTAssertEqual(url, envURL)
                return Data(Self.validIndexJSON.utf8)
            }
        )
        let result = try await client.load()
        XCTAssertEqual(result.source, .remote(envURL))
    }

    func testBrokenEnvironmentFallsBackToRemote() async throws {
        let remote = URL(string: "https://default.example/index.json")!
        let client = makeClient(
            env: ["BARSHELF_REGISTRY": tempDir.appendingPathComponent("missing.json").path],
            remote: remote,
            fetch: { _ in Data(Self.validIndexJSON.utf8) }
        )
        let result = try await client.load()
        XCTAssertEqual(result.source, .remote(remote))
        XCTAssertTrue(result.warnings.contains { $0.contains("BARSHELF_REGISTRY") })
    }

    func testLegacyEnvironmentVariableStillWorks() async throws {
        let file = try write(Self.validIndexJSON, name: "legacy-env-index.json")
        let client = makeClient(env: ["MENUBUCKET_REGISTRY": file.path])
        let result = try await client.load()
        XCTAssertEqual(result.source, .environmentFile(file.path))
    }

    func testRemoteFailureFallsBackToBundled() async throws {
        let bundled = try write(Self.validIndexJSON, name: "bundled.json")
        let client = makeClient(
            remote: URL(string: "https://down.example/index.json"),
            bundled: [
                tempDir.appendingPathComponent("does-not-exist.json"),
                bundled,
            ],
            fetch: { url in throw RegistryError.httpStatus(500, url) }
        )
        let result = try await client.load()
        XCTAssertEqual(result.source, .bundled(bundled))
        XCTAssertEqual(result.index.widgets.count, 2)
    }

    func testAllSourcesFailingThrows() async {
        let client = makeClient(
            remote: URL(string: "https://down.example/index.json"),
            bundled: [tempDir.appendingPathComponent("nope.json")],
            fetch: { url in throw RegistryError.httpStatus(500, url) }
        )
        do {
            _ = try await client.load()
            XCTFail("expected allSourcesFailed")
        } catch let RegistryError.allSourcesFailed(details) {
            XCTAssertFalse(details.isEmpty)
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    // MARK: Caching

    func testSecondLoadServedFromCache() async throws {
        let remote = URL(string: "https://cached.example/index.json")!
        let counter = FetchCounter()
        let client = makeClient(remote: remote, fetch: { _ in
            counter.increment()
            return Data(Self.validIndexJSON.utf8)
        })

        let first = try await client.load()
        XCTAssertEqual(first.source, .remote(remote))
        let second = try await client.load()
        XCTAssertEqual(second.source, .cache(remote))
        XCTAssertEqual(counter.count, 1)
        XCTAssertEqual(second.index.widgets.count, 2)
    }

    func testForceRefreshBypassesCache() async throws {
        let remote = URL(string: "https://cached.example/index.json")!
        let counter = FetchCounter()
        let client = makeClient(remote: remote, fetch: { _ in
            counter.increment()
            return Data(Self.validIndexJSON.utf8)
        })

        _ = try await client.load()
        let refreshed = try await client.load(forceRefresh: true)
        XCTAssertEqual(refreshed.source, .remote(remote))
        XCTAssertEqual(counter.count, 2)
    }

    func testExpiredCacheRefetches() async throws {
        let remote = URL(string: "https://stale.example/index.json")!
        let counter = FetchCounter()
        let client = makeClient(
            remote: remote,
            cacheMaxAge: 0.05,
            fetch: { _ in
                counter.increment()
                return Data(Self.validIndexJSON.utf8)
            }
        )

        _ = try await client.load()
        try await Task.sleep(nanoseconds: 100_000_000)
        let second = try await client.load()
        XCTAssertEqual(second.source, .remote(remote))
        XCTAssertEqual(counter.count, 2)
    }

    func testFetchFailureFallsBackToStaleCache() async throws {
        let remote = URL(string: "https://flaky.example/index.json")!
        let counter = FetchCounter()
        let client = makeClient(
            remote: remote,
            cacheMaxAge: 0.05,
            fetch: { url in
                counter.increment()
                if counter.count == 1 {
                    return Data(Self.validIndexJSON.utf8)
                }
                throw RegistryError.httpStatus(500, url)
            }
        )

        _ = try await client.load()
        try await Task.sleep(nanoseconds: 100_000_000)
        let second = try await client.load()
        XCTAssertEqual(second.source, .cache(remote))
        XCTAssertEqual(second.index.widgets.count, 2)
        XCTAssertTrue(second.warnings.contains { $0.contains("refresh failed") })
    }

    func testCacheFileNamesAreDistinctPerURL() {
        let client = makeClient()
        let a = client.cacheFileURL(for: URL(string: "https://a.example/index.json")!)
        let b = client.cacheFileURL(for: URL(string: "https://b.example/index.json")!)
        XCTAssertNotEqual(a, b)
    }

    private final class FetchCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        var count: Int {
            lock.lock(); defer { lock.unlock() }
            return value
        }
        func increment() {
            lock.lock(); defer { lock.unlock() }
            value += 1
        }
    }

    func testSystemTelemetrySummaryParsesForTheGalleryChip() throws {
        let sample = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("registry/preview.json")
        let (index, _) = try RegistryIndex.parse(Data(contentsOf: sample))
        let sensors = try XCTUnwrap(index.widgets.first { $0.id == "dev.barshelf.sensors" })
        XCTAssertEqual(sensors.permissions?.system, ["sensors"])
        // The native system source replaced a /bin/sh pipeline — the summary
        // must stop claiming a command the widget no longer runs.
        let system = try XCTUnwrap(index.widgets.first { $0.id == "dev.barshelf.system" })
        XCTAssertEqual(system.permissions?.exec, [])
        XCTAssertEqual(system.permissions?.system, ["cpu", "memory", "disk", "processes"])
    }

}
