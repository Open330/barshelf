import AppKit
import Combine
import MenubucketCore

/// Live menu-bar text for promoted widgets.
///
/// The published entries are what the menu bar draws; they are recomputed on
/// every snapshot of a promoted widget. This is deliberately *not* part of
/// `WidgetRuntime`'s own `objectWillChange`: a 2 s status refresh must not
/// invalidate the popup's view tree (R05 perf), so the menu bar observes its
/// own small store.
final class MenuBarStatusStore: ObservableObject {
    @Published private(set) var entries: [MenuBarEntry] = []

    var drawableEntries: [MenuBarEntry] {
        MenuBarPolicy.promoted(entries).filter { !$0.isEmpty }
    }

    /// Widget ids actually promoted — the set the scheduler keeps polling
    /// while the popup is closed.
    ///
    /// Capped the same way the renderer caps, so a widget past `maxEntries`
    /// never holds the closed-popup exemption for a value nobody can see.
    var promotedWidgetIDs: Set<String> {
        Set(MenuBarPolicy.promoted(entries).map(\.widgetID))
    }

    func apply(_ entries: [MenuBarEntry]) {
        guard self.entries != entries else { return }
        self.entries = entries
    }
}

/// Main-queue batch for nearby sample completions. Batch before deriving
/// entries so formatting, chart policy and scheduler reconciliation also run
/// once. A fixed window cannot be postponed forever by a busy producer.
final class MenuBarUpdateBatch {
    /// The window the shipped app batches over.
    static let defaultDelay: DispatchTimeInterval = .milliseconds(30)

    private var pending: DispatchWorkItem?
    private let delay: DispatchTimeInterval
    private let update: () -> Void

    init(delay: DispatchTimeInterval = MenuBarUpdateBatch.defaultDelay, update: @escaping () -> Void) {
        self.delay = delay
        self.update = update
    }

    /// Whether an update is queued and has not run or been cancelled.
    var isPending: Bool { pending != nil }

    func request() {
        guard pending == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pending = nil
            self.update()
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// An immediate settings/reload sync supersedes any queued sample sync.
    func cancel() {
        pending?.cancel()
        pending = nil
    }

    deinit { pending?.cancel() }
}

/// Key-value observation of a view's `effectiveAppearance`, reporting the
/// look (light, dark, …) each time AppKit says it changed.
///
/// A Swift key path cannot name a main-actor property from the observation's
/// `@Sendable` callback, so this observes by name and reads the new value out
/// of the change dictionary. The callback runs wherever the change was made;
/// it is handed only the look's name, which is safe to carry anywhere.
final class AppearanceObservation: NSObject {
    private static let keyPath = "effectiveAppearance"
    private let view: NSView
    private let onChange: @Sendable (NSAppearance.Name?) -> Void

    @MainActor
    init(of view: NSView, onChange: @escaping @Sendable (NSAppearance.Name?) -> Void) {
        self.view = view
        self.onChange = onChange
        super.init()
        view.addObserver(self, forKeyPath: Self.keyPath, options: [.new], context: nil)
    }

    deinit { view.removeObserver(self, forKeyPath: Self.keyPath) }

    override func observeValue(
        forKeyPath keyPath: String?, of object: Any?,
        change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?
    ) {
        guard keyPath == Self.keyPath, let appearance = change?[.newKey] as? NSAppearance else { return }
        onChange(MenuBarController.look(of: appearance))
    }
}

/// Owns every menu-bar status item: the main BarShelf item, whose title is the
/// shared live strip, and one extra item per widget the user split out.
///
/// Click handling for the main item stays in `StatusItemController` — this
/// class only draws into it, so the popup toggle keeps a single owner.
///
/// Like `Scheduler`, every entry point runs on the main queue; the owning
/// `StatusItemController` is constructed in `applicationDidFinishLaunching`
/// and the entry subscription is delivered on `RunLoop.main`.
@MainActor
final class MenuBarController {
    /// Width of the main item when it shows the mark alone.
    static let iconOnlyLength: CGFloat = 28

    /// A promoted widget's own item was clicked — reveal it in the popup.
    /// Left click on a separate item. The button comes with it so the caller
    /// can hang a popover off that item rather than off the BarShelf one.
    var onSelect: ((String, NSStatusBarButton) -> Void)?
    /// Right-click on one of the separate items. The button is passed so the
    /// caller can anchor a context menu to the item that was clicked.
    var onContextMenu: ((NSEvent, String, NSStatusBarButton) -> Void)?

    private let mainItem: NSStatusItem
    /// Text and items, or one cluster of chips (`MenuBarLayout`).
    private(set) var layout: MenuBarLayout = .items
    /// A widget's colour for its chip face; nil uses the accent colour.
    var chipColor: ((String) -> NSColor?)?
    /// How the chips look (`AppPreferences.menuBarChips`). A change folds
    /// the cluster and lays it out again: the spacing is part of it.
    var chipLook = ChipAppearance() {
        didSet { if chipLook != oldValue { invalidateChips() } }
    }
    /// The chips the cluster last drew, for the controller that handles
    /// hover and clicks on them. Empty outside cluster layout.
    var onChipsChanged: (([ClusterChip]) -> Void)?
    private var appliedChips: [ClusterChip]?
    /// The chip uncovered under the pointer, and where every chip is drawn
    /// right now (they glide between layouts).
    private(set) var clusterFocus: Int?
    private var selectedClusterChipID: String?
    var onClusterSelectionChanged: ((String?) -> Void)?
    private var clusterPositions: [CGFloat] = []
    /// The BarShelf icon's opacity in the cluster: it fades out while a chip
    /// is in focus, so the chips can spread into its room.
    private var clusterMarkAlpha: CGFloat = 1
    /// The focused chip's pill width as drawn right now (it grows out of
    /// the disc), and the room the item takes on its left while a chip is
    /// in focus, so the widest pill fits.
    private var clusterPill: CGFloat = CGFloat(ClusterGeometry.disc)
    private(set) var clusterLead: CGFloat = 0
    private var focusAnimation: Timer?
    /// The update wave (`ClusterPulse`): on or off (app preference), whether
    /// it may run right now (no card open), when it last ran, and how far
    /// each chip is lifted while it runs.
    var pulseEnabled = true {
        didSet { if !pulseEnabled { stopPulse(redraw: true); pulseGate.reset(settling: appliedChips ?? []) } }
    }
    var mayPulse: (() -> Bool)?
    private var pulseGate = ClusterPulseGate()
    private var pulseLifts: [CGFloat] = []
    private var pulseGrowth = CGFloat(ClusterPulse.growth)
    private var pulseAnimation: Timer?
    private var pulseWork: DispatchWorkItem?
    private var appearanceObservation: AppearanceObservation?
    /// Light or dark, as the cluster was last drawn.
    private var drawnLook: NSAppearance.Name?
    /// The look the badged plain mark was last drawn for.
    private var badgedLook: NSAppearance.Name?
    /// What the cluster image on the button shows, and the image itself:
    /// redrawing pixels that would not change is skipped.
    private var drawnPixels: ClusterPixels?
    private weak var drawnImage: NSImage?
    /// Extra status items, keyed by widget id.
    private var separateItems: [String: NSStatusItem] = [:]
    private var mainSymbol: String = AppPreferences.defaultMenuBarSymbol
    /// Symbol the main button currently carries. The brand mark is drawn into
    /// a bitmap, so it is only rebuilt when the choice actually changes — not
    /// on every 2 s strip redraw.
    private var appliedSymbol: String?
    /// Whether the main item carries the attention dot.
    private var attention = false
    /// Why the dot is on, one line each (`ShelfAttention.summary`): the
    /// icon's tooltip leads with them and VoiceOver reads them.
    private var attentionReasons: [String] = []

    /// The main item's tooltip and spoken text as last drawn, so a change in
    /// the reasons alone can update them without redrawing.
    private var mainBaseTooltip: String?
    private var mainSpoken: String?

    private func setMainText(tooltip base: String?, spoken: String?) {
        mainBaseTooltip = base
        mainSpoken = spoken
        refreshMainText()
    }

