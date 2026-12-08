import MenubucketCore
import SwiftUI

/// Finds a place by name for a widget that needs a location (Weather, Air
/// Quality): the person types a city, picks it from the list, and the widget
/// gets its name in their language and its coordinates. The lookup goes to
/// Open-Meteo's geocoding service; nothing about the person's own location is
/// used or sent.
@MainActor
final class PlaceSearchModel: ObservableObject {
    enum State: Equatable {
        case idle
        case searching
        case results([GeocodedPlace])
        /// Searched, nothing matched.
        case empty(String)
        /// The service could not be reached or answered oddly.
        case failed
    }

    /// What the person is typing. Editing it sends nothing: it clears the
    /// last results (they no longer match) and stops a search under way.
    @Published var query = "" {
        didSet { if query != oldValue { cancel() } }
    }
    @Published private(set) var state: State = .idle

    /// Fetches a URL's body; replaced in tests so they never reach the network.
    var fetch: (URL) async throws -> Data = { url in
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("BarShelf", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        return data
    }
    var language = WidgetLocalization.appLanguage

    private var task: Task<Void, Never>?
    /// The last search a cancel stopped, kept only so tests can wait for it
    /// to drop its late answer (`waitForDroppedSearch`).
    private var dropped: Task<Void, Never>?
    /// Bumped by every search and every cancel: an answer is shown only if
    /// nothing has happened since it was asked for.
    private var generation = 0

    /// Whether the query is worth a search (two characters or more).
    var canSearch: Bool { PlaceSearch.url(query: query, language: language) != nil }

    /// Searches for the query: the Search button, or Return. The only way a
    /// lookup starts.
    func search() {
        cancel()
        guard let url = PlaceSearch.url(query: query, language: language) else { return }
        let ticket = generation
        let asked = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let fetch = fetch
        state = .searching
        task = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let outcome: Result<[GeocodedPlace], Error>
            do {
                outcome = .success(try PlaceSearch.parse(try await fetch(url)))
            } catch {
                outcome = .failure(error)
            }
            guard let self, !Task.isCancelled, ticket == self.generation else { return }
            switch outcome {
            case .success(let places): self.state = places.isEmpty ? .empty(asked) : .results(places)
            case .failure: self.state = .failed
            }
        }
    }

    /// Stops a search under way and clears what was shown.
    func cancel() {
        task?.cancel()
        if let task { dropped = task }
        task = nil
        generation += 1
        state = .idle
    }

    /// Shows `state` as if a search had produced it: renders of the results
    /// list without a lookup.
    func showForPreview(_ state: State) {
        cancel()
        self.state = state
    }

    /// The search under way, for tests to wait on.
    func waitForSearch() async {
        await task?.value
    }

    /// The last stopped search, for tests to wait on after answering it
    /// late: once this returns, its answer has been dropped or shown.
    func waitForDroppedSearch() async {
        await dropped?.value
    }
}

/// The City row of a widget's settings: the current place, a search field,
/// and the matches as a list to pick from.
struct PlaceSearchField: View {
    /// What a search sends, and to whom: the service's name inside a card,
    /// at every card width (a half-width column broke the host as "open- /
    /// meteo.com", and one card naming two things by width read as two
    /// services); the full host only in the settings pane's detail.
    static func disclosure(inCard: Bool) -> String {
        let recipient = inCard ? PlaceSearch.serviceName : PlaceSearch.host
        return String(localized: "Search sends the name you type and your language to \(recipient). BarShelf does not use your location.")
    }

    private var disclosureText: String { Self.disclosure(inCard: inCard) }

    /// The place the widget shows now.
    let current: String
    /// The "City" row with the current place; off where the place is said
    /// already (the card's prompt).
    var showsCurrent = true
    /// In a card (the city prompt) rather than the settings pane.
    var inCard = false
    let choose: (GeocodedPlace) -> Void

    @StateObject private var model: PlaceSearchModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Set inside a card (the prompt), nil in the settings pane.
    @Environment(\.cardTextSize) private var textSize

    /// - Parameter model: a model to show (renders); a fresh one otherwise.
    init(
        current: String, showsCurrent: Bool = true, inCard: Bool = false, model: PlaceSearchModel? = nil,
        choose: @escaping (GeocodedPlace) -> Void
    ) {
        self.current = current
        self.showsCurrent = showsCurrent
        self.inCard = inCard
        self.choose = choose
        _model = StateObject(wrappedValue: model ?? PlaceSearchModel())
    }

