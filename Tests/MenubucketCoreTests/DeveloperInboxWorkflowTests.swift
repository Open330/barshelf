import XCTest
@testable import MenubucketCore

/// The shipped Developer Inbox workflow against stand-in gh output: rows,
/// failure states, web links for notifications, and review-request alerts
/// across several checks.
final class DeveloperInboxWorkflowTests: XCTestCase {
    private func shipped() throws -> WorkflowDefinition {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("widgets/developer-inbox/workflow.json")
        return try JSONDecoder().decode(WorkflowDefinition.self, from: Data(contentsOf: url))
    }

    /// The shipped workflow with its view translated through the manifest's
    /// Korean table, the way the host shows it in Korean.
    private func shippedKorean() throws -> WorkflowDefinition {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("widgets/developer-inbox/widget.json")
        let manifest = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        let table = try XCTUnwrap((manifest?["localizations"] as? [String: Any])?["ko"] as? [String: String])
        return WidgetLocalization(table: table).workflow(try shipped())
    }

    private func pr(_ number: Int, draft: Bool = false, author: String? = "octo", repo: String = "o/r") -> JSONValue {
        var object: [String: JSONValue] = [
            "number": .number(Double(number)), "title": .string("PR \(number)"),
            "url": .string("https://github.com/\(repo)/pull/\(number)"),
            "repository": .object(["name": .string("r"), "nameWithOwner": .string("o/r")]),
            "isDraft": .bool(draft), "updatedAt": .string("2026-12-08T10:00:00Z"),
        ]
        if let author { object["author"] = .object(["login": .string(author)]) }
        return .object(object)
    }

    private func note(_ id: String, type: String, url: String?, reason: String = "mention") -> JSONValue {
        .object([
            "id": .string(id), "reason": .string(reason), "updated_at": .string("2026-12-08T11:00:00Z"),
            "repository": .object(["full_name": .string("o/r")]),
            "subject": .object(["title": .string("Note \(id)"), "type": .string(type),
                                "url": url.map(JSONValue.string) ?? .null]),
        ])
    }

    private func settings(notify: Bool = false, notes: Bool = true, limit: Int = 5) -> JSONValue {
        .object(["itemLimit": .number(Double(limit)), "showNotifications": .bool(notes),
                 "notifyReviewRequests": .bool(notify)])
    }

    private let now = 1_796_731_200_000.0 // 2026-12-08T12:00:00Z

    private func evaluate(
        prs: [JSONValue]?, notes: [JSONValue]? = [], prsError: JSONValue? = nil, notesError: JSONValue? = nil,
        settings: JSONValue? = nil, storage: [String: JSONValue] = [:], locale: String = "en", size: String? = nil,
        definition: WorkflowDefinition? = nil
    ) throws -> WorkflowEngine.Output {
        var errors: [String: JSONValue] = [:]
        if let prsError { errors["prs"] = prsError }
        if let notesError { errors["notes"] = notesError }
        return try WorkflowEngine.evaluate(
            try definition ?? shipped(),
            sources: ["prs": prs.map(JSONValue.array) ?? .null, "notes": notes.map(JSONValue.array) ?? .null],
            settings: settings ?? self.settings(), storage: .object(storage),
            widget: .object(["locale": .string(locale)].merging(size.map { ["size": .string($0)] } ?? [:]) { $1 }),
            errors: errors, nowMs: now
        )
    }

    private func words(_ node: UINode) -> [String] {
        [node.text, node.title, node.subtitle].compactMap { $0 }
            + ((node.children ?? []) + (node.items ?? [])).filter { $0.hidden != true }.flatMap(words)
    }

    private func urls(_ node: UINode) -> [String] {
        [node.action?.url].compactMap { $0 } + ((node.children ?? []) + (node.items ?? [])).flatMap(urls)
    }

    func testRowsCountsAndNotificationLinks() throws {
        let output = try evaluate(
            prs: [pr(1), pr(2, draft: true, author: nil)],
            notes: [note("a", type: "PullRequest", url: "https://api.github.com/repos/o/r/pulls/7"),
                    note("b", type: "Issue", url: "https://api.github.com/repos/o/r/issues/8", reason: "review_requested"),
                    note("c", type: "Release", url: "https://api.github.com/repos/o/r/releases/9")]
        )
        let text = words(output.viewTree)
        XCTAssertEqual(output.statusLabel, "5")
        XCTAssertTrue(text.contains("PR 1"), "\(text)")
        XCTAssertTrue(text.contains("#1"))
        XCTAssertTrue(text.contains("Draft"))
        XCTAssertTrue(text.contains("2h ago · by octo"), "\(text)")
        XCTAssertTrue(text.contains("2h ago"), "no author, no ' · by'")
        XCTAssertTrue(text.contains("review_requested"))
        XCTAssertFalse(text.contains("Inbox zero"))
        let links = urls(output.viewTree)
        XCTAssertTrue(links.contains("https://github.com/o/r/pull/7"), "\(links)")
        XCTAssertTrue(links.contains("https://github.com/o/r/issues/8"))
        XCTAssertTrue(links.contains("https://github.com/notifications"), "a release opens the notification list")
    }

