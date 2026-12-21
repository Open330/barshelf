import AppKit
import SwiftUI
import XCTest
import MenubucketCore
@testable import MenubucketApp

/// Korean wraps between words in an app running in Korean; the rows of a
/// list take one shape; a row whose quit button is hidden keeps the height
/// of the rows that show one.
final class TextShapeConsistencyTests: XCTestCase {
    private func node(_ json: String) throws -> UINode {
        try JSONDecoder().decode(UINode.self, from: Data(json.utf8))
    }

    /// The view laid out in a window until its lists have settled on their
    /// rows' shape (`RowShapeGroup` reads its rows a pass later).
    @MainActor
    private func host(_ view: some View, width: CGFloat) -> NSHostingView<AnyView> {
        let host = NSHostingView(rootView: AnyView(view
            .environment(\.cardTextSize, .standard)
            .environment(\.colorScheme, .light)
            .frame(width: width, alignment: .leading)
            .background(Color.white)))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 100),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        for _ in 0..<3 {
            host.setFrameSize(host.fittingSize)
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        host.setFrameSize(host.fittingSize)
        host.layoutSubtreeIfNeeded()
        return host
    }

    @MainActor
    private func height(_ view: some View, width: CGFloat) -> CGFloat {
        host(view, width: width).fittingSize.height
    }

