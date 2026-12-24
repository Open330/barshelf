import BarShelfDock
import AppKit
import MenubucketCore
import os
import SwiftUI
import UniformTypeIdentifiers

/// One thing drawn in the dock: a profile item, or something the dock adds
/// on its own (running apps, the Trash).
enum DockTile: Identifiable, Equatable {
    case item(DockItem)
    case running(RunningApps.App)
    /// Used lately, not in the profile and not open.
    case recent(String)
    case divider(String)
    case trash

    var id: String {
        switch self {
        case .item(let item): return item.id
        case .running(let app): return "running:\(app.path)"
        case .recent(let path): return "recent:\(path)"
        case .divider(let id): return "divider:\(id)"
        case .trash: return "trash"
        }
    }

    /// Icons grow under the pointer; widgets, spacers, and dividers do not.
    var magnifies: Bool {
        switch self {
        case .item(let item):
            switch item.kind {
            case .widget, .spacer, .separator: return false
            default: return true
            }
        case .running, .recent, .trash: return true
        case .divider: return false
        }
    }
}

/// The BarShelf Dock's content (R15).
struct DockView: View {
    @ObservedObject var store: DockStore
    @ObservedObject var runtime: WidgetRuntime
    @ObservedObject var running: RunningApps
    @ObservedObject var limits: DockLayoutLimits
    /// The pointer came onto or left the icons; the panel measures the bar
    /// only at rest, since magnified sizes would make it chase the pointer.
    let onHoverChange: (Bool) -> Void
    let onOpenSettings: () -> Void

    @State private var hoveredID: String?
    @State private var dropTargetID: String?
    /// The folder whose grid is open above the dock.
    @State private var openFolderID: String?
    /// Full Keyboard Access focus; a tile scrolled out of an overflowing dock
    /// comes into view when it gets focus.
    @FocusState private var focusedTileID: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    nonisolated static let dragPrefix = "barshelf-dock-item:"

    private var config: DockConfiguration { store.configuration }
    private var edge: DockConfiguration.Edge { config.edge }
    private var tileSize: CGFloat { CGFloat(config.tileSize) }
    private var isClassic: Bool { config.style == .classic }
    private var spacing: CGFloat { isClassic ? max(2, tileSize * 0.08) : max(6, tileSize * 0.16) }

    // MARK: Tiles

    var tiles: [DockTile] {
        Self.tiles(for: store.configuration, running: running.apps, recent: running.recent)
    }