    func testKoreanReasonsAndLimit() throws {
        let output = try evaluate(prs: (1...8).map { pr($0) }, notes: [note("a", type: "Issue", url: nil, reason: "review_requested")],
                                  settings: settings(limit: 3), locale: "ko")
        let text = words(output.viewTree)
        XCTAssertTrue(text.contains("리뷰 요청"))
        XCTAssertTrue(text.contains("PR 3"))
        XCTAssertFalse(text.contains("PR 4"), "three rows per section")
        XCTAssertEqual(output.statusLabel, "9")
    }

    func testInboxZeroAndHiddenNotifications() throws {
        let zero = try evaluate(prs: [], notes: [])
        XCTAssertTrue(words(zero.viewTree).contains("Inbox zero"))
        XCTAssertEqual(zero.statusLabel, "0")

        let hidden = try evaluate(prs: [pr(1)], notes: [note("a", type: "Issue", url: nil)], settings: settings(notes: false))
        XCTAssertEqual(hidden.statusLabel, "1")
        XCTAssertFalse(words(hidden.viewTree).contains("Note a"))
    }

    func testFailures() throws {
        let missing = try evaluate(prs: nil, prsError: .object(["kind": .string("notFound"), "message": .string("gh")]))
        XCTAssertTrue(words(missing.viewTree).contains("GitHub CLI not found"))
        XCTAssertEqual(missing.statusLabel, "—")
        let auth = try evaluate(prs: nil, prsError: .object(["kind": .string("auth"), "message": .string("gh auth login")]))
        // A word joiner after the hyphen: "sign- / in" never splits.
        XCTAssertTrue(words(auth.viewTree).contains("GitHub sign-\u{2060}in required"))
        XCTAssertTrue(words(auth.viewTree).contains("Copy Command"))

        let partial = try evaluate(prs: [], notes: nil, notesError: .object(["kind": .string("exit"), "message": .string("x")]))
        XCTAssertTrue(words(partial.viewTree).contains("Some GitHub data could not be loaded. Refresh to retry."))
        XCTAssertFalse(words(partial.viewTree).contains("Inbox zero"))
        XCTAssertEqual(partial.statusLabel, "—")
    }

    /// At half width (`widget.size` S) nothing sits beside what it would
    /// cut: each problem's icon goes above its text, the count tiles stack,
    /// and a review row's button goes under its time. Wider cards keep rows.
    func testHalfWidthStacksWhatWouldBeCut() throws {
        func stackTypes(_ output: WorkflowEngine.Output) -> [String] {
            func walk(_ node: UINode) -> [UINode] { [node] + (node.children ?? []).flatMap(walk) }
            return walk(output.viewTree).filter { $0.hidden != true && ($0.type == "hstack" || $0.type == "vstack") }.map(\.type)
        }
        let kinds = ["auth", "notFound", "offline", "rateLimited", "timeout", "exit"]
        for kind in kinds {
            let error: JSONValue = .object(["kind": .string(kind), "message": .string("x")])
            let half = try evaluate(prs: nil, prsError: error, size: "S")
            // After the root: the icon-and-text row, stacked.
            XCTAssertEqual(stackTypes(half).dropFirst().first, "vstack", kind)
            let full = try evaluate(prs: nil, prsError: error, size: "L")
            XCTAssertEqual(stackTypes(full).dropFirst().first, "hstack", kind)
        }
        let half = try evaluate(prs: [pr(1)], size: "S")
        // After the root: the count tiles, stacked.
        XCTAssertEqual(stackTypes(half)[1], "vstack")
        let full = try evaluate(prs: [pr(1)], size: "L")
        XCTAssertEqual(stackTypes(full)[1], "hstack")
        // The review row's action is under its time at half width.
        func reviewRow(_ output: WorkflowEngine.Output) -> UINode? {
            func walk(_ node: UINode) -> [UINode] { [node] + (node.children ?? []).flatMap(walk) }
            return walk(output.viewTree).first { $0.children?.contains { $0.title == "Review" } == true }
        }
        XCTAssertEqual(reviewRow(half)?.type, "vstack")
        XCTAssertEqual(reviewRow(full)?.type, "hstack")
    }

