import AppKit
import BarShelfBuilder
import MenubucketCore
import SwiftUI

extension EnvironmentValues {
    @Entry var capturesStillFrame = false
}

/// `barshelf-app screenshot-hub <dir>` renders every page of the BarShelf
/// window, each onboarding step, and the popup to PNGs, then exits.
///
/// Unlike `screenshot`, this draws through `NSHostingView`, which renders
/// native controls, and it runs in the app bundle, so the strings come out
/// in the app's language: add `-AppleLanguages "(ko)"` to see the Korean UI.
/// A development build has no bundle: compile the catalog next to the
/// binary first (`xcrun xcstringstool compile Localization/Localizable.xcstrings
/// --output-directory "$(swift build --show-bin-path)"`) and the flag works there too.
///
/// `--dark` renders in the dark appearance; `--only <prefix>` renders only
/// the shots whose name starts with it (`--only hub-privacy`). `--live`
/// approves every widget in the scratch home and refreshes it first, so the
/// cards show real readings instead of their empty state. `--first-run`
/// approves nothing: it opens the popup as a new person would and waits for
/// the readings that need no permission, prints what each starter shows,
/// and renders Settings ▸ Menu Bar before anything else is put in the menu
/// bar (`first-run-menubar-settings-preview`: the settings preview, drawn by
/// the menu bar's renderer, not the live status item). It exits non-zero
/// when a starter has no successful reading or System's menu bar reading is
/// empty — the G1 check, used with a home the app seeded itself
/// (`scripts/screenshot-hub.sh --first-run`).
/// `scripts/screenshot-hub.sh` wraps all of this, English and Korean, light
/// and dark.
///
/// It builds a live runtime, which seeds starter widgets and writes state
/// under the home folder, so it refuses to run unless `CFFIXED_USER_HOME`
/// points somewhere disposable.
enum HubScreenshotMode {
    /// With `BARSHELF_IDLE_SAMPLE_SEC` set, closes the popup and prints the
    /// process's CPU share over that many seconds: what the starters cost
    /// while nobody looks, menu bar included. `BARSHELF_IDLE_SAMPLE_INTERVAL`
    /// sets the menu bar items' cadence first, to compare two of them.
    @MainActor
    private static func sampleIdleCost(_ runtime: WidgetRuntime) {
        let environment = ProcessInfo.processInfo.environment
        guard let seconds = environment["BARSHELF_IDLE_SAMPLE_SEC"].flatMap(Double.init), seconds > 0 else { return }
        if let interval = environment["BARSHELF_IDLE_SAMPLE_INTERVAL"].flatMap(Double.init) {
            for id in runtime.menuBarWidgetIDs {
                runtime.updateMenuBarPlacement(for: id) { $0.interval = interval }
            }
        }
        runtime.popupClosed()
        runtime.setVisibleWidgetIDs([])
        RunLoop.main.run(until: Date().addingTimeInterval(2))
        func cpuSeconds() -> Double {
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            func value(_ time: timeval) -> Double { Double(time.tv_sec) + Double(time.tv_usec) / 1_000_000 }
            return value(usage.ru_utime) + value(usage.ru_stime)
        }
        let cpuStart = cpuSeconds()
        let start = Date()
        RunLoop.main.run(until: start.addingTimeInterval(seconds))
        let wall = Date().timeIntervalSince(start)
        let intervals = runtime.menuBarWidgetIDs.sorted().map { id in
            "\(id)=\(runtime.prefs.menuBarPlacements[id]?.interval.map { "\($0)" } ?? "own")"
        }.joined(separator: ",")
        print(String(format: "first-run: idle cpu %.3f%% over %.0f s (menu bar: %@)",
                     (cpuSeconds() - cpuStart) / wall * 100, wall, intervals))
    }

