import XCTest
@testable import MenubucketCore

/// Every builder preset must produce files that decode as a manifest +
/// workflow and evaluate through WorkflowEngine (the same path the app runs).
final class WidgetScaffoldTests: XCTestCase {
    private func generate(_ spec: WidgetBuilderScaffold.Spec) throws -> (Manifest, WorkflowDefinition) {
        let files = try WidgetBuilderScaffold.files(for: spec)
        let manifestData = Data(try XCTUnwrap(files["widget.json"]).utf8)
        let workflowData = Data(try XCTUnwrap(files["workflow.json"]).utf8)
        let manifest = try Manifest.decode(from: manifestData)
        let workflow = try WorkflowDefinition.decode(from: workflowData)
        return (manifest, workflow)
    }

    func testSlugSanitizesNames() {
        XCTAssertEqual(WidgetBuilderScaffold.slug(from: "My CI Status!"), "my-ci-status")
        XCTAssertEqual(WidgetBuilderScaffold.slug(from: "  spaced  out  "), "spaced-out")
        XCTAssertEqual(WidgetBuilderScaffold.slug(from: "@@@"), "widget")
        XCTAssertEqual(WidgetBuilderScaffold.slug(from: "kube-pods"), "kube-pods")
    }

    func testDerivedIDAndMetadata() throws {
        let (manifest, _) = try generate(.init(
            name: "Kube Pods",
            icon: "cube.box",
            group: "Ops",
            size: "L",
            refreshIntervalSec: 60,
            source: .staticText("hi"),
            display: .text
        ))
        XCTAssertEqual(manifest.id, "dev.barshelf.user.kube-pods")
        XCTAssertEqual(manifest.name, "Kube Pods")
        XCTAssertEqual(manifest.icon, "cube.box")
        XCTAssertEqual(manifest.bucket?.group, "Ops")
        XCTAssertEqual(manifest.bucket?.size, "L")
        XCTAssertEqual(manifest.entry.kind, "workflow")
        XCTAssertEqual(manifest.entry.main, "workflow.json")
        XCTAssertEqual(manifest.refresh?.interval, 60)
        XCTAssertEqual(manifest.refresh?.onOpen, true)
    }

    func testAppearanceWritesAuthorDefaults() throws {
        let (manifest, _) = try generate(.init(
            name: "Styled",
            source: .staticText("status"),
            display: .text,
            appearance: WidgetAppearance(
                accent: "green",
                density: .compact,
                cardStyle: .tinted,
                showHeader: false
            )
        ))
        XCTAssertEqual(manifest.appearance?.accent, "green")
        XCTAssertEqual(manifest.appearance?.density, .compact)
        XCTAssertEqual(manifest.appearance?.cardStyle, .tinted)
        XCTAssertEqual(manifest.appearance?.showHeader, false)
    }

    func testStaticTextWidgetEvaluates() throws {
        let (manifest, workflow) = try generate(.init(
            name: "Note", source: .staticText("remember to hydrate"), display: .text
        ))
        XCTAssertNil(manifest.permissions) // no I/O, no permissions
        let output = try WorkflowEngine.evaluate(workflow, sources: [:], settings: .object([:]))
        XCTAssertTrue(flatten(output.viewTree).contains("remember to hydrate"))
    }

    func testCommandListDeclaresExecPermissionAndEvaluates() throws {
        let (manifest, workflow) = try generate(.init(
            name: "Branches",
            source: .command(argv: ["git", "branch", "--format=%(refname:short)"], json: false),
            display: .text
        ))
        // First-run approval gate: the command must be in the allowlist.
        let exec = try XCTUnwrap(manifest.permissions?.exec?.first)
        XCTAssertEqual(exec.command, "git")
        XCTAssertEqual(exec.allowedArgs, [["branch", "--format=%(refname:short)"]])
        XCTAssertTrue(ExecAllowlist.permits(
            command: ["git", "branch", "--format=%(refname:short)"],
            permissions: manifest.permissions?.exec
        ))
        // text display over a string source.
        let output = try WorkflowEngine.evaluate(
            workflow, sources: ["data": .string("main\ndev")], settings: .object([:])
        )
        XCTAssertTrue(flatten(output.viewTree).contains("main\ndev"))
    }