    /// Checks in a row, with each check's storage writes fed to the next
    /// and rising edges counted the way the host does.
    func testReviewRequestAlertsAcrossChecks() throws {
        var storage: [String: JSONValue] = [:]
        var last: [String: Bool] = [:]
        var fired: [(title: String, body: String?)] = []
        func check(_ prs: [JSONValue], notify: Bool = true) throws {
            let output = try evaluate(prs: prs, settings: settings(notify: notify), storage: storage)
            for write in output.writes {
                if write.value == .null { storage.removeValue(forKey: write.key) } else { storage[write.key] = write.value }
            }
            for alert in output.alerts {
                guard let active = alert.active else { continue }
                if active, last[alert.id] == false { fired.append((alert.title, alert.body)) }
                last[alert.id] = active
            }
        }
        try check([pr(1)])
        XCTAssertTrue(fired.isEmpty, "the first check is the baseline")
        try check([pr(1)])
        XCTAssertTrue(fired.isEmpty)
        try check([pr(1), pr(2)])
        XCTAssertEqual(fired.count, 1)
        XCTAssertEqual(fired.last?.title, "New review request")
        XCTAssertEqual(fired.last?.body, "o/r: PR 2")
        try check([pr(1), pr(2), pr(3), pr(4)])
        XCTAssertEqual(fired.count, 2, "a new request right after another still notifies")
        XCTAssertEqual(fired.last?.title, "2 new review requests")
        try check([pr(1), pr(2), pr(3), pr(4), pr(5)])
        XCTAssertEqual(fired.count, 3, "and a third in a row")
        try check([pr(5)])
        XCTAssertEqual(fired.count, 3, "requests going away do not notify")

        try check([pr(5), pr(6)], notify: false)
        XCTAssertNil(storage["seenReviewRequests"], "turning it off forgets")
        XCTAssertNil(storage["reviewAlertParity"])
        try check([pr(5), pr(6), pr(7)])
        XCTAssertEqual(fired.count, 3, "turning it back on starts with a baseline")
        try check([pr(5), pr(6), pr(7), pr(8)])
        XCTAssertEqual(fired.count, 4, "and notifies again after it")

        try checkFailing()
        try check([pr(5), pr(6), pr(7), pr(8), pr(9)])
        XCTAssertEqual(fired.count, 5, "a failed check in between loses nothing")
        XCTAssertEqual(fired.last?.body, "o/r: PR 9")

        func checkFailing() throws {
            let before = storage
            let output = try evaluate(prs: nil, prsError: .object(["kind": .string("offline"), "message": .string("x")]),
                                      settings: settings(notify: true), storage: storage)
            for write in output.writes {
                if write.value == .null { storage.removeValue(forKey: write.key) } else { storage[write.key] = write.value }
            }
            XCTAssertTrue(output.alerts.allSatisfy { $0.active == nil }, "no reading while gh fails")
            XCTAssertEqual(storage, before, "a failed check keeps what was seen")
        }
    }

    /// Feeds checks in a row the way the host does: storage writes carried
    /// to the next check, alerts counted on rising edges.
    private final class Checks {
        var storage: [String: JSONValue] = [:]
        var last: [String: Bool] = [:]
        var fired: [(title: String, body: String?)] = []

        func run(_ output: WorkflowEngine.Output) {
            for write in output.writes {
                if write.value == .null { storage.removeValue(forKey: write.key) } else { storage[write.key] = write.value }
            }
            for alert in output.alerts {
                guard let active = alert.active else { continue }
                if active, last[alert.id] == false { fired.append((alert.title, alert.body)) }
                last[alert.id] = active
            }
        }
    }

    func testRequestThatLeavesTheTenRowWindowAndReturnsDoesNotNotifyAgain() throws {
        let checks = Checks()
        func check(_ numbers: [Int]) throws {
            checks.run(try evaluate(prs: numbers.map { pr($0) }, settings: settings(notify: true), storage: checks.storage))
        }
        try check(Array(1...10))
        XCTAssertTrue(checks.fired.isEmpty, "baseline")
        try check(Array(2...11))
        XCTAssertEqual(checks.fired.count, 1)
        XCTAssertEqual(checks.fired.last?.body, "o/r: PR 11")
        try check(Array(1...10))
        XCTAssertEqual(checks.fired.count, 1, "PR 1 dropped out of the window and came back: already seen")
        try check(Array(1...9) + [11])
        XCTAssertEqual(checks.fired.count, 1, "nor PR 11")
        try check(Array(1...9) + [12])
        XCTAssertEqual(checks.fired.count, 2, "a genuinely new one still notifies")
        XCTAssertEqual(checks.fired.last?.body, "o/r: PR 12")

        let entries = try seenURLs(checks.storage)
        XCTAssertEqual(entries.count, Set(entries).count, "no duplicates: \(entries)")
        XCTAssertEqual(entries.count, 12)
        XCTAssertEqual(entries.first, "https://github.com/o/r/pull/1", "this check's rows come first")
    }

