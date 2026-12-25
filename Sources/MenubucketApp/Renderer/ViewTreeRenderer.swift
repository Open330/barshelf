import MenubucketCore
import SwiftUI

// MARK: - Action environment

/// Per-widget action context injected into the rendered tree so buttons can
/// route their `NodeAction` back to the runtime.
struct ActionContext {
    var widgetID: String = ""
    /// Runs an action; the second argument is the button's title, if it
    /// has words, so a failure can say what did not happen.
    var perform: (NodeAction, String?) -> Void = { _, _ in }
}

private struct ActionContextKey: EnvironmentKey {
    /// Made on request: the context holds a closure, so it is not a value
    /// to keep in shared storage.
    static var defaultValue: ActionContext { ActionContext() }
}

extension EnvironmentValues {
    var actionContext: ActionContext {
        get { self[ActionContextKey.self] }
        set { self[ActionContextKey.self] = newValue }
    }
}

// MARK: - Popup page activity environment

private struct WidgetContentIsActiveKey: EnvironmentKey {
    /// Standalone previews and pinned cards are active unless a pager marks
    /// their page inactive explicitly.
    static let defaultValue = true
}

private struct WidgetPinnedNowKey: EnvironmentKey {
    static let defaultValue: Date? = nil
}

private struct WidgetStillRenderKey: EnvironmentKey {
    static let defaultValue = false
}

private struct WidgetCardScrollsKey: EnvironmentKey {
    static let defaultValue = false
}

private struct ButtonLabelsStayOneLineKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Buttons keep their label on one line, its type shrinking back at
    /// most to the Default size when the card is too narrow, rather than
    /// wrapping it ("Reconnect / now"): a row's stacked fallback.
    var buttonLabelsStayOneLine: Bool {
        get { self[ButtonLabelsStayOneLineKey.self] }
        set { self[ButtonLabelsStayOneLineKey.self] = newValue }
    }
}

extension EnvironmentValues {
    /// A fixed "now" for host-side clocks (countdowns). Only recorded
    /// demos set it (`landing-media`), so a frame shows the moment its data
    /// was staged at rather than whenever it happened to be rendered.
    var widgetPinnedNow: Date? {
        get { self[WidgetPinnedNowKey.self] }
        set { self[WidgetPinnedNowKey.self] = newValue }
    }

    /// True when the tree is drawn to a still image (`ImageRenderer`:
    /// registry previews, landing media), where a scroll view draws nothing.
    var widgetStillRender: Bool {
        get { self[WidgetStillRenderKey.self] }
        set { self[WidgetStillRenderKey.self] = newValue }
    }

    /// True inside a card that already scrolls its content (a fixed height,
    /// a pinned card): lists there fill the card instead of capping.
    var widgetCardScrolls: Bool {
        get { self[WidgetCardScrollsKey.self] }
        set { self[WidgetCardScrollsKey.self] = newValue }
    }

    /// False for pages kept in the horizontal pager only for swipe layout.
    /// Side-effectful/render-loop leaves use it to suspend offscreen work.
    var widgetContentIsActive: Bool {
        get { self[WidgetContentIsActiveKey.self] }
        set { self[WidgetContentIsActiveKey.self] = newValue }
    }
}

// MARK: - Remote image environment

private struct RemoteImageHostsKey: EnvironmentKey {
    static let defaultValue: [String] = []
}

private struct LocalFileReadPathsKey: EnvironmentKey {
    static let defaultValue: [String] = []
}

extension EnvironmentValues {
    /// The rendering widget's `permissions.network` allowlist. `url` image
    /// nodes only load when their host matches an entry — the default (empty)
    /// blocks all remote images, so an un-injected tree (builder preview,
    /// screenshots) falls back to monograms and never touches the network.
    var remoteImageHosts: [String] {
        get { self[RemoteImageHostsKey.self] }
        set { self[RemoteImageHostsKey.self] = newValue }
    }

    /// The rendering widget's `permissions.readPaths` allowlist. Empty is
    /// deliberately deny-all for previews and other un-injected trees.
    var localFileReadPaths: [String] {
        get { self[LocalFileReadPathsKey.self] }
        set { self[LocalFileReadPathsKey.self] = newValue }
    }
}

// MARK: - Appearance environment (R12)

private struct WidgetAppearanceKey: EnvironmentKey {
    static let defaultValue = WidgetAppearance()
}

extension EnvironmentValues {
    /// Effective theming for the widget currently being rendered. The default
    /// is neutral (`WidgetAppearance()`), so an un-injected tree renders exactly
    /// as it did before theming existed. The popup injects
    /// `prefs.effectiveAppearance(for:)` here.
    var widgetAppearance: WidgetAppearance {
        get { self[WidgetAppearanceKey.self] }
        set { self[WidgetAppearanceKey.self] = newValue }
    }
}

extension WidgetAppearance {
    /// App-side mapping of the `accent` string to a SwiftUI color. Returns nil
    /// for an absent/unrecognized value so callers fall back to the system
    /// accent — which keeps neutral appearance pixel-identical to today.
    var accentColor: Color? {
        guard let accent = accent?.trimmingCharacters(in: .whitespaces),
              !accent.isEmpty else { return nil }
        if accent.hasPrefix("#") { return Color(hex: accent) }
        switch accent.lowercased() {
        case "default": return nil
        case "blue": return .blue
        case "purple": return .purple
        case "pink": return .pink
        case "red": return .red
        case "orange": return .orange
        case "yellow": return .yellow
        case "green": return .green
        case "gray", "grey": return .gray
        default: return nil
        }
    }
}

extension Color {
    /// Parses `"#RRGGBB"` (case-insensitive, `#` optional). Nil on malformed input.
    init?(hex: String) {
        var string = hex
        if string.hasPrefix("#") { string.removeFirst() }
        guard string.count == 6, let value = UInt32(string, radix: 16) else { return nil }
        self.init(
            .sRGB,
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}

// MARK: - Renderer

/// Recursive UINode → SwiftUI renderer (v0).
struct ViewTreeRenderer: View {
    let node: UINode

    var body: some View {
        NodeView(node: node)
            .wordBreakingTypesetting()
    }
}

private struct IdentifiedNode: Identifiable {
    let id: String
    let node: UINode
}

/// Stable identity: prefer explicit node `id`, fall back to positional index.
private func identified(_ nodes: [UINode]) -> [IdentifiedNode] {
    zip(siblingIDs(nodes), nodes).map(IdentifiedNode.init)
}

/// One id per node, all different: rows of a widget can name the same id
/// ("row-success" twice), and `ForEach` then draws one in place of another.
func siblingIDs(_ nodes: [UINode]) -> [String] {
    var used: Set<String> = []
    var repeats: [String: Int] = [:]
    return nodes.enumerated().map { index, node in
        let base = node.id ?? "#\(index)"
        var id = base
        while !used.insert(id).inserted {
            repeats[base, default: 1] += 1
            id = "\(base)#\(repeats[base]!)"
        }
        return id
    }
}

struct NodeChildrenView: View {
    let nodes: [UINode]
    /// Texts among these keep at least their full one-line width (a row
    /// already chosen because all of it fits); a `widthFill` text still
    /// takes the room left over (see `WholeText`).
    var textsWhole = false
    /// Texts among these may wrap between words but are never offered
    /// less than their widest word (see `WordSafeText`).
    var textsWordSafe = false
    /// Buttons among these keep their full one-line label (a row already
    /// chosen because they fit).
    var buttonsWhole = false

    var body: some View {
        ForEach(identified(nodes)) { item in
            child(item.node)
                .fixedSize(horizontal: buttonsWhole && item.node.type == "button" && item.node.hidden != true,
                           vertical: false)
                // A spacer takes only the room the parts beside it leave:
                // a stack shares out its width evenly first, and a value
                // held to one line was cut ("this Mac o…", "2026.11.2 →
                // 2026.…") beside a spacer standing wide.
                .layoutPriority(item.node.type == "spacer" ? -1 : 0)
        }
    }

    @ViewBuilder
    private func child(_ node: UINode) -> some View {
        // A hidden part stays an empty view: wrapped in a layout it would
        // become a zero-size part the stack still spaces around.
        if node.hidden == true {
            NodeView(node: node)
        } else if textsWhole, node.type == "text" {
            WholeText { NodeView(node: node) }
        } else if textsWordSafe, node.type == "text", let probes = WordSafeText.probes(for: node) {
            WordSafeText {
                ZStack {
                    ForEach(Array(probes.enumerated()), id: \.offset) { _, probe in
                        NodeView(node: probe).fixedSize()
                    }
                }
                .hidden()
                .accessibilityHidden(true)
                NodeView(node: node)
            }
        } else {
            NodeView(node: node)
        }
    }
}

/// A text that never goes under its one-line width, like
/// `.fixedSize(horizontal: true, vertical: false)`, but that still grows
/// past it when it fills (`widthFill`): a fixed size would pull a filled
/// label in to its words and the badge or button after it with it.
struct WholeText: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let text = subviews.first else { return .zero }
        let ideal = text.sizeThatFits(ProposedViewSize(width: nil, height: proposal.height))
        guard let proposed = proposal.width else { return ideal }
        let width = max(ideal.width, text.sizeThatFits(ProposedViewSize(width: proposed, height: proposal.height)).width)
        return CGSize(width: width, height: text.sizeThatFits(ProposedViewSize(width: width, height: proposal.height)).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
    }
}

/// A text that wraps only between words: it is never laid out narrower
/// than its widest word (the first subview, a hidden copy of each word
/// drawn as the text is), or than a third of its one-line width (about
/// three lines), and that is also its ideal width, so a `ViewThatFits`
/// takes the row it sits in only when every word can stay whole and the
/// text stays a few lines. Up to its full one-line width it takes what it
/// is offered.
struct WordSafeText: Layout {
    /// The text node once per word, drawn the same way (a hero number
    /// too), so the widest is the narrowest the text may go (a single word
    /// stays whole too); nil when the text has no words.
    static func probes(for node: UINode) -> [UINode]? {
        let words = Array(Set(words(TextGlue.keepingValuesWhole(node.text ?? "")))).sorted()
        guard !words.isEmpty else { return nil }
        return words.map { word in
            var probe = node
            probe.text = word
            probe.lineLimit = 1
            probe.action = nil
            probe.drag = nil
            probe.help = nil
            probe.accessibility = nil
            probe.id = nil
            return probe
        }
    }

    /// The runs between spaces and line breaks; a no-break space ("3 h")
    /// stays inside its word, as it does when the text wraps.
    static func words(_ text: String) -> [String] {
        text.components(separatedBy: TextGlue.breakingSpaces).filter { !$0.isEmpty }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count == 2 else { return .zero }
        let text = subviews[1]
        let width = width(for: proposal.width, subviews: subviews)
        let height = text.sizeThatFits(ProposedViewSize(width: width, height: proposal.height)).height
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        subviews[0].place(at: bounds.origin, proposal: .zero)
        subviews[1].place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
    }