    func testCommandJSONListRendersRows() throws {
        let (_, workflow) = try generate(.init(
            name: "Docker",
            source: .command(argv: ["docker", "ps", "--format", "json"], json: true),
            display: .list(field: "name")
        ))
        let rows: JSONValue = .array([
            .object(["name": .string("api")]),
            .object(["name": .string("db")]),
        ])
        let output = try WorkflowEngine.evaluate(
            workflow, sources: ["data": rows], settings: .object([:])
        )
        XCTAssertEqual(output.expandedItemCount, 2)
        let text = flatten(output.viewTree)
        XCTAssertTrue(text.contains("api"))
        XCTAssertTrue(text.contains("db"))
    }

    func testListRowSecondaryAndTrailingFields() throws {
        let (_, workflow) = try generate(.init(
            name: "Builds",
            source: .command(argv: ["x"], json: true),
            display: .list(field: "name"),
            listSecondary: "age",
            listTrailing: "status"
        ))
        let rows: JSONValue = .array([
            .object(["name": .string("Deploy API"), "age": .string("2m ago"), "status": .string("success")]),
        ])
        let output = try WorkflowEngine.evaluate(
            workflow, sources: ["data": rows], settings: .object([:])
        )
        let text = flatten(output.viewTree)
        XCTAssertTrue(text.contains("Deploy API"))  // primary
        XCTAssertTrue(text.contains("2m ago"))       // secondary line
        XCTAssertTrue(text.contains("success"))      // trailing value
        // The rich row wraps the title/subtitle in a vstack with a trailing spacer.
        let list = try XCTUnwrap(firstNode(ofType: "list", in: output.viewTree))
        let row = try XCTUnwrap(list.items?.first)
        XCTAssertNotNil(firstNode(ofType: "vstack", in: row))
        XCTAssertNotNil(firstNode(ofType: "spacer", in: row))
    }

    func testCommandJSONTableMapsColumns() throws {
        let (_, workflow) = try generate(.init(
            name: "Usage",
            source: .command(argv: ["aas", "usage", "--json"], json: true),
            display: .table(columns: [
                .init(title: "Account", field: "name"),
                .init(title: "Plan", field: "plan"),
            ])
        ))
        let rows: JSONValue = .array([
            .object(["name": .string("work"), "plan": .string("max")]),
        ])
        let output = try WorkflowEngine.evaluate(
            workflow, sources: ["data": rows], settings: .object([:])
        )
        let text = flatten(output.viewTree)
        XCTAssertTrue(text.contains("work"))
        XCTAssertTrue(text.contains("max"))
    }

    func testValueDisplayReadsObjectPath() throws {
        let (_, workflow) = try generate(.init(
            name: "Rate",
            source: .command(argv: ["fx"], json: true),
            display: .value(valuePath: "krw", caption: "USD→KRW")
        ))
        let output = try WorkflowEngine.evaluate(
            workflow, sources: ["data": .object(["krw": .number(1387)])], settings: .object([:])
        )
        let text = flatten(output.viewTree)
        XCTAssertTrue(text.contains("1387"))
        XCTAssertTrue(text.contains("USD→KRW"))
    }