    /// The profile's items, then running apps not among them, then the Trash.
    static func tiles(
        for config: DockConfiguration,
        running: [RunningApps.App],
        recent: [String] = [],
        exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> [DockTile] {
        let items = config.activeProfile.items
        var tiles = items.map(DockTile.item)
        var shownApps = Set(items.compactMap { item -> String? in
            if case .app(let path) = item.kind { return RunningApps.key(path) }
            return nil
        })
        if config.showRunningApps {
            let pinned = Set(items.compactMap { item -> String? in
                if case .app(let path) = item.kind { return RunningApps.key(path) }
                return nil
            })
            let extra = running.filter { !pinned.contains($0.path) && $0.bundleID != Bundle.main.bundleIdentifier }
            if !extra.isEmpty {
                if !tiles.isEmpty { tiles.append(.divider("running")) }
                tiles += extra.map(DockTile.running)
            }
        }
        shownApps.formUnion(running.map(\.path))
        if config.showRecentApps {
            let recents = recent
                .filter { !shownApps.contains($0) && exists($0) }
                .prefix(DockConfiguration.recentAppLimit)
            if !recents.isEmpty {
                if !tiles.isEmpty { tiles.append(.divider("recent")) }
                tiles += recents.map { DockTile.recent($0) }
            }
        }
        if config.showTrash {
            if !tiles.isEmpty { tiles.append(.divider("trash")) }
            tiles.append(.trash)
        }
        return tiles
    }

    // MARK: Keyboard

    /// Dividers and spaces are skipped by Tab; everything else opens.
    static func takesFocus(_ tile: DockTile) -> Bool {
        switch tile {
        case .divider: return false
        case .item(let item):
            switch item.kind {
            case .spacer, .separator: return false
            default: return true
            }
        case .running, .recent, .trash: return true
        }
    }

    static func focusOrder(_ tiles: [DockTile]) -> [String] {
        tiles.filter(takesFocus).map(\.id)
    }

    /// Tab order wraps at both ends; from no focus it starts at an end.
    static func nextFocus(after current: String?, in order: [String], backward: Bool) -> String? {
        guard !order.isEmpty else { return nil }
        guard let current, let index = order.firstIndex(of: current) else {
            return backward ? order.last : order.first
        }
        let next = (index + (backward ? -1 : 1) + order.count) % order.count
        return order[next]
    }

    /// Return or Space on a focused tile: what a click does.
    private func activate(_ tile: DockTile) {
        switch tile {
        case .item(let item):
            if case .folder(let path, _, _) = item.kind {
                if config.folderView == .grid {
                    openFolderID = openFolderID == item.id ? nil : item.id
                } else {
                    Self.showFolderMenu(path: path)
                }
            } else {
                DockActions.open(item)
            }
        case .running(let app): DockActions.openApp(path: app.path)
        case .recent(let path): DockActions.openApp(path: path)
        case .trash: DockActions.openTrash()
        case .divider: break
        }
    }

    private func scale(at index: Int, in tiles: [DockTile]) -> CGFloat {
        // Not in a dock that scrolls: icons growing from its start push the
        // rest along under the pointer, and the grown part past the scroll
        // view could be seen but not clicked.
        guard isClassic, config.magnification, limits.scrollingAxis == nil, let hoveredID,
              let hovered = tiles.firstIndex(where: { $0.id == hoveredID }),
              tiles[hovered].magnifies, tiles[index].magnifies
        else { return 1 }
        let distance = CGFloat(abs(index - hovered))
        return 1 + Self.magnification(for: config) * max(0, 1 - distance / 2.5)
    }

    /// How much the hovered icon grows, as a fraction of its size; 0 when
    /// this dock does not magnify.
    static func magnification(for config: DockConfiguration) -> CGFloat {
        guard config.style == .classic, config.magnification else { return 0 }
        return CGFloat(config.magnificationAmount)
    }

    // MARK: Body

    var body: some View {
        // Korean wraps between words here too (`wordBreakingTypesetting`).
        bodyContent.wordBreakingTypesetting()
    }

    @ViewBuilder private var bodyContent: some View {
        let tiles = self.tiles
        let layout = edge.isVertical
            ? AnyLayout(VStackLayout(alignment: edge == .left ? .leading : .trailing, spacing: spacing))
            : AnyLayout(HStackLayout(alignment: .bottom, spacing: spacing))
        DockOverflowStack(
            layout: layout,
            axis: edge.isVertical ? .vertical : .horizontal,
            maxLength: limits.maxBarLength.map { max(tileSize, $0 - barPadding * 2) },
            isResting: hoveredID == nil,
            focusedID: focusedTileID,
            onScrollingChange: { scrolls in
                limits.scrollingAxis = scrolls ? (edge.isVertical ? .vertical : .horizontal) : nil
            }
        ) {
            ForEach(Array(tiles.enumerated()), id: \.element.id) { index, tile in
                tileView(tile, scale: scale(at: index, in: tiles))
                    .modifier(KeyboardTile(
                        isEnabled: limits.keyboardActive && Self.takesFocus(tile),
                        id: tile.id, focus: $focusedTileID, activate: { activate(tile) }
                    ))
            }
            if tiles.isEmpty { emptyHint }
        }
        .onKeyPress(keys: [.tab, KeyEquivalent("\u{19}")]) { press in
            guard limits.keyboardActive else { return .ignored }
            let backward = press.modifiers.contains(.shift) || press.key == KeyEquivalent("\u{19}")
            focusedTileID = Self.nextFocus(after: focusedTileID, in: Self.focusOrder(tiles), backward: backward)
            return .handled
        }
        .onKeyPress(.escape) {
            guard limits.keyboardActive else { return .ignored }
            focusedTileID = nil
            limits.onLeaveKeyboardFocus?()
            return .handled
        }
        .onChange(of: limits.focusRequest) { _, _ in
            // Next turn: the tiles turn focusable in this update.
            Task { @MainActor in focusedTileID = Self.focusOrder(self.tiles).first }
        }
        .onChange(of: limits.closeFoldersRequest) { _, _ in openFolderID = nil }
        .onChange(of: limits.keyboardActive) { _, active in
            if !active { focusedTileID = nil }
        }
        .padding(barPadding)
        .background { barBackground }
        .contentShape(Rectangle())
        .onAppear { DockMenuRouter.shared.bar = { barMenu } }
        .onDrop(of: DockDrop.acceptedTypes, isTargeted: nil) { providers in
            DockDrop.receive(providers, store: store, before: nil)
        }
        .overlay(alignment: edge == .bottom ? .top : .center) { profileBanner }
        .overlay(alignment: edge == .bottom ? .top : .center) { toastBanner }
        .environment(\.toastSurface, .dock)
        .fixedSize()
        .onChange(of: hoveredID == nil) { _, resting in onHoverChange(!resting) }
        .animation(Motion.respecting(reduceMotion, Motion.quick), value: hoveredID)
        .animation(Motion.respecting(reduceMotion, Motion.arrange), value: tiles.map(\.id))
        .onChange(of: tiles.map(\.id)) { _, ids in
            DockMenuRouter.shared.keep(only: Set(ids))
            if let hoveredID, !ids.contains(hoveredID) { self.hoveredID = nil }
        }
        // The panel is larger than the bar (room for magnified icons and
        // labels); the bar sits on the screen edge inside it.
        .padding(edgeInsets)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: edgeAlignment)
    }

    private var edgeAlignment: Alignment {
        switch edge {
        case .bottom: return .bottom
        case .left: return .leading
        case .right: return .trailing
        }
    }