    /// The narrowest the name field gets beside its Search button; below
    /// it (a half-width card, larger text) the button goes under the field.
    static let fieldMinimumWidth: CGFloat = 120

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            if showsCurrent {
                LabeledContent("City") {
                    Text(verbatim: current.isEmpty ? "—" : current)
                        .foregroundStyle(.secondary)
                }
            }
            // Said before anything can be sent.
            Text(disclosureText)
                .cardFont(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Spacing.xs) {
                    nameField.frame(minWidth: Self.fieldMinimumWidth)
                    searchButton
                }
                // Narrow: Search right under the field it searches.
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    nameField
                    searchButton
                }
            }
            status
        }
        .animation(Motion.respecting(reduceMotion, Motion.quick), value: model.state)
        .onDisappear { model.cancel() }
    }

    /// In a card, a field drawn by SwiftUI that grows with the card text
    /// size; the system's bordered field keeps its height and cuts larger
    /// text at the bottom. The settings pane keeps the system field.
    @ViewBuilder
    private var nameField: some View {
        let field = TextField("City name", text: $model.query)
            .cardFont(.body)
            .onSubmit { model.search() }
            .accessibilityLabel("City name")
            .accessibilityHint(disclosureText)
        if textSize == nil {
            field.textFieldStyle(.roundedBorder)
        } else {
            field
                .textFieldStyle(.plain)
                .padding(.horizontal, Spacing.xs)
                .padding(.vertical, Spacing.stack)
                .background(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).fill(Fill.hover))
                .overlay(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).strokeBorder(Fill.hairline))
        }
    }

    private var searchButton: some View {
        Button("Search") { model.search() }
            .disabled(!model.canSearch)
            .cardFont(.body)
            .controlSize(Typography.cardScale(textSize) > 1 ? .large : .regular)
            .fixedSize()
            .accessibilityHint(disclosureText)
    }

    @ViewBuilder
    private var status: some View {
        switch model.state {
        case .idle:
            EmptyView()
        case .searching:
            HStack(spacing: Spacing.xs) {
                ProgressView().controlSize(.small)
                Text("Searching…").cardFont(.callout).foregroundStyle(.secondary)
            }
        case .empty(let query):
            Text("No place called “\(query)”. Try another spelling or a nearby city.")
                .cardFont(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        case .failed:
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Label("Couldn’t reach the place search. Check your internet connection.", systemImage: "wifi.exclamationmark")
                    .cardFont(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Try Again") { model.search() }
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        case .results(let places):
            VStack(spacing: 0) {
                ForEach(places) { place in
                    Button {
                        choose(place)
                        model.query = ""
                        let detail = place.detail.isEmpty ? place.name : "\(place.name), \(place.detail)"
                        AccessibilityNotification.Announcement(String(localized: "City set to \(detail)")).post()
                    } label: {
                        VStack(alignment: .leading, spacing: Spacing.hair) {
                            Text(verbatim: place.name)
                                .cardFont(.body)
                            if !place.detail.isEmpty {
                                Text(verbatim: place.detail)
                                    .cardFont(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: ControlMetrics.height, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(place.detail.isEmpty ? place.name : "\(place.name), \(place.detail)")
                    if place.id != places.last?.id { Divider() }
                }
            }
            .padding(.horizontal, Spacing.xs)
            .cardSurface(radius: Radius.control)
        }
    }
}

/// A new Weather or Air Quality card asking for the city, above its reading
/// (and above its permission request, which stays its own explicit step):
/// search by name, keep the default, or open its settings (where it can
/// also be set by hand).
struct CityPromptView: View {
    let widgetName: String
    /// The default place as the card shows it ("서울"); nil when it should
    /// not be offered (stored coordinates point elsewhere).
    let defaultPlace: String?
    /// Whether the default is a place in the person's own language (서울 for
    /// a Korean Mac): then "Keep 서울". Otherwise it is only the widget's
    /// default, said so: "Keep the Default (Seoul)".
    var defaultIsLocal = false
    var searchModel: PlaceSearchModel?
    let choose: (GeocodedPlace) -> Void
    let keepDefault: () -> Void
    /// When there is no default to keep: go on with the location as stored.
    var continueAnyway: (() -> Void)?
    let openSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Label("Choose your city", systemImage: "mappin.and.ellipse")
                .cardFont(.callout, weight: .medium)
                .accessibilityAddTraits(.isHeader)
            PlaceSearchField(current: defaultPlace ?? "", showsCurrent: false, inCard: true,
                             model: searchModel, choose: choose)
            if let defaultPlace, !defaultPlace.isEmpty, !defaultIsLocal {
                // Said on its own line, so the button stays short.
                Text("Default: \(defaultPlace)")
                    .cardFont(.caption)
                    .cardSecondaryInk()
                    .fixedSize(horizontal: false, vertical: true)
            }
            // The same steps wherever the prompt is (a card, onboarding):
            // the width alone picks the layout and the settings label.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Spacing.xs) {
                    otherChoices(wraps: false, settings: .full)
                    Spacer(minLength: 0)
                }
                // Narrow (a half-width card at a larger text size): the
                // short "Settings…", then the settings symbol alone, keep
                // both choices on one row rather than "Open Settings…"
                // dropping to a line of its own and the card growing.
                HStack(spacing: Spacing.xs) {
                    otherChoices(wraps: false, settings: .short)
                    Spacer(minLength: 0)
                }
                HStack(spacing: Spacing.xxs) {
                    otherChoices(wraps: false, settings: .symbol)
                    Spacer(minLength: 0)
                }
                // Narrower: one under the other, each on one line.
                VStack(alignment: .leading, spacing: Spacing.xs) { otherChoices(wraps: false, settings: .full) }
                VStack(alignment: .leading, spacing: Spacing.xs) { otherChoices(wraps: false, settings: .short) }
                // Narrower still: a label free to wrap within the card
                // rather than push past its edge.
                VStack(alignment: .leading, spacing: Spacing.xs) { otherChoices(wraps: true, settings: .short) }
            }
            .controlSize(.small)
        }
        .padding(Spacing.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface(dimmed: true)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Choose the city for \(widgetName)")
    }

    /// How the way to Settings is named at a given width.
    enum SettingsLabel {
        case full, short, symbol
    }

    @ViewBuilder
    private func otherChoices(wraps: Bool, settings: SettingsLabel) -> some View {
        if let defaultPlace, !defaultPlace.isEmpty {
            choice(defaultIsLocal ? String(localized: "Keep \(defaultPlace)") : String(localized: "Keep Default"),
                   style: .secondary, wraps: wraps, action: keepDefault)
        } else if let continueAnyway {
            // No default to keep (the location was set elsewhere): a way on
            // to the permission step without choosing a city here.
            choice(String(localized: "Use Saved Location"), style: .secondary, wraps: wraps, action: continueAnyway)
        }
        // Settings has the same search first and the name and coordinates
        // to type in below it. "Open Settings…" where it fits on one line;
        // "Settings…" or its symbol in a half-width card at a larger text
        // size. One name for VoiceOver at every width: the full one.
        if settings == .symbol {
            Self.settingsSymbolButton(action: openSettings)
        } else {
            choice(Self.settingsTitle(short: settings == .short), style: .plain, wraps: wraps,
                   accessibilityLabel: Self.settingsTitle(short: false), action: openSettings)
        }
    }

    /// The symbol the card header's own settings button uses.
    static let settingsSymbol = "slider.horizontal.3"

    /// Settings as its symbol alone. The glass style already pads it to the
    /// small control height (24 pt) and its side insets; the whole of that
    /// rectangle, corners included, answers a click, so even the bare symbol
    /// is a 24 pt target or more. Extra padding would push it off the row.
    static func settingsSymbolButton(action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: settingsSymbol)
        }
        .buttonStyle(.glass(.plain))
        .cardFont(.callout)
        .fixedSize()
        .contentShape(Rectangle())
        .help(settingsTitle(short: false))
        .accessibilityLabel(Text(verbatim: settingsTitle(short: false)))
    }

    static func settingsTitle(short: Bool) -> String {
        short ? String(localized: "Settings…") : String(localized: "Open Settings…")
    }

    private func choice(
        _ title: String, style: GlassButtonStyle.Role, wraps: Bool, accessibilityLabel: String? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: wraps)
        }
        .buttonStyle(.glass(style))
        .cardFont(.callout)
        .fixedSize(horizontal: !wraps, vertical: false)
        .accessibilityLabel(Text(verbatim: accessibilityLabel ?? title))
    }
}

/// Shows its content while a widget still asks for its city, watching the
/// flag itself: a city chosen in Settings, or the default kept, takes the
/// prompt off the card at once.
struct CityPromptSlot<Content: View>: View {
    @ObservedObject var prefs: WidgetPrefs
    let widgetID: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        if prefs.needsPlace(widgetID) { content() }
    }
}

/// A new place widget's card asks one thing at a time: its city first, then
/// (this) its permission. Until the city is answered the permission request
/// waits, said in one line; the card's prompt above has the city.
struct PlaceFirstGate<Content: View>: View {
    @ObservedObject var prefs: WidgetPrefs
    let widgetID: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        if prefs.needsPlace(widgetID) {
            Label("After the city, it asks for permission to fetch its readings.", systemImage: PermissionWaiting.symbol)
                .cardFont(.caption)
                .cardSecondaryInk()
                .fixedSize(horizontal: false, vertical: true)
        } else {
            content()
        }
    }
}