    /// A value display is the card's one reading: a value with a digit is a
    /// hero at the size the card has when it renders (not the size it was
    /// made at); a value without one stays a plain title.
    func testValueDisplayIsAHeroReadingAtTheCardsSize() throws {
        let (_, workflow) = try generate(.init(
            name: "Rate", size: "M", source: .command(argv: ["fx"], json: true),
            display: .value(valuePath: "krw", caption: nil)
        ))
        func reading(_ value: JSONValue, size: String?) throws -> UINode {
            let output = try WorkflowEngine.evaluate(
                workflow, sources: ["data": .object(["krw": value])], settings: .object([:]),
                widget: size.map { .object(["size": .string($0)]) } ?? .object([:])
            )
            let shown = value.numberValue.map { String(Int($0)) } ?? value.stringValue
            func find(_ node: UINode) -> UINode? {
                if node.type == "text", node.text == shown { return node }
                return (node.children ?? []).lazy.compactMap(find).first
            }
            return try XCTUnwrap(find(output.viewTree))
        }
        for (size, points) in [("XS", 22.0), ("S", 26.0), ("M", 34.0), ("L", 34.0)] {
            XCTAssertEqual(try reading(.number(1387), size: size).size, points, size)
        }
        XCTAssertEqual(try reading(.string("42 ms"), size: nil).size, 34, "no size given: full width")
        let word = try reading(.string("operational"), size: "S")
        XCTAssertNil(word.size, "a word is not a reading")
        XCTAssertEqual(word.text, "operational")
    }

    func testFolderSourceHasSettingAndFileTemplate() throws {
        let (manifest, workflow) = try generate(.init(
            name: "Shots",
            source: .folder(path: "~/Pictures/Screenshots", limit: 12),
            display: .list(field: nil)
        ))
        // Folder path is a user-editable setting.
        XCTAssertEqual(manifest.settings?.first?.key, "folder")
        XCTAssertEqual(manifest.settings?.first?.type, "directory")
        XCTAssertEqual(manifest.permissions?.readPaths, ["~/Pictures/Screenshots"])

        let params = try WorkflowEngine.resolvedSourceParams(
            workflow, settings: .object(["folder": .string("/tmp")])
        )
        XCTAssertEqual(params["files"]?.objectValue?["path"], .string("/tmp"))
        XCTAssertEqual(params["files"]?.objectValue?["watch"], .bool(true))

        let items: JSONValue = .object(["items": .array([
            .object([
                "path": .string("/tmp/a.png"), "name": .string("a.png"),
                "modifiedAt": .number(0), "isDirectory": .bool(false),
            ]),
        ])])
        let output = try WorkflowEngine.evaluate(
            workflow, sources: ["files": items], settings: .object(["folder": .string("/tmp")])
        )
        let row = try XCTUnwrap(output.viewTree.children?.compactMap { node -> UINode? in
            node.type == "vstack" ? node : nil
        }.first?.children?.first { $0.type == "list" }?.items?.first)
        XCTAssertEqual(row.drag?.filePath, "/tmp/a.png")
        XCTAssertEqual(row.action?.path, "/tmp/a.png")
    }

    func testHTTPJSONSourceDeclaresNetworkPermission() throws {
        let (manifest, workflow) = try generate(.init(
            name: "Status",
            source: .httpJSON(url: "https://api.example.com/status.json"),
            display: .value(valuePath: "status", caption: "API")
        ))
        XCTAssertEqual(manifest.permissions?.network, ["api.example.com"])

        let params = try WorkflowEngine.resolvedSourceParams(workflow, settings: .object([:]))
        XCTAssertEqual(params["data"]?.objectValue?["url"], .string("https://api.example.com/status.json"))

        let output = try WorkflowEngine.evaluate(
            workflow, sources: ["data": .object(["status": .string("ok")])], settings: .object([:])
        )
        let text = flatten(output.viewTree)
        XCTAssertTrue(text.contains("ok"))
        XCTAssertTrue(text.contains("API"))
    }

    func testStaticJSONSourceUsesLiteralValueSource() throws {
        let literal: JSONValue = .array([
            .object(["name": .string("Build"), "state": .string("${not.interpolated}")]),
        ])
        let (manifest, workflow) = try generate(.init(
            name: "Pasted",
            source: .staticJSON(literal),
            display: .list(field: "state")
        ))
        XCTAssertNil(manifest.permissions)

        let params = try WorkflowEngine.resolvedSourceParams(workflow, settings: .object([:]))
        XCTAssertEqual(params["data"], literal)

        let output = try WorkflowEngine.evaluate(
            workflow, sources: ["data": literal], settings: .object([:])
        )
        XCTAssertTrue(flatten(output.viewTree).contains("${not.interpolated}"))
    }