    /// The most lines a label beside a button wraps to before the button
    /// goes under it instead: a sentence beside "Unlock" in a half-width
    /// card otherwise stood as a column of one or two words a line.
    static let maximumLines: CGFloat = 3

    private func width(for proposed: CGFloat?, subviews: Subviews) -> CGFloat {
        let full = subviews[1].sizeThatFits(.unspecified).width
        let word = min(max(subviews[0].sizeThatFits(.unspecified).width, (full / Self.maximumLines).rounded(.up)), full)
        guard let proposed else { return word }
        // What the text takes of the offer: up to its one line, or all of
        // it when it fills (`widthFill`).
        return max(subviews[1].sizeThatFits(ProposedViewSize(width: proposed, height: nil)).width, word)
    }
}

/// Keeps a value with its unit when a widget's text wraps: "3 h 10 min"
/// may break between "3 h" and "10 min", never between "3" and "h"; "Nov
/// 28" stays together; and a " · " separator never starts a line (that
/// it does not end one either is `SeparatedText`'s: it breaks where a
/// separator was, when it can); a Korean unit stays with its number
/// ("3시간 10 / 분" before). Only how the text is drawn changes (no-break
/// spaces and word joiners); what the widget wrote, and what VoiceOver
/// reads, stays the same.
///
/// That Korean breaks only between words is `typesettingLanguage`'s, not
/// the glue's: SwiftUI sets Hangul by the Korean line-breaking rules when
/// the text's language resolves to Korean (an app running in Korean), and
/// those break between any two syllables ("만료되었습 / 니다") and ignore a
/// word joiner.
enum TextGlue {
    static let noBreakSpace: Character = "\u{00A0}"
    static let wordJoiner: Character = "\u{2060}"

    /// The language widget and app text is set in when the app runs in
    /// Korean (`setsKoreanByWords`): undetermined, so Hangul breaks between
    /// words. It is only typesetting: what VoiceOver reads, and in which
    /// voice, is unchanged.
    static let typesettingLanguage = Locale.Language(identifier: "und")

    /// Whether the app runs in Korean (its first preferred language, or
    /// the localization it resolved to). Only then is text set in
    /// `typesettingLanguage`: in any other language the text keeps its
    /// own rules, which Japanese and Chinese need for punctuation and
    /// word breaks, and Thai and Arabic for line spacing.
    static let setsKoreanByWords: Bool = isKorean(
        preferredLanguage: Locale.preferredLanguages.first,
        localization: Bundle.main.preferredLocalizations.first
    )

    static func isKorean(preferredLanguage: String?, localization: String?) -> Bool {
        [preferredLanguage, localization].contains { code in
            guard let code else { return false }
            return Locale.Language(identifier: code).languageCode == .korean
        }
    }

    /// The spaces a line may break at: every white space but the no-break
    /// ones (U+00A0, U+2007, U+202F, U+2060).
    static let breakingSpaces: CharacterSet = CharacterSet.whitespacesAndNewlines
        .subtracting(CharacterSet(charactersIn: "\u{00A0}\u{2007}\u{202F}\u{2060}"))

    /// Month names a day number follows ("Nov 28", "December 3").
    private static let months: Set<String> = [
        "jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "sept", "oct", "nov", "dec",
        "january", "february", "march", "april", "june", "july", "august", "september",
        "october", "november", "december",
    ]

    static func keepingValuesWhole(_ text: String) -> String {
        guard text.contains(" ") || text.unicodeScalars.contains(where: isHangul) else { return text }
        let characters = Array(text)
        var out: [Character] = []
        out.reserveCapacity(characters.count + 4)
        for (index, character) in characters.enumerated() {
            let before = index > 0 ? characters[index - 1] : nil
            let after = index + 1 < characters.count ? characters[index + 1] : nil
            if character == " ", let before, let after,
               (before.isNumber && joinsANumber(after)) || after == "·"
                || (after.isNumber && endsWithMonth(characters, before: index)) {
                out.append(noBreakSpace)
                continue
            }
            // "3시간", "10분": no break between a number and the Korean
            // unit written right after it.
            if let before, isHangul(character), before.isNumber {
                out.append(wordJoiner)
            }
            out.append(character)
        }
        return String(out)
    }

    /// What may follow a number as its unit: a word ("h", "min", "MB",
    /// "seconds", "시간") or a sign ("°", "%", "µg").
    private static func joinsANumber(_ character: Character) -> Bool {
        character.isLetter || "°%‰µ′″".contains(character)
    }

    private static func isHangul(_ character: Character) -> Bool {
        character.unicodeScalars.count == 1 && character.unicodeScalars.first.map(isHangul) == true
    }

    private static func isHangul(_ scalar: Unicode.Scalar) -> Bool {
        (0xAC00...0xD7A3).contains(scalar.value)
    }

    /// Whether the word ending just before `index` is a month name.
    private static func endsWithMonth(_ characters: [Character], before index: Int) -> Bool {
        var start = index
        while start > 0, characters[start - 1].isLetter { start -= 1 }
        guard start < index, start == 0 || !characters[start - 1].isLetter else { return false }
        return months.contains(String(characters[start..<index]).lowercased())
    }
}

extension View {
    /// In an app running in Korean, sets every text inside in
    /// `TextGlue.typesettingLanguage`, so Hangul breaks between words;
    /// in any other language it changes nothing. Applied once at each
    /// root: a widget's view tree, the popovers, the Hub, Onboarding, the
    /// Dock and the panels.
    func wordBreakingTypesetting() -> some View {
        typesettingLanguage(TextGlue.typesettingLanguage, isEnabled: TextGlue.setsKoreanByWords)
    }
}

/// Holds its content off the trailing edge by `inset`, but never so far
/// that the content is left narrower than `minimumWidth`: then the inset
/// gives way first.
struct TrailingInset: Layout {
    var inset: CGFloat
    var minimumWidth: CGFloat

    static func contentWidth(for width: CGFloat, inset: CGFloat, minimum: CGFloat) -> CGFloat {
        max(min(width, minimum), width - inset)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        guard let width = proposal.width else {
            let ideal = content.sizeThatFits(ProposedViewSize(width: nil, height: proposal.height))
            return CGSize(width: ideal.width + inset, height: ideal.height)
        }
        let inner = Self.contentWidth(for: width, inset: inset, minimum: minimumWidth)
        let size = content.sizeThatFits(ProposedViewSize(width: inner, height: proposal.height))
        return CGSize(width: width, height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let inner = Self.contentWidth(for: bounds.width, inset: inset, minimum: minimumWidth)
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: inner, height: bounds.height))
    }
}

/// A text made of parts joined by " · " ("µg/m³ · Good", "US AQI 47 ·
/// EU AQI 46 · 04:00"), drawn so that no line starts or ends with a
/// separator: when it does not fit on one line, a line break takes the
/// place of a separator instead of wrapping after it.
enum SeparatedText {
    static let separator = " · "

    /// The ways of drawing `text`, in the order to try them: on one line,
    /// then broken at one separator (as much as possible on the first
    /// line), then at two, … then, when none fits, as written, wrapping
    /// as any text does. A way with more lines than `lineLimit` is left
    /// out: it would cut what follows ("Work / Docs…" for "Work · Docs ·
    /// Update the onboarding guide" held to two lines). A separator
    /// between two numbers ("3 · 4") is not a place to break. Nil for a
    /// text with no separator, or with so many that trying each way
    /// costs more than it is worth (it is then drawn as written).
    static func variants(_ text: String, lineLimit: Int? = nil) -> [String]? {
        guard !text.contains("\n") else { return nil }
        var parts: [String] = []
        for part in text.components(separatedBy: separator) {
            if let last = parts.last, isBareNumber(last.split(separator: " ").last),
               isBareNumber(part.split(separator: " ").first) {
                parts[parts.count - 1] = last + separator + part
            } else {
                parts.append(part)
            }
        }
        let joints = parts.count - 1
        guard (1...4).contains(joints), !parts.contains(where: { $0.trimmingCharacters(in: .whitespaces).isEmpty })
        else { return nil }
        let breaks = (0..<(1 << joints)).sorted { a, b in
            let (ca, cb) = (a.nonzeroBitCount, b.nonzeroBitCount)
            if ca != cb { return ca < cb }
            // Fewer, later breaks first: the first lines hold the most.
            return a < b
        }
        let ways = breaks
            .filter { lineLimit == nil || $0.nonzeroBitCount + 1 <= lineLimit! }
            .map { mask in
                var out = parts[0]
                for joint in 0..<joints {
                    out += (mask & (1 << (joints - 1 - joint))) != 0 ? "\n" : separator
                    out += parts[joint + 1]
                }
                return out
            }
        return ways + [text]
    }

    /// "3", "4.5", "1,200": a number with nothing after it ("04:00" and
    /// "3h" are readings of their own).
    private static func isBareNumber(_ word: Substring?) -> Bool {
        guard let word, !word.isEmpty, word.first?.isNumber == true else { return false }
        return word.allSatisfy { $0.isNumber || $0 == "." || $0 == "," }
    }
}

/// VoiceOver reads a text as the widget wrote it, not with the no-break
/// spaces and word joiners `TextGlue` draws it with. A widget's own
/// accessibility label, applied around the node, still wins.
struct SpokenAsWritten: ViewModifier {
    let node: UINode

    func body(content: Content) -> some View {
        let text = node.text ?? ""
        if node.effectiveAccessibilityLabel == nil, TextGlue.keepingValuesWhole(text) != text {
            content.accessibilityLabel(Text(verbatim: text))
        } else {
            content
        }
    }
}

/// A label–spacer–value row (`NodeView.rowSplit`), laid out as one of:
/// - one line, the value at the trailing edge, when all of it fits;
/// - a row held to one line (`mayStack` false: a container, a process at
///   Default) keeps it: the label gives way and the value stays whole,
///   or as whole as a third of the row left to the label allows;
/// - at Default (`labelMayTruncate`), the label wrapped beside a whole
///   value when that leaves the label at least half the row and every
///   word of it (a long reminder title beside "Tomorrow");
/// - else the value under the label, so neither is cut to "Pay…  Overd…"
///   or "Confirm the / dentist an…  Tomorrow".
///
/// Subviews: an optional leading mark (an image, `hasMark`) that stays
/// beside the label, then the label, then the value, then an optional
/// hidden copy of the label with no line limit (`hasProbe`) to tell
/// whether the label would be cut beside the value.
struct LabelValueRow: Layout {
    var spacing: CGFloat
    var lineGap: CGFloat
    var labelMayTruncate: Bool
    var mayStack = true
    var hasMark = false
    var hasProbe = false
    /// One of a list whose rows stack together (`RowShapeGroup`): the
    /// value goes under the label at any width. Its ideal size stays the
    /// one-line row, which is how the list tells whether all of it fits.
    var stacks = false
    /// A label held to one line (`lineLimit` 1): beside a value it does
    /// not fit with, it is cut.
    var labelHeldToOneLine = false
    /// Report as the ideal width the narrowest at which the row keeps its
    /// own shape (`shapeKeepingWidth`) instead of the one-line row's: how
    /// a list tells whether this row would stack or cut its label.
    var idealIsShapeKeepingWidth = false