    /// A smoke test of Weather where people are (round 4): Weather added
    /// from onboarding, its city chosen on the card's prompt (a real
    /// lookup), allowed, reading. Runtime calls, not clicks; prints each
    /// step's time and a person's clicks, renders `wx-*`.
    @MainActor
    private static func runWeatherOnboarding(runtime: WidgetRuntime, prefs: AppPrefs, city: String, dir: URL) -> Bool {
        let started = Date()
        var ok = true
        func step(_ name: String, clicks: String, _ body: () -> Bool) {
            let begin = Date()
            let worked = body()
            ok = ok && worked
            print(String(format: "wx: %@ %@ in %.2f s; a person: %@", worked ? "ok" : "FAIL", name,
                         Date().timeIntervalSince(begin), clicks))
        }
        func spin(until done: () -> Bool, seconds: TimeInterval = 15) -> Bool {
            let deadline = Date().addingTimeInterval(seconds)
            while !done(), Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
            return done()
        }
        let id = OnboardingView.weatherID
        _ = render(OnboardingView(runtime: runtime, appPrefs: prefs, startAt: .widgets) { _ in },
                   size: NSSize(width: OnboardingView.width, height: OnboardingView.maximumHeight),
                   name: "wx-1-onboarding-offer", to: dir)

        step("add Weather in onboarding", clicks: "Add Weather (1 click)") {
            guard let directory = WidgetInstallFlow.bundledWidgetDirectory(named: "weather"),
                  let candidate = try? WidgetInstallFlow.discoverBundledWidget(at: directory).candidates.first,
                  (try? WidgetInstallFlow.install(candidate: candidate)) != nil else { return false }
            runtime.loadWidgets()
            if runtime.prefs.override(for: id)?.group == nil {
                runtime.prefs.setOverride(group: WidgetRuntime.starterPage, order: 50, size: nil, for: id)
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            _ = render(OnboardingView(runtime: runtime, appPrefs: prefs, startAt: .widgets) { _ in },
                       size: NSSize(width: OnboardingView.width, height: OnboardingView.maximumHeight),
                       name: "wx-2-onboarding-city", to: dir)
            // The new card as the popup shows it: the city question above its
            // permission request.
            if let widget = runtime.widgets.first(where: { $0.id == id }) {
                let card = WidgetCardView(widget: widget, runtime: runtime).padding(Spacing.s)
                let height = settledFittingSize(card.frame(width: 360)).height
                _ = render(card, size: NSSize(width: 360, height: max(height, 200)), name: "wx-3-card-choose-city", to: dir)
            }
            // The prompt at the widths a card has (half, full) with larger
            // text, showing two places of one name.
            let samples = [
                GeocodedPlace(id: 1, name: "Portland", latitude: 45.52, longitude: -122.68, region: "Oregon", country: "United States"),
                GeocodedPlace(id: 2, name: "Portland", latitude: 43.66, longitude: -70.26, region: "Maine", country: "United States"),
            ]
            // The widths a card really has in the popup.
            let halfCard = (CGFloat(360) - 3 * RootView.cardGap) / 2
            let fullCard = CGFloat(360) - 2 * RootView.cardGap
            let weather = runtime.widgets.first { $0.id == id }!
            for size in [AppPreferences.CardTextSize.large, .extraLarge] {
                for (width, name) in [(halfCard, "half"), (fullCard, "full")] {
                    // Both ways the default is offered: "Keep 서울" (a local
                    // name) and "Keep Default" with the city on its own line.
                    for isLocal in [true, false] {
                        let model = PlaceSearchModel()
                        model.showForPreview(.results(samples))
                        let prompt = CityPromptView(
                            widgetName: "Weather", defaultPlace: runtime.defaultPlaceName(for: weather),
                            defaultIsLocal: isLocal,
                            searchModel: model, choose: { _ in }, keepDefault: {}, openSettings: {}
                        )
                        .environment(\.cardTextSize, size)
                        .frame(width: width)
                        .padding(Spacing.xs)
                        let height = settledFittingSize(prompt).height
                        _ = render(prompt, size: NSSize(width: width + Spacing.xs * 2, height: max(height, 120)),
                                   name: "wx-narrow-\(size.rawValue)-\(name)-\(isLocal ? "local" : "default")", to: dir)
                    }
                }
            }
            // The card itself, as the popup draws it: Large, half width
            // (set to half width, so it lays out as a half-width card does).
            let ownSize = runtime.prefs.override(for: weather.id)?.size
            runtime.resizeWidget(id: weather.id, toSize: "S")
            defer { runtime.resizeWidget(id: weather.id, toSize: ownSize) }
            let liveCard = WidgetCardView(widget: weather, runtime: runtime)
                .environment(\.cardTextSize, .large)
                .frame(width: halfCard)
                .padding(RootView.cardGap)
            let liveHeight = settledFittingSize(liveCard).height
            _ = render(liveCard, size: NSSize(width: halfCard + 2 * RootView.cardGap, height: max(liveHeight, 160)),
                       name: "wx-card-large-half", to: dir)
            // A permission request with a long host and several asks, folded
            // and stacked, at the card widths.
            let manifest = Manifest(
                schemaVersion: 1, id: "dev.test.long-permission", name: "Air Quality",
                entry: .init(kind: "workflow"),
                permissions: .init(
                    network: ["air-quality-api.open-meteo.com", "very-long-regional-subdomain.weather-provider.example.com"],
                    notifications: true
                )
            )
            let longWidget = LoadedWidget(manifest: manifest, directory: weather.directory)
            for (size, width, name) in [(AppPreferences.CardTextSize.standard, fullCard, "standard-full"),
                                        (.standard, halfCard, "standard-half"), (.large, halfCard, "large-half")] {
                let sample = PermissionApprovalView(
                    widgetName: longWidget.displayName, summary: nil,
                    requests: WidgetRuntime.permissionRequests(for: longWidget),
                    startsCollapsed: true, onAllow: {}, onDeny: {}
                )
                .environment(\.cardTextSize, size)
                .frame(width: width - 2 * Spacing.cardInset)
                .padding(Spacing.cardInset)
                let height = settledFittingSize(sample).height
                _ = render(sample, size: NSSize(width: width, height: max(height, 80)),
                           name: "wx-permission-long-\(name)", to: dir)
            }
            return runtime.prefs.needsPlace(id)
        }
        step("choose the city", clicks: "type the city, Search, pick it (2 clicks + typing)") {
            let search = PlaceSearchModel()
            search.query = city
            search.search()
            var finished = false
            Task { await search.waitForSearch(); finished = true }
            guard spin(until: { finished }), case .results(let places) = search.state, let place = places.first else {
                print("wx: city search said \(search.state)")
                return false
            }
            print("wx: \(city) → \(place.name), \(place.detail)")
            runtime.choosePlace(place, for: id)
            // The card's next step: its permission, alone now.
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            if let widget = runtime.widgets.first(where: { $0.id == id }) {
                let card = WidgetCardView(widget: widget, runtime: runtime).padding(Spacing.s)
                let height = settledFittingSize(card.frame(width: 360)).height
                _ = render(card, size: NSSize(width: 360, height: max(height, 120)), name: "wx-3b-card-permission", to: dir)
            }
            return !runtime.prefs.needsPlace(id)
                && runtime.prefs.settings(for: id)["place"] == .string(place.name)
        }
        step("allow it and read", clicks: "Allow (1 click)") {
            let before = runtime.snapshots[id]?.updatedAt ?? .distantPast
            runtime.approvePermissions(widgetID: id)
            runtime.refresh(widgetID: id, manual: true)
            let place = runtime.prefs.settings(for: id)["place"]?.stringValue ?? "?"
            let fresh = spin {
                guard let snapshot = runtime.snapshots[id], let at = snapshot.updatedAt else { return false }
                return at > before && snapshot.error == nil && (snapshot.statusTooltip ?? "").contains(place)
            }
            print("wx: card now says \"\(runtime.snapshots[id]?.statusTooltip ?? "-")\"")
            if let widget = runtime.widgets.first(where: { $0.id == id }) {
                let card = WidgetCardView(widget: widget, runtime: runtime).padding(Spacing.s)
                let height = settledFittingSize(card.frame(width: 360)).height
                _ = render(card, size: NSSize(width: 360, height: max(height, 120)), name: "wx-4-card-reading", to: dir)
            }
            if let widget = runtime.widgets.first(where: { $0.id == id }) {
                _ = render(WidgetSettingsView(widget: widget, runtime: runtime, page: .general),
                           size: NSSize(width: 640, height: 760), name: "wx-5-settings", to: dir)
            }
            return fresh
        }
        print(String(format: "wx: smoke test %@ in %.1f s of app time (runtime calls, not clicks); a person in onboarding: 4 clicks and 1 bit of typing",
                     ok ? "passed" : "FAILED", Date().timeIntervalSince(started)))
        return ok
    }

    /// A smoke test of the G4 task on a fresh home, through the calls the UI
    /// makes (not by clicking it):
    /// find Weather in the Gallery and add it, allow it, set the city by
    /// name (a real lookup), put it in the menu bar from its card, move it
    /// to another page. Prints each step's time and the clicks a person
    /// makes for it, renders `g4-*`, and returns whether every step worked.
    @MainActor
    private static func runG4Task(runtime: WidgetRuntime, prefs: AppPrefs, city: String, dir: URL) -> Bool {
        let started = Date()
        var ok = true
        func step(_ name: String, clicks: String, _ body: () -> Bool) {
            let begin = Date()
            let worked = body()
            ok = ok && worked
            print(String(format: "g4: %@ %@ in %.2f s; a person: %@", worked ? "ok" : "FAIL", name,
                         Date().timeIntervalSince(begin), clicks))
        }
        func spin(until done: () -> Bool, seconds: TimeInterval = 15) -> Bool {
            let deadline = Date().addingTimeInterval(seconds)
            while !done(), Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
            return done()
        }
        let id = "dev.barshelf.weather"

        step("find and add Weather", clicks: "menu bar icon, ⋯, Add Widget…, type \"weather\", Add (4 clicks + typing)") {
            let gallery = GalleryModel(widgetsDirectory: WidgetRuntime.userWidgetsRoot)
            gallery.searchText = "weather"
            _ = render(GalleryView(model: gallery, runtime: runtime),
                       size: NSSize(width: 840, height: 720), name: "g4-1-gallery", to: dir)
            guard let directory = WidgetInstallFlow.bundledWidgetDirectory(named: "weather"),
                  let candidate = try? WidgetInstallFlow.discoverBundledWidget(at: directory).candidates.first,
                  (try? WidgetInstallFlow.install(candidate: candidate)) != nil else { return false }
            runtime.loadWidgets()
            return runtime.widgets.contains { $0.id == id }
        }
        step("allow it", clicks: "Allow on its card (1 click)") {
            _ = render(RootView(runtime: runtime, pager: PagerState()),
                       size: NSSize(width: 360, height: 640), name: "g4-2-waiting", to: dir)
            runtime.approvePermissions(widgetID: id)
            runtime.refresh(widgetID: id, manual: true)
            return spin { runtime.snapshots[id] != nil }
        }
        step("set the city by name", clicks: "⋯, Settings…, type the city, Search, pick it (4 clicks + typing)") {
            guard let widget = runtime.widgets.first(where: { $0.id == id }) else { return false }
            let search = PlaceSearchModel()
            search.query = city
            search.search()
            var finished = false
            Task { await search.waitForSearch(); finished = true }
            guard spin(until: { finished }), case .results(let places) = search.state, let place = places.first else {
                print("g4: city search said \(search.state)")
                return false
            }
            print("g4: \(city) → \(place.name), \(place.detail) (\(place.latitudeText), \(place.longitudeText)); \(places.count) matches")
            // As the settings pane saves it: one patch from the old draft.
            let settings = widget.manifest.settings ?? []
            let current = runtime.prefs.effectiveSettings(for: widget.manifest, widgetID: id).objectValue ?? [:]
            let updated = WidgetSettingsView.applying(place, to: current, coordinates: settings.filter(WidgetSettingsView.isCoordinate))
            runtime.prefs.setSettings(
                widgetID: id, WidgetSettingsView.settingsPatch(from: current, to: updated, settings: settings)
            )
            let before = runtime.snapshots[id]?.updatedAt ?? .distantPast
            runtime.refresh(widgetID: id, manual: true)
            // A new, successful reading for the chosen city, not the old one.
            let fresh = spin {
                guard let snapshot = runtime.snapshots[id], let at = snapshot.updatedAt else { return false }
                return at > before && snapshot.error == nil
                    && (snapshot.statusTooltip ?? "").contains(place.name)
            }
            print("g4: card now says \"\(runtime.snapshots[id]?.statusTooltip ?? "-")\"")
            _ = render(WidgetSettingsView(widget: widget, runtime: runtime, page: .general),
                       size: NSSize(width: 640, height: 760), name: "g4-3-settings", to: dir)
            return fresh
        }
        step("put it in the menu bar", clicks: "⋯, Show in Menu Bar (2 clicks)") {
            guard let widget = runtime.widgets.first(where: { $0.id == id }) else { return false }
            let outcome = runtime.showInMenuBar(id)
            print("g4: menu bar said \"\(outcome.message(for: widget.displayName))\"")
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
            _ = render(MenuBarPage(appPrefs: prefs, runtime: runtime),
                       size: settingsPageShotSize, name: "g4-4-menubar-settings-preview", to: dir)
            return outcome == .shown
        }
        step("move it to another page", clicks: "⋯, Move to Page, New Page…, name it, Create (4 clicks + typing)") {
            runtime.moveWidget(id: id, toGroup: "Outside")
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            let pager = PagerState()
            if let index = runtime.pages.firstIndex(where: { $0.widgets.contains { $0.id == id } }) {
                pager.jump(to: index, pageCount: runtime.pages.count)
            }
            _ = render(RootView(runtime: runtime, pager: pager),
                       size: NSSize(width: 360, height: 640), name: "g4-5-popup", to: dir)
            return runtime.effectiveGroup(for: id) == "Outside"
        }
        print(String(format: "g4: smoke test %@ in %.1f s of app time (runtime calls, not clicks); a person: 15 clicks and 3 bits of typing",
                     ok ? "passed" : "FAILED", Date().timeIntervalSince(started)))
        return ok
    }

    /// Why the first run falls short, if it does: a starter that is missing
    /// or has no successful refresh, or a menu bar starter not in the menu
    /// bar or with an empty reading. Empty when a new person would see
    /// readings everywhere.
    @MainActor
    static func firstRunProblems(_ runtime: WidgetRuntime) -> [String] {
        var problems: [String] = []
        for name in StarterWidgetSeeder.starterWidgetNames {
            guard let widget = runtime.widgets.first(where: { $0.directory.lastPathComponent == name }) else {
                problems.append("\(name): not installed")
                continue
            }
            guard let snapshot = runtime.snapshots[widget.id] else {
                problems.append("\(name): no result")
                continue
            }
            if let error = snapshot.error {
                problems.append("\(name): \(error)")
                continue
            }
            guard StarterWidgetSeeder.menuBarStarterNames.contains(name) else { continue }
            if !runtime.menuBarWidgetIDs.contains(widget.id) {
                problems.append("\(name): not in the menu bar")
            } else if (OnboardingView.menuBarReading(snapshot) ?? "").isEmpty {
                problems.append("\(name): empty menu bar reading")
            }
        }
        return problems
    }

    @MainActor
    private static func renderDeveloperPath(prefs: AppPrefs, to dir: URL) throws -> Bool {
        guard let directory = WidgetInstallFlow.bundledWidgetDirectory(named: "network") else { return false }
        let manifest = try Manifest.decode(from: Data(contentsOf: directory.appendingPathComponent("widget.json")))
        let widget = LoadedWidget(manifest: manifest, directory: directory)
        let workflow = try WorkflowDefinition.decode(from: Data(contentsOf: directory.appendingPathComponent("workflow.json")))
        let definition = manifest.localization()?.workflow(workflow) ?? workflow
        let runtime = WidgetRuntime(appPrefs: prefs)

        func sample(download: JSONValue, upload: JSONValue) throws -> WidgetSnapshot {
            let output = try WorkflowEngine.evaluate(
                definition, sources: ["data": .object(["network": .object([
                    "available": .bool(true), "interface": .string("all"), "address": .string("192.168.1.42"),
                    "download": download, "upload": upload,
                ])])], settings: manifest.settingsDefaults(),
                widget: .object(["locale": .string(WidgetLocalization.appLanguage)])
            )
            var snapshot = WidgetSnapshot(
                widgetID: widget.id, updatedAt: Date(), statusMetrics: output.statusMetrics,
                statusTooltip: output.statusTooltip, statusPresentation: output.statusPresentation
            )
            snapshot.setTree(output.viewTree)
            return snapshot
        }

        runtime.stagePreview(widgets: [widget], renders: [try sample(download: .null, upload: .null)])
        let card = WidgetCardView(widget: widget, runtime: runtime).padding(Spacing.xs)
        let cardWidth: CGFloat = 344
        let pendingHeight = settledFittingSize(card.frame(width: cardWidth)).height
        let waiting = render(card, size: NSSize(width: cardWidth, height: pendingHeight),
                             name: "developer-path-network-pending", to: dir)
        runtime.stageRender(try sample(download: .number(3_200_000), upload: .number(830_000)))
        let cardHeight = settledFittingSize(card.frame(width: cardWidth)).height
        let shelf = render(card, size: NSSize(width: cardWidth, height: cardHeight),
                           name: "developer-path-network-card", to: dir)
        let menuBar = MenuBarWidgetPopover(widget: widget, runtime: runtime)
        let menuBarHeight = settledFittingSize(menuBar).height
        let popover = render(menuBar, size: NSSize(width: MenuBarWidgetPopover.width, height: menuBarHeight),
                             name: "developer-path-network-menu-bar-card", to: dir)

        let model = WidgetBuilderModel(existingGroups: [PageName.label(WidgetRuntime.starterPage)])
        model.sourceKind = .pastedJSON
        model.setPastedJSON(#"{"latency": "42 ms"}"#)
        model.displayKind = .value
        model.valuePath = "latency"
        model.setName(String(localized: "Response time"))
        model.step = .details
        let builder = render(WidgetBuilderView(model: model, appPrefs: prefs),
                             size: NSSize(width: 840, height: 680), name: "developer-path-create-details", to: dir)
        // Half Width: the preview card at half the shelf, beside its row's outline.
        model.size = "S"
        let half = render(WidgetBuilderView(model: model, appPrefs: prefs),
                          size: NSSize(width: 840, height: 680), name: "developer-path-create-details-half", to: dir)
        return waiting && shelf && popover && builder && half
    }

    @MainActor
    static func run(
        outputDir: String, dark: Bool = false, only: String? = nil, live: Bool = false, firstRun: Bool = false
    ) -> Int32 {
        guard let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"], !home.isEmpty else {
            FileHandle.standardError.write(Data(
                "screenshot-hub writes widget state; set CFFIXED_USER_HOME to a scratch folder\n".utf8
            ))
            return 2
        }
        _ = NSApplication.shared
        appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        NSApp.appearance = appearance
        filter = only
        let dir = URL(fileURLWithPath: (outputDir as NSString).expandingTildeInPath)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        // The first-minute clock starts when the app does: seeding, loading
        // and the first refreshes all count.
        let launched = Date()
        let prefs = AppPrefs(fileURL: URL(fileURLWithPath: home).appendingPathComponent("shot-app-prefs.json"))
        if let raw = ProcessInfo.processInfo.environment["BARSHELF_SHOT_CARD_TEXT_SIZE"] {
            guard let size = AppPreferences.CardTextSize(rawValue: raw) else {
                FileHandle.standardError.write(Data("Use standard, large or extraLarge for BARSHELF_SHOT_CARD_TEXT_SIZE\n".utf8))
                return 2
            }
            prefs.update { $0.cardTextSize = size }
        }
        if only == "developer-path" {
            do {
                return try renderDeveloperPath(prefs: prefs, to: dir) ? 0 : 1
            } catch {
                FileHandle.standardError.write(Data("developer-path: \(error)\n".utf8))
                return 1
            }
        }
        let runtime = WidgetRuntime(appPrefs: prefs)
        runtime.loadWidgets()
        var firstRunFailed = false
        if firstRun {
            // What a new person sees: the popup opened, nothing approved.
            runtime.setVisibleWidgetIDs(Set(runtime.widgets.map(\.id)))
            runtime.popupOpened()
            let deadline = launched.addingTimeInterval(20)
            while Date() < deadline, !firstRunProblems(runtime).isEmpty {
                RunLoop.main.run(until: Date().addingTimeInterval(0.25))
            }
            print(String(format: "first-run: readings %.1f s after launch", Date().timeIntervalSince(launched)))
            for widget in runtime.widgets {
                let snapshot = runtime.snapshots[widget.id]
                let reading = snapshot.flatMap(OnboardingView.menuBarReading) ?? "-"
                let state = snapshot == nil ? "no snapshot" : (snapshot?.error.map { "error: \($0)" } ?? "ok")
                print("first-run: \(widget.id) approved=\(runtime.permissionStore.status(for: widget.manifest) == .approved) "
                    + "menubar=\(runtime.menuBarWidgetIDs.contains(widget.id)) reading=\(reading) \(state)")
            }
            let problems = firstRunProblems(runtime)
            for problem in problems { print("first-run: FAIL \(problem)") }
            firstRunFailed = !problems.isEmpty
            sampleIdleCost(runtime)
            if let city = ProcessInfo.processInfo.environment["BARSHELF_R4_CITY"], !city.isEmpty {
                firstRunFailed = !runWeatherOnboarding(runtime: runtime, prefs: prefs, city: city, dir: dir) || firstRunFailed
            }
            if let city = ProcessInfo.processInfo.environment["BARSHELF_G4_CITY"], !city.isEmpty {
                firstRunFailed = !runG4Task(runtime: runtime, prefs: prefs, city: city, dir: dir) || firstRunFailed
            }
        } else {
            RunLoop.main.run(until: Date().addingTimeInterval(1))
        }
        if live {
            // The scratch home's own widgets, approved there only.
            for widget in runtime.widgets {
                runtime.approvePermissions(widgetID: widget.id)
                runtime.refresh(widgetID: widget.id, manual: true)
            }
            let deadline = Date().addingTimeInterval(20)
            while Date() < deadline, runtime.widgets.contains(where: { widget in
                guard let snapshot = runtime.snapshots[widget.id] else { return true }
                return snapshot.isLoading
            }) {
                RunLoop.main.run(until: Date().addingTimeInterval(0.5))
            }
        }

        var ok = true
        // Opt in to flat swatches so the colors can be sampled without
        // counting glyph antialiasing as part of the foreground.
        if only == "card-contrast" {
            let increased = ProcessInfo.processInfo.environment["BARSHELF_SHOT_INCREASE_CONTRAST"] == "1"
            return render(CardContrastSwatches(contrast: increased ? .increased : .standard),
                          size: NSSize(width: 240, height: 80),
                          name: "card-contrast", to: dir) ? 0 : 1
        }
        for tab in HubTab.allCases {
            let model = HubModel(tab: tab)
            ok = render(HubView(runtime: runtime, appPrefs: prefs, model: model),
                        size: NSSize(width: 1040, height: 720), name: "hub-\(tab.rawValue)", to: dir) && ok
        }
        // The refresh history with its counts, which start hidden; the
        // scratch home's refresh-stats.json decides what it says.
        ok = render(AdvancedSettingsPage(appPrefs: prefs, runtime: runtime, showsTiming: true),
                    size: NSSize(width: 760, height: 1100), name: "advanced-timing", to: dir) && ok
        // A deterministic loaded gallery as well as its real loading state.
        // Bundled registry data exercises the actual cards and Korean search
        // without depending on network timing or writing gallery installs.
        // A development build has no bundle resources; the checkout's index
        // stands in.
        if let registry = GalleryModel.bundledCatalogURLs
            .first(where: { FileManager.default.fileExists(atPath: $0.path) }),
           let data = try? Data(contentsOf: registry),
           let index = try? RegistryIndex.parse(data).index {
            let gallery = GalleryModel(widgetsDirectory: WidgetRuntime.userWidgetsRoot)
            gallery.setEntries(forPreview: index.widgets, packs: index.packs)
            ok = render(GalleryView(model: gallery, runtime: runtime),
                        size: NSSize(width: 840, height: 720), name: "gallery-loaded", to: dir) && ok
            gallery.searchText = "날씨"
            ok = render(GalleryView(model: gallery, runtime: runtime),
                        size: NSSize(width: 840, height: 720), name: "gallery-korean-search", to: dir) && ok
            if let entry = index.widgets.first {
                gallery.searchText = ""
                gallery.justInstalled = .init(widgetID: entry.id, name: GalleryEntryText.title(for: entry))
                ok = render(GalleryView(model: gallery, runtime: runtime),
                            size: NSSize(width: 840, height: 720), name: "gallery-installed", to: dir) && ok
            }
        }
        if let first = runtime.widgets.first {
            let model = HubModel(tab: .shelf)
            model.settingsWidgetID = first.id
            ok = render(HubView(runtime: runtime, appPrefs: prefs, model: model),
                        size: NSSize(width: 1040, height: 720), name: "hub-inspector", to: dir) && ok
        }
        for step in OnboardingView.Step.allCases {
            // At the height the window takes for this step.
            let height = fittedOnboardingHeight(runtime: runtime, prefs: prefs, step: step)
            ok = render(OnboardingView(runtime: runtime, appPrefs: prefs, startAt: step) { _ in },
                        size: NSSize(width: OnboardingView.width, height: height),
                        name: "onboarding-\(step.rawValue)", to: dir) && ok
        }
        if firstRun {
            // Opened while the Welcome window is still up: the one-line tip.
            ok = render(RootView(runtime: runtime, pager: PagerState()),
                        size: NSSize(width: 360, height: 640), name: "popup-during-setup", to: dir) && ok
            // Finishing, skipping or closing the Welcome window retires it;
            // `popup` is what the person then sees.
            runtime.prefs.dismissWelcome()
        }
        ok = render(RootView(runtime: runtime, pager: PagerState()),
                    size: NSSize(width: 360, height: 640), name: "popup", to: dir) && ok
        if filter == "everyday" {
            ok = renderEverydayFixtures(runtime: runtime, to: dir) && ok
        }
        if filter == "card-text-size" {
            ok = renderPermissionTextSizeSamples(runtime: runtime, to: dir) && ok
            // The chrome's widest case: a long page name beside the header's
            // buttons, the permission banner, and search open over it.
            if let first = runtime.pages.first(where: { !$0.widgets.isEmpty })?.widgets.first {
                let longName = "Everyday at home and at the office"
                let previous = runtime.effectiveGroup(for: first.id)
                runtime.moveWidget(id: first.id, toGroup: longName)
                let pager = PagerState()
                if let index = runtime.pages.firstIndex(where: { $0.group == longName }) {
                    pager.jump(to: index, pageCount: runtime.pages.count)
                }
                ok = render(RootView(runtime: runtime, pager: pager),
                            size: NSSize(width: 360, height: 640), name: "popup-long-page", to: dir) && ok
                ok = render(RootView(runtime: runtime, pager: pager, searchPresented: true),
                            size: NSSize(width: 360, height: 640), name: "popup-search-open", to: dir) && ok
                runtime.moveWidget(id: first.id, toGroup: previous)
            }
        }
        if filter == "card-text-size",
           let pinned = runtime.enabledWidgetIDs.contains("dev.barshelf.clock")
                ? "dev.barshelf.clock" : runtime.enabledWidgetIDs.sorted().first {
            let originalPins = runtime.prefs.pinned
            for id in originalPins { runtime.prefs.togglePin(id) }
            runtime.prefs.togglePin(pinned)
            ok = render(RootView(runtime: runtime, pager: PagerState()),
                        size: NSSize(width: 360, height: 640), name: "popup-pinned", to: dir) && ok
            runtime.prefs.togglePin(pinned)
            for id in originalPins { runtime.prefs.togglePin(id) }
        }
        // The card a menu bar item opens, for every widget that can be in
        // the menu bar.
        for widget in runtime.widgets where widget.manifest.statusItem?.isPromotable == true {
            if live, runtime.snapshots[widget.id]?.updatedAt != nil,
               runtime.readingIsStale(widget, updatedAt: runtime.snapshots[widget.id]?.updatedAt) {
                // The shots above take longer than an interval widget's
                // staleness threshold, and nothing polls here: read it again,
                // as an open card would, so the card shows a current reading
                // rather than "Not updated recently" over the first one.
                // Waits only while that refresh is in flight; a widget the
                // runtime will not refresh (off, unapproved) is drawn as is.
                runtime.refresh(widgetID: widget.id, manual: true)
                let deadline = Date().addingTimeInterval(10)
                while Date() < deadline, runtime.snapshots[widget.id]?.isLoading == true {
                    RunLoop.main.run(until: Date().addingTimeInterval(0.1))
                }
                if runtime.readingIsStale(widget, updatedAt: runtime.snapshots[widget.id]?.updatedAt) {
                    print("menubar-card \(widget.id): drawn with a stale reading (refresh "
                        + (runtime.snapshots[widget.id]?.isLoading == true ? "still running)" : "did not run)"))
                }
            }
            if let error = runtime.snapshots[widget.id]?.error {
                print("menubar-card \(widget.id): \(error)")
            }
            // At the height the popover would take: its content's.
            let fitted = settledFittingSize(MenuBarWidgetPopover(widget: widget, runtime: runtime))
            ok = render(MenuBarWidgetPopover(widget: widget, runtime: runtime),
                        size: NSSize(width: MenuBarWidgetPopover.width, height: min(fitted.height, MenuBarWidgetPopover.maximumHeight)),
                        name: "menubar-card-\(widget.id)", to: dir) && ok
        }
        if firstRun {
            // Before the shots below put more widgets in the menu bar.
            // Settings ▸ Menu Bar's preview, drawn by the menu bar renderer;
            // not a capture of the live status item.
            ok = render(MenuBarPage(appPrefs: prefs, runtime: runtime),
                        size: settingsPageShotSize, name: "first-run-menubar-settings-preview", to: dir) && ok
        }
        // Settings ▸ Menu Bar in both layouts, and a widget's own Menu Bar
        // page as a chip, with a few widgets that need no approval in the bar.
        // The scratch home's own widgets, approved there: nothing here
        // reaches the user's own approvals.
        let shown = runtime.widgets
            .filter { $0.manifest.statusItem?.isPromotable == true }
            .prefix(4)
        for widget in shown {
            runtime.approvePermissions(widgetID: widget.id)
            runtime.updateMenuBarPlacement(for: widget.id) { $0.enabled = true }
            runtime.refresh(widgetID: widget.id, manual: true)
        }
        RunLoop.main.run(until: Date().addingTimeInterval(2))
        for layout in [MenuBarLayout.items, .cluster] {
            prefs.update { $0.menuBarLayout = layout }
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            ok = render(MenuBarPage(appPrefs: prefs, runtime: runtime),
                        size: settingsPageShotSize, name: "settings-menubar-\(layout.rawValue)", to: dir) && ok
            if layout == .cluster {
                ok = render(MenuBarPage(appPrefs: prefs, runtime: runtime, previewsChipInspector: true),
                            size: settingsPageShotSize, name: "settings-menubar-cluster-selected", to: dir) && ok
                ok = render(MenuBarPage(appPrefs: prefs, runtime: runtime, previewsChipDrag: true),
                            size: settingsPageShotSize, name: "settings-menubar-cluster-dragging", to: dir) && ok
                if filter == "chip-editing",
                   let chip = MenuBarController.clusterChips(for: runtime.menuBar.entries).first,
                   let widget = runtime.widgets.first(where: { $0.id == chip.widgetID }) {
                    let placement = runtime.prefs.menuBarPlacement(for: widget.manifest, widgetID: widget.id)
                    runtime.updateMenuBarPlacement(for: widget.id) { $0.icon = "🔥" }
                    ok = render(MenuBarPage(appPrefs: prefs, runtime: runtime, previewsChipInspector: true),
                                size: settingsPageShotSize, name: "settings-menubar-cluster-custom", to: dir) && ok
                    runtime.setMenuBarPlacement(placement, for: widget.id)
                }
                ok = render(HubView(runtime: runtime, appPrefs: prefs, model: HubModel(tab: .menuBar)),
                            size: NSSize(width: 1040, height: 720), name: "hub-menuBar-cluster", to: dir) && ok
            }
            if let widget = shown.first {
                ok = render(WidgetSettingsView(widget: widget, runtime: runtime, page: .menuBar),
                            size: NSSize(width: 640, height: 760), name: "inspector-menubar-\(layout.rawValue)", to: dir) && ok
                if layout == .cluster {
                    ok = render(WidgetSettingsView(widget: widget, runtime: runtime, page: .menuBar),
                                size: NSSize(width: 344, height: 760), name: "inspector-menubar-cluster-narrow", to: dir) && ok
                }
            }
        }
        // The inspector's Look page: accent swatches, density, card style.
        if let widget = shown.first {
            ok = render(WidgetSettingsView(widget: widget, runtime: runtime, page: .look),
                        size: NSSize(width: 640, height: 760), name: "inspector-look", to: dir) && ok
        }
        // The inspector's General page for a widget with options of its
        // own: the label column, switches, and the location disclosure.
        if let widget = runtime.widgets.first(where: { $0.id == "dev.barshelf.air-quality" }) ?? shown.first {
            ok = render(WidgetSettingsView(widget: widget, runtime: runtime, page: .general),
                        size: NSSize(width: 640, height: 760), name: "inspector-general", to: dir) && ok
        }
        // Quick Shelf's options: the app, folder and website each with an
        // optional Custom name under them, no plain "label" fields.
        if let widget = runtime.widgets.first(where: { $0.id == "dev.barshelf.quick-shelf" }) {
            ok = render(WidgetSettingsView(widget: widget, runtime: runtime, page: .general),
                        size: NSSize(width: 640, height: 760), name: "inspector-quick-shelf", to: dir) && ok
        }
        if firstRunFailed { return 3 }
        return ok ? 0 : 1
    }

    @MainActor private static var appearance: NSAppearance?
    @MainActor private static var filter: String?

    /// The height `OnboardingWindowController` gives the window for `step`:
    /// what the view reports once laid out.
    @MainActor
    private static func fittedOnboardingHeight(runtime: WidgetRuntime, prefs: AppPrefs, step: OnboardingView.Step) -> CGFloat {
        var fitted = OnboardingView.maximumHeight
        let probe = NSHostingView(rootView: OnboardingView(
            runtime: runtime, appPrefs: prefs, startAt: step, onFittedHeight: { fitted = $0 }
        ) { _ in }
            .frame(width: OnboardingView.width, height: OnboardingView.maximumHeight))
        probe.frame = NSRect(x: 0, y: 0, width: OnboardingView.width, height: OnboardingView.maximumHeight)
        let window = NSWindow(contentRect: probe.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.appearance = appearance
        window.contentView = probe
        probe.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        return fitted
    }

    @MainActor
    private static func renderPermissionTextSizeSamples(runtime: WidgetRuntime, to dir: URL) -> Bool {
        let reminders: LoadedWidget
        if let installed = runtime.widgets.first(where: { $0.id == "dev.barshelf.reminders" }) {
            reminders = installed
        } else if let directory = WidgetInstallFlow.bundledWidgetDirectory(named: "reminders"),
                  let data = try? Data(contentsOf: directory.appendingPathComponent("widget.json")),
                  let manifest = try? Manifest.decode(from: data) {
            reminders = LoadedWidget(manifest: manifest, directory: directory)
        } else {
            print("card-text-size: could not load the Reminders fixture")
            return false
        }

        let popupWidth: CGFloat = 360
        let gap = RootView.cardGap
        let halfCardWidth = (popupWidth - 3 * gap) / 2
        let requests = WidgetRuntime.permissionRequests(for: reminders)
        let samples: [(AppPreferences.CardTextSize, Bool, CGFloat, String)] = [
            (.large, true, halfCardWidth + 2 * gap, "popup-permission-large-half"),
            (.extraLarge, false, popupWidth, "popup-permission-xl-expanded"),
        ]
        var ok = true
        for (textSize, startsCollapsed, width, name) in samples {
            let sample = VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(reminders.displayName)
                    .cardFont(.subheadline, weight: .semibold)
                PermissionApprovalView(
                    widgetName: reminders.displayName,
                    summary: WidgetRuntime.permissionPurpose(for: reminders),
                    requests: requests,
                    startsCollapsed: startsCollapsed,
                    onAllow: {}, onDeny: {}
                )
            }
            .padding(Spacing.cardInset)
            .cardSurface()
            .padding(gap)
            .environment(\.cardTextSize, textSize)
            let fitted = settledFittingSize(sample.frame(width: width))
            ok = render(sample, size: NSSize(width: width, height: ceil(fitted.height)), name: name, to: dir) && ok
        }
        return ok
    }

    /// Reminders and Weather with fixture data, through the shipped
    /// workflows and the real view-tree renderer: standard and Extra Large,
    /// half and full card width; and Reminders timing out at every size and
    /// width (`--only everyday`).
    @MainActor
    private static func renderEverydayFixtures(runtime: WidgetRuntime, to dir: URL) -> Bool {
        let language = WidgetLocalization.appLanguage
        let reminders: [String: JSONValue] = ["data": .object([
            "count": .number(7),
            "items": .array([
                ["title": language == "ko" ? "월세 내기" : "Pay rent", "kind": "overdue", "date": language == "ko" ? "11월 28일" : "Nov 28", "time": ""],
                ["title": language == "ko" ? "엄마에게 전화" : "Call Mom", "kind": "today", "date": "", "time": language == "ko" ? "오후 6:00" : "6:00 PM"],
                ["title": language == "ko" ? "치과 예약 확인하고 보험 서류 챙기기" : "Confirm the dentist and bring the insurance papers", "kind": "tomorrow", "date": "", "time": ""],
                // A " · " title held to two lines: none of its separator
                // breaks fits at half width, so it wraps as written.
                ["title": language == "ko" ? "업무 · 문서 · 신규 입사자 온보딩 가이드 고치기" : "Work · Docs · Update the onboarding guide for new hires", "kind": "none", "date": "", "time": ""],
            ].map { JSONValue.object($0.mapValues { .string($0) }) }),
        ])]
        let weather: [String: JSONValue] = ["data": .object([
            "current": .object(["temperature_2m": .number(3.4), "weather_code": .number(3), "is_day": .number(1)]),
            "daily": .object([
                "time": .array(["2026-11-30", "2026-12-01", "2026-12-02", "2026-12-03"].map { .string($0) }),
                "temperature_2m_max": .array([6.6, 8.2, 4.0, 1.4].map { .number($0) }),
                "temperature_2m_min": .array([-1.2, 2.0, -3.6, -5.0].map { .number($0) }),
                "weather_code": .array([3, 61, 0, 71].map { .number($0) }),
            ]),
        ])]
        // Reminders timing out: the error state every web widget shares
        // (a placeholder, a detail line, centred actions).
        let timeout = ErrorExplainer.describing(WorkflowSourceFailure(
            kind: .timeout, message: "timed out after 20000 ms", timeoutMs: 20000
        )).value
        let badRequest = ErrorExplainer.describing(WorkflowSourceFailure(
            kind: .unreachable, code: 400, message: "HTTP 400"
        )).value
        let notFound = ErrorExplainer.describing(WorkflowSourceFailure(
            kind: .notFound, code: 404, message: "HTTP 404"
        )).value
        let notRepository = WorkflowSourceFailure(kind: .exit, message: "git-not-repository").value
        let forbidden = ErrorExplainer.describing(WorkflowSourceFailure(
            kind: .exit, code: 1, message: "Error from server (Forbidden): pods is forbidden"
        )).value
        // Explanatory sentences that a `lineLimit` used to cut at XL and
        // half width ("…never se…", "µg/m³ · Go…").
        let lastSync = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-20 * 86_400))
        let bitwarden: [String: JSONValue] = [
            "bw": .object(["installed": .bool(true), "ok": .bool(true), "status": .string("locked"),
                           "lastSync": .string(lastSync), "serverUrl": .string("https://vault.example.com")]),
            "vault": .object(["state": .string("locked")]),
        ]
        let air: [String: JSONValue] = ["air": .object([
            "current": .object(["time": .string("2026-12-07T19:00"), "pm2_5": .number(6), "pm10": .number(6),
                                "us_aqi": .number(47), "european_aqi": .number(46)]),
        ])]
        // The longest grade under each value: "PM10 / µg/m³ · Very unhealthy".
        let badAir: [String: JSONValue] = ["air": .object([
            "current": .object(["time": .string("2026-12-07T19:00"), "pm2_5": .number(20), "pm10": .number(180),
                                "us_aqi": .number(160), "european_aqi": .number(120)]),
        ])]
        let samples: [(name: String, folder: String, sources: [String: JSONValue], errors: [String: JSONValue])] = [
            ("reminders", "reminders", reminders, [:]),
            ("weather", "weather", weather, [:]),
            ("bitwarden", "bitwarden", bitwarden, [:]),
            ("air-quality", "air-quality", air, [:]),
            ("air-quality-very-unhealthy", "air-quality", badAir, [:]),
            // Its app, folder and website rows named as this Mac names them.
            ("quick-shelf", "quick-shelf", [:], [:]),
            ("reminders-timeout", "reminders", [:], ["data": timeout]),
            // Nothing entered yet, or a value the source turned down: a
            // sentence and a way to the widget's settings.
            ("settings-github-actions", "github-actions", [:], [:]),
            ("settings-project-status", "project-status", [:], [:]),
            ("settings-countdown", "countdown", ["clock": .object(["today": .string("2026-12-07T00:00:00Z")])], [:]),
            ("settings-quick-note", "quick-note", [:], [:]),
            ("settings-weather", "weather", [:], ["data": badRequest]),
            ("settings-air-quality", "air-quality", [:], ["air": badRequest]),
            ("settings-exchange", "exchange", ["data": .object([:])], [:]),
            ("settings-stock", "stock", [:], ["data": notFound]),
            ("settings-crypto", "crypto", ["data": .array([])], [:]),
            // Three buttons, and the longest sentence beside two.
            ("settings-project-not-repo", "project-status", [:], ["git": notRepository]),
            ("settings-kubernetes", "kubernetes", [:], ["pods": forbidden]),
        ]
        var ok = true
        for (name, folder, sources, errors) in samples {
            guard let directory = WidgetInstallFlow.bundledWidgetDirectory(named: folder),
                  let manifest = try? Manifest.decode(from: Data(contentsOf: directory.appendingPathComponent("widget.json"))),
                  let workflow = try? WorkflowDefinition.decode(from: Data(contentsOf: directory.appendingPathComponent("workflow.json")))
            else { print("everyday: could not load \(name)"); ok = false; continue }
            let widget = LoadedWidget(manifest: manifest, directory: directory)
            let definition = manifest.localization()?.workflow(workflow) ?? workflow
            let settings = runtime.prefs.displaySettings(for: manifest, widgetID: manifest.id)
            guard let output = try? WorkflowEngine.evaluate(
                definition, sources: sources, settings: settings,
                widget: .object(["locale": .string(language), "region": .string(Locale.current.region?.identifier ?? ""), "size": .string("M")]),
                errors: errors
            ) else { print("everyday: \(name) did not evaluate"); ok = false; continue }
            // A half-width card reads `widget.size` "S".
            let halfOutput = (try? WorkflowEngine.evaluate(
                definition, sources: sources, settings: settings,
                widget: .object(["locale": .string(language), "region": .string(Locale.current.region?.identifier ?? ""), "size": .string("S")]),
                errors: errors
            )) ?? output
            let halfCard = (CGFloat(360) - 3 * RootView.cardGap) / 2
            let fullCard = CGFloat(360) - 2 * RootView.cardGap
            // The error state at every size and width: its buttons are the
            // part that runs out of room. Air Quality too: the grade under
            // each value. (Extra Large has no half-width cards, so only the
            // error state renders that pair.)
            let hasButtons = !errors.isEmpty || name.hasPrefix("settings-")
            let sizes: [AppPreferences.CardTextSize] = !hasButtons && !name.hasPrefix("air-quality")
                ? [.standard, .extraLarge] : AppPreferences.CardTextSize.allCases
            for size in sizes {
                for (width, label) in [(halfCard, "half"), (fullCard, "full")]
                where hasButtons || !(size == .extraLarge && label == "half") {
                    let card = VStack(alignment: .leading, spacing: Spacing.stack) {
                        HStack(spacing: Spacing.xs) {
                            WidgetMark(widget: widget, runtime: runtime)
                            Text(widget.displayName).cardFont(.subheadline, weight: .semibold)
                        }
                        ViewTreeRenderer(node: label == "half" ? halfOutput.viewTree : output.viewTree)
                    }
                    .padding(Spacing.cardInset)
                    .frame(width: width, alignment: .topLeading)
                    .background(Fill.card, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                    .environment(\.cardTextSize, size)
                    .padding(RootView.cardGap)
                    // At its own height, as the popup's scroll view lays a
                    // card out: proposed exactly its fitting height, a
                    // card whose buttons stack (`ViewThatFits`) cut its
                    // headline ("Reminders didn't…") in this render only.
                    .fixedSize(horizontal: false, vertical: true)
                    let height = settledFittingSize(card).height
                    ok = render(card, size: NSSize(width: width + 2 * RootView.cardGap, height: max(height, 120)),
                                name: "everyday-\(name)-\(size.rawValue)-\(label)", to: dir) && ok
                }
            }
            print("everyday: \(name) menu bar \"\(output.statusLabel ?? "")\"; tip \"\(output.statusTooltip ?? "")\"")
        }
        ok = renderRowFixtures(to: dir) && ok
        return ok
    }

