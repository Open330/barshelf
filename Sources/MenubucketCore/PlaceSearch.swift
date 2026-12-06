import Foundation

/// A place found by name, for widgets that need a location (Weather, Air
/// Quality). Looked up at Open-Meteo's geocoding service, the same provider
/// those widgets already use, so no Location permission is involved: only
/// the text the person typed and their language are sent.
public struct GeocodedPlace: Equatable, Sendable, Identifiable {
    public var id: Int
    /// The place's name in the requested language, e.g. "서울" or "Seoul".
    public var name: String
    public var latitude: Double
    public var longitude: Double
    /// The first-level region (state, province, 도), when known.
    public var region: String?
    public var country: String?
    public var countryCode: String?

    public init(
        id: Int, name: String, latitude: Double, longitude: Double,
        region: String? = nil, country: String? = nil, countryCode: String? = nil
    ) {
        self.id = id
        self.name = name
        self.latitude = latitude
        self.longitude = longitude
        self.region = region
        self.country = country
        self.countryCode = countryCode
    }

    /// What tells two places of the same name apart: "Oregon, United States".
    /// A region that only repeats the name is left out.
    public var detail: String {
        var parts: [String] = []
        if let region, !region.isEmpty, region != name { parts.append(region) }
        if let country, !country.isEmpty { parts.append(country) }
        return parts.joined(separator: ", ")
    }

    /// The coordinates as the widgets store them: decimal degrees, four
    /// places (about 10 m), no exponent.
    public var latitudeText: String { PlaceSearch.coordinateText(latitude) }
    public var longitudeText: String { PlaceSearch.coordinateText(longitude) }
}

public enum PlaceSearch {
    /// The service's host, as named to the person before a lookup.
    public static let host = "geocoding-api.open-meteo.com"

    /// The service as a person knows it, for text with little room (a
    /// half-width card): "Open‑Meteo", its hyphen non-breaking (U+2011) so
    /// a line never ends at "Open-". The settings pane names the full host.
    public static let serviceName = "Open\u{2011}Meteo"

    /// How many places a search returns.
    public static let resultLimit = 8

    /// The search request for `query` with names in `language` (an ISO 639-1
    /// code such as "ko"; Open-Meteo falls back to English for names it has
    /// no translation of). Nil for a query too short to search.
    public static func url(query: String, language: String) -> URL? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return nil }
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.path = "/v1/search"
        components.queryItems = [
            URLQueryItem(name: "name", value: trimmed),
            URLQueryItem(name: "count", value: String(resultLimit)),
            URLQueryItem(name: "language", value: languageCode(language)),
            URLQueryItem(name: "format", value: "json"),
        ]
        return components.url
    }

    /// "ko-KR", "ko_KR" or "ko" → "ko"; anything unusable → "en".
    public static func languageCode(_ identifier: String) -> String {
        let code = identifier.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init)?.lowercased() ?? ""
        return code.count == 2 || code.count == 3 ? code : "en"
    }

    public enum ParseError: Error, Equatable {
        /// Not the service's JSON, or the service reported an error.
        case unexpectedResponse(String?)
    }

    /// The places in a search response. A response with no `results` key is
    /// the service's way of saying nothing matched: an empty list, not an
    /// error. Entries without a name or valid coordinates are skipped.
    public static func parse(_ data: Data) throws -> [GeocodedPlace] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ParseError.unexpectedResponse(nil)
        }
        if object["error"] as? Bool == true {
            throw ParseError.unexpectedResponse(object["reason"] as? String)
        }
        guard let results = object["results"] as? [[String: Any]] else { return [] }
        var seen: Set<Int> = []
        return results.compactMap { entry in
            guard let id = exactInteger(entry["id"]), seen.insert(id).inserted,
                  let name = (entry["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty,
                  let latitude = number(entry["latitude"]), (-90...90).contains(latitude),
                  let longitude = number(entry["longitude"]), (-180...180).contains(longitude)
            else { return nil }
            return GeocodedPlace(
                id: id,
                name: name,
                latitude: latitude,
                longitude: longitude,
                region: entry["admin1"] as? String,
                country: entry["country"] as? String,
                countryCode: entry["country_code"] as? String
            )
        }
    }

    /// Decimal degrees with at most four places and no trailing zeros:
    /// 37.566 → "37.566", -122.4194155 → "-122.4194".
    public static func coordinateText(_ value: Double) -> String {
        let rounded = (value * 10_000).rounded() / 10_000
        var text = String(format: "%.4f", rounded)
        while text.contains("."), text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text == "-0" ? "0" : text
    }

    /// An id the service sent as a whole number that fits an `Int`; a
    /// fraction, a string, a Boolean or an out-of-range number is not one,
    /// and the entry is skipped rather than given a made-up id.
    static func exactInteger(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let double = number.doubleValue
        guard double.isFinite, double == double.rounded(),
              double >= -9_007_199_254_740_992, double <= 9_007_199_254_740_992
        else { return nil }
        return Int(exactly: double)
    }

    private static func number(_ value: Any?) -> Double? {
        if let double = value as? Double { return double }
        if let int = value as? Int { return Double(int) }
        if let number = value as? NSNumber { return number.doubleValue }
        return nil
    }
}