    private var edgeInsets: EdgeInsets {
        let gap = DockPanelController.edgeGap
        switch edge {
        case .bottom: return EdgeInsets(top: 0, leading: 0, bottom: gap, trailing: 0)
        case .left: return EdgeInsets(top: 0, leading: gap, bottom: 0, trailing: 0)
        case .right: return EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: gap)
        }
    }

    /// Measured off the Apple Dock (macOS 26–27): about a fifth of an icon
    /// around the icons, and corners a fifth of the bar's thickness.
    private var barPadding: CGFloat { isClassic ? max(4, tileSize * 0.19) : max(8, tileSize * 0.18) }
    private var barCornerRadius: CGFloat { isClassic ? (tileSize + barPadding * 2) * 0.2 : 18 }

    @ViewBuilder
    private var barBackground: some View {
        let shape = RoundedRectangle(cornerRadius: barCornerRadius, style: .continuous)
        if #available(macOS 26.0, *), isClassic {
            // AppKit's clear glass, the see-through Liquid Glass the Apple
            // Dock shows. Regular glass and the window materials came out as
            // a flat light-grey slab in this never-active panel.
            DockGlass(cornerRadius: barCornerRadius)
        } else {
            shape
                .fill(isClassic ? AnyShapeStyle(.ultraThinMaterial) : AnyShapeStyle(.regularMaterial))
                .overlay(shape.strokeBorder(Fill.hairline, lineWidth: 0.5))
                .shadow(color: .black.opacity(0.18), radius: 10, y: 2)
        }
    }

    private var emptyHint: some View {
        Text("Drop apps, folders, or files here")
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(height: tileSize)
            .padding(.horizontal, Spacing.s)
    }

    @ViewBuilder
    private var profileBanner: some View {
        if let profile = store.announcedProfile {
            Label(profile.displayName, systemImage: profile.symbol)
                .font(.headline)
                .padding(.horizontal, Spacing.s + Spacing.hair)
                .padding(.vertical, Spacing.stack)
                .background(.regularMaterial, in: Capsule())
                .offset(y: edge == .bottom ? -44 : 0)
                .transition(.opacity.combined(with: .scale(scale: 0.9)))
                .allowsHitTesting(false)
                .accessibilityLabel(Text("Dock profile: \(profile.displayName)"))
        }
    }

    /// Toasts raised in the Dock ("Copied", "Removed … · Undo"): just above
    /// a bottom dock, in the room the panel keeps for magnified icons, and
    /// over a side one. As wide as the bar, so the panel never clips it.
    @ViewBuilder
    private var toastBanner: some View {
        let toast = ToastOverlay(surface: .dock, bottomInset: 0, alignment: .center)
            .fixedSize(horizontal: false, vertical: true)
        if edge == .bottom {
            toast.alignmentGuide(.top) { $0[.bottom] + Spacing.xs }
        } else {
            toast
        }
    }

    // MARK: Tile views

    @ViewBuilder
    private func tileView(_ tile: DockTile, scale: CGFloat) -> some View {
        switch tile {
        case .item(let item):
            itemView(item, scale: scale)
        case .running(let app):
            iconTile(
                id: tile.id,
                title: DockActions.fileDisplayName(at: app.path),
                image: DockActions.fileIcon(at: app.path),
                isRunning: true, scale: scale,
                action: { DockActions.openApp(path: app.path) },
                dropFiles: { urls in DockActions.open(urls, withAppAt: app.path) },
                menu: { runningAppMenu(app) }
            )
        case .recent(let path):
            iconTile(
                id: tile.id,
                title: DockActions.fileDisplayName(at: path),
                image: DockActions.fileIcon(at: path),
                isRunning: false, scale: scale,
                isLaunching: running.isLaunching(path: path),
                action: { DockActions.openApp(path: path) },
                dropFiles: { urls in DockActions.open(urls, withAppAt: path) },
                menu: { recentAppMenu(path) }
            )
        case .divider:
            divider
        case .trash:
            iconTile(
                id: tile.id, title: String(localized: "Trash"),
                image: NSImage(named: NSImage.trashEmptyName), isRunning: false, scale: scale,
                action: DockActions.openTrash,
                dropFiles: DockActions.moveToTrash,
                menu: { trashMenu }
            )
        }
    }

    @ViewBuilder
    private func itemView(_ item: DockItem, scale: CGFloat) -> some View {
        Group {
            switch item.kind {
            case .widget(let id):
                widgetTile(item: item, widgetID: id)
            case .spacer:
                Color.clear
                    .frame(
                        width: edge.isVertical ? tileSize : tileSize * 0.5,
                        height: edge.isVertical ? tileSize * 0.5 : tileSize
                    )
                    .contentShape(Rectangle())
            case .separator:
                divider
            case .app(let path):
                iconTile(
                    id: item.id, title: DockActions.displayName(for: item),
                    image: DockActions.icon(for: item),
                    isRunning: running.isRunning(path: path), scale: scale,
                    isLaunching: running.isLaunching(path: path),
                    action: { DockActions.open(item) },
                    dropFiles: { urls in DockActions.open(urls, withAppAt: path) },
                    menu: { itemMenu(item) }
                )
            case .folder(let path, let color, let label):
                iconTile(
                    id: item.id, title: DockActions.displayName(for: item),
                    image: color == nil ? DockActions.icon(for: item) : nil,
                    isRunning: false, scale: scale,
                    action: {
                        if config.folderView == .grid {
                            openFolderID = openFolderID == item.id ? nil : item.id
                        } else {
                            Self.showFolderMenu(path: path)
                        }
                    },
                    dropFiles: nil,
                    custom: color.map { color in
                        AnyView(FolderBadge(color: color, label: label ?? DockActions.displayName(for: item)))
                    },
                    customKey: color.map { "\($0)|\(label ?? "")" },
                    menu: { itemMenu(item) }
                )
                .popover(
                    isPresented: Binding(
                        get: { openFolderID == item.id },
                        set: { if !$0, openFolderID == item.id { openFolderID = nil } }
                    ),
                    arrowEdge: edge == .bottom ? .top : edge == .left ? .trailing : .leading
                ) {
                    DockFolderStack(root: URL(fileURLWithPath: path, isDirectory: true)) {
                        openFolderID = nil
                    }
                    .onAppear { limits.folderPopoverAppeared() }
                    .onDisappear { limits.folderPopoverDisappeared() }
                }
            case .link(let url, _):
                iconTile(
                    id: item.id, title: DockActions.displayName(for: item),
                    image: nil, isRunning: false, scale: scale,
                    action: { DockActions.open(item) }, dropFiles: nil,
                    custom: AnyView(LinkBadge(url: url)),
                    customKey: url,
                    menu: { itemMenu(item) }
                )
            case .file, .shortcut:
                iconTile(
                    id: item.id, title: DockActions.displayName(for: item),
                    image: DockActions.icon(for: item), isRunning: false, scale: scale,
                    action: { DockActions.open(item) }, dropFiles: nil,
                    menu: { itemMenu(item) }
                )
            }
        }
        .modifier(OuterItemMenu(item: item, menu: { itemMenu(item) }))
        .onDrag {
            NSItemProvider(object: "\(Self.dragPrefix)\(item.id)" as NSString)
        }
        .onDrop(of: DockDrop.acceptedTypes, isTargeted: Binding(
            get: { dropTargetID == item.id },
            set: { dropTargetID = $0 ? item.id : (dropTargetID == item.id ? nil : dropTargetID) }
        )) { providers in
            DockDrop.receive(providers, store: store, before: item.id)
        }
        .overlay(alignment: edge.isVertical ? .top : .leading) {
            if dropTargetID == item.id {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Color.accentColor)
                    .frame(
                        width: edge.isVertical ? nil : 3,
                        height: edge.isVertical ? 3 : nil
                    )
                    .offset(x: edge.isVertical ? 0 : -spacing / 2 - 1.5, y: edge.isVertical ? -spacing / 2 - 1.5 : 0)
                    .allowsHitTesting(false)
            }
        }
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.22))
            .frame(
                width: edge.isVertical ? tileSize * 0.8 : 1,
                height: edge.isVertical ? 1 : tileSize * 0.8
            )
            .padding(edge.isVertical ? .vertical : .horizontal, 2)
            .frame(maxHeight: edge.isVertical ? nil : tileSize, alignment: .center)
    }

    /// An app, folder, file, link, Shortcut, or the Trash.
    private func iconTile(
        id: String,
        title: String,
        image: NSImage?,
        isRunning: Bool,
        scale: CGFloat,
        isLaunching: Bool = false,
        action: @escaping () -> Void,
        dropFiles: (([URL]) -> Void)?,
        custom: AnyView? = nil,
        customKey: String? = nil,
        menu: @escaping () -> [DockMenuEntry]
    ) -> some View {
        // A tile whose inputs are as they were is not built again: moving
        // the pointer along the dock re-ran every tile, its menu and its
        // icon lookup, for each icon it crossed. The key is everything the
        // tile's look and its actions and menu are made from.
        let key = DockTileKey(
            id: id, title: title, image: image.map(ObjectIdentifier.init), custom: customKey,
            isRunning: isRunning, isLaunching: isLaunching, scale: scale,
            showsLabel: hoveredID == id || focusedTileID == id, reduceMotion: reduceMotion,
            configuration: config, running: running.apps.map { "\($0.path)#\($0.processID)" }
        )
        return EquatableTile(key: key) {
            iconTileBody(
                id: id, title: title, image: image, isRunning: isRunning, scale: scale,
                isLaunching: isLaunching, action: action, dropFiles: dropFiles, custom: custom, menu: menu
            )
        }
        .equatable()
    }

    private func iconTileBody(
        id: String,
        title: String,
        image: NSImage?,
        isRunning: Bool,
        scale: CGFloat,
        isLaunching: Bool,
        action: @escaping () -> Void,
        dropFiles: (([URL]) -> Void)?,
        custom: AnyView?,
        menu: @escaping () -> [DockMenuEntry]
    ) -> some View {
        let grown = tileSize * scale
        let anchor: UnitPoint = switch edge {
        case .bottom: .bottom
        case .left: .leading
        case .right: .trailing
        }
        return Button(action: action) {
            VStack(spacing: 3) {
                Group {
                    if let custom {
                        custom
                    } else if let image {
                        Image(nsImage: image).resizable().interpolation(.high)
                    } else {
                        Image(systemName: "questionmark.app.dashed").resizable().foregroundStyle(.secondary)
                    }
                }
                .frame(width: tileSize, height: tileSize)
                .scaleEffect(scale, anchor: anchor)
                .modifier(LaunchBounce(isActive: isLaunching && !reduceMotion, edge: edge, height: tileSize * 0.45))
                .frame(
                    width: edge.isVertical ? tileSize : grown,
                    height: edge.isVertical ? grown : tileSize,
                    alignment: Alignment(horizontal: edge == .left ? .leading : edge == .right ? .trailing : .center,
                                         vertical: edge == .bottom ? .bottom : .center)
                )
                if !isClassic {
                    Text(title)
                        .font(.system(size: max(9, tileSize * 0.2)))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(width: tileSize * 1.3)
                        .foregroundStyle(.secondary)
                }
            }
            .overlay(alignment: runningDotAlignment) {
                if isRunning, config.showIndicators {
                    Circle()
                        .fill(Color.primary.opacity(0.7))
                        .frame(width: isClassic ? 3 : 4, height: isClassic ? 3 : 4)
                        .offset(runningDotOffset)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(DockPressStyle())
        // On the button itself: it is the accessibility element.
        .dockMenu(id: id, menu)
        .overlay(alignment: labelAlignment) {
            // Focus shows the name too, as hovering does.
            if isClassic, hoveredID == id || focusedTileID == id {
                HoverLabel(title: title)
                    .fixedSize()
                    .offset(labelOffset(grown: grown))
                    .allowsHitTesting(false)
            }
        }
        .onHover { inside in
            if inside { hoveredID = id } else if hoveredID == id { hoveredID = nil }
        }
        .modifier(FileDropModifier(store: store, addsFolders: id != DockTile.trash.id, dropFiles: dropFiles))
        .accessibilityLabel(Text(title))
        .accessibilityValue(isRunning ? Text("Running") : Text(""))
    }

    private var runningDotAlignment: Alignment {
        switch edge {
        case .bottom: return .bottom
        case .left: return .leading
        case .right: return .trailing
        }
    }

    private var runningDotOffset: CGSize {
        // In the middle of the bar's padding, as on the Apple Dock.
        let gap = isClassic ? barPadding * 0.55 + 1.5 : 2
        switch edge {
        case .bottom: return CGSize(width: 0, height: isClassic ? gap : gap + 2)
        case .left: return CGSize(width: -gap, height: 0)
        case .right: return CGSize(width: gap, height: 0)
        }
    }

    private var labelAlignment: Alignment {
        switch edge {
        case .bottom: return .top
        case .left: return .trailing
        case .right: return .leading
        }
    }

    private func labelOffset(grown: CGFloat) -> CGSize {
        let lift = grown - tileSize + 30
        switch edge {
        case .bottom: return CGSize(width: 0, height: -lift)
        case .left: return CGSize(width: lift + 40, height: 0)
        case .right: return CGSize(width: -lift - 40, height: 0)
        }
    }

    // MARK: Widgets

    private func widgetFrame(for widgetID: String) -> CGSize {
        let thickness = CGFloat(config.widgetSize)
        let size = runtime.effectiveSize(for: widgetID)
        if edge.isVertical {
            let factor: CGFloat = switch size {
            case "XS": 0.6
            case "S": 0.8
            case "L": 1.5
            default: 1.0
            }
            return CGSize(width: thickness * 2, height: thickness * factor)
        }
        let factor: CGFloat = switch size {
        case "XS", "S": 1.6
        case "L": 3.0
        default: 2.4
        }
        return CGSize(width: thickness * factor, height: thickness)
    }

    @ViewBuilder
    private func widgetTile(item: DockItem, widgetID: String) -> some View {
        let frame = widgetFrame(for: widgetID)
        let shape = RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
        if isClassic, let widget = runtime.widgets.first(where: { $0.id == widgetID }) {
            // Classic keeps the Apple Dock's height: a glance, not a card.
            // A button, so keyboard and VoiceOver users can reach and open it.
            Button { DockActions.open(item) } label: {
                DockWidgetGlance(widget: widget, runtime: runtime, height: tileSize)
                    .frame(width: tileSize * DockWidgetGlance.widthFactor(size: runtime.effectiveSize(for: widgetID)))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // No label here: it would replace what the glance says.
            .help(widget.displayName)
        } else if let widget = runtime.widgets.first(where: { $0.id == widgetID }) {
            WidgetCardView(widget: widget, runtime: runtime, compactHeight: frame.height, placement: .single)
                .frame(width: frame.width, height: frame.height)
                .clipShape(shape)
                .overlay(shape.strokeBorder(Fill.hairline, lineWidth: 0.5))
        } else {
            VStack(spacing: Spacing.xxs) {
                Image(systemName: "questionmark.square.dashed").font(.title2)
                Text("Widget not installed").font(.caption)
            }
            .foregroundStyle(.secondary)
            .frame(width: frame.width, height: frame.height)
            .background(Fill.card, in: shape)
        }
    }

    // MARK: Menus

    private func itemMenu(_ item: DockItem) -> [DockMenuEntry] {
        var entries: [DockMenuEntry] = []
        switch item.kind {
        case .app(let path):
            entries.append(.action(String(localized: "Open")) { DockActions.open(item) })
            if let app = running.runningApplication(path: path) {
                entries.append(.action(String(localized: "Hide")) { app.hide() })
                entries.append(.action(String(localized: "Quit")) { app.terminate() })
            }
            entries.append(.action(String(localized: "Show in Finder")) { DockActions.revealInFinder(path: path) })
        case .folder(let path, let color, let label):
            entries.append(.action(String(localized: "Open")) { DockActions.open(item) })
            entries.append(.action(String(localized: "Show in Finder")) { DockActions.revealInFinder(path: path) })
            let recolor: (DockItem.FolderColor?) -> Void = { option in
                store.replaceItem(DockItem(id: item.id, kind: .folder(path: path, color: option, label: label)))
            }
            entries.append(.submenu(
                String(localized: "Color"),
                [.action(String(localized: "None"), checked: color == nil) { recolor(nil) }]
                    + DockItem.FolderColor.allCases.map { option in
                        .action(FolderBadge.name(option), checked: option == color) { recolor(option) }
                    }
            ))
        case .file(let path):
            entries.append(.action(String(localized: "Open")) { DockActions.open(item) })
            entries.append(.action(String(localized: "Show in Finder")) { DockActions.revealInFinder(path: path) })
        case .link(let url, _):
            entries.append(.action(String(localized: "Open")) { DockActions.open(item) })
            entries.append(.action(String(localized: "Copy Link")) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(url, forType: .string)
                ToastCenter.shared.show(String(localized: "Copied"), on: .dock)
            })
        case .shortcut:
            entries.append(.action(String(localized: "Run Shortcut")) { DockActions.open(item) })
            entries.append(.action(String(localized: "Open Shortcuts")) {
                if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.shortcuts") {
                    DockActions.openApp(path: url.path)
                }
            })
        case .widget(let id):
            entries.append(.action(String(localized: "Show in BarShelf")) { DockActions.open(item) })
            entries.append(.action(String(localized: "Refresh")) { runtime.requestRefresh(widgetID: id, feedbackOn: .dock) })
        case .spacer, .separator:
            break
        }
        entries.append(.divider)
        entries.append(.action(String(localized: "Remove from Dock"), destructive: true) {
            store.removeItemOfferingUndo(item, surface: .dock)
        })
        entries.append(.divider)
        return DockMenuEntry.tidy(entries + barMenu)
    }

    private func runningAppMenu(_ app: RunningApps.App) -> [DockMenuEntry] {
        var entries: [DockMenuEntry] = [
            .action(String(localized: "Keep in Dock")) { store.addItems([DockItem(kind: .app(path: app.path))]) },
        ]
        if let running = NSRunningApplication(processIdentifier: app.processID) {
            entries.append(.action(String(localized: "Hide")) { running.hide() })
            entries.append(.action(String(localized: "Quit")) { running.terminate() })
        }
        entries.append(.action(String(localized: "Show in Finder")) { DockActions.revealInFinder(path: app.path) })
        return DockMenuEntry.tidy(entries + [.divider] + barMenu)
    }

    private func recentAppMenu(_ path: String) -> [DockMenuEntry] {
        DockMenuEntry.tidy([
            .action(String(localized: "Open")) { DockActions.openApp(path: path) },
            .action(String(localized: "Keep in Dock")) { store.addItems([DockItem(kind: .app(path: path))]) },
            .action(String(localized: "Show in Finder")) { DockActions.revealInFinder(path: path) },
            .divider,
        ] + barMenu)
    }

    private var trashMenu: [DockMenuEntry] {
        DockMenuEntry.tidy([.action(String(localized: "Open")) { DockActions.openTrash() }, .divider] + barMenu)
    }

    /// Profiles (when there is more than one) and the dock's settings.
    private var barMenu: [DockMenuEntry] {
        var entries: [DockMenuEntry] = []
        if config.profiles.count > 1 {
            entries.append(.submenu(
                String(localized: "Profile"),
                config.profiles.map { profile in
                    .action(profile.displayName, symbol: profile.symbol, checked: profile.id == config.activeProfileID) {
                        store.activate(profileID: profile.id)
                    }
                }
            ))
        }
        entries.append(.action(String(localized: "Dock Settings…")) { onOpenSettings() })
        return entries
    }

    static func showFolderMenu(path: String) {
        DockActions.folderMenu(path: path).popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }
}

// MARK: - Overflow

/// What the panel tells the dock about room on its display, and what the
/// dock tells the panel back.
final class DockLayoutLimits: ObservableObject {
    /// The longest the bar (padding included) may be along its edge.
    @Published var maxBarLength: CGFloat?
    /// The axis the tiles scroll along, when they do not fit.
    @Published var scrollingAxis: Axis?
    /// Focus Dock is on: tiles take keyboard focus. Off, they never do, so a
    /// click on the dock leaves the keyboard with the app that had it.
    @Published var keyboardActive = false
    /// Bumped by Focus Dock; the dock focuses its first tile.
    @Published var focusRequest = 0
    /// Esc in the dock.
    var onLeaveKeyboardFocus: (() -> Void)?
    /// Folder grids on screen. They reach far past the bar, and hiding the
    /// dock closes them, so an auto-hidden dock stays out while one is open.
    /// A count: a folder's grid can open before the previous one is gone.
    private(set) var openFolderPopovers = 0
    /// Bumped by a click in another app; the dock closes its folder grid.
    @Published var closeFoldersRequest = 0
    /// The first folder grid opened.
    var onFolderPopoversOpened: (() -> Void)?
    /// The last folder grid closed; auto-hide picks up from the pointer.
    var onFolderPopoversClosed: (() -> Void)?

    func folderPopoverAppeared() {
        openFolderPopovers += 1
        if openFolderPopovers == 1 { onFolderPopoversOpened?() }
    }

    func folderPopoverDisappeared() {
        guard openFolderPopovers > 0 else { return }
        openFolderPopovers -= 1
        if openFolderPopovers == 0 { onFolderPopoversClosed?() }
    }
}

/// The dock's tiles in a row or column at their chosen size. Longer than
/// `maxLength`, they scroll along it instead of running off the display;
/// magnified icons and labels still draw past the scroll view's bounds.
struct DockOverflowStack<Content: View>: View {
    let layout: AnyLayout
    let axis: Axis
    let maxLength: CGFloat?
    /// Lengths are read only at rest: magnified icons are longer, and would
    /// flip a dock near the limit in and out of scrolling under the pointer.
    let isResting: Bool
    let focusedID: String?
    let onScrollingChange: (Bool) -> Void
    @ViewBuilder let content: () -> Content

    @State private var restingSize: CGSize = .zero
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func scrolls(contentLength: CGFloat, maxLength: CGFloat?) -> Bool {
        guard let maxLength else { return false }
        return contentLength > maxLength + 0.5
    }

    private var scrolls: Bool {
        Self.scrolls(contentLength: axis == .horizontal ? restingSize.width : restingSize.height, maxLength: maxLength)
    }

    var body: some View {
        let stack = layout { content() }
            .fixedSize()
            .onGeometryChange(for: CGSize.self, of: { $0.size }) { size in
                if isResting || restingSize == .zero { restingSize = size }
            }
        Group {
            if scrolls, let maxLength {
                ScrollViewReader { proxy in
                    ScrollView(axis == .horizontal ? .horizontal : .vertical, showsIndicators: false) {
                        stack
                    }
                    .scrollClipDisabled()
                    .frame(
                        width: axis == .horizontal ? maxLength : restingSize.width,
                        height: axis == .vertical ? maxLength : restingSize.height
                    )
                    .onChange(of: focusedID) { _, id in
                        guard let id else { return }
                        withAnimation(Motion.respecting(reduceMotion, Motion.quick)) { proxy.scrollTo(id) }
                    }
                }
            } else {
                stack
            }
        }
        .onChange(of: scrolls, initial: true) { _, scrolls in onScrollingChange(scrolls) }
    }
}

// MARK: - Pieces

private struct DockPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .brightness(configuration.isPressed ? -0.25 : 0)
    }
}