    /// Third-party row shapes in a half-width card at every text size: a
    /// long label beside an action and a tappable label–value row (one line
    /// when it fits; else the label wraps only between words, and the value
    /// or action moves under it when even that does not fit), and a plain
    /// label–value row (its value under the label when they do not fit,
    /// never split from its unit); a list row held to one line (Docker's
    /// container … status), which keeps its line at Default; and a tapped
    /// row whose
    /// label fills (`widthFill`), so its badge sits at the trailing edge.
    @MainActor
    private static func renderRowFixtures(to dir: URL) -> Bool {
        let json = #"""
        {"type":"vstack","spacing":8,"children":[
          {"type":"hstack","children":[{"type":"text","text":"Connected to the office network"},{"type":"spacer"},{"type":"button","title":"Reconnect now","action":{"type":"refresh"}}]},
          {"type":"hstack","action":{"type":"refresh"},"children":[{"type":"image","source":{"kind":"sfSymbol","name":"doc"}},{"type":"text","text":"Quarterly report.pdf"},{"type":"spacer"},{"type":"text","text":"2.4 MB"}]},
          {"type":"hstack","children":[{"type":"text","text":"BATTERY_LABEL"},{"type":"spacer"},{"type":"text","text":"BATTERY_VALUE"}]},
          {"type":"hstack","children":[{"type":"text","text":"postgres-primary-replica","role":"body","lineLimit":1},{"type":"spacer"},{"type":"text","text":"Up 3 hours","role":"caption","lineLimit":1}]},
          {"type":"hstack","action":{"type":"refresh"},"children":[{"type":"image","source":{"kind":"sfSymbol","name":"checkmark.seal.fill"}},{"type":"text","text":"All good","widthFill":true},{"type":"badge","text":"OK","tone":"good"}]}
        ]}
        """#
        // A value with units never breaks between a number and its unit:
        // "3 / h 10 / min left" before, and in Korean, written unspaced,
        // "3시간 10 / 분 남음" (macOS breaks between Hangul syllables).
        let korean = WidgetLocalization.appLanguage == "ko"
        let localized = json
            .replacingOccurrences(of: "BATTERY_LABEL", with: korean ? "배터리" : "Battery")
            .replacingOccurrences(of: "BATTERY_VALUE", with: korean ? "82% · 3시간 10분 남음" : "82% · 3 h 10 min left")
        guard let node = try? JSONDecoder().decode(UINode.self, from: Data(localized.utf8)) else {
            print("everyday: the row fixture did not decode")
            return false
        }
        let width = (CGFloat(360) - 3 * RootView.cardGap) / 2
        var ok = true
        for size in AppPreferences.CardTextSize.allCases {
            let card = ViewTreeRenderer(node: node)
                .padding(Spacing.cardInset)
                .frame(width: width, alignment: .topLeading)
                .background(Fill.card, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                .environment(\.cardTextSize, size)
                .padding(RootView.cardGap)
                .fixedSize(horizontal: false, vertical: true)
            let height = settledFittingSize(card).height
            ok = render(card, size: NSSize(width: width + 2 * RootView.cardGap, height: max(height, 80)),
                        name: "everyday-rows-\(size.rawValue)-half", to: dir) && ok
        }
        return ok
    }

    /// A settings page on its own, at the size of the content area beside
    /// the sidebar when the BarShelf window opens (1040 × 720,
    /// `HubWindowController`). Pages are top-aligned, as macOS settings
    /// are, so a short page leaves room below it there too; a 640 × 900
    /// shot made that room look larger than any window shows it.
    static let settingsPageShotSize = NSSize(width: 848, height: 720)

    /// A view's fitting size once its lists have settled on their rows'
    /// shape (`RowShapeGroup` reads its rows a layout pass later).
    @MainActor
    static func settledFittingSize<Content: View>(_ view: Content) -> NSSize {
        let hosting = NSHostingView(rootView: view.wordBreakingTypesetting())
        hosting.frame.size = hosting.fittingSize
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        hosting.layoutSubtreeIfNeeded()
        return hosting.fittingSize
    }

    @MainActor
    private static func render<Content: View>(_ view: Content, size: NSSize, name: String, to dir: URL) -> Bool {
        if filter == "card-text-size" {
            guard name.hasPrefix("popup") || name.hasPrefix("menubar-card-") else { return true }
        } else if filter == "chip-editing" {
            guard name.hasPrefix("settings-menubar-") || name.hasPrefix("inspector-menubar-") else { return true }
        } else if let filter, !name.hasPrefix(filter) {
            return true
        }
        // As a popover hosts it (`PopoverSurface`): Korean set by words.
        let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height)
            .wordBreakingTypesetting()
            .environment(\.capturesStillFrame, true)
            .background(Color(nsColor: .windowBackgroundColor)))
        hosting.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: hosting.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.appearance = appearance
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        // A page that opens a column on appear (the Shelf's inspector) slides
        // it in; on a busy Mac 0.4 s caught it halfway, the sidebar squeezed
        // and the inspector past the trailing edge. Wait for the columns.
        settleSplitColumns(in: hosting)
        if let problem = splitColumnOverflow(in: hosting) {
            FileHandle.standardError.write(Data("\(name): \(problem)\n".utf8))
            return false
        }
        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return false }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return false }
        let url = dir.appendingPathComponent("\(name).png")
        do {
            try png.write(to: url)
            print("wrote \(url.path)")
            return true
        } catch {
            FileHandle.standardError.write(Data("\(name): \(error.localizedDescription)\n".utf8))
            return false
        }
    }

    /// Spins until every split view's columns have kept the same frames for a
    /// few ticks (a column animating in or out has finished), or `timeout`.
    @MainActor
    static func settleSplitColumns(in root: NSView, timeout: TimeInterval = 5) {
        let deadline = Date().addingTimeInterval(timeout)
        var last = splitColumnFrames(in: root)
        var steady = 0
        while steady < 3, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            root.layoutSubtreeIfNeeded()
            let now = splitColumnFrames(in: root)
            steady = now == last ? steady + 1 : 0
            last = now
        }
    }

    /// Why a split view's columns do not fit it — one runs past its trailing
    /// edge, or the outermost split's leading column (a sidebar, as in the
    /// BarShelf window) is a sliver — or nil when they fit.
    @MainActor
    static func splitColumnOverflow(in root: NSView, minimumSidebar: CGFloat = 150) -> String? {
        let splits = splitViews(in: root)
        for split in splits {
            let columns = split.arrangedSubviews.filter { !$0.isHidden }
            let width = split.bounds.width
            if let past = columns.first(where: { $0.frame.maxX > width + 1 }) {
                return "split view column ends at \(Int(past.frame.maxX)) pt, past the \(Int(width)) pt split view"
            }
        }
        if let outer = splits.first, outer.isVertical {
            let columns = outer.arrangedSubviews.filter { !$0.isHidden }
            if columns.count >= 2, let sidebar = columns.first, sidebar.frame.width < minimumSidebar {
                return "sidebar is \(Int(sidebar.frame.width)) pt wide, under \(Int(minimumSidebar)) pt"
            }
        }
        return nil
    }

    @MainActor
    private static func splitColumnFrames(in root: NSView) -> [NSRect] {
        splitViews(in: root).flatMap { $0.arrangedSubviews.map(\.frame) }
    }

    @MainActor
    private static func splitViews(in view: NSView) -> [NSSplitView] {
        ((view as? NSSplitView).map { [$0] } ?? []) + view.subviews.flatMap { splitViews(in: $0) }
    }
}

private struct CardContrastSwatches: View {
    let contrast: ColorSchemeContrast

    var body: some View {
        HStack(spacing: 0) {
            Color.clear
            Rectangle().fill(.secondary)
            Fill.cardSecondaryInk(contrast: contrast)
        }
        .background(Fill.card)
    }
}