    enum Mode: Equatable { case oneLine, labelTruncates, stacked }

    /// Which layout a row takes: `available` is the width after the mark,
    /// `label` and `value` the one-line widths of each.
    static func mode(available: CGFloat, label: CGFloat, value: CGFloat, spacing: CGFloat,
                     labelMayTruncate: Bool, mayStack: Bool = true) -> Mode {
        if label + spacing + value <= available + 0.5 { return .oneLine }
        if !mayStack { return .labelTruncates }
        if labelMayTruncate, available - spacing - value >= min(label, available / 2) { return .labelTruncates }
        return .stacked
    }

    /// The width a value held to one line takes beside its label: all of
    /// it, unless that leaves the label less than a third of the row (a
    /// long server address beside "Server").
    static func oneLineValueWidth(available: CGFloat, label: CGFloat, value: CGFloat, spacing: CGFloat) -> CGFloat {
        max(0, min(value, available - spacing - min(label, available / 3)))
    }

    private struct Parts {
        var mark: LayoutSubview?
        var label: LayoutSubview
        var value: LayoutSubview
        var probe: LayoutSubview?
    }

    private func parts(_ subviews: Subviews) -> Parts? {
        let expected = 2 + (hasMark ? 1 : 0) + (hasProbe ? 1 : 0)
        guard subviews.count == expected else { return nil }
        let start = hasMark ? 1 : 0
        return Parts(mark: hasMark ? subviews[0] : nil, label: subviews[start], value: subviews[start + 1],
                     probe: hasProbe ? subviews[start + 2] : nil)
    }

    /// Whether the label, wrapped in `width`, keeps every word: its
    /// unlimited copy is no taller there than it is.
    private func labelStaysWhole(_ parts: Parts, width: CGFloat) -> Bool {
        guard let probe = parts.probe else { return true }
        let proposal = ProposedViewSize(width: width, height: nil)
        return probe.sizeThatFits(proposal).height <= parts.label.sizeThatFits(proposal).height + 0.5
    }

    private struct Frames {
        var mark: CGRect?
        var label: CGRect
        var value: CGRect
        var size: CGSize
    }

    private func frames(_ parts: Parts, width proposed: CGFloat?) -> Frames {
        let markSize = parts.mark?.sizeThatFits(.unspecified) ?? .zero
        let indent = parts.mark == nil ? 0 : markSize.width + spacing
        let label = parts.label.sizeThatFits(.unspecified)
        let value = parts.value.sizeThatFits(.unspecified)
        guard let proposed else {
            let height = max(markSize.height, label.height, value.height)
            return Frames(
                mark: parts.mark.map { _ in CGRect(x: 0, y: (height - markSize.height) / 2, width: markSize.width, height: markSize.height) },
                label: CGRect(x: indent, y: (height - label.height) / 2, width: label.width, height: label.height),
                value: CGRect(x: indent + label.width + spacing, y: (height - value.height) / 2, width: value.width, height: value.height),
                size: CGSize(width: indent + label.width + spacing + value.width, height: height)
            )
        }
        let available = max(0, proposed - indent)
        var mode = Self.mode(available: available, label: label.width, value: value.width, spacing: spacing,
                             labelMayTruncate: labelMayTruncate, mayStack: mayStack)
        if mode == .labelTruncates, mayStack,
           !labelStaysWhole(parts, width: max(0, available - spacing - value.width)) {
            mode = .stacked
        }
        if stacks, mayStack { mode = .stacked }
        switch mode {
        case .oneLine, .labelTruncates:
            let valueWidth = mayStack
                ? min(value.width, available)
                : Self.oneLineValueWidth(available: available, label: label.width, value: value.width, spacing: spacing)
            let labelWidth = max(0, min(label.width, available - spacing - valueWidth))
            let labelHeight = parts.label.sizeThatFits(ProposedViewSize(width: labelWidth, height: nil)).height
            let valueHeight = valueWidth < value.width
                ? parts.value.sizeThatFits(ProposedViewSize(width: valueWidth, height: nil)).height : value.height
            let height = max(markSize.height, labelHeight, valueHeight)
            return Frames(
                mark: parts.mark.map { _ in CGRect(x: 0, y: (height - markSize.height) / 2, width: markSize.width, height: markSize.height) },
                label: CGRect(x: indent, y: (height - labelHeight) / 2, width: labelWidth, height: labelHeight),
                value: CGRect(x: proposed - valueWidth, y: (height - valueHeight) / 2, width: valueWidth, height: valueHeight),
                size: CGSize(width: proposed, height: height)
            )
        case .stacked:
            let labelHeight = parts.label.sizeThatFits(ProposedViewSize(width: available, height: nil)).height
            let valueWidth = min(value.width, available)
            let valueHeight = parts.value.sizeThatFits(ProposedViewSize(width: valueWidth, height: nil)).height
            // The mark sits on the label's first line, as in a
            // first-text-baseline stack.
            let labelBaseline = parts.label.dimensions(in: ProposedViewSize(width: available, height: nil))[VerticalAlignment.firstTextBaseline]
            let markBaseline = parts.mark?.dimensions(in: .unspecified)[VerticalAlignment.firstTextBaseline] ?? 0
            let markY = labelBaseline - markBaseline
            let top = max(0, -markY)
            let labelRect = CGRect(x: indent, y: top, width: available, height: labelHeight)
            let valueRect = CGRect(x: indent, y: labelRect.maxY + lineGap, width: valueWidth, height: valueHeight)
            let markRect = parts.mark.map { _ in
                CGRect(x: 0, y: top + markY, width: markSize.width, height: markSize.height)
            }
            let height = max(valueRect.maxY, markRect?.maxY ?? 0)
            return Frames(mark: markRect, label: labelRect, value: valueRect, size: CGSize(width: proposed, height: height))
        }
    }

    /// The narrowest width at which the row, on its own, keeps its value
    /// beside its label with the label whole: on one line, or (at
    /// Default) with the label wrapped beside the value, every word kept
    /// ("Confirm the dentist / appointment  Nov 28"). Narrower, the row
    /// puts its value under its label or cuts its label ("Downloa…
    /// Folder"), and then its list stacks together (`RowShapeGroup`).
    private func shapeKeepingWidth(_ parts: Parts) -> CGFloat {
        let indent = parts.mark.map { $0.sizeThatFits(.unspecified).width + spacing } ?? 0
        let label = parts.label.sizeThatFits(.unspecified).width
        let value = parts.value.sizeThatFits(.unspecified).width
        let oneLine = label + spacing + value
        // Only a label that may wrap beside its value keeps it there.
        guard mayStack, labelMayTruncate, !labelHeldToOneLine else { return indent + oneLine }
        // Narrower than this the label would not keep half the row
        // (`mode`), and the value goes under.
        var low = 2 * (spacing + value)
        var high = oneLine
        guard low < high else { return indent + oneLine }
        func keeps(_ available: CGFloat) -> Bool { labelStaysWhole(parts, width: max(0, available - spacing - value)) }
        if keeps(low) { return indent + low }
        while high - low > 0.5 {
            let middle = (low + high) / 2
            if keeps(middle) { high = middle } else { low = middle }
        }
        return indent + high
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let parts = parts(subviews) else { return .zero }
        if proposal.width == nil, idealIsShapeKeepingWidth {
            let width = shapeKeepingWidth(parts)
            return CGSize(width: width, height: frames(parts, width: width).size.height)
        }
        return frames(parts, width: proposal.width).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let parts = parts(subviews) else { return }
        let frames = frames(parts, width: bounds.width)
        func place(_ view: LayoutSubview, _ rect: CGRect) {
            view.place(at: CGPoint(x: bounds.minX + rect.minX, y: bounds.minY + rect.minY),
                       proposal: ProposedViewSize(width: rect.width, height: rect.height))
        }
        if let mark = parts.mark, let rect = frames.mark { place(mark, rect) }
        place(parts.label, frames.label)
        place(parts.value, frames.value)
        parts.probe?.place(at: bounds.origin, proposal: .zero)
    }
}

/// The rows of one list take one shape: when a label–value row of a
/// stack would, on its own, put its value under its label or cut its
/// label, every such row of it puts its value under its label, rather
/// than a list mixing "Finder  App", "Notes / Favorite app" and
/// "Downloa…  Folder". A label wrapped whole beside its value (a long
/// reminder beside its date) stacks nothing. A row on its own keeps its
/// own layout (`LabelValueRow`). Applied to each stack of nodes (a
/// `vstack`, `list`, `section`, `card`, a `scroll`'s `children`); a stack
/// inside it is a list of its own.
struct RowShapeGroup: ViewModifier {
    /// What a stack's rows report: how many label–value rows that may
    /// stack it has, and whether any of them would stack or cut its label.
    struct Report: Equatable {
        var rows = 0
        var stacks = false
    }

    struct Key: PreferenceKey {
        static let defaultValue = Report()
        static func reduce(value: inout Report, nextValue: () -> Report) {
            let next = nextValue()
            value.rows += next.rows
            value.stacks = value.stacks || next.stacks
        }
    }

    /// What the stack tells its rows: they are a list (two or more), and
    /// whether they all stack.
    struct Decision: Equatable {
        var grouped = false
        var stacks = false
    }

    @State private var report = Report()
    /// The list around this stack's, if any.
    @Environment(\.rowShape) private var outer

    /// A stack of two or more rows is a list; one with fewer (a list item
    /// holding its row) leaves its row to the list around it.
    static func isList(_ report: Report) -> Bool { report.rows >= 2 }

    static func decision(for report: Report, outer: Decision) -> Decision {
        guard isList(report) else { return outer }
        return Decision(grouped: true, stacks: report.stacks)
    }

    func body(content: Content) -> some View {
        content
            .environment(\.rowShape, Self.decision(for: report, outer: outer))
            .onPreferenceChange(Key.self) { report = $0 }
            // A list of its own is not one of the rows of the one around it.
            .transformPreference(Key.self) { if Self.isList($0) { $0 = Report() } }
    }
}

private struct RowShapeEnvironmentKey: EnvironmentKey {
    static let defaultValue = RowShapeGroup.Decision()
}

extension EnvironmentValues {
    var rowShape: RowShapeGroup.Decision {
        get { self[RowShapeEnvironmentKey.self] }
        set { self[RowShapeEnvironmentKey.self] = newValue }
    }
}