    private func refreshMainText() {
        guard let button = mainItem.button else { return }
        // Over a cluster chip its own peek speaks; the reasons belong to the
        // BarShelf mark, so they show only while no chip is focused.
        let chipFocused = layout == .cluster && clusterFocus != nil && !(appliedChips?.isEmpty ?? true)
        let tooltip = chipFocused ? nil : mainTooltip(mainBaseTooltip)
        if button.toolTip != tooltip { button.toolTip = tooltip }
        // Only on a change: readings update every few seconds, and an
        // unchanged label need not be posted again.
        let label = mainAccessibilityLabel(mainSpoken)
        if label != spokenLabel {
            spokenLabel = label
            button.setAccessibilityLabel(label)
        }
    }
    private var spokenLabel: String?

    /// What VoiceOver says for the main item: its name, why it needs
    /// attention, then what it shows.
    private func mainAccessibilityLabel(_ spoken: String? = nil) -> String {
        var label = BarShelfStatusIcon.accessibilityLabel(badged: attention)
        if attention, !attentionReasons.isEmpty {
            label += ": " + attentionReasons.joined(separator: "; ")
        }
        guard let spoken, !spoken.isEmpty else { return label }
        return "\(label), \(spoken)"
    }

    /// The main item's tooltip: the reasons for the dot first, then `base`.
    private func mainTooltip(_ base: String?) -> String? {
        guard attention, !attentionReasons.isEmpty else { return base }
        return ([attentionReasons.joined(separator: "\n")] + [base].compactMap { $0 }).joined(separator: "\n\n")
    }
    private var currentEntries: [MenuBarEntry] = []
    /// What each separate item last drew, keyed by widget id, and what the
    /// main item's strip last drew (nil until it is first drawn).
    ///
    /// A status item is not cheap to touch. Since macOS 26 each one is drawn
    /// by the menu bar host through a scene "replicant", and every property
    /// set — image, title, length, tooltip — is a round trip that redraws the
    /// replicant and commits a Core Animation transaction. `redraw()` used to
    /// re-set every property of every item whenever *any* promoted widget
    /// changed, so a CPU reading ticking every two seconds also redrew the
    /// memory and temperature items and the (empty) strip. Profiled, that was
    /// the single largest cost of a promoted widget: ~35% of its CPU.
    private var appliedSeparate: [String: MenuBarEntry] = [:]
    private var appliedStrip: [MenuBarEntry]?
    /// The widest each separate item has drawn since its layout last changed.
    ///
    /// Digit padding holds a reading's width still across its normal range;
    /// this covers the rest — a `100%`, a rate that changes units. Once an item
    /// has needed a width it keeps it, so the one unusual reading moves the bar
    /// once instead of on every tick that crosses the boundary. A change to
    /// anything but the values (style, label, icon, presentation) starts over.
    private var widthFloors: [String: WidthFloor] = [:]

    /// A width an item has needed, and when readings stopped needing it.
    struct WidthFloor: Equatable {
        var layout: MenuBarEntry
        var width: CGFloat
        /// When the first narrower reading was drawn after the wide one; nil
        /// while the current reading still needs `width`.
        ///
        /// The countdown starts at the drop, not at the last wide draw. An
        /// unchanged reading is never redrawn, so a CPU pinned at 100% for
        /// minutes produces no draws to renew a timestamp — counting from the
        /// last wide draw let the item snap narrow the moment it came off
        /// 100%, which is exactly the jolt the hold exists to prevent.
        var releasedAt: Date?
    }

    /// How long an item keeps a width a reading no longer needs. Holding it
    /// forever made one 100% CPU spike leave the item three digits wide all
    /// day; not holding it at all would let a reading hovering at 99/100
    /// shove the bar every tick. A minute bounds that to once a minute.
    static let widthFloorHold: TimeInterval = 60

    /// The floor to draw with right now: the kept width while it is still
    /// held and the layout has not changed, otherwise none.
    static func activeFloor(_ floor: WidthFloor?, layout: MenuBarEntry, now: Date) -> CGFloat {
        guard let floor, floor.layout == layout else { return 0 }
        if let released = floor.releasedAt, now.timeIntervalSince(released) > widthFloorHold {
            return 0
        }
        return floor.width
    }

    /// The floor to keep after drawing a reading whose own width is `natural`.
    static func nextFloor(
        _ floor: WidthFloor?, layout: MenuBarEntry, natural: CGFloat, now: Date
    ) -> WidthFloor {
        let held = activeFloor(floor, layout: layout, now: now)
        // This reading needs at least what is held: hold it, no countdown.
        if natural >= held { return WidthFloor(layout: layout, width: natural, releasedAt: nil) }
        // Narrower while held: the countdown starts on the first such reading.
        guard var kept = floor else { return WidthFloor(layout: layout, width: natural, releasedAt: nil) }
        if kept.releasedAt == nil { kept.releasedAt = now }
        return kept
    }

    init(mainItem: NSStatusItem) {
        self.mainItem = mainItem
        // The cluster is drawn in colour, so not a template: it is drawn
        // again when the bar turns light or dark. Only then: the button
        // reports its appearance again whenever its image is set, and
        // redrawing on every report never stops.
        appearanceObservation = mainItem.button.map { button in
            AppearanceObservation(of: button) { [weak self] look in
                DispatchQueue.main.async { [weak self] in
                    // The plain mark with its red attention dot is in colour
                    // too (`BarShelfStatusIcon.badgedImage`): drawn again the
                    // same way, once per change of look.
                    if let self, self.attention, self.appliedChips?.isEmpty ?? true, look != self.badgedLook {
                        self.badgedLook = look
                        self.appliedSymbol = nil
                        self.redraw()
                        return
                    }
                    guard let self, self.layout == .cluster, look != self.drawnLook,
                          let chips = self.appliedChips, !chips.isEmpty, let button = self.mainItem.button
                    else { return }
                    // The chips stay as they are, focus included.
                    self.drawCluster(chips, on: button)
                }
            }
        }
    }

    /// Switches between text-and-items and the cluster, redrawing the main
    /// item from scratch either way.
    func setLayout(_ layout: MenuBarLayout) {
        guard self.layout != layout else { return }
        self.layout = layout
        stopPulse(redraw: false)
        pulseGate.reset()
        appliedSymbol = nil
        appliedStrip = nil
        appliedChips = nil
        redraw()
    }

    /// Displays came, went or changed density: the cluster's bitmaps are
    /// drawn again for the ones there now, if that changes them.
    func redrawClusterForScreens() {
        guard layout == .cluster, let chips = appliedChips, !chips.isEmpty, let button = mainItem.button else { return }
        drawCluster(chips, on: button)
    }

    /// Redraw after a widget's colour changed.
    func invalidateChips() {
        guard layout == .cluster else { return }
        appliedChips = nil
        redraw()
    }

    /// The SF Symbol / brand mark shown on the main item (app preference).
    func setMainSymbol(_ symbol: String) {
        mainSymbol = symbol
        appliedChips = nil
        redraw()
    }

    /// The attention dot on the main item (`ShelfAttention`).
    func setAttention(_ needsAttention: Bool, reasons: [String] = []) {
        let detail = needsAttention && !reasons.isEmpty ? reasons : []
        guard attention != needsAttention || attentionReasons != detail else { return }
        let dotChanged = attention != needsAttention
        attention = needsAttention
        attentionReasons = detail
        guard dotChanged else {
            // Only the words changed: the picture, the chips and any chip
            // the pointer is on stay as they are.
            refreshMainText()
            return
        }
        // Rebuild the mark with or without the dot on the next draw.
        appliedSymbol = nil
        appliedChips = nil
        redraw()
    }

    /// The widgets shown as menu bar items of their own, by widget id.
    var separateStatusItems: [String: NSStatusItem] { separateItems }

    func apply(_ entries: [MenuBarEntry]) {
        guard currentEntries != entries else { return }
        currentEntries = entries
        redraw()
    }

    /// How much of the main item is drawn (`MenuBarSqueeze`). Its tooltip and
    /// VoiceOver label always say everything.
    private(set) var squeeze: MenuBarSqueeze.Level = .full