    func testEmptyNameAndCommandRejected() {
        XCTAssertThrowsError(try WidgetBuilderScaffold.files(for: .init(
            name: "  ", source: .staticText("x"), display: .text
        )))
        XCTAssertThrowsError(try WidgetBuilderScaffold.files(for: .init(
            name: "Bad", source: .command(argv: [], json: false), display: .text
        )))
    }

    // MARK: - Refine (filter / sort / limit) + row actions

    private let sampleRuns: JSONValue = .array([
        .object(["name": .string("a"), "status": .string("success"), "age": .number(5)]),
        .object(["name": .string("b"), "status": .string("running"), "age": .number(30)]),
        .object(["name": .string("c"), "status": .string("failed"), "age": .number(20)]),
        .object(["name": .string("d"), "status": .string("running"), "age": .number(10)]),
    ])

    /// Names rendered by a list body, in order.
    private func listNames(_ output: WorkflowEngine.Output) throws -> [String] {
        let list = try XCTUnwrap(firstNode(ofType: "list", in: output.viewTree))
        return list.items?.compactMap { $0.children?.first?.text } ?? []
    }

    func testRefineFilterSortLimitChainApplies() throws {
        let (_, workflow) = try generate(.init(
            name: "Runs",
            source: .command(argv: ["gh", "run", "list", "--json", "name,status"], json: true),
            display: .list(field: "name"),
            refine: .init(
                filter: .init(field: "status", isNot: true, value: .string("success")),
                sort: .init(field: "age", descending: true),
                limit: 2
            ),
            rowAction: .copy(field: "name")
        ))
        // The chained transforms are emitted.
        XCTAssertNotNil(workflow.transforms?["refined_filter"])
        XCTAssertNotNil(workflow.transforms?["refined_sort"])
        XCTAssertNotNil(workflow.transforms?["refined_limit"])

        let output = try WorkflowEngine.evaluate(
            workflow, sources: ["data": sampleRuns], settings: .object([:])
        )
        // success filtered out → {b:30, c:20, d:10}; sort age desc; limit 2 → [b, c].
        XCTAssertEqual(try listNames(output), ["b", "c"])
        XCTAssertEqual(output.expandedItemCount, 2)

        // Row action wired to copyText carrying the row's name.
        let firstRow = try XCTUnwrap(firstNode(ofType: "list", in: output.viewTree)?.items?.first)
        XCTAssertEqual(firstRow.action?.type, "copyText")
        XCTAssertEqual(firstRow.action?.value, "b")
    }

    func testRefineFilterMatchesTypedDollarBraces() throws {
        let (_, workflow) = try generate(.init(
            name: "Runs",
            source: .command(argv: ["x"], json: true),
            display: .list(field: "name"),
            refine: .init(filter: .init(field: "tag", value: .string("${x}")))
        ))
        let rows: JSONValue = .array([
            .object(["name": .string("a"), "tag": .string("${x}")]),
            .object(["name": .string("b"), "tag": .string("x")]),
        ])
        let output = try WorkflowEngine.evaluate(workflow, sources: ["data": rows], settings: .object([:]))
        XCTAssertEqual(try listNames(output), ["a"])
    }

    func testRefineNumericFilterEquals() throws {
        let (_, workflow) = try generate(.init(
            name: "Runs",
            source: .command(argv: ["x"], json: true),
            display: .list(field: "name"),
            refine: .init(filter: .init(field: "age", value: .number(30)))
        ))
        let output = try WorkflowEngine.evaluate(
            workflow, sources: ["data": sampleRuns], settings: .object([:])
        )
        XCTAssertEqual(try listNames(output), ["b"]) // only age == 30
    }