struct NodeView: View {
    let node: UINode
    @Environment(\.actionContext) private var actionContext
    @Environment(\.widgetAppearance) private var appearance
    @Environment(\.localFileReadPaths) private var localFileReadPaths
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.cardTextSize) private var textSize
    @Environment(\.buttonLabelsStayOneLine) private var buttonLabelsStayOneLine
    @Environment(\.rowShape) private var rowShape

    /// Custom accent color, or nil when the widget uses the system accent.
    private var accentOverride: Color? { appearance.accentColor }
    /// The accent to draw with: custom when set, else the system accent (so a
    /// neutral appearance is unchanged).
    private var effectiveAccent: Color { appearance.accentColor ?? .accentColor }
    /// Compact density shrinks paddings, spacing and text ≈15%. Regular = 1.0
    /// so a neutral appearance renders identically.
    private var compact: Bool { appearance.density == .compact }
    private var scale: CGFloat { compact ? Typography.compactScale : 1 }

    var body: some View {
        nodeBody
    }

    /// A row of only buttons and spacers (an action row): the horizontal
    /// alignment its buttons keep when they no longer fit side by side and
    /// stack instead (centred between two spacers, trailing after one).
    /// Nil for any other row.
    static func actionRow(_ row: UINode) -> HorizontalAlignment? {
        guard let children = row.children?.filter({ $0.hidden != true }),
              children.contains(where: { $0.type == "button" }),
              children.allSatisfy({ $0.type == "spacer" || $0.type == "button" })
        else { return nil }
        let leads = children.first?.type == "spacer"
        let trails = children.last?.type == "spacer"
        switch (leads, trails) {
        case (true, true): return .center
        case (true, false): return .trailing
        default: return .leading
        }
    }

    /// Whether an action row's stacked buttons span the row (it has a
    /// spacer to place them by) or follow their parent's alignment.
    static func actionRowFillsWidth(_ row: UINode) -> Bool {
        row.children?.contains { $0.type == "spacer" && $0.hidden != true } == true
    }

    /// A row with a text beside a button, or one that is tapped (the row
    /// or one of its parts), made only of texts, images, badges, buttons
    /// and spacers: the parts it stacks into when its words cannot all stay
    /// whole on one line. A leading image stays beside the rest; the parts
    /// before the first spacer form the first line, the rest the second.
    /// Nil for any other row (`rowSplit` and `actionRow` handle theirs), and
    /// for one whose label is held to one line (`lineLimit` 1: a process,
    /// a file in a list), which keeps truncating so a list stays even.
    static func actionSplit(
        _ node: UINode
    ) -> (mark: [UINode], leading: [UINode], trailing: [UINode], wrapping: [UINode], whole: [UINode])? {
        guard let all = node.children?.filter({ $0.hidden != true }) else { return nil }
        var children = all
        guard children.allSatisfy({ ["text", "image", "badge", "button", "spacer"].contains($0.type) }),
              children.contains(where: { $0.type == "text" }),
              node.action != nil || children.contains(where: { $0.type == "button" || $0.action != nil })
        else { return nil }
        var mark: [UINode] = []
        if children.first?.type == "image" { mark = [children.removeFirst()] }
        let parts: [UINode]
        let rest: [UINode]
        if let spacer = children.firstIndex(where: { $0.type == "spacer" }) {
            parts = Array(children[..<spacer])
            rest = Array(children[spacer...])
        } else {
            parts = Array(children.prefix(1))
            rest = Array(children.dropFirst())
        }
        let leading = parts.filter { $0.type != "spacer" }
        let trailing = rest.filter { $0.type != "spacer" }
        guard !leading.isEmpty, !trailing.isEmpty,
              !leading.contains(where: { $0.type == "text" && $0.lineLimit == 1 })
        else { return nil }
        // Side by side, the parts up to the spacer may wrap; the rest (a
        // value, a button) keeps its line. With no spacer, all may wrap.
        let cut = all.firstIndex(where: { $0.type == "spacer" }) ?? all.endIndex
        return (mark, leading, trailing, Array(all[..<cut]), Array(all[cut...]))
    }

    /// A `vstack` that opens with an `empty` placeholder (an error or
    /// empty state) centres what follows it, the detail line and actions,
    /// under the placeholder's centred words.
    static func centresUnderPlaceholder(_ node: UINode) -> Bool {
        node.children?.first(where: { $0.hidden != true })?.type == "empty"
    }

    /// An image's `height` or `width`: the box an SF Symbol is drawn in, in points,
    /// before the text-size step. Anything not a positive, finite number
    /// up to 200 pt is ignored.
    static func symbolBoxHeight(_ height: Double?) -> CGFloat? {
        guard let height, height.isFinite, height > 0, height <= 200 else { return nil }
        return CGFloat(height)
    }

    @ViewBuilder
    private var nodeBody: some View {
        // Explicit widget-author label (VoiceOver). When absent, keep the
        // default behavior of each leaf (decorative symbols, file-name
        // thumbnails, etc.).
        if node.hidden == true {
            EmptyView()
        } else if let label = node.effectiveAccessibilityLabel {
            decorated
                .accessibilityLabel(label)
                .modifier(NodeAccessibilityModifier(
                    hint: node.accessibility?.hint,
                    value: node.accessibility?.value
                ))
        } else {
            decorated
        }
    }

    @ViewBuilder
    private var decorated: some View {
        laidOut
            // Non-button nodes with an `action` become tappable as a whole
            // (e.g. a file row/tile opens on click), mirroring native lists.
            .modifier(NodeTapModifier(action: node.type == "button" ? nil : node.action))
            .modifier(NodeHelpModifier(text: node.help))
    }

    @ViewBuilder
    private var laidOut: some View {
        if let drag = node.drag,
           WidgetRuntime.filePathAllowed(drag.filePath, allowlist: localFileReadPaths) {
            // Drag-out surface: hand a file URL to Finder / other apps.
            content
                .modifier(NodeLayoutModifier(node: node))
                .onDrag { NSItemProvider(object: URL(fileURLWithPath: drag.filePath) as NSURL) }
        } else {
            content
                .modifier(NodeLayoutModifier(node: node))
        }
    }

    /// A row whose value moves under its label when the two do not fit
    /// side by side (`LabelValueRow`): a plain label–value `hstack` in a
    /// card, exactly a text, a spacer and a text (title … due date, name
    /// … value), with an optional leading image kept beside them.
    /// Returns those parts; nil outside a card (no `cardTextSize`: a
    /// gallery tile, a dock glance) and for anything else: a row
    /// with a button, a tapped part or a drag, a tap action on a row whose
    /// label may wrap (`actionSplit`'s), a second spacer, a hidden part,
    /// or an author's own `alignment` keeps the layout it was given.
    static func rowSplit(
        _ node: UINode, textSize: AppPreferences.CardTextSize?
    ) -> (mark: [UINode], leading: [UINode], trailing: [UINode], oneLine: Bool)? {
        // A `switch` that chose nothing leaves a `none` part: not a part.
        guard textSize != nil, var children = node.children?.filter({ $0.type != "none" }),
              node.alignment == nil, node.drag == nil, node.hidden != true,
              children.allSatisfy({ $0.action == nil && $0.drag == nil && $0.hidden != true })
        else { return nil }
        var mark: [UINode] = []
        if children.first?.type == "image" { mark = [children.removeFirst()] }
        guard children.map(\.type) == ["text", "spacer", "text"] else { return nil }
        // A tapped row is `actionSplit`'s, unless its label is held to one
        // line, which that leaves to a plain row: a shortcut in a list
        // ("No…  Fa-vorite app" at half width before).
        if node.action != nil, children[0].lineLimit != 1 { return nil }
        // At Default a list row whose value is held to one line (a
        // container's status, a server address: `lineLimit` 1) keeps that
        // line, so the list stays even; its label gives way and its value
        // stays whole ("Up 3 h…" before). A larger size still moves the
        // value under the label rather than cut either.
        let oneLine = Typography.cardScale(textSize) == 1 && children[2].lineLimit == 1
        return (mark, [children[0]], [children[2]], oneLine)
    }

    /// The label of a label–value row once more, unlimited and unseen:
    /// `LabelValueRow` measures it to tell whether the label wrapped
    /// beside the value would be cut ("Confirm the / dentist an…").
    static func wholeLabelProbe(_ label: UINode) -> UINode {
        var probe = label
        probe.lineLimit = nil
        probe.action = nil
        probe.drag = nil
        probe.help = nil
        probe.accessibility = nil
        probe.id = nil
        return probe
    }

    /// A label–spacer–value row (`rowSplit`'s parts): one line when all of
    /// it fits, the value at the trailing edge. Otherwise the value under
    /// the label (a leading mark kept beside them), never cut ("Pay…
    /// Overd…"). At Default a long label may still truncate beside a whole
    /// value when it keeps half the row; `stacks` puts the value under the
    /// label at any width (a list whose rows stack together).
    /// `measuresShape` makes the row's ideal width the narrowest at which
    /// it keeps its own shape (`LabelValueRow.shapeKeepingWidth`).
    private func labelValueRow(
        _ split: (mark: [UINode], leading: [UINode], trailing: [UINode], oneLine: Bool), stacks: Bool,
        measuresShape: Bool = false
    ) -> some View {
        let labelMayTruncate = Typography.cardScale(textSize) == 1
        let labelLineLimit = split.leading.first?.lineLimit
        // A label held to a few lines must keep every word beside the
        // value; one held to one line may give way (a file).
        let probes = labelMayTruncate && !split.oneLine && (!stacks || measuresShape) && (labelLineLimit ?? 1) > 1
        return LabelValueRow(
            spacing: (node.spacing ?? Spacing.stack) * scale,
            lineGap: Spacing.hair * scale,
            labelMayTruncate: labelMayTruncate,
            mayStack: !split.oneLine,
            hasMark: !split.mark.isEmpty,
            hasProbe: probes,
            stacks: stacks,
            labelHeldToOneLine: labelLineLimit == 1,
            idealIsShapeKeepingWidth: measuresShape
        ) {
            NodeChildrenView(nodes: split.mark)
            NodeChildrenView(nodes: split.leading)
            NodeChildrenView(nodes: split.trailing)
            if probes, let label = split.leading.first {
                NodeView(node: Self.wholeLabelProbe(label))
                    .hidden()
                    .accessibilityHidden(true)
            }
        }
    }

    /// A row of text with a hidden icon-only button (a quit button shown
    /// only for apps): the button, unhidden and inert, for the row to
    /// keep its height with. Nil for any other row.
    static func heldIconButton(_ row: UINode) -> UINode? {
        guard let children = row.children,
              children.contains(where: { $0.type == "text" && $0.hidden != true }),
              let button = children.first(where: {
                  $0.type == "button" && $0.hidden == true && $0.icon != nil && ($0.title ?? $0.text) == nil
              })
        else { return nil }
        var held = button
        held.hidden = nil
        held.action = nil
        held.help = nil
        held.accessibility = nil
        held.id = nil
        return held
    }

    /// `hstack` cross-axis alignment from the node's `alignment` hint.
    private var hstackAlignment: VerticalAlignment {
        switch node.alignment {
        case "top": return .top
        case "bottom": return .bottom
        case "baseline": return .firstTextBaseline
        default: return .center
        }
    }

    @ViewBuilder
    private var content: some View {
        switch UINode.KnownType(rawValue: node.type) {
        case .vstack:
            if Self.centresUnderPlaceholder(node) {
                VStack(alignment: .center, spacing: (node.spacing ?? Spacing.stack) * scale) {
                    NodeChildrenView(nodes: node.children ?? [])
                }
                .multilineTextAlignment(.center)
                .modifier(RowShapeGroup())
            } else {
                VStack(alignment: .leading, spacing: (node.spacing ?? Spacing.stack) * scale) {
                    NodeChildrenView(nodes: node.children ?? [])
                }
                .modifier(RowShapeGroup())
            }
        case .hstack:
            if let split = Self.rowSplit(node, textSize: textSize) {
                if split.oneLine {
                    // Held to one line: never stacks, so not one of a
                    // list's rows that stack together.
                    labelValueRow(split, stacks: false)
                } else {
                    // The one-line row when all of it fits; else the row
                    // with its label wrapped whole beside its value, when
                    // it can keep that; else the row that stacks or cuts
                    // its label. Which of them it is tells its list
                    // (`RowShapeGroup`) whether this row stacks: only the
                    // last does, and when any row of the list does, all of
                    // them do. A title wrapped beside its date stacks
                    // nothing.
                    ViewThatFits(in: .horizontal) {
                        labelValueRow(split, stacks: rowShape.stacks)
                            .preference(key: RowShapeGroup.Key.self, value: .init(rows: 1, stacks: false))
                        labelValueRow(split, stacks: rowShape.stacks, measuresShape: true)
                            .preference(key: RowShapeGroup.Key.self, value: .init(rows: 1, stacks: false))
                        labelValueRow(split, stacks: rowShape.grouped)
                            .preference(key: RowShapeGroup.Key.self, value: .init(rows: 1, stacks: true))
                    }
                }
            } else if let alignment = Self.actionRow(node) {
                // Buttons side by side with their whole labels when they
                // fit; otherwise one under another ("Re…  Try…" before).
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: hstackAlignment, spacing: (node.spacing ?? Spacing.stack) * scale) {
                        NodeChildrenView(nodes: node.children ?? [], buttonsWhole: true)
                    }
                    let stack = VStack(alignment: alignment, spacing: Spacing.xs * scale) {
                        NodeChildrenView(nodes: (node.children ?? []).filter { $0.type == "button" })
                    }
                    // Spacers place the stack across the row; with none it
                    // follows its parent (centred under a placeholder).
                    if Self.actionRowFillsWidth(node) {
                        stack.frame(maxWidth: .infinity, alignment: Alignment(horizontal: alignment, vertical: .center))
                    } else {
                        stack
                    }
                }
            } else if let split = Self.actionSplit(node) {
                // A label beside an action: one line when it all fits; the
                // label wrapping between words beside a whole button when
                // every word fits; else the action under the label. A word
                // is never cut ("Connec / ted") and a button keeps its
                // label ("R…").
                let spacing = (node.spacing ?? Spacing.stack) * scale
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: hstackAlignment, spacing: spacing) {
                        NodeChildrenView(nodes: node.children ?? [], textsWhole: true, buttonsWhole: true)
                    }
                    // The label wraps; a value after the spacer stays whole.
                    HStack(alignment: hstackAlignment, spacing: spacing) {
                        NodeChildrenView(nodes: split.wrapping, textsWordSafe: true, buttonsWhole: true)
                        NodeChildrenView(nodes: split.whole, textsWhole: true, buttonsWhole: true)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: spacing) {
                        NodeChildrenView(nodes: split.mark)
                        VStack(alignment: .leading, spacing: Spacing.xxs * scale) {
                            HStack(alignment: .firstTextBaseline, spacing: spacing) {
                                NodeChildrenView(nodes: split.leading)
                            }
                            HStack(alignment: .firstTextBaseline, spacing: spacing) {
                                NodeChildrenView(nodes: split.trailing)
                            }
                            .environment(\.buttonLabelsStayOneLine, true)
                        }
                    }
                }
            } else if let held = Self.heldIconButton(node) {
                // A row whose icon button is hidden keeps the button's
                // height, so a list where only some rows have one (System's
                // quit button, on apps only) keeps one row height.
                ZStack(alignment: .leading) {
                    NodeView(node: held)
                        .hidden()
                        .accessibilityHidden(true)
                    HStack(alignment: hstackAlignment, spacing: (node.spacing ?? Spacing.stack) * scale) {
                        NodeChildrenView(nodes: node.children ?? [])
                    }
                }
            } else {
                HStack(alignment: hstackAlignment, spacing: (node.spacing ?? Spacing.stack) * scale) {
                    NodeChildrenView(nodes: node.children ?? [])
                }
            }
        case .zstack:
            ZStack {
                NodeChildrenView(nodes: node.children ?? [])
            }
        case .scroll:
            ScrollView(scrollAxes, showsIndicators: true) {
                if let child = node.child?.node {
                    NodeView(node: child)
                } else if let children = node.children, !children.isEmpty {
                    // Authors reach for `children` as on every other
                    // container; it used to render nothing.
                    VStack(alignment: .leading, spacing: (node.spacing ?? Spacing.stack) * scale) {
                        NodeChildrenView(nodes: children)
                    }
                    .modifier(RowShapeGroup())
                }
            }
        case .list:
            NodeListView(
                items: node.items ?? node.children ?? [],
                searchPlaceholder: node.searchPlaceholder,
                spacing: (node.spacing ?? Spacing.xxs) * scale,
                maxHeight: node.height.map { CGFloat($0) * scale }
            )
        case .grid:
            gridView
        case .section:
            sectionView
        case .card:
            cardView
        case .text:
            textView
        case .image:
            imageView
        case .progress:
            progressView
        case .sparkline:
            SparklineView(
                node: node,
                tint: nodeColor(node.tint, accent: accentOverride),
                height: CGFloat(node.height ?? ChartMetrics.sparklineHeight) * scale
            )
        case .button:
            buttonView
        case .badge:
            badgeView
        case .banner:
            bannerView
        case .empty:
            emptyView
        case .divider:
            Divider()
        case .spacer:
            Spacer(minLength: node.minLength ?? 0)
        case .some(.none):
            EmptyView()
        case nil:
            unsupportedView
        }
    }

    private var scrollAxes: Axis.Set {
        switch node.axis {
        case "horizontal": return .horizontal
        case "both": return [.horizontal, .vertical]
        default: return .vertical
        }
    }

    // MARK: - Leaf views

    /// More columns than a card can show; a widget may name any number.
    static let maxGridColumns = 64

    /// `grid`: a stashbar-style tile grid over `items`. `columns` fixes the
    /// column count, up to `maxGridColumns`; otherwise tiles wrap adaptively at
    /// `size` (tile min width).
    private var gridView: some View {
        let items = node.items ?? node.children ?? []
        let spacing = (node.spacing ?? Spacing.xs) * scale
        let gridItems: [GridItem]
        if let count = node.columns, count > 0 {
            gridItems = Array(repeating: GridItem(.flexible(), spacing: spacing), count: min(count, Self.maxGridColumns))
        } else {
            let minWidth = CGFloat(node.size ?? 72) * scale
            gridItems = [GridItem(.adaptive(minimum: minWidth), spacing: spacing)]
        }
        return LazyVGrid(columns: gridItems, alignment: .center, spacing: spacing) {
            ForEach(identified(items)) { item in
                NodeView(node: item.node)
                    .frame(maxWidth: .infinity) // center each cell in its column
            }
        }
    }

    private var sectionView: some View {
        VStack(alignment: .leading, spacing: (node.spacing ?? Spacing.xxs) * scale) {
            if let title = node.title {
                Text(title)
                    .font(Typography.widget(.sectionTitle, compact: compact, textSize: textSize))
                    .cardSecondaryInk()
            }
            NodeChildrenView(nodes: node.children ?? [])
        }
        .modifier(RowShapeGroup())
    }

    private var cardView: some View {
        // A card inside a widget card: the hover fill, one step above the
        // card it sits on. A tone no longer washes the whole card (a page of
        // green, orange and red boxes reads as noise); its numbers and meters
        // carry the colour, and the card keeps only a faint edge in the tone.
        // A hairline under Increase Contrast.
        let tone = nodeColor(node.tone ?? node.tint, accent: accentOverride)
        return VStack(alignment: .leading, spacing: (node.spacing ?? Spacing.stack) * scale) {
            NodeChildrenView(nodes: node.children ?? [])
        }
        .modifier(RowShapeGroup())
        .padding(node.padding ?? Spacing.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Radius.nested(in: Radius.card, inset: Spacing.xxs), style: .continuous)
                .fill(Fill.hover)
        )
        .overlay {
            if contrast == .increased {
                RoundedRectangle(cornerRadius: Radius.nested(in: Radius.card, inset: Spacing.xxs), style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
            } else if let tone {
                RoundedRectangle(cornerRadius: Radius.nested(in: Radius.card, inset: Spacing.xxs), style: .continuous)
                    .strokeBorder(tone.opacity(Fill.Wash.strong), lineWidth: 1)
            }
        }
    }

    @ViewBuilder
    private var textView: some View {
        let isHero = textSize != nil && node.size.map {
            Typography.isAuthoredReading(size: CGFloat($0), role: node.role, text: node.text ?? "")
        } == true
        let lineLimit = isHero ? 1 : node.lineLimit
        let minimumScale = isHero ? 1 / Typography.cardScale(textSize) : 1
        if let fill = node.fill, let fillColor = nodeColor(fill, accent: accentOverride) {
            // Filled-circle treatment (e.g. today in a calendar) — white text.
            styledText(overrideColor: .white)
                .lineLimit(lineLimit)
                .minimumScaleFactor(minimumScale)
                .modifier(SpokenAsWritten(node: node))
                .padding(Spacing.xxs + 1)
                .background(Circle().fill(fillColor))
        } else if !isHero, lineLimit != 1, let variants = SeparatedText.variants(node.text ?? "", lineLimit: lineLimit) {
            // " · " parts: the first way of putting them on lines that
            // fits, a line break taking a separator's place, so no line
            // starts or ends with one ("µg/m³ · / Good"); else the text as
            // written, wrapping as any text does.
            ViewThatFits(in: .horizontal) {
                ForEach(Array(variants.enumerated()), id: \.offset) { _, variant in
                    styledText(variant, overrideColor: nil)
                        .lineLimit(lineLimit)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .modifier(SpokenAsWritten(node: node))
        } else {
            styledText(overrideColor: nil)
                .lineLimit(lineLimit)
                .minimumScaleFactor(minimumScale)
                .fixedSize(horizontal: false, vertical: true)
                .modifier(SpokenAsWritten(node: node))
        }
    }

    private func styledText(overrideColor: Color?) -> Text {
        styledText(node.text ?? "", overrideColor: overrideColor)
    }

    private func styledText(_ string: String, overrideColor: Color?) -> Text {
        var text = Text(TextGlue.keepingValuesWhole(string))
        var font: Font
        switch node.role {
        case "title":
            font = Typography.widget(.title, compact: compact, textSize: textSize)
        case "caption":
            font = Typography.widget(.caption, compact: compact, textSize: textSize)
        case "code":
            font = Typography.widget(.code, compact: compact, textSize: textSize)
        default: // "body"
            font = Typography.widget(.body, compact: compact, textSize: textSize)
        }
        // An explicit `size` overrides the role's size — lets widgets render
        // native-widget-style large numbers/headlines. From hero size up the
        // text is a reading (23 %, 1:42, 18°), drawn as every hero number is.
        if let size = node.size {
            font = Typography.authored(size: CGFloat(size), scale: Typography.widgetScale(textSize, compact: compact),
                                       role: node.role, text: node.text ?? "")
        }
        if node.monospacedDigit == true {
            font = font.monospacedDigit()
        }
        text = text.font(font)
        if let color = overrideColor ?? Self.textInk(
            for: node, textSize: textSize, contrast: contrast, accent: accentOverride
        ) {
            text = text.foregroundColor(color)
        }
        return text
    }

    static func textInk(
        for node: UINode, textSize: AppPreferences.CardTextSize?, contrast: ColorSchemeContrast,
        accent: Color? = nil
    ) -> Color? {
        // Even a tertiary caption can carry information (e.g. Calendar's
        // weekdays). Keep authored tertiary paint on decorative shapes.
        switch (node.foreground, node.role) {
        case ("secondary", _), ("tertiary", "caption"), (nil, "caption"):
            if textSize != nil { return Fill.cardSecondaryInk(contrast: contrast) }
        default:
            break
        }
        return nodeColor(node.foreground, accent: accent) ?? (node.role == "caption" ? .secondary : nil)
    }

    /// An `image` node is a picture to VoiceOver (AXImage), named by its
    /// author's label or what it shows (a brand's name, a monogram's
    /// letters). An empty label marks it decorative — the text beside it
    /// already names the same thing — and hides it, as it does an image
    /// with nothing to be called.
    @ViewBuilder
    private var imageView: some View {
        if node.effectiveAccessibilityLabel?.isEmpty == true {
            imageContent.accessibilityHidden(true)
        } else {
            imageContent
        }
    }

    @ViewBuilder
    private var imageContent: some View {
        if let source = node.source, source.kind == "sfSymbol", let name = source.name {
            Image(systemName: name)
                .font(.system(size: CGFloat(node.size ?? Double(Typography.widgetSymbolSize))
                              * Typography.widgetScale(textSize, compact: compact)))
                .foregroundColor(nodeColor(node.tint ?? node.foreground, accent: accentOverride) ?? .primary)
                // A `height` gives every symbol in a row the same box, so
                // a tall cloud and a round sun sit on one line; a `width`
                // does the same for a column, so the text after it lines up.
                .frame(
                    width: Self.symbolBoxHeight(node.width).map { $0 * Typography.widgetScale(textSize, compact: compact) },
                    height: Self.symbolBoxHeight(node.height).map { $0 * Typography.widgetScale(textSize, compact: compact) }
                )
        } else if let source = node.source,
                  source.kind == "fileIcon" || source.kind == "fileThumbnail",
                  let path = source.path {
            FileImageView(source: source, path: path, pointSize: CGFloat(node.size ?? 28))
        } else if let source = node.source, source.kind == "url", let url = source.url {
            RemoteImageView(
                url: url,
                monogram: source.monogram,
                pointSize: CGFloat(node.size ?? 20),
                accessibilityLabel: node.effectiveAccessibilityLabel ?? source.monogram
            )
        } else if let source = node.source, source.kind == "brand",
                  let name = source.name, let mark = BrandMark(rawValue: name.lowercased()) {
            BrandGlyphView(
                mark: mark,
                size: CGFloat(node.size ?? 16),
                foreground: nodeColor(node.tint ?? node.foreground, accent: accentOverride) ?? .primary,
                accessibilityLabel: node.effectiveAccessibilityLabel
            )
        } else if let source = node.source, source.kind == "monogram",
                  let letter = source.monogram ?? source.name {
            MonogramView(
                text: letter,
                pointSize: CGFloat(node.size ?? 20),
                accent: nodeColor(node.tint, accent: accentOverride) ?? effectiveAccent
            )
            .modifier(ImageAccessibility(label: node.effectiveAccessibilityLabel ?? letter))
        } else {
            // An image this BarShelf cannot draw: the placeholder says
            // nothing worth hearing.
            Image(systemName: "questionmark.square.dashed")
                .foregroundColor(.secondary)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var progressView: some View {
        if node.countdown != nil {
            // Countdown nodes tick 1 Hz on the host side (TimelineView); the
            // timeline pauses automatically while the popup is not visible.
            CountdownProgressView(node: node)
        } else if node.style == "ring" {
            RingProgressView(
                fraction: min(max(node.value ?? 0, 0), 1),
                tint: nodeColor(node.tint, accent: accentOverride) ?? effectiveAccent,
                centerText: nil,
                diameter: CGFloat(node.size ?? 26)
            )
        } else {
            HStack(spacing: Spacing.stack) {
                if let label = node.label {
                    Text(label)
                        .cardFont(.caption)
                        .cardSecondaryInk()
                        .lineLimit(1)
                        // The stacked meter carries it as its own name.
                        .accessibilityHidden(node.clampedSegments != nil)
                }
                if let segments = node.clampedSegments {
                    SegmentedMeter(
                        segments: segments,
                        baseTint: nodeColor(node.tint, accent: accentOverride) ?? effectiveAccent,
                        accent: accentOverride,
                        label: node.label
                    )
                } else {
                    LinearMeter(
                        fraction: min(max(node.value ?? 0, 0), 1),
                        tint: nodeColor(node.tint, accent: accentOverride) ?? effectiveAccent
                    )
                }
            }
        }
    }

    @ViewBuilder
    private var buttonView: some View {
        if let expiry = node.action?.expiry {
            ExpiringContent(expiry: expiry) { plainButtonView }
        } else {
            plainButtonView
        }
    }

    private var plainButtonView: some View {
        // Its natural one-line width when that fits; only a button too wide
        // for its card wraps (it used to wrap at any larger size, even with
        // room: "Open / Reminders").
        ViewThatFits(in: .horizontal) {
            buttonCore(lineLimit: 1).fixedSize(horizontal: true, vertical: true)
            if buttonLabelsStayOneLine {
                buttonCore(lineLimit: 1, minimumScale: 1 / Typography.cardScale(textSize))
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                buttonCore(lineLimit: Typography.cardScale(textSize) > 1 ? 2 : 1)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func buttonCore(lineLimit: Int, minimumScale: CGFloat = 1) -> some View {
        Button {
            if let action = node.action {
                actionContext.perform(action, node.title ?? node.text)
            }
        } label: {
            HStack(spacing: Spacing.xxs) {
                if let icon = node.icon {
                    Image(systemName: icon)
                }
                if let title = node.title ?? node.text {
                    Text(title)
                        .lineLimit(lineLimit)
                        .minimumScaleFactor(minimumScale)
                }
            }
        }
        // The app's capsule, so a widget's buttons match every other
        // button in BarShelf.
        .buttonStyle(.glass(.secondary))
        .controlSize(.small)
        .modifier(AccentTint(color: accentOverride))
        // On the button itself, so VoiceOver reads the author's words rather
        // than the symbol's name; an icon-only button also shows them on hover.
        .modifier(ButtonNameModifier(
            label: node.effectiveAccessibilityLabel,
            // The author's own `help`, when given, is the tooltip instead.
            iconOnly: node.icon != nil && (node.title ?? node.text) == nil && node.help == nil
        ))
    }

    private var badgeView: some View {
        let color = nodeColor(node.tint ?? node.tone, accent: accentOverride) ?? .secondary
        // A badge is a single-line pill — never wrap; shrink instead of
        // splitting ("ACTIVE" must not become "ACTIV E" in narrow cards).
        return Pill(text: node.text ?? node.title ?? "", color: color)
    }

    private var bannerView: some View {
        let color = nodeColor(node.tone ?? node.tint, accent: accentOverride) ?? .orange
        return HStack(alignment: .firstTextBaseline, spacing: Spacing.stack) {
            Image(systemName: node.icon ?? "exclamationmark.triangle.fill")
                .foregroundStyle(color)
            Text(node.text ?? node.title ?? "")
                .cardFont(.caption)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Spacing.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Radius.nested(in: Radius.card, inset: Spacing.xxs), style: .continuous)
                .fill(color.opacity(Fill.Wash.soft))
        )
    }

    private var emptyView: some View {
        VStack(spacing: Spacing.stack) {
            if let icon = node.icon {
                Image(systemName: icon)
                    .cardFont(.title)
                    .foregroundStyle(.secondary)
            }
            if let title = node.title {
                Text(title)
                    .cardFont(.callout, weight: .semibold)
            }
            if let subtitle = node.subtitle {
                Text(subtitle)
                    .cardFont(.caption)
                    .cardSecondaryInk()
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Spacing.s)
    }

    /// A node type this BarShelf does not know — usually a widget written for
    /// a newer version. Says so, and what to do, instead of leaving a gap.
    private var unsupportedView: some View {
        Label {
            Text("Part of this widget needs a newer BarShelf (“\(node.type)”). Check for Updates in the ⋯ menu.")
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "puzzlepiece.extension")
        }
        .cardFont(.caption)
        .cardSecondaryInk()
        .padding(Spacing.xxs)
        .background(
            RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                .fill(Fill.card)
        )
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Countdown progress (host-driven 1 Hz tick)

/// Renders a `progress` node with a `countdown` window. The host re-evaluates
/// remaining time every second via `TimelineView` — no script re-run needed.
/// Ticks stop when the page is offscreen or the popup leaves the window.
enum CountdownLabel {
    /// "45s", "12m", "1h5m": short enough for a ring's centre. Rounded up,
    /// so a countdown reads "1m" until it is under a minute, never "0m".
    static func shortDuration(_ seconds: Double) -> String {
        let total = max(0, Int(saturating: seconds.rounded(.up)))
        if total < 60 { return "\(total)s" }
        // Not `(total + 59) / 60`, which overflows at `Int.max`.
        let minutes = total / 60 + (total % 60 == 0 ? 0 : 1)
        if minutes < 60 { return "\(minutes)m" }
        let hours = minutes / 60, rest = minutes % 60
        return rest == 0 ? "\(hours)h" : "\(hours)h\(rest)m"
    }
}

/// Fades `content` once `expiry` passes. It can still be pressed: that
/// refreshes the widget (`ActionRouter`).
private struct ExpiringContent<Content: View>: View {
    let expiry: Date
    @ViewBuilder let content: Content
    @Environment(\.widgetContentIsActive) private var contentIsActive
    @Environment(\.widgetPinnedNow) private var pinnedNow

    var body: some View {
        if let pinnedNow {
            faded(pinnedNow >= expiry)
        } else if contentIsActive {
            let now = Date()
            TimelineView(.explicit(expiry > now ? [now, expiry] : [now])) { timeline in
                faded(timeline.date >= expiry)
            }
        } else {
            faded(Date() >= expiry)
        }
    }

    private func faded(_ expired: Bool) -> some View {
        content
            .opacity(expired ? Fill.staleOpacity : 1)
            .accessibilityValue(expired ? String(localized: "Expired", comment: "VoiceOver: a one-time code that is no longer valid") : "")
    }
}

private struct CountdownProgressView: View {
    let node: UINode
    @Environment(\.widgetAppearance) private var appearance
    @Environment(\.widgetContentIsActive) private var contentIsActive
    @Environment(\.widgetPinnedNow) private var pinnedNow

    @ViewBuilder
    var body: some View {
        if let pinnedNow {
            content(at: pinnedNow)
        } else if contentIsActive {
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                content(at: timeline.date)
            }
        } else {
            // Preserve offscreen layout without keeping a 1 Hz timeline alive.
            content(at: Date())
        }
    }

    @ViewBuilder
    private func content(at date: Date) -> some View {
        let nowMs = date.timeIntervalSince1970 * 1000
        let fraction = node.countdownFraction(nowMs: nowMs) ?? 0
        let remaining = node.countdownRemainingSeconds(nowMs: nowMs) ?? 0
        let tint = nodeColor(node.countdownTint(nowMs: nowMs), accent: appearance.accentColor)
            ?? (appearance.accentColor ?? .accentColor)
        let remainingText: String? = switch node.labelFrom {
        case "remainingSeconds": String(Int(saturating: remaining.rounded(.down)))
        case "remaining": CountdownLabel.shortDuration(remaining)
        default: nil
        }

        if node.style == "ring" {
            RingProgressView(
                fraction: fraction,
                tint: tint,
                centerText: remainingText,
                diameter: CGFloat(node.size ?? 26)
            )
        } else {
            HStack(spacing: Spacing.stack) {
                if let label = node.label {
                    Text(label)
                        .cardFont(.caption)
                        .cardSecondaryInk()
                        .lineLimit(1)
                }
                LinearMeter(fraction: fraction, tint: tint)
                if let remainingText {
                    Text(node.labelFrom == "remainingSeconds" ? remainingText + "s" : remainingText)
                        .cardFont(.caption)
                        .monospacedDigit()
                        .cardSecondaryInk()
                }
            }
        }
    }
}

/// A regular list unless `searchPlaceholder` is present. Searchable lists keep
/// their query entirely in SwiftUI state and filter visible row text locally,
/// so typing never re-runs the widget or exposes the query to its process.
///
/// A searchable or long list never makes an auto-height card endlessly tall:
/// it shows its first `visibleRows` rows (of the matches, while searching)
/// and a Show All button for the rest, which then lengthen the page. No
/// scroll view of its own: the popup page already scrolls, and a list that
/// scrolled inside it looked broken. An author who sets the list's `height`
/// gets exactly that, scrolling inside.
private struct NodeListView: View {
    let items: [UINode]
    let searchPlaceholder: String?
    let spacing: Double
    var maxHeight: CGFloat?
    @State private var query = ""
    @State private var showsAll = false
    @State private var rowsHeight: CGFloat = 0
    @Environment(\.actionContext) private var actionContext
    @Environment(\.widgetStillRender) private var stillRender
    @Environment(\.widgetCardScrolls) private var cardScrolls

    /// Rows shown before Show All.
    static let visibleRows = 10
    /// From this many rows a list without a search field is shortened too.
    static let longList = 12

    /// Decided from the unfiltered rows, so the view does not change shape
    /// (and lose the query) while typing. A card that scrolls already bounds
    /// the list, so it shows everything there.
    private var isShortened: Bool {
        if maxHeight != nil || cardScrolls { return false }
        return searchPlaceholder != nil || items.count > Self.longList
    }

    private var filteredItems: [UINode] {
        guard searchPlaceholder != nil else { return items }
        return items.filter { $0.matchesSearch(query) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            if let searchPlaceholder {
                // AppKit-backed search field: native ⌘A/⌘C/⌘V/⌘X (a plain SwiftUI
                // TextField in this .accessory/NSPopover app can't route them) and a
                // built-in clear button. No autofocus — cards must not grab focus.
                // Trailing inset keeps the field and its clear button left of the
                // card's top-trailing hover controls (~82pt) that otherwise cover them.
                // In a narrow (half-width) card the field keeps room for
                // its placeholder ("Fin" before) and gives up the inset
                // instead; narrower still, the placeholder ends in "…".
                TrailingInset(inset: Spacing.xl * 2 + Spacing.s,
                              minimumWidth: SearchField.minimumWidth(placeholder: searchPlaceholder)) {
                    SearchField(text: $query, placeholder: searchPlaceholder,
                                onSubmit: {
                                    // No title: a code's button is named by the code.
                                    if let action = UINode.returnKeyAction(in: items, query: query) {
                                        actionContext.perform(action, nil)
                                    }
                                },
                                onCancel: { query = "" })
                        .frame(height: 24)
                }
                .accessibilityLabel(searchPlaceholder)
            }

            let rows = filteredItems
            if rows.isEmpty, !query.isEmpty {
                Text("No matches")
                    .cardFont(.caption)
                    .cardSecondaryInk()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Spacing.s)
            } else if let maxHeight, !stillRender {
                // The author's own height: rows scroll inside it.
                ScrollView(.vertical, showsIndicators: true) {
                    NodeChildrenView(nodes: rows)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .background(GeometryReader { proxy in
                            Color.clear.preference(key: ListRowsHeightKey.self, value: proxy.size.height)
                        })
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: rowsHeight > 0 ? min(rowsHeight, maxHeight) : nil)
                .onPreferenceChange(ListRowsHeightKey.self) { rowsHeight = $0 }
            } else if let maxHeight {
                NodeChildrenView(nodes: rows)
                    .frame(maxHeight: maxHeight, alignment: .top)
                    .clipped()
            } else if isShortened, rows.count > Self.visibleRows {
                let shown = showsAll && !stillRender ? rows : Array(rows.prefix(Self.visibleRows))
                NodeChildrenView(nodes: shown)
                showAllButton(total: rows.count)
            } else {
                NodeChildrenView(nodes: rows)
            }
        }
        .modifier(RowShapeGroup())
    }

    private func showAllButton(total: Int) -> some View {
        Button {
            showsAll.toggle()
        } label: {
            Label(showsAll ? String(localized: "Show Fewer")
                           : String(localized: "Show All \(total)", comment: "A long list: show every row"),
                  systemImage: showsAll ? "chevron.up" : "chevron.down")
                .cardFont(.caption)
        }
        .buttonStyle(.glass(.plain))
        .controlSize(.small)
        .frame(maxWidth: .infinity)
    }
}

private struct ListRowsHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Linear meter as a custom capsule (track + fill) rather than `ProgressView`.
/// A capsule renders correctly offscreen (ImageRenderer) and honors the exact
/// tint, where the AppKit-backed `.linear` ProgressView does neither.
private struct LinearMeter: View {
    let fraction: Double
    let tint: Color
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Fill.track)
                Capsule().fill(tint)
                    .frame(width: max(height, geo.size.width * CGFloat(min(max(fraction, 0), 1))))
            }
        }
        .frame(height: height)
        .frame(maxWidth: .infinity)
    }
}

/// A stacked linear meter: one track, its parts laid end to end (CPU user
/// then system, say). `segments` arrive clamped so they never overflow.
/// Shapes only, so it renders offscreen like `LinearMeter`.
struct SegmentedMeter: View {
    let segments: [UINode.ProgressSegment]
    let baseTint: Color
    let accent: Color?
    /// The meter's name to VoiceOver; "Meter" when its node has none, so
    /// the element is never a nameless unknown.
    var label: String?
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                    Rectangle()
                        .fill(color(for: segment, at: index))
                        .frame(width: geo.size.width * CGFloat(segment.value))
                }
                Spacer(minLength: 0)
            }
            .background(Fill.track)
            .clipShape(Capsule())
        }
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .accessibilityElement()
        .accessibilityLabel(label.flatMap { $0.isEmpty ? nil : $0 } ?? String(localized: "Meter"))
        .accessibilityValue(Self.accessibilityValue(for: segments))
    }

    private func color(for segment: UINode.ProgressSegment, at index: Int) -> Color {
        if let own = nodeColor(segment.tint, accent: accent) { return own }
        return baseTint.opacity(ChartMetrics.segmentOpacity(index))
    }

    /// "User 32%, System 12%" — each part with its share of the meter.
    static func accessibilityValue(for segments: [UINode.ProgressSegment]) -> String {
        let parts = segments.map { segment -> String in
            let percent = segment.value.formatted(.percent.precision(.fractionLength(0)))
            guard let label = segment.label, !label.isEmpty else { return percent }
            return String(localized: "\(label) \(percent)", comment: "One part of a stacked meter for VoiceOver: its label, then its share")
        }
        return ListFormatter.localizedString(byJoining: parts)
    }
}

