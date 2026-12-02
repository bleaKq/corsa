import CoreLocation
import SwiftUI

// Models mirror the JSON of server/index.mjs (snake_case keys are converted automatically).

struct Station: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let lat: Double
    let lon: Double
    let toward: String?          // next stop most trips continue to; nil = terminus
    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lon) }
}

struct NearbyStop: Codable, Identifiable {
    let id: String
    let name: String
    let toward: String?
    let lat: Double
    let lon: Double
    let distM: Int
    let live: Bool
    let lines: [Line]
}

struct Line: Codable, Identifiable, Hashable {
    let routeId: String
    let name: String?
    let color: String?
    let textColor: String?
    let headsign: String?
    let stopId: String
    let tripId: String
    let waits: [Int]             // seconds until the next departures
    let source: String           // "live" | "estimate" | "schedule" (only "schedule" until a GPS feed exists)
    var id: String { "\(routeId)|\(headsign ?? "")" }
    var tracking: Tracking { Tracking(source) }
}

/// How much an arrival time can be trusted — drives the badge frame.
enum Tracking {
    case live       // GPS, on time
    case estimate   // GPS, but traffic may shift it
    case schedule   // timetable only

    init(_ source: String) {
        switch source { case "live": self = .live; case "estimate": self = .estimate; default: self = .schedule }
    }
}

/// A line from /api/routes — search by number.
struct LineRef: Codable, Identifiable, Hashable {
    let routeId: String
    let name: String?
    let color: String?
    let textColor: String?
    let longName: String?
    var id: String { routeId }
}

struct LineDetail: Codable {
    let routeId: String
    let directions: [Direction]

    struct Direction: Codable, Identifiable {
        let headsign: String?
        let tripId: String
        let stops: [Stop]
        var id: String { tripId }
    }

    struct Stop: Codable, Identifiable {
        let stopId: String
        let name: String
        let toward: String?
        var id: String { stopId }
    }
}

struct RouteInfo: Codable, Identifiable, Hashable {
    let routeId: String
    let name: String?
    let color: String?
    let textColor: String?
    var id: String { routeId }
}

struct StopDetail: Codable {
    let id: String
    let name: String
    let toward: String?
    let lat: Double
    let lon: Double
    let live: Bool
    let lines: [Line]
    let notRunningToday: [RouteInfo]
}

struct Trip: Codable {
    let routeId: String
    let name: String?
    let color: String?
    let textColor: String?
    let tripId: String
    let headsign: String?
    let source: String
    let stops: [TripStop]
}

struct TripStop: Codable, Identifiable {
    let stopId: String
    let stationId: String?
    let name: String?
    let sec: Int                 // time of day in seconds (Belgrade)
    var id: String { "\(stopId)@\(sec)" }
}

/// GeoJSON from /api/routes/:id/shape — LineString or MultiLineString features.
struct Shape: Decodable {
    let lines: [[CLLocationCoordinate2D]]

    private struct FC: Decodable { let features: [Feature] }
    private struct Feature: Decodable { let geometry: Geometry }
    private struct Geometry: Decodable {
        let lines: [[CLLocationCoordinate2D]]
        enum K: String, CodingKey { case type, coordinates }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: K.self)
            let point = { (p: [Double]) in CLLocationCoordinate2D(latitude: p[1], longitude: p[0]) }
            switch try c.decode(String.self, forKey: .type) {
            case "LineString": lines = [try c.decode([[Double]].self, forKey: .coordinates).map(point)]
            case "MultiLineString": lines = try c.decode([[[Double]]].self, forKey: .coordinates).map { $0.map(point) }
            default: lines = []
            }
        }
    }

    init(from decoder: Decoder) throws {
        lines = try FC(from: decoder).features.flatMap(\.geometry.lines)
    }
}

enum API {
    static let base = URL(string: "https://corsa.169-58-110-90.sslip.io")!

    static func get<T: Decodable>(_ path: String, query: [URLQueryItem] = []) async throws -> T {
        var url = base.appending(path: path)
        if !query.isEmpty { url.append(queryItems: query) }
        let (data, response) = try await URLSession.shared.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(T.self, from: data)
    }

    static func stations() async throws -> [Station] { try await get("api/stations") }
    static func stop(_ id: String) async throws -> StopDetail { try await get("api/stations/\(id)") }
    static func trip(_ id: String) async throws -> Trip { try await get("api/trips/\(id)") }
    static func shape(route: String) async throws -> Shape { try await get("api/routes/\(route)/shape") }
    static func lines() async throws -> [LineRef] { try await get("api/routes") }
    static func line(_ id: String) async throws -> LineDetail { try await get("api/routes/\(id)") }
    static func nearby(_ c: CLLocationCoordinate2D) async throws -> [NearbyStop] {
        try await get("api/nearby", query: [.init(name: "lat", value: "\(c.latitude)"), .init(name: "lon", value: "\(c.longitude)")])
    }
}

extension Color {
    /// GTFS colours arrive as "#RRGGBB" (or nil).
    init?(hex: String?) {
        guard let hex, let v = UInt32(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) else { return nil }
        self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}