    /// The stored seen history as URLs, newest first; it must be an array of strings.
    private func seenURLs(_ storage: [String: JSONValue], file: StaticString = #filePath, line: UInt = #line) throws -> [String] {
        guard case let .array(items)? = storage["seenReviewRequests"] else {
            XCTFail("seen URLs are an array: \(String(describing: storage["seenReviewRequests"]))", file: file, line: line)
            return []
        }
        return items.compactMap { item in
            guard case let .string(url) = item else {
                XCTFail("non-string entry \(item)", file: file, line: line)
                return nil
            }
            return url
        }
    }

    func testSeenHistoryIsBoundedAndDropsTheOldestFirst() throws {
        let checks = Checks()
        for round in 0..<60 {
            let numbers = (round * 10 + 1)...(round * 10 + 10)
            checks.run(try evaluate(prs: numbers.map { pr($0) }, settings: settings(notify: true), storage: checks.storage))
            let seen = try seenURLs(checks.storage)
            XCTAssertLessThanOrEqual(seen.count, 100, "round \(round)")
            XCTAssertEqual(Array(seen.prefix(10)), numbers.map { "https://github.com/o/r/pull/\($0)" }, "round \(round)")
        }
        XCTAssertEqual(checks.fired.count, 59, "every round after the baseline brings new requests")
        let seen = try seenURLs(checks.storage)
        XCTAssertEqual(seen.count, 100, "ten windows are kept")
        XCTAssertEqual(seen.last, "https://github.com/o/r/pull/510")
        XCTAssertFalse(seen.contains("https://github.com/o/r/pull/500"), "the oldest were dropped")
        XCTAssertFalse(seen.contains("https://github.com/o/r/pull/1"))
    }

    /// 0.3.0 development builds stored the last check's URLs as an array
    /// under the same key; the history picks it up without a new baseline.
    func testExistingSeenArrayCarriesOver() throws {
        let checks = Checks()
        checks.storage["seenReviewRequests"] = .array([.string("https://github.com/o/r/pull/1")])
        checks.storage["seen-review-requests"] = .string("legacy")
        let output = try evaluate(prs: [pr(1), pr(2)], settings: settings(notify: true), storage: checks.storage)
        let active = output.alerts.filter { $0.active == true }
        XCTAssertEqual(active.count, 1, "\(output.alerts)")
        XCTAssertEqual(active.first?.title, "New review request", "PR 1 was already seen; only PR 2 is new")
        XCTAssertEqual(active.first?.body, "o/r: PR 2")
        checks.run(output)
        XCTAssertEqual(try seenURLs(checks.storage),
                       ["https://github.com/o/r/pull/1", "https://github.com/o/r/pull/2"])
        XCTAssertNil(checks.storage["seen-review-requests"], "the 0.2 key is cleared")
    }