/// `sparkline`: a small trend line over `values` (oldest first), a soft
/// area under it and the latest point emphasised. Drawn with shapes so it
/// renders the same in the popup and offscreen (ImageRenderer).
struct SparklineView: View {
    let node: UINode
    /// The node's tint, or nil for the neutral ink.
    let tint: Color?
    let height: CGFloat

    private var ink: Color { tint ?? Color.primary.opacity(ChartMetrics.neutralInk) }

    var body: some View {
        let values = node.values?.values ?? []
        let domain = node.sparklineDomain
        GeometryReader { geo in
            if let domain, !values.isEmpty {
                let points = Self.points(values, domain: domain, in: Self.plotRect(geo.size))
                ZStack(alignment: .topLeading) {
                    Self.area(points, bottom: geo.size.height)
                        .fill(LinearGradient(
                            colors: [
                                ink.opacity(ChartMetrics.areaTop),
                                ink.opacity(ChartMetrics.areaBottom),
                            ],
                            startPoint: .top, endPoint: .bottom
                        ))
                    Self.line(points)
                        .stroke(ink, style: StrokeStyle(
                            lineWidth: ChartMetrics.lineWidth, lineCap: .round, lineJoin: .round
                        ))
                    if let last = points.last {
                        Circle()
                            .fill(ink.opacity(Fill.Wash.strong))
                            .frame(width: ChartMetrics.haloDiameter, height: ChartMetrics.haloDiameter)
                            .position(last)
                        Circle()
                            .fill(ink)
                            .frame(width: ChartMetrics.pointDiameter, height: ChartMetrics.pointDiameter)
                            .position(last)
                    }
                }
            } else {
                // Nothing to plot yet: a quiet baseline keeps the layout.
                Capsule()
                    .fill(Fill.track)
                    .frame(height: ChartMetrics.lineWidth)
                    .frame(maxHeight: .infinity)
            }
        }
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .accessibilityElement()
        .accessibilityLabel(node.effectiveAccessibilityLabel ?? Self.summary(values))
        .modifier(SparklineValueModifier(
            value: node.effectiveAccessibilityLabel == nil ? nil : Self.summary(values)
        ))
    }

