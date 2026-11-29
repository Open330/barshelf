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
        task = nil
        generation += 1
        state = .idle
    }

    /// The search under way, for tests to wait on.
    func waitForSearch() async {
        await task?.value
    }
}

/// The City row of a widget's settings: the current place, a search field,
/// and the matches as a list to pick from.
struct PlaceSearchField: View {
    /// What a search sends, and to whom.
    static var disclosure: String {
        String(localized: "Search sends the name you type and your language to \(PlaceSearch.host). BarShelf does not use your location.")
    }

    /// The place the widget shows now.
    let current: String
    let choose: (GeocodedPlace) -> Void

    @StateObject private var model = PlaceSearchModel()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            LabeledContent("City") {
                Text(verbatim: current.isEmpty ? "—" : current)
                    .foregroundStyle(.secondary)
            }
            // Said before anything can be sent.
            Text(Self.disclosure)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Spacing.xs) {
                TextField("City name", text: $model.query)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { model.search() }
                    .accessibilityLabel("City name")
                    .accessibilityHint(Self.disclosure)
                Button("Search") { model.search() }
                    .disabled(!model.canSearch)
                    .accessibilityHint(Self.disclosure)
            }
            status
        }
        .animation(Motion.respecting(reduceMotion, Motion.quick), value: model.state)
        .onDisappear { model.cancel() }
    }

    @ViewBuilder
    private var status: some View {
        switch model.state {
        case .idle:
            EmptyView()
        case .searching:
            HStack(spacing: Spacing.xs) {
                ProgressView().controlSize(.small)
                Text("Searching…").font(.callout).foregroundStyle(.secondary)
            }
        case .empty(let query):
            Text("No place called “\(query)”. Try another spelling or a nearby city.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        case .failed:
            HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                Label("Couldn’t reach the place search. Check your internet connection.", systemImage: "wifi.exclamationmark")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: Spacing.xs)
                Button("Try Again") { model.search() }
                    .controlSize(.small)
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
                            if !place.detail.isEmpty {
                                Text(verbatim: place.detail)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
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