private struct HoverLabel: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.body)
            .padding(.horizontal, Spacing.s)
            .padding(.vertical, Spacing.xxs)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Fill.hairline, lineWidth: 0.5))
    }
}

/// A folder drawn as a coloured tile with a letter or two.
struct FolderBadge: View {
    let color: DockItem.FolderColor
    let label: String

    static func color(_ color: DockItem.FolderColor) -> Color {
        switch color {
        case .blue: return .blue
        case .purple: return .purple
        case .pink: return .pink
        case .red: return .red
        case .orange: return .orange
        case .yellow: return .yellow
        case .green: return .green
        case .gray: return .gray
        }
    }

    static func name(_ color: DockItem.FolderColor) -> String {
        switch color {
        case .blue: return String(localized: "Blue")
        case .purple: return String(localized: "Purple")
        case .pink: return String(localized: "Pink")
        case .red: return String(localized: "Red")
        case .orange: return String(localized: "Orange")
        case .yellow: return String(localized: "Yellow")
        case .green: return String(localized: "Green")
        case .gray: return String(localized: "Gray")
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let base = Self.color(color)
            RoundedRectangle(cornerRadius: side * 0.24, style: .continuous)
                .fill(LinearGradient(colors: [base.opacity(0.85), base], startPoint: .top, endPoint: .bottom))
                .overlay(alignment: .center) {
                    Text(String(label.prefix(2)).uppercased())
                        .font(.system(size: side * 0.42, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .minimumScaleFactor(0.5)
                        .padding(side * 0.08)
                }
                .overlay(alignment: .topLeading) {
                    Image(systemName: "folder.fill")
                        .font(.system(size: side * 0.2))
                        .foregroundStyle(.white.opacity(0.75))
                        .padding(side * 0.1)
                }
                .padding(side * 0.06)
        }
    }
}

/// A web link drawn as a globe tile with the site's first letter.
private struct LinkBadge: View {
    let url: String

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let host = URL(string: url)?.host?.replacingOccurrences(of: "www.", with: "") ?? url
            RoundedRectangle(cornerRadius: side * 0.24, style: .continuous)
                .fill(LinearGradient(colors: [.teal, .blue], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay {
                    Text(String(host.prefix(1)).uppercased())
                        .font(.system(size: side * 0.46, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                }
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "globe")
                        .font(.system(size: side * 0.2, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(side * 0.1)
                }
                .padding(side * 0.06)
        }
    }
}

// MARK: - Drag and drop

/// Files dropped on an app open in it, or on the Trash go to it. Only tiles
/// that take files get the handler, so the rest pass drops to the dock.
private struct FileDropModifier: ViewModifier {
    let store: DockStore
    /// Apps and folders dropped on an app are being added, not opened; on
    /// the Trash they are thrown away like anything else.
    let addsFolders: Bool
    let dropFiles: (([URL]) -> Void)?

    func body(content: Content) -> some View {
        if let dropFiles {
            content.onDrop(of: [.fileURL], isTargeted: nil) { providers in
                DockDrop.loadFileURLs(providers) { urls in
                    if addsFolders, urls.allSatisfy(\.hasDirectoryPath) {
                        store.addItems(urls.map { DockItem.forFile(at: $0, isDirectory: true) })
                    } else {
                        dropFiles(urls)
                    }
                }
            }
        } else {
            content
        }
    }
}

enum DockDrop {
    static let acceptedTypes: [UTType] = [.fileURL, .url, .text]

    /// Files become items, web links become link items, and a dragged dock
    /// item moves. `before` is the item the drop landed on, if any.
    static func receive(_ providers: [NSItemProvider], store: DockStore, before: String?) -> Bool {
        if providers.contains(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) {
            return loadFileURLs(providers) { urls in
                let items = urls.map { url -> DockItem in
                    var isDirectory: ObjCBool = false
                    FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
                    return DockItem.forFile(at: url, isDirectory: isDirectory.boolValue)
                }
                store.addItems(items, before: before)
            }
        }
        if let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.url.identifier) }) {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url, let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) else { return }
                DispatchQueue.main.async {
                    store.addItems([DockItem(kind: .link(url: url.absoluteString, title: url.host))], before: before)
                }
            }
            return true
        }
        if let provider = providers.first(where: { $0.canLoadObject(ofClass: NSString.self) }) {
            _ = provider.loadObject(ofClass: NSString.self) { value, _ in
                guard let text = value as? String, text.hasPrefix(DockView.dragPrefix) else { return }
                let id = String(text.dropFirst(DockView.dragPrefix.count))
                DispatchQueue.main.async { store.moveItem(id, before: before) }
            }
            return true
        }
        return false
    }

    /// Loads every file URL among the providers, then calls back on main.
    @discardableResult
    static func loadFileURLs(_ providers: [NSItemProvider], completion: @escaping @MainActor @Sendable ([URL]) -> Void) -> Bool {
        let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !fileProviders.isEmpty else { return false }
        let group = DispatchGroup()
        // The providers answer on their own queues.
        let urls = OSAllocatedUnfairLock(initialState: [(Int, URL)]())
        for (index, provider) in fileProviders.enumerated() {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { value, _ in
                defer { group.leave() }
                let url: URL? = if let data = value as? Data {
                    URL(dataRepresentation: data, relativeTo: nil)
                } else {
                    value as? URL
                }
                guard let url else { return }
                urls.withLock { $0.append((index, url)) }
            }
        }
        group.notify(queue: .main) {
            let loaded = urls.withLock { $0 }.sorted { $0.0 < $1.0 }.map(\.1)
            // `assumeIsolated` holds because the group notifies on the main
            // queue.
            MainActor.assumeIsolated { completion(loaded) }
        }
        return true
    }
}