    /// Inset so the line's caps and the last point's halo stay in frame.
    static func plotRect(_ size: CGSize) -> CGRect {
        let inset = ChartMetrics.haloDiameter / 2
        return CGRect(x: 0, y: inset, width: max(size.width - inset, 1), height: max(size.height - inset * 2, 1))
    }

    /// Values mapped into `rect`, the domain's bottom at its bottom edge.
    /// Values outside an explicit `min`/`max` sit on the edge. One value
    /// draws as a level line across.
    static func points(_ values: [Double], domain: ClosedRange<Double>, in rect: CGRect) -> [CGPoint] {
        let series = values.count == 1 ? [values[0], values[0]] : values
        let span = domain.upperBound - domain.lowerBound
        let step = series.count > 1 ? rect.width / CGFloat(series.count - 1) : 0
        return series.enumerated().map { index, value in
            let clamped = min(max(value, domain.lowerBound), domain.upperBound)
            let fraction = span > 0 ? (clamped - domain.lowerBound) / span : 0.5
            return CGPoint(
                x: rect.minX + step * CGFloat(index),
                y: rect.maxY - rect.height * CGFloat(fraction)
            )
        }
    }

    static func line(_ points: [CGPoint]) -> Path {
        Path { path in
            guard let first = points.first else { return }
            path.move(to: first)
            for point in points.dropFirst() { path.addLine(to: point) }
        }
    }