    /// The columns (in points) of a rendered view's orange ink (a
    /// `warning` text), on white.
    @MainActor
    private func orangeInk(_ view: some View, width: CGFloat) throws -> ClosedRange<CGFloat>? {
        let host = host(view, width: width)
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let scale = CGFloat(rep.pixelsWide) / host.bounds.width
        var low = Int.max, high = Int.min
        for y in 0..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                      c.redComponent - c.blueComponent > 0.35 else { continue }
                low = min(low, x); high = max(high, x)
            }
        }
        return low <= high ? CGFloat(low) / scale...CGFloat(high) / scale : nil
    }

    // MARK: Korean line breaks

    /// In an app running in Korean, SwiftUI set Hangul by the Korean
    /// line-breaking rules, which break between syllables and ignore a
    /// word joiner ("만료되었습 / 니다" in Kubernetes' sign-in caption); the
    /// tests ran in English and missed it. So this one lays the caption out
    /// in a child test process started in Korean
    /// (`testKoreanLineBreakProbe`), at widths a card's caption takes, and
    /// compares each with the same words broken by hand between words.
    @MainActor
    func testKoreanBreaksBetweenWordsInAKoreanApp() throws {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: ProcessInfo.processInfo.arguments[0])
        child.arguments = ["-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR",
                           "-XCTest", "MenubucketAppTests.TextShapeConsistencyTests/testKoreanLineBreakProbe",
                           Bundle(for: Self.self).bundlePath]
        // The child is a plain test run of its own: none of the variables
        // Xcode or `swift test` hand this run (a configuration file that
        // names this test, injected libraries), only the probe's and a
        // sanitizer's runtime: the test bundle is built against it, and
        // under `swift test --sanitize=thread` the child stops at launch
        // unless the runtime is injected before the bundle loads.
        var environment = ProcessInfo.processInfo.environment.filter { key, _ in
            // XCTestConfigurationFilePath, XCTestSessionIdentifier, …
            !key.hasPrefix("XCTest") && !key.hasPrefix("XCInject") && key != "DYLD_INSERT_LIBRARIES"
        }
        // This process loaded it with the bundle rather than through the
        // variable, so take its path from the loaded images.
        let sanitizers = (0..<_dyld_image_count()).compactMap { index -> String? in
            guard let name = _dyld_get_image_name(index) else { return nil }
            let path = String(cString: name)
            return path.contains("libclang_rt.") ? path : nil
        }
        if !sanitizers.isEmpty {
            environment["DYLD_INSERT_LIBRARIES"] = sanitizers.joined(separator: ":")
        }
        environment[Self.probeVariable] = "1"
        child.environment = environment
        let output = Pipe()
        child.standardOutput = output
        child.standardError = output
        // Read as it comes, so a chatty child never fills the pipe and
        // blocks; give up on a child that hangs.
        let collected = ChildOutput()
        output.fileHandleForReading.readabilityHandler = { handle in
            collected.append(handle.availableData)
        }
        try child.run()
        let deadline = Date().addingTimeInterval(60)
        while child.isRunning, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
        let timedOut = child.isRunning
        if timedOut {
            child.terminate()
        }
        child.waitUntilExit()
        output.fileHandleForReading.readabilityHandler = nil
        collected.append(output.fileHandleForReading.readDataToEndOfFile())
        let text = String(decoding: collected.data, as: UTF8.self)
        XCTAssertFalse(timedOut, "the Korean child did not finish in 60 s: \(text)")
        let line = try XCTUnwrap(text.split(separator: "\n").first { $0.hasPrefix("KOREAN-BREAKS ") }, text)
        var fields: [String: String] = [:]
        for pair in line.dropFirst("KOREAN-BREAKS ".count).split(separator: " ") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            fields[String(parts[0])] = parts.count > 1 ? String(parts[1]) : ""
        }
        XCTAssertEqual(fields["language"], "ko", "the child runs in Korean: \(line)")
        // The premise: there a plain text breaks inside a word somewhere.
        // A macOS that sets Korean by words on its own has nothing to test.
        guard fields["plain"] != "" else {
            throw XCTSkip("a Korean app's plain text broke only between words here: \(line)")
        }
        // A widget's text breaks only between words, and so does the app's
        // own text inside `wordBreakingTypesetting`.
        XCTAssertEqual(fields["widget"], "", "widths where a widget's caption broke inside a word: \(line)")
        XCTAssertEqual(fields["chrome"], "", "widths where the app's text broke inside a word: \(line)")
        XCTAssertEqual(child.terminationStatus, 0, text)
    }

    /// Only an app running in Korean sets its text by words: Japanese and
    /// Chinese keep their punctuation and word breaks, Thai and Arabic
    /// their line spacing.
    func testOnlyKoreanIsSetByWords() {
        XCTAssertTrue(TextGlue.isKorean(preferredLanguage: "ko-KR", localization: "en"))
        XCTAssertTrue(TextGlue.isKorean(preferredLanguage: "en-US", localization: "ko"))
        for other in ["ja-JP", "zh-Hans-CN", "th-TH", "ar", "en"] {
            XCTAssertFalse(TextGlue.isKorean(preferredLanguage: other, localization: "en"), other)
        }
        XCTAssertFalse(TextGlue.isKorean(preferredLanguage: nil, localization: nil))
    }

    private static let probeVariable = "BARSHELF_KOREAN_LINE_BREAK_PROBE"

    /// Run by `testKoreanBreaksBetweenWordsInAKoreanApp` in a process
    /// started in Korean; skipped otherwise. Prints, for each way of
    /// drawing the caption, the widths at which it broke inside a word.
    @MainActor
    func testKoreanLineBreakProbe() throws {
        guard ProcessInfo.processInfo.environment[Self.probeVariable] == "1" else {
            throw XCTSkip("runs in the Korean child process only")
        }
        let sentence = "클러스터가 요구한 자격 증명이 kubectl에 없거나 만료되었습니다. 터미널에서 다시 로그인한 뒤 다시 시도하세요."
        func widget(_ text: String) throws -> AnyView {
            let json = try JSONSerialization.data(withJSONObject: ["type": "text", "role": "caption", "text": text])
            return AnyView(ViewTreeRenderer(node: try JSONDecoder().decode(UINode.self, from: json)))
        }
        func plain(_ text: String) -> AnyView {
            AnyView(Text(text).font(.caption))
        }
        func chrome(_ text: String) -> AnyView {
            AnyView(Text(text).font(.caption).wordBreakingTypesetting())
        }
        func oneLineWidth(_ view: AnyView) -> CGFloat {
            NSHostingView(rootView: view.environment(\.cardTextSize, .standard).fixedSize()).fittingSize.width
        }
        func pixels(_ view: AnyView, width: CGFloat) throws -> Data {
            let host = host(view, width: width)
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            return try XCTUnwrap(rep.tiffRepresentation)
        }
        /// The widths at which the text wrapped differently from its words
        /// put on lines by hand, as many as fit each line.
        func brokenInsideWords(_ make: (String) throws -> AnyView) throws -> [Int] {
            let words = sentence.split(separator: " ").map(String.init)
            var broken: [Int] = []
            for width in stride(from: 200, through: 300, by: 8) {
                var lines: [String] = []
                var current = ""
                var close = false
                for word in words {
                    let candidate = current.isEmpty ? word : current + " " + word
                    let measured = oneLineWidth(try make(candidate))
                    if abs(measured - CGFloat(width)) < 1.5 { close = true }
                    if measured <= CGFloat(width) || current.isEmpty {
                        current = candidate
                    } else {
                        lines.append(current)
                        current = word
                    }
                }
                lines.append(current)
                guard !close else { continue }
                if try pixels(try make(sentence), width: CGFloat(width))
                    != pixels(try make(lines.joined(separator: "\n")), width: CGFloat(width)) {
                    broken.append(width)
                }
            }
            return broken
        }
        func list(_ widths: [Int]) -> String { widths.map(String.init).joined(separator: ",") }
        let language = Locale.preferredLanguages.first ?? "-"
        print("KOREAN-BREAKS language=\(language.prefix(2)) plain=\(list(try brokenInsideWords(plain)))"
              + " widget=\(list(try brokenInsideWords(widget))) chrome=\(list(try brokenInsideWords(chrome)))")
    }

    // MARK: One row shape per list

    /// When one label–value row of a list does not fit on one line, every
    /// row of it puts its value under its label: Quick Shelf at half width
    /// mixed "Finder  App", "Notes / Favorite app" and "Downloa…  Folder".
    @MainActor
    func testTheRowsOfAListStackTogether() throws {
        let short = #"{"type":"hstack","spacing":8,"children":[{"type":"text","text":"Finder","lineLimit":1},{"type":"spacer"},{"type":"text","text":"App","role":"caption","foreground":"warning"}]}"#
        let long = #"{"type":"hstack","spacing":8,"children":[{"type":"text","text":"Applications and Utilities","lineLimit":1},{"type":"spacer"},{"type":"text","text":"Folder","role":"caption"}]}"#
        let list = try node(#"{"type":"vstack","spacing":4,"children":["# + short + "," + long + "]}")
        let alone = try node(#"{"type":"vstack","spacing":4,"children":["# + short + "]}")

        // Narrow: the long row stacks, so the short one does too; its
        // value sits under its label at the leading edge.
        let narrow = try XCTUnwrap(try orangeInk(ViewTreeRenderer(node: list), width: 150))
        XCTAssertLessThan(narrow.lowerBound, 10, "\"App\" under \"Finder\", not at the trailing edge: \(narrow)")
        // On its own the short row keeps its one line.
        let single = try XCTUnwrap(try orangeInk(ViewTreeRenderer(node: alone), width: 150))
        XCTAssertGreaterThan(single.lowerBound, 100, "a row on its own is not stacked by others")
        // Wide: every row fits, and all of them are one line.
        let wide = try XCTUnwrap(try orangeInk(ViewTreeRenderer(node: list), width: 500))
        XCTAssertGreaterThan(wide.lowerBound, 400, "one line when all of them fit")
    }

    /// A title that wraps whole beside its date is not a row that stacks:
    /// a Default full-width Reminders list put every date under its title
    /// whenever one title took two lines (the card 90 pt taller). A title
    /// that would be cut beside its date still stacks the list.
    @MainActor
    func testATitleWrappedWholeBesideItsValueStacksNothing() throws {
        let short = #"{"type":"hstack","spacing":8,"children":[{"type":"text","text":"Milk","lineLimit":2},{"type":"spacer"},{"type":"text","text":"Today","role":"caption","foreground":"warning"}]}"#
        func list(_ title: String) throws -> UINode {
            let long = #"{"type":"hstack","spacing":8,"children":[{"type":"text","text":""# + title + #"","lineLimit":2},{"type":"spacer"},{"type":"text","text":"Nov 28","role":"caption"}]}"#
            return try node(#"{"type":"vstack","spacing":4,"children":["# + short + "," + long + "]}")
        }
        // Wraps into two whole lines beside "Nov 28": every date stays at
        // the trailing edge.
        let wraps = try XCTUnwrap(try orangeInk(ViewTreeRenderer(node: list("Confirm the dentist appointment for next week")), width: 260))
        XCTAssertGreaterThan(wraps.lowerBound, 200, "\"Today\" beside \"Milk\": \(wraps)")
        // Would need more than its two lines beside "Nov 28": the list
        // stacks, "Today" under "Milk".
        let cut = try XCTUnwrap(try orangeInk(ViewTreeRenderer(node: list(
            "Confirm the dentist appointment for next week and bring the insurance card with the referral letter"
        )), width: 260))
        XCTAssertLessThan(cut.lowerBound, 10, "\"Today\" under \"Milk\": \(cut)")
    }

    /// A list decides for its rows once it has two or more; a stack inside
    /// a list item leaves its one row to the list around it.
    func testRowShapeDecision() {
        let outer = RowShapeGroup.Decision(grouped: true, stacks: true)
        XCTAssertEqual(RowShapeGroup.decision(for: .init(rows: 2, stacks: true), outer: .init()), .init(grouped: true, stacks: true))
        XCTAssertEqual(RowShapeGroup.decision(for: .init(rows: 3, stacks: false), outer: outer), .init(grouped: true, stacks: false))
        XCTAssertEqual(RowShapeGroup.decision(for: .init(rows: 1, stacks: true), outer: .init()), .init())
        XCTAssertEqual(RowShapeGroup.decision(for: .init(rows: 1, stacks: false), outer: outer), outer)
    }

    /// Quick Shelf's starter rows hold their names to one line like its
    /// custom ones, so all of them are label–value rows of one list (the
    /// starters wrapped "응용 / 프로그램" beside "폴더" on their own).
    func testQuickShelfRowsAreOneKind() throws {
        let rows = try bundledRows("quick-shelf")
        XCTAssertGreaterThanOrEqual(rows.count, 6)
        for row in rows {
            let split = try XCTUnwrap(NodeView.rowSplit(row, textSize: .standard), "\(row.id ?? "?") is a label–value row")
            XCTAssertFalse(split.oneLine, "\(row.id ?? "?") may stack")
        }
    }

    /// Bitwarden's server row may put the address under "Server" rather
    /// than cut it ("https://vault.exampl…" at half width).
    func testBitwardenServerMayStack() throws {
        let server = try XCTUnwrap(try bundledRows("bitwarden").first { $0.children?.first?.text == "Server" })
        let split = try XCTUnwrap(NodeView.rowSplit(server, textSize: .standard))
        XCTAssertFalse(split.oneLine)
    }

    /// The text–spacer–text rows (with an optional leading image) of a
    /// bundled widget's view tree, as written.
    private func bundledRows(_ widget: String) throws -> [UINode] {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let file = root.appendingPathComponent("widgets").appendingPathComponent(widget).appendingPathComponent("workflow.json")
        var rows: [UINode] = []
        func walk(_ value: Any) {
            if let object = value as? [String: Any] {
                if object["type"] as? String == "hstack", let children = object["children"] as? [[String: Any]] {
                    let types = children.compactMap { $0["type"] as? String }.filter { $0 != "image" }
                    if types == ["text", "spacer", "text"],
                       let data = try? JSONSerialization.data(withJSONObject: object),
                       let row = try? JSONDecoder().decode(UINode.self, from: data) {
                        rows.append(row)
                    }
                }
                object.values.forEach(walk)
            } else if let array = value as? [Any] {
                array.forEach(walk)
            }
        }
        walk(try JSONSerialization.jsonObject(with: Data(contentsOf: file)))
        return rows
    }

    // MARK: Row height with a hidden button

    /// System shows a quit button on apps only; a row without one was
    /// shorter, so the list jumped when an app became quittable.
    @MainActor
    func testAHiddenIconButtonKeepsItsRowsHeight() throws {
        func row(hidden: Bool) throws -> UINode {
            try node(#"{"type":"hstack","spacing":6,"children":[{"type":"text","text":"Calex","lineLimit":1},{"type":"spacer"},{"type":"text","text":"12%","role":"caption"},{"type":"button","icon":"xmark","hidden":"# + (hidden ? "true" : "false") + #","action":{"type":"refresh"}}]}"#)
        }
        let shown = height(ViewTreeRenderer(node: try row(hidden: false)), width: 240)
        let hidden = height(ViewTreeRenderer(node: try row(hidden: true)), width: 240)
        XCTAssertEqual(hidden, shown, accuracy: 0.5)
        XCTAssertNotNil(NodeView.heldIconButton(try row(hidden: true)))
        XCTAssertNil(NodeView.heldIconButton(try row(hidden: false)))
        XCTAssertNil(NodeView.heldIconButton(try node(#"{"type":"hstack","children":[{"type":"button","title":"Open","hidden":true}]}"#)),
                     "only beside text, only an icon")
    }
}

/// What a child process wrote, gathered from the pipe's handler thread.
private final class ChildOutput: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()

    func append(_ data: Data) {
        guard !data.isEmpty else { return }
        lock.lock()
        buffer.append(data)
        lock.unlock()
    }

    var data: Data {
        lock.lock()
        defer { lock.unlock() }
        return buffer
    }
}