    func testRefineOpenURLRowAction() throws {
        let (_, workflow) = try generate(.init(
            name: "Links",
            source: .command(argv: ["x"], json: true),
            display: .list(field: "name"),
            rowAction: .openURL(field: "url")
        ))
        let rows: JSONValue = .array([
            .object(["name": .string("home"), "url": .string("https://example.com")]),
        ])
        let output = try WorkflowEngine.evaluate(
            workflow, sources: ["data": rows], settings: .object([:])
        )
        let row = try XCTUnwrap(firstNode(ofType: "list", in: output.viewTree)?.items?.first)
        XCTAssertEqual(row.action?.type, "openURL")
        XCTAssertEqual(row.action?.url, "https://example.com")
    }

    func testNoRefineEmitsNoTransforms() throws {
        let (_, workflow) = try generate(.init(
            name: "Plain",
            source: .command(argv: ["x"], json: true),
            display: .list(field: "name")
        ))
        XCTAssertNil(workflow.transforms) // untouched path stays transform-free
    }

    // MARK: - New sources (shell / HTTP headers) + meter display

    func testShellCommandDerivesShellPermission() throws {
        let (manifest, workflow) = try generate(.init(
            name: "Script",
            source: .command(argv: ["/bin/sh", "-c", "echo '{\"n\":1}' | jq ."], json: true),
            display: .value(valuePath: "n", caption: nil)
        ))
        XCTAssertEqual(manifest.permissions?.exec?.first?.command, "/bin/sh")
        XCTAssertEqual(manifest.permissions?.exec?.first?.allowedArgs?.first,
                       ["-c", "echo '{\"n\":1}' | jq ."])
        XCTAssertEqual(workflow.sources["data"]?.use, "exec")
    }

    func testHTTPHeadersEmittedInSource() throws {
        let (manifest, workflow) = try generate(.init(
            name: "API",
            source: .httpJSON(
                url: "https://api.example.com/x.json",
                headers: ["Authorization": "Bearer t"]
            ),
            display: .value(valuePath: "status", caption: nil)
        ))
        XCTAssertEqual(manifest.permissions?.network, ["api.example.com"])
        let with = try XCTUnwrap(workflow.sources["data"]?.with?.objectValue)
        XCTAssertEqual(with["url"], .string("https://api.example.com/x.json"))
        XCTAssertEqual(with["headers"]?.objectValue?["Authorization"], .string("Bearer t"))
    }

    func testHTTPWithoutHeadersOmitsKey() throws {
        let (_, workflow) = try generate(.init(
            name: "API",
            source: .httpJSON(url: "https://a.example.com/x"),
            display: .text
        ))
        let with = try XCTUnwrap(workflow.sources["data"]?.with?.objectValue)
        XCTAssertNil(with["headers"])
    }

    func testMenuBarMeterUsesDeclaredPercentageAndRetainsSmallScalePrecision() throws {
        for (max, percentage, value, expected) in [
            (100.0, false, 4.24, "4"), (100, true, 4.24, "4%"), (5, false, 4.24, "4.2"), (5, false, 4, "4.0"),
        ] {
            let points: JSONValue = .object(["points": .number(value)])
            let spec = WidgetBuilderScaffold.Spec(
                name: "Points", source: .staticJSON(points),
                display: .meters([.init(valuePath: "points", maxValue: max, showsPercent: percentage)]),
                publishesMenuBarReading: true
            )
            let files = try WidgetBuilderScaffold.files(for: spec)
            let workflow = try WorkflowDefinition.decode(from: Data(try XCTUnwrap(files["workflow.json"]).utf8))
            let output = try WorkflowEngine.evaluate(workflow, sources: ["data": points], settings: .object([:]))
            XCTAssertEqual(output.statusLabel, expected)
        }
    }