    static func area(_ points: [CGPoint], bottom: CGFloat) -> Path {
        Path { path in
            guard let first = points.first, let last = points.last else { return }
            path.move(to: CGPoint(x: first.x, y: bottom))
            for point in points { path.addLine(to: point) }
            path.addLine(to: CGPoint(x: last.x, y: bottom))
            path.closeSubpath()
        }
    }

    /// "Trend from 12 to 31, low 9, high 40" for VoiceOver.
    static func summary(_ values: [Double]) -> String {
        guard let first = values.first, let last = values.last,
              let low = values.min(), let high = values.max()
        else { return String(localized: "Trend, no data") }
        let format: (Double) -> String = { $0.formatted(.number.precision(.fractionLength(0...1))) }
        return String(
            localized: "Trend from \(format(first)) to \(format(last)), low \(format(low)), high \(format(high))",
            comment: "Sparkline summary for VoiceOver: first, last, lowest and highest values"
        )
    }
}

/// Author-labelled sparklines keep their label and carry the summary as the
/// value instead.
private struct SparklineValueModifier: ViewModifier {
    let value: String?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let value {
            content.accessibilityValue(value)
        } else {
            content
        }
    }
}

/// Circular progress: background track + trimmed arc, optional center label.
private struct RingProgressView: View {
    let fraction: Double
    let tint: Color
    let centerText: String?
    let diameter: CGFloat