/// The system's Liquid Glass as an AppKit view, for the Classic bar.
@available(macOS 26.0, *)
private struct DockGlass: NSViewRepresentable {
    let cornerRadius: CGFloat

    func makeNSView(context: Context) -> NSGlassEffectView {
        let view = NSGlassEffectView()
        view.style = .clear
        view.cornerRadius = cornerRadius
        return view
    }

    func updateNSView(_ view: NSGlassEffectView, context: Context) {
        view.cornerRadius = cornerRadius
    }
}


/// A tile Focus Dock can reach: focusable only while it is on, opened with
/// Return or Space. Applied around the whole tile, where focus lands, so
/// its key presses reach the handler.
private struct KeyboardTile: ViewModifier {
    let isEnabled: Bool
    let id: String
    let focus: FocusState<String?>.Binding
    let activate: () -> Void

    func body(content: Content) -> some View {
        content
            .focusable(isEnabled)
            .focused(focus, equals: id)
            .onKeyPress(keys: [.return, .space]) { _ in
                guard isEnabled else { return .ignored }
                activate()
                return .handled
            }
    }
}

/// Widgets, spaces, and dividers have no button of their own, so their menu
/// hangs on the item; icon tiles carry theirs on the button.
private struct OuterItemMenu: ViewModifier {
    let item: DockItem
    let menu: () -> [DockMenuEntry]

