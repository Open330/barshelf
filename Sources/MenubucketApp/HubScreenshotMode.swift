import AppKit
import MenubucketCore
import SwiftUI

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
/// cards show real readings instead of their empty state.
/// `scripts/screenshot-hub.sh` wraps all of this, English and Korean, light
/// and dark.
///
/// It builds a live runtime, which seeds starter widgets and writes state
/// under the home folder, so it refuses to run unless `CFFIXED_USER_HOME`
/// points somewhere disposable.
enum HubScreenshotMode {
    @MainActor
    static func run(outputDir: String, dark: Bool = false, only: String? = nil, live: Bool = false) -> Int32 {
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

        let prefs = AppPrefs(fileURL: URL(fileURLWithPath: home).appendingPathComponent("shot-app-prefs.json"))
        if let raw = ProcessInfo.processInfo.environment["BARSHELF_SHOT_CARD_TEXT_SIZE"] {
            guard let size = AppPreferences.CardTextSize(rawValue: raw) else {
                FileHandle.standardError.write(Data("Use standard, large or extraLarge for BARSHELF_SHOT_CARD_TEXT_SIZE\n".utf8))
                return 2
            }
            prefs.update { $0.cardTextSize = size }
        }
        let runtime = WidgetRuntime(appPrefs: prefs)
        runtime.loadWidgets()
        RunLoop.main.run(until: Date().addingTimeInterval(1))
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
        // A deterministic loaded gallery as well as its real loading state.
        // Bundled registry data exercises the actual cards and Korean search
        // without depending on network timing or writing gallery installs.
        // A development build has no bundle resources; the checkout's index
        // stands in.
        let checkoutRegistry = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("registry/index.json")
        if let registry = [Bundle.main.resourceURL?.appendingPathComponent("registry/index.json"), checkoutRegistry]
            .compactMap({ $0 }).first(where: { FileManager.default.fileExists(atPath: $0.path) }),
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
            ok = render(OnboardingView(runtime: runtime, appPrefs: prefs, startAt: step) { _ in },
                        size: NSSize(width: 560, height: 500), name: "onboarding-\(step.rawValue)", to: dir) && ok
        }
        ok = render(RootView(runtime: runtime, pager: PagerState()),
                    size: NSSize(width: 360, height: 640), name: "popup", to: dir) && ok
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
            if let error = runtime.snapshots[widget.id]?.error {
                print("menubar-card \(widget.id): \(error)")
            }
            // At the height the popover would take: its content's.
            let fitted = NSHostingView(rootView: MenuBarWidgetPopover(widget: widget, runtime: runtime)).fittingSize
            ok = render(MenuBarWidgetPopover(widget: widget, runtime: runtime),
                        size: NSSize(width: MenuBarWidgetPopover.width, height: min(fitted.height, MenuBarWidgetPopover.maximumHeight)),
                        name: "menubar-card-\(widget.id)", to: dir) && ok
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
                        size: NSSize(width: 640, height: 900), name: "settings-menubar-\(layout.rawValue)", to: dir) && ok
            if let widget = shown.first {
                ok = render(WidgetSettingsView(widget: widget, runtime: runtime, page: .menuBar),
                            size: NSSize(width: 640, height: 760), name: "inspector-menubar-\(layout.rawValue)", to: dir) && ok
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
        return ok ? 0 : 1
    }

    @MainActor private static var appearance: NSAppearance?
    @MainActor private static var filter: String?

    @MainActor
    private static func render<Content: View>(_ view: Content, size: NSSize, name: String, to dir: URL) -> Bool {
        if filter == "card-text-size" {
            guard name.hasPrefix("popup") || name.hasPrefix("menubar-card-") else { return true }
        } else if let filter, !name.hasPrefix(filter) {
            return true
        }
        let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height)
            .background(Color(nsColor: .windowBackgroundColor)))
        hosting.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: hosting.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.appearance = appearance
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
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