    var body: some View {
        ZStack {
            Circle()
                .stroke(Fill.track, lineWidth: 3)
            Circle()
                .trim(from: 0, to: CGFloat(min(max(fraction, 0), 1)))
                .stroke(tint, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if let centerText {
                Text(centerText)
                    .font(.system(size: max(diameter * 0.36, 8), weight: .medium))
                    .monospacedDigit()
                    .foregroundColor(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
        }
        .frame(width: diameter, height: diameter)
        .padding(Spacing.hair)
    }
}

// MARK: - Common layout modifiers

/// Makes a whole node tappable when it carries an `action` (and isn't a button,
/// which handles its own tap). Enables clickable file rows / grid tiles.
private struct NodeTapModifier: ViewModifier {
    let action: NodeAction?
    @Environment(\.actionContext) private var actionContext

    @ViewBuilder
    func body(content: Content) -> some View {
        if let action {
            Button {
                actionContext.perform(action, nil)
            } label: {
                content.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            content
        }
    }
}

private struct NodeAccessibilityModifier: ViewModifier {
    let hint: String?
    let value: String?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let hint, let value {
            content.accessibilityHint(hint).accessibilityValue(value)
        } else if let hint {
            content.accessibilityHint(hint)
        } else if let value {
            content.accessibilityValue(value)
        } else {
            content
        }
    }
}

/// A widget button's own name, when its author gave one.
private struct ButtonNameModifier: ViewModifier {
    let label: String?
    let iconOnly: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if let label, iconOnly {
            content.accessibilityLabel(label).help(label)
        } else if let label {
            content.accessibilityLabel(label)
        } else {
            content
        }
    }
}

private struct NodeLayoutModifier: ViewModifier {
    let node: UINode
    @Environment(\.widgetAppearance) private var appearance

    private var scale: Double { (appearance.density ?? .regular) == .compact ? Typography.compactScale : 1 }

    func body(content: Content) -> some View {
        content
            .padding(.all, node.padding.map { $0 * scale } ?? 0)
            .frame(
                maxWidth: node.widthFill == true ? .infinity : nil,
                alignment: .leading
            )
    }
}

// MARK: - Color mapping

/// Maps semantic color names from the view-tree contract to SwiftUI colors.
/// When `accent` is supplied, the semantic `"accent"` name resolves to it (the
/// widget's custom accent); otherwise it falls back to the system accent, so an
/// un-themed call is unchanged.
func nodeColor(_ name: String?, accent: Color? = nil) -> Color? {
    switch name {
    case "primary": return .primary
    case "secondary": return .secondary
    case "tertiary": return Color(nsColor: .tertiaryLabelColor)
    case "accent": return accent ?? .accentColor
    case "good": return .green
    case "warning": return .orange
    case "danger": return .red
    case "neutral": return .gray
    default: return nil
    }
}

/// Applies a custom accent tint only when one is set. A nil color leaves the
/// view untouched so neutral appearance keeps the system accent unchanged.
private struct AccentTint: ViewModifier {
    let color: Color?

    func body(content: Content) -> some View {
        if let color {
            content.tint(color)
        } else {
            content
        }
    }
}

// MARK: - File images (fileIcon / fileThumbnail)

/// Renders instantly with the file's icon, then swaps in the QuickLook
/// thumbnail when the service delivers it. Loads happen only while the view
/// is on screen, so a closed popup never prefetches.
private struct FileImageView: View {
    let source: ImageSource
    let path: String
    let pointSize: CGFloat

    @StateObject private var loader = WidgetImageLoader()
    @Environment(\.localFileReadPaths) private var localFileReadPaths
    @Environment(\.widgetContentIsActive) private var contentIsActive

    private var isAllowed: Bool {
        WidgetRuntime.filePathAllowed(path, allowlist: localFileReadPaths)
    }

    var body: some View {
        Group {
            if !contentIsActive {
                // Offscreen pager pages keep their geometry but avoid even the
                // synchronous NSWorkspace icon lookup until selected.
                Image(systemName: "doc")
                    .resizable()
            } else if isAllowed {
                Image(nsImage: loader.image(for: cacheIdentity) ?? ThumbnailService.shared.icon(forPath: path))
                    .resizable()
            } else {
                Image(systemName: "lock.fill")
                    .resizable()
            }
        }
            .aspectRatio(contentMode: .fit)
            .frame(width: pointSize, height: pointSize)
            .cornerRadius(3)
            .accessibilityLabel((path as NSString).lastPathComponent)
            .onAppear(perform: load)
            .onChange(of: cacheIdentity) {
                loader.reset()
                load()
            }
            .onChange(of: localFileReadPaths) {
                loader.reset()
                load()
            }
            .onChange(of: contentIsActive) { _, active in
                if active { load() } else { loader.reset() }
            }
            .onDisappear { loader.reset() }
    }

    /// Include size and kind so resizing or switching to an icon cannot reuse
    /// a thumbnail requested for a previous rendering of this view.
    private var cacheIdentity: String {
        "\(source.kind)-\(path)-\(source.modifiedAt ?? 0)-\(pointSize)"
    }

    private func load() {
        guard contentIsActive, isAllowed, source.kind == "fileThumbnail" else { return }
        loader.load(identity: cacheIdentity) { completion in
            ThumbnailService.shared.thumbnail(
                path: path,
                modifiedAt: source.modifiedAt,
                pointSize: pointSize,
                completion: completion
            )
        }
    }
}

// MARK: - Remote images (url / monogram)

/// Renders the monogram fallback instantly, then swaps in the remote image
/// once `RemoteImageService` delivers it. Loads happen only while the view is
/// on screen and only when the widget's `permissions.network` allowlist
/// covers the URL's host (checked with the same matcher as `http` sources) —
/// a blocked host silently keeps the monogram.
private struct RemoteImageView: View {
    let url: String
    let monogram: String?
    let pointSize: CGFloat
    let accessibilityLabel: String?

    @Environment(\.remoteImageHosts) private var allowedHosts
    @Environment(\.widgetAppearance) private var appearance
    @Environment(\.widgetContentIsActive) private var contentIsActive
    @StateObject private var loader = WidgetImageLoader()

    private var isAllowed: Bool {
        WidgetRuntime.networkHostAllowed(url: url, allowlist: allowedHosts)
    }

    var body: some View {
        Group {
            if isAllowed, let image = loader.image(for: url) {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: pointSize, height: pointSize)
                    .cornerRadius(pointSize * 0.22)
            } else {
                MonogramView(
                    text: monogram ?? "?",
                    pointSize: pointSize,
                    accent: appearance.accentColor ?? .accentColor
                )
            }
        }
        .modifier(ImageAccessibility(label: accessibilityLabel))
        .onAppear(perform: load)
        .onChange(of: url) {
            loader.reset()
            load()
        }
        .onChange(of: allowedHosts) {
            loader.reset()
            load()
        }
        .onChange(of: contentIsActive) { _, active in
            if active { load() } else { loader.reset() }
        }
        .onDisappear { loader.reset() }
        .onReceive(NotificationCenter.default.publisher(for: .barshelfRemoteImageRetry)) { _ in
            if loader.image(for: url) == nil { load() }
        }
    }

    private func load() {
        guard contentIsActive, isAllowed else { return }
        loader.load(identity: url) { completion in
            RemoteImageService.shared.image(forURL: url, completion: completion)
        }
    }
}

/// Initial-letter tile — the deterministic, network-free stand-in for a
/// service icon (and the fallback while/if a `url` image can't load).
private struct MonogramView: View {
    let text: String
    let pointSize: CGFloat
    let accent: Color

    var body: some View {
        RoundedRectangle(cornerRadius: pointSize * 0.22)
            .fill(accent.opacity(Fill.Wash.strong))
            .frame(width: pointSize, height: pointSize)
            .overlay(
                Text(String(text.prefix(2)))
                    .font(.system(size: pointSize * 0.5, weight: .semibold, design: .rounded))
                    .foregroundColor(accent)
            )
    }
}

/// A drawn picture (a brand mark, a monogram tile, a remote image) as
/// VoiceOver should meet it: one image element with a name, or nothing at
/// all when it has no name. Without this a labelled shape is an unknown
/// element, and a monogram reads as stray text.
struct ImageAccessibility: ViewModifier {
    let label: String?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let label, !label.isEmpty {
            content
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label)
                .accessibilityAddTraits(.isImage)
        } else {
            content.accessibilityHidden(true)
        }
    }
}

/// A node's `help` as hover text; nothing when it has none.
private struct NodeHelpModifier: ViewModifier {
    let text: String?

    func body(content: Content) -> some View {
        if let text, !text.isEmpty {
            content.help(text)
        } else {
            content
        }
    }
}