    func testMeterRendersProgressAndReadout() throws {
        let (_, workflow) = try generate(.init(
            name: "CPU",
            source: .command(argv: ["x"], json: true),
            display: .meters([.init(valuePath: "pct", maxValue: 100, label: "CPU")])
        ))
        let output = try WorkflowEngine.evaluate(
            workflow, sources: ["data": .object(["pct": .number(72)])], settings: .object([:])
        )
        let progress = try XCTUnwrap(firstNode(ofType: "progress", in: output.viewTree))
        XCTAssertEqual(progress.value ?? 0, 0.72, accuracy: 0.0001) // 72 / 100
        XCTAssertEqual(progress.style, "linear")
        let text = flatten(output.viewTree)
        XCTAssertTrue(text.contains("CPU"))   // label
        XCTAssertTrue(text.contains("72%"))   // readout
    }

    func testFolderGridGeneratesGridNode() throws {
        let (_, workflow) = try generate(.init(
            name: "Shots",
            source: .folder(path: "~/Pictures", limit: 12),
            display: .list(field: nil),
            folderGrid: true
        ))
        let items: JSONValue = .object(["items": .array([
            .object(["path": .string("/p/a.png"), "name": .string("a.png"), "modifiedAt": .number(1)]),
        ])])
        let output = try WorkflowEngine.evaluate(
            workflow, sources: ["files": items], settings: .object(["folder": .string("/p")])
        )
        let grid = try XCTUnwrap(firstNode(ofType: "grid", in: output.viewTree))
        let tile = try XCTUnwrap(grid.items?.first)
        XCTAssertEqual(tile.action?.type, "openFile")
        XCTAssertNotNil(tile.drag?.filePath)
        XCTAssertEqual(tile.children?.first?.source?.kind, "fileThumbnail")
    }

    func testFolderListStaysListWhenNotGrid() throws {
        let (_, workflow) = try generate(.init(
            name: "Files",
            source: .folder(path: "~/Downloads", limit: 12),
            display: .list(field: nil)
        ))
        let items: JSONValue = .object(["items": .array([
            .object(["path": .string("/d/x.txt"), "name": .string("x.txt"), "modifiedAt": .number(1)]),
        ])])
        let output = try WorkflowEngine.evaluate(
            workflow, sources: ["files": items], settings: .object(["folder": .string("/d")])
        )
        XCTAssertNil(firstNode(ofType: "grid", in: output.viewTree))
        XCTAssertNotNil(firstNode(ofType: "list", in: output.viewTree))
    }

    func testMeterScalesToCustomMax() throws {
        let (_, workflow) = try generate(.init(
            name: "RAM",
            source: .command(argv: ["x"], json: true),
            display: .meters([.init(valuePath: "used", maxValue: 16, label: "RAM (GB)")])
        ))
        let output = try WorkflowEngine.evaluate(
            workflow, sources: ["data": .object(["used": .number(4)])], settings: .object([:])
        )
        let progress = try XCTUnwrap(firstNode(ofType: "progress", in: output.viewTree))
        XCTAssertEqual(progress.value ?? 0, 0.25, accuracy: 0.0001) // 4 / 16, no % suffix
        XCTAssertFalse(flatten(output.viewTree).contains("%"))
    }

    func testMultipleMetersStackAsGroup() throws {
        let (_, workflow) = try generate(.init(
            name: "System",
            source: .command(argv: ["x"], json: true),
            display: .meters([
                .init(valuePath: "cpu", maxValue: 100, label: "CPU"),
                .init(valuePath: "mem", maxValue: 100, label: "Memory"),
            ])
        ))
        let output = try WorkflowEngine.evaluate(
            workflow,
            sources: ["data": .object(["cpu": .number(30), "mem": .number(60)])],
            settings: .object([:])
        )
        // One progress per meter, both labels present.
        XCTAssertEqual(countNodes(ofType: "progress", in: output.viewTree), 2)
        let text = flatten(output.viewTree)
        XCTAssertTrue(text.contains("CPU"))
        XCTAssertTrue(text.contains("Memory"))
        XCTAssertTrue(text.contains("30%"))
        XCTAssertTrue(text.contains("60%"))
    }