    func setSqueeze(_ level: MenuBarSqueeze.Level) {
        guard squeeze != level else { return }
        squeeze = level
        appliedStrip = nil
        appliedChips = nil
        redraw()
    }

    /// The levels that would make the main item narrower than it can be at
    /// full width; none when it is only the icon already.
    var squeezeSteps: [MenuBarSqueeze.Level] {
        if layout == .cluster { return Self.clusterChips(for: currentEntries).isEmpty ? [] : [.icon] }
        let strip = MenuBarPolicy.partition(currentEntries).strip
        let full = Self.attributedStrip(strip).string
        guard !full.isEmpty else { return [] }
        let short = Self.attributedStrip(Self.squeezed(strip, to: .short)).string
        return short.count < full.count && !short.isEmpty ? [.short, .icon] : [.icon]
    }

    /// The entries to draw at `level`.
    static func squeezed(_ entries: [MenuBarEntry], to level: MenuBarSqueeze.Level) -> [MenuBarEntry] {
        switch level {
        case .full: return entries
        case .icon: return []
        case .short:
            // A bare number ("0" files) says nothing without the others
            // around it, so the next reading that explains itself stays.
            for var entry in entries {
                entry.prefix = ""
                let cell = MenuBarPolicy.stripCell(entry, glyph: textGlyph(for: entry))
                if cell.contains(where: { !$0.isNumber && !$0.isWhitespace }) { return [entry] }
            }
            return []
        }
    }

    private func redraw() {
        if layout == .cluster {
            applySeparateItems([])
            applyCluster()
            return
        }
        if appliedChips != nil {
            appliedChips = nil
            onChipsChanged?([])
        }
        let (strip, separate) = MenuBarPolicy.partition(currentEntries)
        applyStrip(strip)
        applySeparateItems(separate)
    }

    // MARK: - Cluster

    /// The drawable chips, in the same order for the status item and editor.
    static func clusterChips(for entries: [MenuBarEntry]) -> [ClusterChip] {
        MenuBarClusterPolicy.chips(from: MenuBarPolicy.promoted(entries).filter { !$0.isEmpty }) {
            NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil
        }
    }

    /// Whether a widget has something to show but no chip, because the
    /// widgets before it (one with many profiles) use up the cluster's chips.
    static func isCutFromCluster(_ widgetID: String, entries: [MenuBarEntry]) -> Bool {
        guard let entry = entries.first(where: { $0.widgetID == widgetID }), !entry.isEmpty else { return false }
        return !clusterChips(for: entries).contains { $0.widgetID == widgetID }
    }

    private func applyCluster() {
        guard let button = mainItem.button else { return }
        let chips = squeeze == .icon ? [] : Self.clusterChips(for: currentEntries)
        guard !chips.isEmpty else {
            // Nothing promoted, or no room: the plain icon, drawn the usual
            // way, and no frame of a running animation over it.
            stopPulse(redraw: false)
            focusAnimation?.invalidate()
            clusterFocus = nil
            if appliedChips != [] {
                appliedChips = []
                appliedSymbol = nil
                appliedStrip = nil
                onChipsChanged?([])
            }
            applyStrip(squeeze == .icon ? currentEntries : [])
            return
        }
        guard appliedChips != chips else { return }
        let previous = appliedChips
        if previous?.map(\.id) != chips.map(\.id) {
            // Different chips: start from the plain fold.
            stopPulse(redraw: false)
            pulseGate.reset(settling: chips)
            clusterFocus = nil
            focusAnimation?.invalidate()
            clusterPositions = Self.clusterTargets(chips, focus: nil, look: chipLook)
            clusterMarkAlpha = 1
            clusterPill = CGFloat(ClusterGeometry.disc)
            clusterLead = 0
        }
        appliedChips = chips
        drawCluster(chips, on: button)
        onChipsChanged?(chips)
        if let previous, previous.map(\.id) == chips.map(\.id) {
            notePulse(ClusterPulse.changes(from: previous, to: chips))
        }
    }

    // MARK: - Update wave

    /// A chip's state changed: run the wave now, or once the cooldown since
    /// the last one is over.
    private func notePulse(_ changes: Set<String>) {
        guard pulseEnabled, !changes.isEmpty else { return }
        switch pulseGate.note(changes, now: Date()) {
        case .now:
            runPulse()
        case .at(let date):
            guard pulseWork == nil else { return }
            let work = DispatchWorkItem { [weak self] in self?.runPulse() }
            pulseWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + max(date.timeIntervalSinceNow, 0), execute: work)
        case .none:
            break
        }
    }

