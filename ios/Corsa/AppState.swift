import CoreLocation
import MapKit
import SwiftUI

enum AppTab: Hashable { case search, favorites, profile }

struct StopRef: Hashable, Codable {
    let id: String
    let name: String
    let toward: String?
}

struct TripRef: Hashable {
    let tripId: String
    let fromStop: String
    let routeId: String
    let name: String?
    let color: String?
    let textColor: String?
    let headsign: String?
}

enum Route: Hashable {
    case stop(StopRef)
    case trip(TripRef)
}

extension PresentationDetent {
    /// The dock: only the tab bar shows; the card unfolds from it.
    static let dock = Self.height(96)
}

let belgrade = CLLocationCoordinate2D(latitude: 44.8166, longitude: 20.4601)

@MainActor @Observable
final class AppState {
    // Sheet + tabs
    var tab: AppTab = .search
    var detent: PresentationDetent = .medium
    var searchPath: [Route] = []
    var favoritesPath: [Route] = []

    // Map
    var camera: MapCameraPosition = .region(MKCoordinateRegion(center: belgrade, latitudinalMeters: 2500, longitudinalMeters: 2500))
    var center = belgrade
    var stations: [Station] = []
    var visibleStops: [Station] = []
    var selectedStop: String?
    var lineShape: [[CLLocationCoordinate2D]] = []
    var lineColor: Color = .accentColor

    // Favorites persist across launches.
    var favorites: [StopRef] = AppState.loadFavorites() {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(favorites), forKey: "favorites") }
    }

    let location = Location()

    // MARK: data

    func loadStations() async {
        guard stations.isEmpty, let all = try? await API.stations() else { return }
        stations = all
        updateVisible(region: nil)
    }

    // MARK: navigation

    /// Opens a stop in the current tab's stack (Profile has none, so it switches to Search).
    func open(_ stop: StopRef) {
        if tab == .profile { tab = .search }
        if tab == .favorites { favoritesPath.append(.stop(stop)) } else { searchPath.append(.stop(stop)) }
        if detent == .dock { detent = .medium }
    }

    func isFavorite(_ id: String) -> Bool { favorites.contains { $0.id == id } }
    func toggleFavorite(_ stop: StopRef) {
        if isFavorite(stop.id) { favorites.removeAll { $0.id == stop.id } } else { favorites.append(stop) }
    }

    // MARK: map

    private var programmaticMove = true   // the initial camera is ours too
    private var restoreDetent: PresentationDetent?
    private var restoreTask: Task<Void, Never>?

    /// Centers a coordinate in the part of the map the medium sheet leaves visible.
    func focus(_ c: CLLocationCoordinate2D) {
        programmaticMove = true
        let span = 0.008
        withAnimation(.smooth) {
            camera = .region(MKCoordinateRegion(center: .init(latitude: c.latitude - span * 0.25, longitude: c.longitude),
                                                span: .init(latitudeDelta: span, longitudeDelta: span)))
        }
    }

    func showLine(route: String, color: Color?) async {
        lineColor = color ?? .accentColor
        lineShape = (try? await API.shape(route: route).lines) ?? []
    }

    func clearLine() { lineShape = [] }

    /// A user pan/zoom tucks the card into the dock; it comes back once the map settles (like Apple Maps).
    func cameraMoving() {
        guard !programmaticMove else { return }
        restoreTask?.cancel()
        if restoreDetent == nil, detent != .dock, detent != .large {
            restoreDetent = detent
            withAnimation(.smooth) { detent = .dock }
        }
    }

    func cameraSettled(_ region: MKCoordinateRegion) {
        programmaticMove = false
        center = region.center
        updateVisible(region: region)
        guard let back = restoreDetent else { return }
        restoreTask = Task {
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled else { return }
            restoreDetent = nil
            withAnimation(.smooth) { detent = back }
        }
    }

    /// Stops are drawn only when zoomed in, and only those on screen (SwiftUI Map slows down with thousands).
    private var lastRegion: MKCoordinateRegion?
    private func updateVisible(region: MKCoordinateRegion?) {
        guard let r = region ?? lastRegion else { return }
        lastRegion = r
        guard r.span.latitudeDelta < 0.03 else { visibleStops = []; return }
        let latR = r.span.latitudeDelta / 2, lonR = r.span.longitudeDelta / 2
        visibleStops = stations
            .filter { abs($0.lat - r.center.latitude) < latR && abs($0.lon - r.center.longitude) < lonR }
            .prefix(400)
            .map { $0 }
    }

    private static func loadFavorites() -> [StopRef] {
        guard let data = UserDefaults.standard.data(forKey: "favorites") else { return [] }
        return (try? JSONDecoder().decode([StopRef].self, from: data)) ?? []
    }
}

/// When-in-use location, requested only where it is needed (the Nearby list).
@Observable
final class Location: NSObject, CLLocationManagerDelegate {
    var coordinate: CLLocationCoordinate2D?
    private let manager = CLLocationManager()

    override init() {
        super.init()
        manager.delegate = self
    }

    func request() {
        manager.requestWhenInUseAuthorization()
        manager.startUpdatingLocation()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        coordinate = locations.last?.coordinate
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways {
            manager.startUpdatingLocation()
        }
    }
}

/// Seconds since midnight in Belgrade — GTFS times are local to the city, not the phone.
func belgradeNowSeconds() -> Int {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "Europe/Belgrade")!
    let c = cal.dateComponents([.hour, .minute, .second], from: .now)
    return (c.hour ?? 0) * 3600 + (c.minute ?? 0) * 60 + (c.second ?? 0)
}