    func body(content: Content) -> some View {
        switch item.kind {
        case .widget, .spacer, .separator:
            content.dockMenu(id: item.id, menu)
        default:
            content
        }
    }
}

/// An icon hopping off the dock while its app launches.
private struct LaunchBounce: ViewModifier {
    let isActive: Bool
    let edge: DockConfiguration.Edge
    let height: CGFloat

    func body(content: Content) -> some View {
        if isActive {
            TimelineView(.animation) { context in
                // Hops of 0.6 s, easing at the top like a thrown ball.
                let phase = context.date.timeIntervalSinceReferenceDate
                    .truncatingRemainder(dividingBy: 0.6) / 0.6
                let lift = height * CGFloat(sin(phase * .pi))
                content.offset(
                    x: edge == .left ? lift : edge == .right ? -lift : 0,
                    y: edge == .bottom ? -lift : 0
                )
            }
        } else {
            content
        }
    }
}

/// What an icon tile is made from, to tell when it would come out the same.
/// The whole configuration and the running apps (with their process, so a
/// restarted app's Quit and Hide reach the new one) are in it because a
/// tile's menu reads them; both change rarely.
struct DockTileKey: Equatable {
    let id: String
    let title: String
    let image: ObjectIdentifier?
    let custom: String?
    let isRunning: Bool
    let isLaunching: Bool
    let scale: CGFloat
    let showsLabel: Bool
    let reduceMotion: Bool
    let configuration: DockConfiguration
    let running: [String]
}

/// A view SwiftUI builds again only when its key changes (`.equatable()`).
struct EquatableTile<Content: View>: View, Equatable {
    let key: DockTileKey
    @ViewBuilder let content: () -> Content

    var body: some View { content() }

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool { lhs.key == rhs.key }
}