    /// Hidden notifications skip the gh api call through the source's
    /// `when`; the review query always runs.
    func testNotificationsSourceIsSkippedWhenHidden() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("widgets/developer-inbox/workflow.json")
        let raw = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        let sources = try XCTUnwrap(raw?["sources"] as? [String: [String: Any]])
        XCTAssertEqual(sources["notes"]?["when"] as? String, "${ne(settings.showNotifications, false)}")
        XCTAssertNil(sources["prs"]?["when"])
    }

    func testIncompleteRowsDoNotNotify() throws {
        var untitled = pr(2)
        if case var .object(object) = untitled { object["title"] = .null; untitled = .object(object) }
        var linkless = pr(3)
        if case var .object(object) = linkless { object["url"] = .string(""); linkless = .object(object) }
        let checks = Checks()
        checks.run(try evaluate(prs: [pr(1)], settings: settings(notify: true), storage: checks.storage))
        checks.run(try evaluate(prs: [pr(1), untitled, linkless], settings: settings(notify: true), storage: checks.storage))
        XCTAssertTrue(checks.fired.isEmpty, "\(checks.fired)")
        checks.run(try evaluate(prs: [pr(1), untitled, linkless, pr(4)], settings: settings(notify: true), storage: checks.storage))
        XCTAssertEqual(checks.fired.count, 1)
        XCTAssertEqual(checks.fired.last?.title, "New review request", "counts only the complete row")
        XCTAssertEqual(checks.fired.last?.body, "o/r: PR 4")
    }

    func testEmptyStateWhenNotificationsAreHidden() throws {
        let hidden = try evaluate(prs: [], notes: [note("a", type: "Issue", url: nil)], settings: settings(notes: false))
        let text = words(hidden.viewTree)
        XCTAssertTrue(text.contains("No open review requests."), "\(text)")
        XCTAssertFalse(text.contains("No open review requests or unread notifications."))
        XCTAssertEqual(hidden.statusLabel, "0")

        let shown = words(try evaluate(prs: [], notes: []).viewTree)
        XCTAssertTrue(shown.contains("No open review requests or unread notifications."))
        XCTAssertFalse(shown.contains("No open review requests."))

        let ko = try evaluate(prs: [], notes: [], settings: settings(notes: false), locale: "ko", definition: shippedKorean())
        let koText = words(ko.viewTree)
        XCTAssertTrue(koText.contains("열린 리뷰 요청이 없습니다."), "\(koText)")
        XCTAssertTrue(koText.contains("모두 확인함"))
        XCTAssertFalse(koText.contains("열린 리뷰 요청도, 읽지 않은 알림도 없습니다."))
    }

    func testFullListsShowAPlus() throws {
        let notes = (1...30).map { note("n\($0)", type: "Issue", url: nil) }
        let full = try evaluate(prs: (1...10).map { pr($0) }, notes: notes)
        let text = words(full.viewTree)
        XCTAssertTrue(text.contains("10+"), "\(text)")
        XCTAssertTrue(text.contains("30+"))
        XCTAssertEqual(full.statusLabel, "40+")

        let notesOnly = try evaluate(prs: [pr(1)], notes: notes)
        XCTAssertTrue(words(notesOnly.viewTree).contains("1"))
        XCTAssertEqual(notesOnly.statusLabel, "31+")

        let hiddenNotes = try evaluate(prs: [pr(1)], notes: notes, settings: settings(notes: false))
        XCTAssertEqual(hiddenNotes.statusLabel, "1", "hidden notifications add no plus")

        let below = try evaluate(prs: (1...9).map { pr($0) }, notes: Array(notes.prefix(29)))
        XCTAssertEqual(below.statusLabel, "38")
        XCTAssertFalse(words(below.viewTree).contains { $0.hasSuffix("+") })

        let ko = try evaluate(prs: (1...10).map { pr($0) }, notes: [], locale: "ko", definition: shippedKorean())
        XCTAssertTrue(words(ko.viewTree).contains("10+"))
        XCTAssertTrue(words(ko.viewTree).contains("리뷰 요청"))
        XCTAssertEqual(ko.statusLabel, "10+")
    }

    func testEveryViewStringHasAKoreanTranslation() throws {
        let korean = try shippedKorean()
        func texts(_ value: JSONValue, key: String? = nil) -> [String] {
            switch value {
            case let .string(text):
                guard let key, WidgetLocalization.textKeys.contains(key), !text.contains("${") else { return [] }
                return [text]
            case let .array(items): return items.flatMap { texts($0, key: key) }
            case let .object(object):
                return object.flatMap { entry in
                    WidgetLocalization.skippedKeys.contains(entry.key) ? [] : texts(entry.value, key: entry.key)
                }
            default: return []
            }
        }
        let english = Set(texts(try shipped().view))
        let translated = Set(texts(korean.view))
        let untranslated = english.intersection(translated).subtracting(["GitHub"])
        XCTAssertTrue(untranslated.isEmpty, "untranslated: \(untranslated.sorted())")
    }

    func testIncompleteRowsAreSkippedAndGhOfflineReadsAsOffline() throws {
        var untitled = pr(2)
        if case var .object(object) = untitled { object["title"] = .null; untitled = .object(object) }
        var undated = pr(3)
        if case var .object(object) = undated { object["updatedAt"] = .null; undated = .object(object) }
        let output = try evaluate(prs: [pr(1), untitled, undated], notes: [])
        let text = words(output.viewTree)
        XCTAssertEqual(output.statusLabel, "2", "a row without a title is not counted")
        XCTAssertTrue(text.contains("by octo"), "no leading separator without a time: \(text)")

        let stderr = "error connecting to api.github.com\ncheck your internet connection or https://githubstatus.com"
        XCTAssertEqual(WorkflowSourceFailure.kind(forOutput: stderr), .offline)
    }
}
