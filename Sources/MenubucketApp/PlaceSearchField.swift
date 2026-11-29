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

    @Published var query = "" {
        didSet { if query != oldValue { scheduleSearch() } }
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
    /// The pause after typing before a search starts.
    var debounce: Duration = .milliseconds(450)

    private var task: Task<Void, Never>?

    private func scheduleSearch() {
        task?.cancel()
        guard PlaceSearch.url(query: query, language: language) != nil else {
            state = .idle
            return
        }
        let delay = debounce
        task = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.run()
        }
    }

    /// Searches now (Return, or Try Again).
    func searchNow() {
        task?.cancel()
        task = Task { [weak self] in await self?.run() }
    }

    func clear() {
        task?.cancel()
        query = ""
        state = .idle
    }

    func run() async {
        let query = query
        guard let url = PlaceSearch.url(query: query, language: language) else {
            state = .idle
            return
        }
        state = .searching
        do {
            let places = try PlaceSearch.parse(try await fetch(url))
            guard !Task.isCancelled, query == self.query else { return }
            state = places.isEmpty ? .empty(query.trimmingCharacters(in: .whitespacesAndNewlines)) : .results(places)
        } catch {
            guard !Task.isCancelled, query == self.query else { return }
            state = .failed
        }
    }
}

/// The City row of a widget's settings: the current place, a search field,
/// and the matches as a list to pick from.
struct PlaceSearchField: View {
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
            TextField("Search for a city", text: $model.query)
                .textFieldStyle(.roundedBorder)
                .onSubmit { model.searchNow() }
                .accessibilityLabel("Search for a city")
            status
            Text("Looks the name up at \(PlaceSearch.host). Only what you type and your language are sent; BarShelf does not use your location.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .animation(Motion.respecting(reduceMotion, Motion.quick), value: model.state)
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
                Button("Try Again") { model.searchNow() }
                    .controlSize(.small)
            }
        case .results(let places):
            VStack(spacing: 0) {
                ForEach(places) { place in
                    Button {
                        choose(place)
                        model.clear()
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