    /// Lifts each chip in turn, left to right. Skipped, and its changes
    /// dropped, while the user is already looking (a chip in focus, a card
    /// open) or nobody can see the bar. With Reduce Motion on, only the
    /// chips that changed brighten for a moment, in place.
    private func runPulse() {
        pulseWork?.cancel()
        pulseWork = nil
        guard pulseEnabled, layout == .cluster, let chips = appliedChips, !chips.isEmpty,
              mainItem.button != nil else { return }
        let changed = pulseGate.standing(in: chips)
        guard !changed.isEmpty else {
            // Every held change went back: nothing to announce.
            pulseGate.dropReverted()
            return
        }
        pulseGate.ran(at: Date(), chips: chips)
        guard clusterFocus == nil, mayPulse?() ?? true, !Self.barIsHidden else { return }
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        pulseGrowth = reduced ? 0 : CGFloat(ClusterPulse.growth)
        let duration = reduced ? ClusterPulse.chipDuration : ClusterPulse.duration(count: chips.count)
        let ids = chips.map(\.id)
        pulseAnimation?.invalidate()
        let began = Date()
        // `assumeIsolated` holds because the timer is scheduled on the main
        // run loop (this method is main-actor), so it fires on the main thread.
        // The timer itself stays outside (it is not Sendable): the frame
        // says whether it was the last one.
        pulseAnimation = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
            let finished = MainActor.assumeIsolated { () -> Bool in
                guard let self, let chips = self.appliedChips, chips.map(\.id) == ids,
                      self.clusterFocus == nil, let button = self.mainItem.button else {
                    return true
                }
                let elapsed = Date().timeIntervalSince(began)
                self.pulseLifts = ids.indices.map { index in
                    if reduced { return changed.contains(ids[index]) ? CGFloat(ClusterPulse.lift(index: 0, elapsed: elapsed)) : 0 }
                    return CGFloat(ClusterPulse.lift(index: index, elapsed: elapsed))
                }
                let last = elapsed >= duration
                if last {
                    self.pulseAnimation = nil
                    self.pulseLifts = []
                }
                self.drawCluster(chips, on: button)
                return last
            }
            if finished { timer.invalidate() }
        }
    }

    /// Ends a running wave where it is.
    private func stopPulse(redraw: Bool) {
        pulseWork?.cancel()
        pulseWork = nil
        let running = pulseAnimation != nil || !pulseLifts.isEmpty
        pulseAnimation?.invalidate()
        pulseAnimation = nil
        pulseLifts = []
        if redraw, running, layout == .cluster, let chips = appliedChips, !chips.isEmpty, let button = mainItem.button {
            drawCluster(chips, on: button)
        }
    }

    /// The screen is locked or the display asleep: a wave nobody sees.
    static var barIsHidden: Bool {
        if CGDisplayIsAsleep(CGMainDisplayID()) != 0 { return true }
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return session["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    /// A chip's face colour as the cluster draws it, for its peek.
    func clusterColor(for chip: ClusterChip) -> NSColor {
        let chips = appliedChips ?? [chip]
        return Self.clusterColors(chips, look: chipLook, base: baseChipColor)[chip.id]
            ?? Self.chipFace(baseChipColor(chip.widgetID), tone: chipLook.tone)
    }

    private func baseChipColor(_ widgetID: String) -> NSColor {
        chipColor?(widgetID) ?? .controlAccentColor
    }

    private func drawCluster(_ chips: [ClusterChip], on button: NSStatusBarButton) {
        // The strip path must start over when the layout switches back.
        appliedSymbol = nil
        appliedStrip = nil
        let appearance = button.effectiveAppearance
        drawnLook = Self.look(of: appearance)
        let look = chipLook
        let colors = Self.clusterColors(chips, look: look, base: baseChipColor)
        let color: (ClusterChip) -> NSColor = { chip in colors[chip.id] ?? .controlAccentColor }
        let height = NSStatusBar.system.thickness
        let selected = Self.clusterFocusIsSelected(chips: chips, focus: clusterFocus, selection: selectedClusterChipID)
        let pixels = ClusterPixels(
            chips: chips, focus: clusterFocus, selected: selected, color: color, chipLook: look, appearance: appearance,
            positions: clusterPositions, pill: clusterPill, lead: clusterLead, markAlpha: clusterMarkAlpha,
            lifts: pulseLifts, growth: pulseGrowth, mark: mainSymbol, badged: attention, height: height,
            scales: Self.screenScales()
        )
        // A reading changed but the folded chips do not show it: the image
        // stays. Setting one makes the menu bar snapshot the item again for
        // every display, which was most of the app's idle work.
        if pixels != drawnPixels || drawnImage == nil || button.image !== drawnImage {
            let mark = BarShelfStatusIcon.image(for: mainSymbol, fallback: AppPreferences.defaultMenuBarSymbol)
            let image = Self.rasterized(Self.clusterImage(
                chips, positions: clusterPositions, focus: clusterFocus, selected: selected, pill: clusterPill, lead: clusterLead,
                markAlpha: clusterMarkAlpha, lifts: pulseLifts, growth: pulseGrowth, mark: mark, badged: attention,
                color: color, look: look, appearance: appearance, height: height
            ), scales: pixels.scales)
            button.image = image
            drawnImage = image
            drawnPixels = pixels
        }
        if button.attributedTitle.length > 0 { button.attributedTitle = NSAttributedString(string: "") }
        if button.imagePosition != .imageOnly { button.imagePosition = .imageOnly }
        if let image = button.image {
            let length = ceil(image.size.width) + Self.clusterItemInset * 2
            if abs(mainItem.length - length) > 0.5 { mainItem.length = length }
        }
        setMainText(tooltip: nil, spoken: chips.map(\.spoken).joined(separator: "; "))
    }

    nonisolated static func look(of appearance: NSAppearance) -> NSAppearance.Name? {
        appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua])
    }

    /// Where each chip rests with `focus` drawn as its pill.
    static func clusterTargets(
        _ chips: [ClusterChip], focus: Int?, look: ChipAppearance = ChipAppearance()
    ) -> [CGFloat] {
        let pill = focus == nil ? CGFloat(ClusterGeometry.disc) : pillWidth(chips)
        return ClusterGeometry(count: chips.count, spacing: look.spacing)
            .pillLayout(focus: focus, pill: Double(pill)).map { CGFloat($0) }
    }

    /// The room on the item's left that the widest pill needs.
    static func clusterLead(for chips: [ClusterChip], look: ChipAppearance = ChipAppearance()) -> CGFloat {
        CGFloat(ClusterGeometry(count: chips.count, spacing: look.spacing)
            .hoverLead(pills: chips.map { _ in Double(pillWidth(chips)) }))
    }

    /// The chip under a point in the main button, in the layout as it
    /// stands.
    func clusterIndex(atButtonX x: CGFloat, in button: NSStatusBarButton) -> Int? {
        guard let chips = appliedChips, !chips.isEmpty else { return nil }
        let stackX = Double(x - clusterOrigin(in: button))
        let pill = clusterFocus == nil ? CGFloat(ClusterGeometry.disc) : Self.pillWidth(chips)
        return ClusterGeometry(count: chips.count, spacing: chipLook.spacing)
            .pillIndex(at: stackX, focus: clusterFocus, pill: Double(pill))
    }

    /// Uncovers one chip in place (nil folds them all again), gliding there
    /// over a few frames unless `animated` is false.
    static func clusterFocusIsSelected(chips: [ClusterChip], focus: Int?, selection: String?) -> Bool {
        guard let focus, let selection, chips.indices.contains(focus) else { return false }
        return chips[focus].id == selection
    }

    func setClusterSelection(_ selection: String?, focus: Int?, animated: Bool) {
        let changed = selectedClusterChipID != selection
        selectedClusterChipID = selection
        if focus != clusterFocus {
            setClusterFocus(focus, animated: animated)
        } else if changed {
            redrawClusterForScreens()
        }
        if changed { onClusterSelectionChanged?(selection) }
    }

    ///
    /// The focused chip grows into a pill with its reading, and a gap opens
    /// on each side of it. The chips step into the BarShelf icon's room,
    /// which fades out meanwhile, and into room the item takes on its left
    /// for as long as a chip is in focus: the item glides wider when the
    /// pointer arrives and back when it leaves, never while it moves
    /// between chips. Each frame is one image set on the status item, which
    /// is cheap enough for a pointer moving between chips.
    func setClusterFocus(_ focus: Int?, animated: Bool) {
        guard layout == .cluster, let chips = appliedChips, !chips.isEmpty,
              let button = mainItem.button, focus != clusterFocus else { return }
        // The user is looking now: the wave gives way.
        stopPulse(redraw: false)
        clusterFocus = focus
        refreshMainText()
        let target = Self.clusterTargets(chips, focus: focus, look: chipLook)
        focusAnimation?.invalidate()
        let start = clusterPositions.count == target.count ? clusterPositions : target
        let markStart = clusterMarkAlpha
        let markTarget: CGFloat = ClusterGeometry(count: chips.count).hidesMark(focus: focus) ? 0 : 1
        // A new chip's pill grows out of its disc.
        let pillStart = CGFloat(ClusterGeometry.disc)
        let pillTarget = ClusterGeometry(count: chips.count).hidesMark(focus: focus)
            ? Self.pillWidth(chips) : CGFloat(ClusterGeometry.disc)
        // The item widens and narrows with the chips. The folded stack keeps
        // its place on screen whatever the lead (the item grows to the
        // left), so only the items beside it slide.
        let leadStart = clusterLead
        let leadTarget = focus == nil ? 0 : Self.clusterLead(for: chips, look: chipLook)
        // Folding takes a little longer than opening: quick to answer the
        // pointer, unhurried to put things away. Reduce Motion: no glide.
        let duration = focus == nil ? Self.foldDuration : Self.focusDuration
        guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            clusterPositions = target
            clusterMarkAlpha = markTarget
            clusterPill = pillTarget
            clusterLead = leadTarget
            drawCluster(chips, on: button)
            onClusterSettled?()
            return
        }
        let began = Date()
        // `assumeIsolated` holds because the timer is scheduled on the main
        // run loop (this method is main-actor), so it fires on the main thread.
        // The timer itself stays outside (it is not Sendable): the frame
        // says whether it was the last one.
        focusAnimation = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
            let finished = MainActor.assumeIsolated { () -> Bool in
                guard let self, let chips = self.appliedChips, !chips.isEmpty, let button = self.mainItem.button else {
                    return true
                }
                let t = min(Date().timeIntervalSince(began) / duration, 1)
                // Ease out: quick to start, gentle to land.
                let eased = CGFloat(1 - pow(1 - t, 3))
                self.clusterPositions = zip(start, target).map { $0 + ($1 - $0) * eased }
                self.clusterMarkAlpha = markStart + (markTarget - markStart) * eased
                self.clusterPill = pillStart + (pillTarget - pillStart) * eased
                self.clusterLead = (leadStart + (leadTarget - leadStart) * eased).rounded()
                self.drawCluster(chips, on: button)
                return t >= 1
            }
            if finished {
                timer.invalidate()
                MainActor.assumeIsolated { self?.onClusterSettled?() }
            }
        }
    }

    /// The chips have come to rest after folding or fanning out: where
    /// each one is now is where `clusterChipRect` says.
    var onClusterSettled: (() -> Void)?

    nonisolated static let focusDuration: TimeInterval = 0.16
    nonisolated static let foldDuration: TimeInterval = 0.26

    /// A chip's rect in the main button's coordinates, where it will rest
    /// in the current focus layout: for anchoring its card and peek.
    func clusterChipRect(_ index: Int, in button: NSStatusBarButton) -> NSRect {
        let chips = appliedChips ?? []
        let x = Self.clusterTargets(chips, focus: clusterFocus, look: chipLook)[cluster: index] ?? 0
        // A lone chip grows as a disc, not a pill (`ClusterGeometry.hidesMark`).
        let grows = index == clusterFocus && ClusterGeometry(count: chips.count).hidesMark(focus: clusterFocus)
        let pill = grows ? Self.pillWidth(chips) : 0
        let width = max(pill + 2 * CGFloat(ClusterGeometry.slotInset), CGFloat(ClusterGeometry.slot))
        return NSRect(x: clusterOrigin(in: button) + x, y: 0, width: width, height: button.bounds.height)
    }

    /// Where the cluster's folded stack starts inside the main button, in
    /// its coordinates (x from the left): past the item's inset and the room
    /// it takes on its left while a chip is in focus.
    func clusterOrigin(in button: NSStatusBarButton) -> CGFloat {
        // The image is centred in the button, which the menu bar may make a
        // little wider than the length asked for.
        guard let image = button.image else { return Self.clusterItemInset + clusterLead }
        return ((button.bounds.width - image.size.width) / 2).rounded() + clusterLead
    }

    // MARK: - Main item (shared strip)

    private func applyStrip(_ entries: [MenuBarEntry]) {
        guard let button = mainItem.button else { return }
        if appliedSymbol != mainSymbol {
            BarShelfStatusIcon.configure(
                button, symbol: mainSymbol, fallback: AppPreferences.defaultMenuBarSymbol,
                badged: attention
            )
            // `configure` set a plain label; the next one is sent again.
            spokenLabel = nil
            badgedLook = attention ? Self.look(of: button.effectiveAppearance) : nil
            appliedSymbol = mainSymbol
            // `configure` resets the image position, so the strip has to be
            // laid out again even if its entries did not change.
            appliedStrip = nil
        }
        guard appliedStrip != entries else { return }
        let previous = appliedStrip
        appliedStrip = entries
        guard !entries.isEmpty else {
            mainItem.length = Self.iconOnlyLength
            button.attributedTitle = NSAttributedString(string: "")
            button.imagePosition = .imageOnly
            setMainText(tooltip: nil, spoken: nil)
            return
        }
        let spoken = entries.map(MenuBarPolicy.accessibilityText).joined(separator: "; ")
        setMainText(
            tooltip: MenuBarPolicy.tooltip(for: entries, active: String(localized: "Active"), inactive: String(localized: "Inactive")),
            spoken: spoken
        )
        // Raw numeric samples and spoken descriptions are not necessarily a
        // visible change after the user's precision/value settings apply.
        if let previous, previous.count == entries.count,
           zip(previous, entries).allSatisfy({ Self.drawsIdentically($0, $1) }) { return }
        let title = Self.attributedStrip(Self.squeezed(entries, to: squeeze))
        guard squeeze == .full || title.length > 0 else {
            mainItem.length = Self.iconOnlyLength
            button.attributedTitle = NSAttributedString(string: "")
            button.imagePosition = .imageOnly
            return
        }
        mainItem.length = NSStatusItem.variableLength
        button.imagePosition = .imageLeading
        button.attributedTitle = title
    }

    /// Whether an icon override names an SF Symbol or is literal text.
    ///
    /// This is the one question Core cannot answer — it needs AppKit to know
    /// whether a symbol by that name exists — so the split happens here. A
    /// name that resolves becomes a tinted template image; anything else is
    /// drawn as text, which is how an emoji gets into the menu bar.
    static func symbolImage(
        named name: String, describedAs description: String, tint: NSColor? = nil
    ) -> NSImage? {
        guard !name.isEmpty else { return nil }
        guard let image = NSImage(
            systemSymbolName: name, accessibilityDescription: description
        ) else { return nil }
        guard let tint else {
            image.isTemplate = true
            return image
        }
        // A coloured symbol cannot be a template, and a non-template does not
        // invert while the item is held open. That is the cost of asking for a
        // colour, and only the widgets that ask pay it.
        let tinted = NSImage(size: image.size, flipped: false) { rect in
            tint.set()
            rect.fill()
            image.draw(in: rect, from: .zero, operation: .destinationIn, fraction: 1)
            return true
        }
        tinted.isTemplate = false
        return tinted
    }

    /// The literal glyph an entry contributes, or nil when its icon is a
    /// symbol (or absent).
    static func textGlyph(for entry: MenuBarEntry) -> String? {
        guard let override = entry.iconOverride, !override.isEmpty else { return nil }
        return symbolImage(named: override, describedAs: entry.name) == nil ? override : nil
    }

    /// The shared strip is text only — one cell per widget, separated by a
    /// middle dot. SF Symbol icons belong to the separate items, where AppKit
    /// tints a template image for free; an emoji is text, so it is drawn here
    /// like any other characters.
    ///
    /// Colors stay dynamic (`labelColor` and friends) so the menu bar resolves
    /// them for its own appearance at draw time. Stale entries drop to the
    /// tertiary color: a frozen reading must not pass for a live one.
    static func attributedStrip(_ entries: [MenuBarEntry]) -> NSAttributedString {
        let result = NSMutableAttributedString()
        for entry in entries {
            let cell = MenuBarPolicy.stripCell(entry, glyph: textGlyph(for: entry))
            guard !cell.isEmpty else { continue }
            if result.length > 0 {
                result.append(NSAttributedString(
                    string: MenuBarPolicy.stripSeparator,
                    attributes: [
                        .font: stripFont,
                        .foregroundColor: NSColor.tertiaryLabelColor,
                    ]
                ))
            }
            result.append(NSAttributedString(
                string: cell,
                attributes: [
                    .font: stripFont(for: entry.presentation),
                    .foregroundColor: color(for: entry),
                ]
            ))
        }
        return result
    }

    // MARK: - Separate items

    private func applySeparateItems(_ entries: [MenuBarEntry]) {
        let live = Set(entries.map(\.widgetID))
        for (id, item) in separateItems where !live.contains(id) {
            Self.keepingSavedPosition(of: id) { NSStatusBar.system.removeStatusItem(item) }
            separateItems.removeValue(forKey: id)
            appliedSeparate.removeValue(forKey: id)
            widthFloors.removeValue(forKey: id)
        }
        for entry in entries {
            let item = separateItems[entry.widgetID] ?? makeSeparateItem(for: entry.widgetID)
            separateItems[entry.widgetID] = item
            // Only the widget whose reading moved is redrawn. Images are drawn
            // through a handler, so an unchanged item still follows a light /
            // dark menu bar switch without being touched here.
            let previous = appliedSeparate[entry.widgetID]
            guard previous != entry else { continue }
            appliedSeparate[entry.widgetID] = entry
            guard let button = item.button else { continue }
            let tooltip = MenuBarPolicy.tooltip(for: [entry], active: String(localized: "Active"), inactive: String(localized: "Inactive"))
            if button.toolTip != tooltip { button.toolTip = tooltip }
            // Tooltips say more than the item shows — the System widget's
            // names CPU, memory *and* disk, the Sensors one carries a decimal —
            // so they change on refreshes where the drawn reading does not. A
            // tooltip-only change must not redraw: that was most of the redraws
            // left, e.g. the RAM item repainting every time CPU moved.
            // Spoken values can change while activity dots draw identically.
            // Update accessibility independently of the bitmap redraw gate.
            let spoken = MenuBarPolicy.accessibilityText(entry)
            if previous.map({ MenuBarPolicy.accessibilityText($0) != spoken || $0.name != entry.name }) ?? true {
                button.setAccessibilityLabel(spoken.isEmpty ? entry.name : "\(entry.name), \(spoken)")
            }
            if let previous, Self.drawsIdentically(previous, entry) { continue }
            // No `length` here: the item is created variable-length, and every
            // assignment — even of the same value — re-measures the replicant.
            // The override wins over the widget's own symbol, and an empty
            // override means the user asked for no icon at all.
            let symbolName: String? = entry.iconOverride.map { $0.isEmpty ? nil : $0 }
                ?? entry.symbol
            let symbolImage = symbolName.flatMap {
                Self.symbolImage(
                    named: $0, describedAs: entry.name,
                    tint: entry.tint.map(Self.nsColor(for:))
                )
            }
            let glyph = symbolImage == nil ? Self.textGlyph(for: entry) : nil
            let mode = entry.presentation.effectiveWidth
            let layout = Self.layoutSignature(entry)
            let now = Date()
            let floor = mode == .fit ? 0
                : Self.activeFloor(widthFloors[entry.widgetID], layout: layout, now: now)
            if entry.style == .stacked || entry.style == .metrics {
                // One image carries both rows *and* the symbol, because a
                // button has room for only one image and the rows have to sit
                // beside it rather than under it. Assigned once: each image
                // set is a replicant redraw and a re-measure.
                let draw = { (minimum: CGFloat) -> NSImage in
                    Self.drawnImage(entry, symbol: symbolImage, glyph: glyph, minimumWidth: minimum)
                }
                // Images are drawn lazily, so asking one for its size costs
                // only the text measurement: this is the reading's own width.
                let natural = draw(0).size.width
                let image = floor > natural ? draw(floor) : draw(0)
                button.image = image
                if button.attributedTitle.length > 0 {
                    button.attributedTitle = NSAttributedString(string: "")
                }
                if button.imagePosition != .imageOnly { button.imagePosition = .imageOnly }
                // The floor for a drawn item is the *image* width — the
                // button adds its own margins around it, and remembering the
                // item length instead would feed those margins back into the
                // next image and widen it on every redraw.
                if mode != .fit {
                    widthFloors[entry.widgetID] = Self.nextFloor(
                        widthFloors[entry.widgetID], layout: layout, natural: natural, now: now
                    )
                }
                // Exactly the image's width. The button would otherwise add
                // its own inset on both sides, on top of the image's padding
                // and the system's spacing between items.
                Self.applyLength(to: item, button: button, mode: mode, floor: 0,
                                 exact: ceil(image.size.width))
            } else {
                // A chart takes the icon's place in front of the text, beside
                // the icon when there is one.
                button.image = Self.leadingImage(entry, symbol: symbolImage, height: NSStatusBar.system.thickness)
                let title = NSAttributedString(
                    string: MenuBarPolicy.stripCell(entry, glyph: glyph),
                    attributes: [
                        .font: Self.stripFont(for: entry.presentation),
                        .foregroundColor: Self.color(for: entry),
                    ]
                )
                button.attributedTitle = title
                button.imagePosition = Self.imagePosition(
                    hasImage: button.image != nil, hasLabel: title.length > 0
                )
                // Text has no image to widen, so its floor is the item length.
                // Fixed adds whatever the title is short of its column.
                var textFloor = floor
                if mode == .fixed {
                    let shortfall = CGFloat(entry.presentation.effectiveFixedWidth) - title.size().width
                    textFloor = max(textFloor, ceil(button.fittingSize.width + max(shortfall, 0)))
                }
                let natural = Self.applyLength(to: item, button: button, mode: mode, floor: 0, measureOnly: true)
                _ = Self.applyLength(to: item, button: button, mode: mode, floor: textFloor)
                if mode != .fit {
                    widthFloors[entry.widgetID] = Self.nextFloor(
                        widthFloors[entry.widgetID], layout: layout, natural: natural, now: now
                    )
                }
            }
            if mode == .fit { widthFloors.removeValue(forKey: entry.widgetID) }

        }
    }

    /// Sets an item's length only when it changes.
    ///
    /// A variable-length item is re-measured by AppKit on every image or
    /// title change — `_adjustLength`, ~11% of a promoted widget's CPU in a
    /// profile — even when the width came out the same. With the width held
    /// steady, the item gets an explicit length and is left alone until that
    /// length actually moves. `fit` keeps the old variable length.
    /// `exact` sets the length outright (drawn items: the image's width);
    /// otherwise it is the button's fitting width, at least `floor`.
    /// `measureOnly` returns that width without touching the item.
    @discardableResult
    private static func applyLength(
        to item: NSStatusItem, button: NSStatusBarButton, mode: MenuBarWidthMode,
        floor: CGFloat, exact: CGFloat? = nil, measureOnly: Bool = false
    ) -> CGFloat {
        let length = exact ?? max(ceil(button.fittingSize.width), floor)
        if measureOnly { return length }
        guard mode != .fit else {
            if item.length != NSStatusItem.variableLength {
                item.length = NSStatusItem.variableLength
            }
            return item.length
        }
        if abs(item.length - length) > 0.5 { item.length = length }
        return length
    }

    /// An entry with its values blanked: what decides an item's layout, as
    /// opposed to what it currently reads.
    static func layoutSignature(_ entry: MenuBarEntry) -> MenuBarEntry {
        var layout = entry
        layout.label = nil
        layout.tooltip = nil
        layout.tint = nil
        layout.isStale = false
        // A chart's width is fixed; its points are readings, not layout.
        layout.history = []
        layout.chartScale = nil
        layout.profileMetrics = []
        layout.metrics = entry.metrics.map { metric in
            var metric = metric
            metric.value = ""
            metric.number = nil
            metric.tint = nil
            metric.active = nil
            metric.accessibilityLabel = nil
            return metric
        }
        return layout
    }

    /// Whether two entries draw the same item — everything but the tooltip,
    /// which is not drawn.
    static func drawsIdentically(_ lhs: MenuBarEntry, _ rhs: MenuBarEntry) -> Bool {
        var lhs = lhs
        var rhs = rhs
        lhs.tooltip = nil
        rhs.tooltip = nil
        // Only the cluster draws profiles, and it compares its own chips.
        lhs.profileMetrics = []
        rhs.profileMetrics = []
        lhs.metrics = lhs.metrics.map(Self.drawnMetric)
        rhs.metrics = rhs.metrics.map(Self.drawnMetric)
        // Formatting and row overrides are already resolved into visible
        // strings/tints/order; what is left that changes the drawing is the
        // geometry and type.
        lhs.presentation = Self.drawnPresentation(lhs.presentation)
        rhs.presentation = Self.drawnPresentation(rhs.presentation)
        if lhs.style == .metrics, rhs.style == .metrics,
           !lhs.metrics.isEmpty, !rhs.metrics.isEmpty {
            // The legacy fallback is not drawn by the metric renderer.
            lhs.label = nil
            rhs.label = nil
            lhs.prefix = nil
            rhs.prefix = nil
        }
        return lhs == rhs
    }

    private static func drawnPresentation(_ p: MenuBarPresentation) -> MenuBarPresentation {
        MenuBarPresentation(
            valueWidth: p.valueWidth, width: p.width, digits: p.digits,
            alignment: p.alignment, weight: p.weight, size: p.size,
            numberAlignment: p.numberAlignment, chart: p.chart
        )
    }

    private static func drawnMetric(_ metric: StatusMetric) -> StatusMetric {
        StatusMetric(label: metric.label, value: metric.value, tint: metric.tint, active: metric.active)
    }

    static func imagePosition(hasImage: Bool, hasLabel: Bool) -> NSControl.ImagePosition {
        switch (hasImage, hasLabel) {
        case (true, true): return .imageLeading
        case (true, false): return .imageOnly
        default: return .noImage
        }
    }

    static func autosaveName(for widgetID: String) -> String {
        "BarShelf.\(widgetID)"
    }

    /// Runs `remove` and puts back the item's saved position if that deleted
    /// it, so an item that comes and goes returns to its place. macOS 14 and
    /// 15 are reported to delete it; with none saved, none is written.
    static func keepingSavedPosition(
        of widgetID: String, in defaults: UserDefaults = .standard, during remove: () -> Void
    ) {
        let key = "NSStatusItem Preferred Position \(autosaveName(for: widgetID))"
        let position = defaults.object(forKey: key)
        remove()
        if let position, defaults.object(forKey: key) == nil { defaults.set(position, forKey: key) }
    }

    private func makeSeparateItem(for widgetID: String) -> NSStatusItem {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        // A name per widget is what lets macOS remember where the user put
        // each item (it saves the position when the item is ⌘-dragged).
        // Without one only the main item kept its place: an arrangement was
        // lost at the next launch or update, and an item could come back on
        // the far side of other apps' icons.
        item.autosaveName = Self.autosaveName(for: widgetID)
        // A name remembered as hidden would keep the item out of sight for
        // good; BarShelf decides visibility, not a stale preference.
        item.isVisible = true
        if let button = item.button {
            button.target = self
            button.action = #selector(separateItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.imageScaling = .scaleProportionallyDown
            // The button carries the widget id so one action serves every item.
            button.identifier = NSUserInterfaceItemIdentifier(widgetID)
        }
        return item
    }

    @objc private func separateItemClicked(_ sender: Any?) {
        guard let button = sender as? NSStatusBarButton,
              let widgetID = button.identifier?.rawValue
        else { return }
        let event = NSApp.currentEvent
        let isRightClick = event?.type == .rightMouseUp
            || (event?.type == .leftMouseUp
                && event?.modifierFlags.contains(.control) == true)
        if isRightClick, let event {
            onContextMenu?(event, widgetID, button)
        } else {
            onSelect?(widgetID, button)
        }
    }

    /// Two rows drawn into a template image: the label small on top, the value
    /// beneath it.
    ///
    /// An image rather than an `attributedTitle`, for three reasons that were
    /// all visible on screen when it was text. A status item tints a *template*
    /// image for itself, so it follows a light or dark menu bar and inverts
    /// while the item is held open; an attributed string carries the colour it
    /// was given and stayed black. Clamping two differently-sized lines into
    /// the bar's height with `maximumLineHeight` cropped the ascenders off the
    /// smaller one — "Power" lost its top. And a paragraph style aligns lines
    /// against the layout width, which is not the same as aligning them to the
    /// item's left edge.
    ///
    /// Drawing places each row at a measured origin instead, so nothing is
    /// clipped and both rows start at the same x.
    /// Type sizes before fitting. The pair is scaled together so the two rows
    /// fill the bar, so these set the *ratio* more than the size.
    ///
    /// Semibold rather than regular: at menu bar sizes a regular weight reads
    /// thin against the bar's own chrome, and the value is the thing being
    /// looked at.
    static let stackedValueFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
    static let stackedLabelFont = NSFont.systemFont(ofSize: 9, weight: .semibold)
    /// How much dimmer the label is than the value it belongs to.
    static let stackedLabelOpacity: CGFloat = 0.72
    /// The one stale dim (`Fill.staleOpacity`), in AppKit's type.
    static let staleOpacity = CGFloat(Fill.staleOpacity)
    /// Breathing room either side of the rows. One point: the status item
    /// takes exactly the image's width, and macOS already spaces items apart,
    /// so anything more read as a gap between neighbours.
    static let stackedHorizontalPadding: CGFloat = 1
    /// Gap between the symbol and the rows beside it.
    static let stackedSymbolGap: CGFloat = 3
    /// Clearance kept above and below the rows.
    static let stackedVerticalPadding: CGFloat = 1
    /// Space between the two rows.
    static let stackedRowGap: CGFloat = 1
    /// Ceiling on the fitted value size, so a taller bar does not produce
    /// something that reads as another app's.
    static let stackedMaxValuePointSize: CGFloat = 16

    /// The height a row of this font actually inks: cap height plus whatever
    /// hangs below the baseline.
    ///
    /// Not `size().height`. That is the *line box*, which carries typographic
    /// leading and headroom above the caps — about 27% of it at these sizes,
    /// measured. Reserving the line box is why the digits came out visibly
    /// smaller than a system monitor's: a quarter of the bar was being held
    /// for space the glyphs never use.
    static func inkHeight(of font: NSFont) -> CGFloat {
        font.capHeight + abs(font.descender)
    }

    /// Distance from the top of a line box down to the top of its capitals,
    /// which is what has to be subtracted to place a row by its ink.
    private static func capInset(of font: NSFont) -> CGFloat {
        font.ascender - font.capHeight
    }

    /// The two lines an entry draws when stacked: the label, then the value.
    static func stackedLines(_ entry: MenuBarEntry, glyph: String?) -> (top: String, bottom: String) {
        // "" is the user's "no label": the value alone, as the setting says.
        // Unset falls back to the widget's name.
        var top = entry.prefix == "" ? "" : (MenuBarPolicy.normalizedPrefix(entry.prefix) ?? entry.name)
        if let glyph, !glyph.isEmpty { top = top.isEmpty ? glyph : "\(glyph) \(top)" }
        let bottom = entry.metrics.count == 1 ? entry.metrics[0].value : entry.metrics.isEmpty ? (entry.label ?? "")
            : (MenuBarPolicy.normalizedLabel(MenuBarPolicy.entryText(entry), limit: 28) ?? "")
        return (top, bottom)
    }

    /// The pair of fonts that fills `height` at the base ratio.
    static func stackedFonts(
        for height: CGFloat, presentation: MenuBarPresentation = MenuBarPresentation()
    ) -> (label: NSFont, value: NSFont) {
        let available = height - stackedVerticalPadding * 2 - stackedRowGap
        let base = inkHeight(of: stackedLabelFont) + inkHeight(of: stackedValueFont)
        guard base > 0 else { return (stackedLabelFont, stackedValueFont) }
        // Scales up as well as down: the point is to fill the bar, and the
        // ceiling stops a tall one from running away with it.
        let scale = min(
            available / base,
            stackedMaxValuePointSize / stackedValueFont.pointSize
        )
        var labelSize = stackedLabelFont.pointSize * scale
        var valueSize = stackedValueFont.pointSize * scale
        // Size trades height between the rows rather than adding any: the pair
        // already fills the bar, so a larger value takes it from the label.
        switch presentation.size {
        case .small?:
            valueSize *= 0.88
        case .large?:
            labelSize *= 0.85
            valueSize *= 1.12
        case .regular?, nil:
            break
        }
        let label = NSFont.systemFont(ofSize: labelSize, weight: .semibold)
        var value = NSFont.monospacedDigitSystemFont(
            ofSize: valueSize, weight: nsWeight(presentation.weight, default: .semibold)
        )
        // Never taller than the bar, whatever the choice.
        let ink = inkHeight(of: label) + inkHeight(of: value)
        if ink > available, inkHeight(of: value) > 0 {
            let shrink = max(available - inkHeight(of: label), 1) / inkHeight(of: value)
            value = NSFont.monospacedDigitSystemFont(
                ofSize: value.pointSize * shrink,
                weight: nsWeight(presentation.weight, default: .semibold)
            )
        }
        return (label, value)
    }

    static func nsWeight(_ weight: MenuBarWeight?, default fallback: NSFont.Weight) -> NSFont.Weight {
        switch weight {
        case .regular?: return .regular
        case .medium?: return .medium
        case .semibold?: return .semibold
        case .bold?: return .bold
        case nil: return fallback
        }
    }

    /// Where a run `width` wide starts inside a column `column` wide.
    static func alignedOffset(_ width: CGFloat, in column: CGFloat, _ alignment: MenuBarAlignment) -> CGFloat {
        switch alignment {
        case .leading: return 0
        case .center: return ((column - width) / 2).rounded(.down)
        case .trailing: return column - width
        }
    }

    /// Two rows packed into the menu bar: the label small on top, the value
    /// beneath it, both sized to fill the height they are given.
    ///
    /// An image rather than an `attributedTitle`, for three reasons that were
    /// all visible on screen when it was text. A status item tints a *template*
    /// image for itself, so it follows a light or dark menu bar and inverts
    /// while the item is held open; an attributed string carries the colour it
    /// was given and stayed black. Clamping two differently-sized lines into
    /// the bar's height cropped the ascenders off the smaller one. And a
    /// paragraph style aligns lines against the layout width, which is not the
    /// same as aligning them to the item's left edge.
    static func stackedImage(
        _ entry: MenuBarEntry,
        symbol: NSImage? = nil,
        glyph: String? = nil,
        height: CGFloat = NSStatusBar.system.thickness,
        minimumWidth: CGFloat = 0
    ) -> NSImage {
        let (top, bottom) = stackedLines(entry, glyph: glyph)
        let presentation = entry.presentation
        let (labelFont, valueFont) = stackedFonts(for: height, presentation: presentation)

        // Template images are tinted from their alpha, so an untinted drawing
        // colour only has to carry the relative weight of the two rows.
        let dim = entry.isStale ? staleOpacity : 1
        let ink = entry.tint.map(nsColor(for:)) ?? NSColor.black
        let label = NSAttributedString(string: top, attributes: [
            .font: labelFont,
            .foregroundColor: ink.withAlphaComponent(stackedLabelOpacity * dim),
        ])
        let value = NSAttributedString(string: bottom, attributes: [
            .font: valueFont,
            .foregroundColor: ink.withAlphaComponent(dim),
        ])

        let labelInk = top.isEmpty ? 0 : inkHeight(of: labelFont)
        let valueInk = bottom.isEmpty ? 0 : inkHeight(of: valueFont)
        let gap = (labelInk > 0 && valueInk > 0) ? stackedRowGap : 0
        let labelWidth = top.isEmpty ? 0 : label.size().width
        let valueWidth = bottom.isEmpty ? 0 : value.size().width

        let side = min(height - 4, 16)
        let symbolSize: NSSize = symbol == nil ? .zero : NSSize(width: side, height: side)
        var textWidth = max(labelWidth, valueWidth)
        if presentation.effectiveWidth == .fixed {
            // Content wider than the fixed column still grows it: a clipped
            // number is worse than a moved one.
            textWidth = max(textWidth, CGFloat(presentation.effectiveFixedWidth))
        }
        let chrome = stackedHorizontalPadding * 2 + symbolSize.width
            + (symbolSize.width > 0 && textWidth > 0 ? stackedSymbolGap : 0)
        // The floor the controller keeps for this item: once it has needed a
        // width, it keeps it rather than shrinking back and shoving its
        // neighbours around again.
        textWidth = max(textWidth, minimumWidth - chrome)
        let width = chrome + textWidth
        let alignment = presentation.effectiveAlignment

        let image = NSImage(
            size: NSSize(width: max(width, 1), height: height), flipped: true
        ) { _ in
            var x = stackedHorizontalPadding
            if let symbol {
                symbol.draw(
                    in: NSRect(
                        x: x, y: (height - symbolSize.height) / 2,
                        width: symbolSize.width, height: symbolSize.height
                    )
                )
                x += symbolSize.width + (textWidth > 0 ? stackedSymbolGap : 0)
            }
            // Both rows share one origin so they line up on the left, and the
            // block is centred in whatever height the bar actually has. Each
            // row is placed by the top of its capitals, so the leading the
            // line box would have added does not push the type down or shrink
            // it.
            var capTop = ((height - (labelInk + gap + valueInk)) / 2).rounded(.down)
            if !top.isEmpty {
                let dx = alignedOffset(labelWidth, in: textWidth, alignment)
                label.draw(at: NSPoint(x: x + dx, y: capTop - capInset(of: labelFont)))
                capTop += labelInk + gap
            }
            if !bottom.isEmpty {
                let dx = alignedOffset(valueWidth, in: textWidth, alignment)
                value.draw(at: NSPoint(x: x + dx, y: capTop - capInset(of: valueFont)))
            }
            return true
        }
        image.isTemplate = entry.tint == nil
        return image
    }

    /// What this entry will look like in the bar, drawn the same way the bar
    /// draws it.
    ///
    /// The settings pane shows this rather than describing it. "Label above
    /// the value" and "an SF Symbol name or an emoji" are hard to picture and
    /// easy to see, and a preview drawn by anything other than the real
    /// renderer would eventually start lying.
    static func previewImage(
        for entry: MenuBarEntry, height: CGFloat = NSStatusBar.system.thickness
    ) -> NSImage {
        let symbolName: String? = entry.iconOverride.map { $0.isEmpty ? nil : $0 }
            ?? entry.symbol
        let symbol = symbolName.flatMap {
            symbolImage(
                named: $0, describedAs: entry.name,
                tint: entry.tint.map(nsColor(for:))
            )
        }
        let glyph = symbol == nil ? textGlyph(for: entry) : nil
        if entry.style == .metrics || entry.style == .stacked {
            return drawnImage(entry, symbol: symbol, glyph: glyph, height: height)
        }
        let leading = leadingImage(entry, symbol: symbol, height: height)
        let chart = leading === symbol ? nil : leading

        let text = NSAttributedString(
            string: MenuBarPolicy.stripCell(entry, glyph: glyph),
            attributes: [
                .font: stripFont(for: entry.presentation),
                .foregroundColor: (entry.tint.map(nsColor(for:)) ?? .black)
                    .withAlphaComponent(entry.isStale ? staleOpacity : 1),
            ]
        )
        let textSize = text.size()
        let side = min(height - 4, 16)
        // A composed chart keeps its own width; a lone symbol is drawn square.
        let symbolSize: NSSize = leading == nil ? .zero
            : chart == nil ? NSSize(width: side, height: side)
            : NSSize(width: leading!.size.width, height: min(leading!.size.height, height))
        let gap = (symbolSize.width > 0 && textSize.width > 0) ? stackedSymbolGap : 0
        let width = stackedHorizontalPadding * 2 + symbolSize.width + gap + textSize.width

        let image = NSImage(size: NSSize(width: max(width, 1), height: height), flipped: true) { _ in
            var x = stackedHorizontalPadding
            if let leading {
                leading.draw(in: NSRect(
                    x: x, y: (height - symbolSize.height) / 2,
                    width: symbolSize.width, height: symbolSize.height
                ))
                x += symbolSize.width + gap
            }
            text.draw(at: NSPoint(x: x, y: (height - textSize.height) / 2))
            return true
        }
        image.isTemplate = entry.tint == nil
        return image
    }

    // MARK: - Drawing helpers

    /// The menu bar's own text size — matching it keeps a promoted widget from
    /// looking like a different app's status item.
    static let statusFont = NSFont.menuBarFont(ofSize: 0)
    /// The strip's own weight. Heavier than the menu bar's default text for
    /// the same reason the stacked value is: it is a reading, not a menu title.
    static let stripFont = NSFont.monospacedDigitSystemFont(
        ofSize: NSFont.menuBarFont(ofSize: 0).pointSize, weight: .medium
    )

    /// The strip font with an item's own weight and size choices applied.
    static func stripFont(for presentation: MenuBarPresentation) -> NSFont {
        guard presentation.weight != nil || presentation.size != nil else { return stripFont }
        let base = NSFont.menuBarFont(ofSize: 0).pointSize
        let delta: CGFloat = presentation.size == .small ? -1 : presentation.size == .large ? 1 : 0
        return NSFont.monospacedDigitSystemFont(
            ofSize: base + delta, weight: nsWeight(presentation.weight, default: .medium)
        )
    }

    static func color(for entry: MenuBarEntry) -> NSColor {
        guard let tint = entry.tint else {
            return entry.isStale ? .tertiaryLabelColor : .labelColor
        }
        // Stale is still stale: a frozen red is no more current than a frozen
        // black, so the colour survives and the dimming applies over it.
        let color = nsColor(for: tint)
        return entry.isStale ? color.withAlphaComponent(staleOpacity) : color
    }

    /// The system's idea of each name, so a tinted menu bar item matches the
    /// same widget's card and follows an accent-colour change.
    static func nsColor(for tint: MenuBarTint) -> NSColor {
        switch tint {
        case .accent: return .controlAccentColor
        case .good: return .systemGreen
        case .warning: return .systemOrange
        case .danger: return .systemRed
        case .secondary: return .secondaryLabelColor
        }
    }
}

private extension Array {
    subscript(cluster index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
