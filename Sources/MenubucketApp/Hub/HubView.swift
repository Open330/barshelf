import BarShelfBuilder
import BarShelfDock
import BarShelfAutomation
import MenubucketCore
import SwiftUI

/// Root of the hub window: a two-group sidebar (workspace pages, then settings)
/// driving a detail area. The sidebar selection is stored in `HubModel` so the
/// controller can re-target it while the window stays open.
struct HubView: View {
    @ObservedObject var runtime: WidgetRuntime
    @ObservedObject var appPrefs: AppPrefs
    @ObservedObject var model: HubModel

    /// The gallery keeps its own registry model; created once and reused so a
    /// re-visit to the Gallery section does not re-fetch the index every time.
    @StateObject private var galleryModel = GalleryModel()
    @ObservedObject private var mover = AppMover.shared

    var body: some View {
        // Korean wraps between words here too (`wordBreakingTypesetting`).
        bodyContent.wordBreakingTypesetting()
            .disabled(mover.isMoving)
    }

    @ViewBuilder private var bodyContent: some View {
        NavigationSplitView {
            List(selection: selection) {
                Section {
                    ForEach(HubTab.workspace) { sidebarRow($0) }
                    DisclosureGroup(isExpanded: moreToolsExpanded) {
                        ForEach(HubTab.moreTools) { sidebarRow($0) }
                    } label: {
                        Text("More Tools", comment: "Hub sidebar disclosure for Dock, Create, and Automation")
                    }
                }
                Section("Settings") {
                    ForEach(HubTab.settingsPages) { sidebarRow($0) }
                }
            }
            .listStyle(.sidebar)
            .safeAreaInset(edge: .top, spacing: 0) { sidebarHeader }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 260)
        } detail: {
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .windowBackgroundColor))
                // The toolbar carries the page's name; pages with their own
                // header say what they are for there, so the subtitle (which
                // the toolbar truncates) only stays for the others.
                .navigationTitle(model.tab.title)
                .navigationSubtitle(model.tab.hasPageHeader ? "" : model.tab.subtitle)
                // Confirmations for what is done here (Duplicate, Move,
                // Revoke, Copy), over whichever page is showing.
                .overlay { ToastOverlay(surface: .hub, bottomInset: Spacing.m) }
        }
        .environment(\.toastSurface, .hub)
    }

    private func sidebarRow(_ tab: HubTab) -> some View {
        // Symbols on coloured tiles, as in System Settings: the same mark
        // a widget card carries in the popup.
        Label {
            Text(tab.title)
        } icon: {
            CardIconTile(symbol: tab.symbol, color: tab.tint, size: 20)
        }
            .tag(tab)
            // A press as well as a selection, so accessibility clients that
            // press rather than select (automation, Switch Control) can
            // change pages; the row did not answer AXPress before.
            .accessibilityAction { model.tab = tab }
    }

    private var sidebarHeader: some View {
        HStack(spacing: Spacing.xs) {
            AccentTile(size: 28) {
                Image(nsImage: BarShelfStatusIcon.logoImage(size: NSSize(width: 24, height: 18)))
                    .renderingMode(.template)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text("BarShelf")
                    .font(.headline)
                Text("\(runtime.widgets.count) widgets installed")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, Spacing.s)
        .padding(.vertical, Spacing.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var selection: Binding<HubTab?> {
        Binding(
            get: { model.tab },
            set: { if let value = $0, value != model.tab { model.tab = value } }
        )
    }

    private var moreToolsExpanded: Binding<Bool> {
        Binding(
            get: { appPrefs.preferences.hubMoreToolsExpanded || model.revealsMoreTools },
            set: { expanded in
                model.revealsMoreTools = false
                guard appPrefs.preferences.hubMoreToolsExpanded != expanded else { return }
                appPrefs.update { $0.hubMoreToolsExpanded = expanded }
            }
        )
    }

    private func takeGallerySearch() {
        guard let search = model.gallerySearch else { return }
        galleryModel.searchText = search
        model.gallerySearch = nil
    }

    @ViewBuilder
    private var detail: some View {
        switch model.tab {
        case .shelf:
            ShelfView(runtime: runtime, model: model)
        case .menuBar:
            MenuBarPage(appPrefs: appPrefs, runtime: runtime)
        case .dock:
            DockSettingsPage(store: DockStore.shared, runtime: runtime)
        case .gallery:
            GalleryView(model: galleryModel, runtime: runtime)
                .onAppear {
                    galleryModel.onWindowShown()
                    takeGallerySearch()
                }
                .onChange(of: model.gallerySearch) { takeGallerySearch() }
        case .create:
            HubCreateView(runtime: runtime) { model.tab = .shelf }
                .takingOfferedSize()
        case .automation:
            AutomationSettingsPage()
        case .general:
            GeneralSettingsPage(appPrefs: appPrefs)
        case .shortcuts:
            ShortcutsSettingsPage(appPrefs: appPrefs)
        case .updates:
            UpdatesSettingsPage(appPrefs: appPrefs)
        case .privacy:
            PrivacySettingsPage(runtime: runtime, focusWidgetID: $model.privacyWidgetID)
        case .advanced:
            AdvancedSettingsPage(appPrefs: appPrefs, runtime: runtime)
        }
    }
}

/// Automation's page: its header figures follow the extension's state.
private struct AutomationSettingsPage: View {
    @ObservedObject private var controller = AutomationController.shared

    var body: some View {
        SettingsPage(.automation, stats: AutomationSettingsView.stats(controller: controller)) {
            AutomationSettingsView(controller: controller)
        }
    }
}

/// The widget being made. It outlives the Create page, so looking at another
/// page or closing the window does not throw it away.
@MainActor
final class CreateDraft {
    static let shared = CreateDraft()
    private var model: WidgetBuilderModel?

    /// The unfinished widget, or a fresh start.
    func current(existingGroups: [String]) -> WidgetBuilderModel {
        if let model, model.hasDraft {
            model.existingGroups = existingGroups
            return model
        }
        let fresh = WidgetBuilderModel(existingGroups: existingGroups)
        model = fresh
        return fresh
    }

    func discard() { model = nil }
}

/// Hosts the widget-builder wizard inside the hub. The builder is a plain
/// SwiftUI view, so embedding it directly (rather than a launcher pane) keeps
/// the flow in one window. `onFinished` navigates back to the Widgets section
/// after a widget is created or the wizard is dismissed.
struct HubCreateView: View {
    @StateObject private var model: WidgetBuilderModel
    private let onFinished: () -> Void

    init(runtime: WidgetRuntime, onFinished: @escaping () -> Void) {
        _model = StateObject(
            wrappedValue: CreateDraft.shared.current(existingGroups: runtime.bucketGroups)
        )
        self.onFinished = onFinished
        // `runtime` is captured weakly by the model callbacks below via onAppear
        // so the created widget lands through the runtime's hot reload.
        self.runtime = runtime
    }

    private let runtime: WidgetRuntime

    var body: some View {
        WidgetBuilderView(model: model, appPrefs: runtime.appPrefs)
            .onAppear { [weak runtime] in
                model.onCreated = { [weak runtime] widgetID, promote in
                    guard let runtime,
                          let outcome = runtime.loadCreatedWidget(widgetID, showInMenuBar: promote),
                          let widget = runtime.widgets.first(where: { $0.id == widgetID }) else { return }
                    ToastCenter.shared.show(
                        outcome.message(for: widget.displayName), detail: outcome.detail,
                        tone: outcome == .noRoom ? .failure : .neutral,
                        on: .hub
                    )
                }
                model.onClose = {
                    CreateDraft.shared.discard()
                    onFinished()
                }
            }
    }
}

extension View {
    /// Takes the size it is offered and asks for none, for a page that is not
    /// a form or a scroll view as a whole.
    ///
    /// The split view measures a page at no width. Text that keeps its height
    /// then wraps after every letter, and that height, passed on, is more than
    /// the window has: on macOS 27 it pushed the whole Shelf out of view. The
    /// Shelf's ideal width, every page in one row, likewise pushes the sidebar
    /// and the inspector off the window.
    func takingOfferedSize() -> some View {
        frame(
            minWidth: 0, idealWidth: 0, maxWidth: .infinity,
            minHeight: 0, idealHeight: 0, maxHeight: .infinity, alignment: .top
        )
    }
}