    func testRingMeterUsesRingStyle() throws {
        let (_, workflow) = try generate(.init(
            name: "Disk",
            source: .command(argv: ["x"], json: true),
            display: .meters([.init(valuePath: "pct", maxValue: 100, label: "Disk", style: .ring)])
        ))
        let output = try WorkflowEngine.evaluate(
            workflow, sources: ["data": .object(["pct": .number(50)])], settings: .object([:])
        )
        let progress = try XCTUnwrap(firstNode(ofType: "progress", in: output.viewTree))
        XCTAssertEqual(progress.style, "ring")
        XCTAssertEqual(progress.value ?? 0, 0.5, accuracy: 0.0001)
    }

    func testHeaderGatedByShowHeader() throws {
        func hasHeaderTitle(showHeader: Bool) throws -> Bool {
            let (_, workflow) = try generate(.init(
                name: "MyWidget",
                source: .command(argv: ["x"], json: true),
                display: .meters([.init(valuePath: "pct")]),
                showHeader: showHeader
            ))
            let output = try WorkflowEngine.evaluate(
                workflow, sources: ["data": .object([:])], settings: .object([:])
            )
            // The scaffold header is the only node that carries the widget name.
            return flatten(output.viewTree).contains("MyWidget")
        }
        XCTAssertTrue(try hasHeaderTitle(showHeader: true))
        XCTAssertFalse(try hasHeaderTitle(showHeader: false))
    }

    /// `${…}` a person types is theirs: a shell variable, a header, a note.
    /// The workflow must hand it over as typed, and the exec gate must match it.
    func testTypedDollarBracesAreNotExpressions() throws {
        for script in ["echo ${HOME}", "echo ${x:-0}", "a=${b} c=$${d}", "${", "${'$'}{"] {
            let argv = ["/bin/sh", "-c", script]
            let (manifest, workflow) = try generate(.init(
                name: "Script", source: .command(argv: argv, json: false), display: .text
            ))
            let params = try WorkflowEngine.resolvedSourceParams(workflow, settings: .object([:]))
            XCTAssertEqual(params["data"]?.objectValue?["command"], .array(argv.map { .string($0) }), script)
            XCTAssertTrue(ExecAllowlist.permits(command: argv, permissions: manifest.permissions?.exec), script)
        }
        let (_, http) = try generate(.init(
            name: "API",
            source: .httpJSON(url: "https://a.example.com/x", headers: ["X-Note": "${y}"]),
            display: .value(valuePath: "n", caption: "${caption}")
        ))
        let with = try WorkflowEngine.resolvedSourceParams(http, settings: .object([:]))["data"]?.objectValue
        XCTAssertEqual(with?["headers"]?.objectValue?["X-Note"], .string("${y}"))
        let value = try WorkflowEngine.evaluate(
            http, sources: ["data": .object(["n": .number(1)])], settings: .object([:])
        )
        XCTAssertTrue(flatten(value.viewTree).contains("${caption}"))

        let (_, note) = try generate(.init(name: "Note", source: .staticText("cost: ${5}"), display: .text))
        let output = try WorkflowEngine.evaluate(note, sources: [:], settings: .object([:]))
        XCTAssertTrue(flatten(output.viewTree).contains("cost: ${5}"))
    }

    // MARK: - Helpers

    /// Concatenates all `text` fields in a view tree for content assertions.
    private func flatten(_ node: UINode) -> String {
        var out = node.text ?? ""
        for child in (node.children ?? []) + (node.items ?? []) {
            out += "\n" + flatten(child)
        }
        return out
    }

    /// First node of `type` in a depth-first walk of children + list items.
    private func firstNode(ofType type: String, in node: UINode) -> UINode? {
        if node.type == type { return node }
        for child in (node.children ?? []) + (node.items ?? []) {
            if let found = firstNode(ofType: type, in: child) { return found }
        }
        return nil
    }

    /// Count of nodes of `type` in a depth-first walk of children + list items.
    private func countNodes(ofType type: String, in node: UINode) -> Int {
        var total = node.type == type ? 1 : 0
        for child in (node.children ?? []) + (node.items ?? []) {
            total += countNodes(ofType: type, in: child)
        }
        return total
    }
}
