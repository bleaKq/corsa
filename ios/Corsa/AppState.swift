import CoreLocation
import SwiftUI

enum AppTab: CaseIterable {
    case search, navigation, favorites, settings

    var title: LocalizedStringKey {
        switch self {
        case .search: "Search"; case .navigation: "Navigation"; case .favorites: "Favorites"; case .settings: "Settings"
        }
    }
    var icon: String {
        switch self {
        case .search: "magnifyingglass"
        case .navigation: "arrow.triangle.turn.up.right.diamond.fill"
        case .favorites: "star.fill"
        case .settings: "gearshape.fill"
        }
    }
}

/// In-app overrides of the system language and appearance (Settings tab).
enum AppTheme: String, CaseIterable { case system, light, dark }

/// A place to get to: a street from search or a stop.
struct Place: Hashable {
    let name: String
    let subtitle: String?
    let lat: Double
    let lon: Double
    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lon) }
}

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
    case line(LineRef)
}

extension PresentationDetent {
    /// The dock: only the tab bar shows; the card unfolds from it.
    static let dock = Self.height(SheetTabs.dockHeight)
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
    let map = MapController()
    var center = belgrade
    var stations: [Station] = []
    var lines: [LineRef] = []
    var destination: Place?
    var selectedStop: String?
    var lineShape: [[CLLocationCoordinate2D]] = []
    var lineColor: Color = .accentColor

    // Favorites persist across launches.
    var favorites: [StopRef] = AppState.loadFavorites() {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(favorites), forKey: "favorites") }
    }

    let location = Location()

    /// "" follows the system; otherwise en, ru, sr (Cyrillic) or sr-Latn.
    var language: String = UserDefaults.standard.string(forKey: "language") ?? "" {
        didSet { UserDefaults.standard.set(language, forKey: "language") }
    }
    var theme: AppTheme = AppTheme(rawValue: UserDefaults.standard.string(forKey: "theme") ?? "") ?? .system {
        didSet { UserDefaults.standard.set(theme.rawValue, forKey: "theme"); applyTheme() }
    }
    /// The search field is open: the keyboard is up, so the tab bar steps aside.
    var searching = false

    var locale: Locale { language.isEmpty ? .current : Locale(identifier: language) }
    /// Light/dark is set on the windows, not with preferredColorScheme: that rebuilt the sheet
    /// without its glass (it turned opaque white). Windows also cover sheets and the map.
    func applyTheme() {
        let style: UIUserInterfaceStyle = switch theme { case .system: .unspecified; case .light: .light; case .dark: .dark }
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows { window.overrideUserInterfaceStyle = style }
        }
    }

    /// Language for map labels. The tiles carry Serbian only in Cyrillic, so both Serbian variants map to "sr".
    var mapLanguage: String {
        let code = language.isEmpty ? (Bundle.main.preferredLocalizations.first ?? "en") : language
        return code.hasPrefix("sr") ? "sr" : code
    }

    // MARK: data

    func loadStations() async {
        async let lineList = try? API.lines()
        if stations.isEmpty, let all = try? await API.stations() {
            stations = all
        }
        if lines.isEmpty { lines = await lineList ?? [] }
    }

    // MARK: navigation

    /// Opens a stop in the current tab's stack (only Search and Favorites have one).
    func open(_ stop: StopRef) {
        if tab != .favorites { tab = .search }
        if tab == .favorites { favoritesPath.append(.stop(stop)) } else { searchPath.append(.stop(stop)) }
        if detent == .dock { detent = .medium }
    }

    /// Tab bar tap: another tab switches; the same tab opens the card, then pops to its root, then tucks it into the dock.
    func select(_ t: AppTab) {
        restoreTask?.cancel()
        restoreDetent = nil
        withAnimation(.smooth) {
            if t != tab {
                tab = t
                if detent == .dock { detent = .medium }
            } else if detent == .dock {
                detent = .medium
            } else if t == .search, !searchPath.isEmpty {
                searchPath = []
            } else if t == .favorites, !favoritesPath.isEmpty {
                favoritesPath = []
            } else {
                detent = .dock
            }
        }
    }

    /// Route planning lives in the Navigation tab; this hands it a destination.
    func directions(to place: Place) {
        destination = place
        withAnimation(.smooth) {
            tab = .navigation
            if detent == .dock { detent = .medium }
        }
        focus(place.coordinate)
    }

    func isFavorite(_ id: String) -> Bool { favorites.contains { $0.id == id } }
    func toggleFavorite(_ stop: StopRef) {
        if isFavorite(stop.id) { favorites.removeAll { $0.id == stop.id } } else { favorites.append(stop) }
    }

    // MARK: map

    private var restoreDetent: PresentationDetent?
    private var restoreTask: Task<Void, Never>?

    /// Centers a coordinate in the part of the map the medium sheet leaves visible.
    func focus(_ c: CLLocationCoordinate2D) { map.focus(c) }

    func centerOnUser() {
        location.request()
        if let c = location.coordinate ?? map.userCoordinate { map.center(on: c) }
    }

    private var lineRoute: String?

    func showLine(route: String, color: Color?) async {
        lineRoute = route
        lineColor = color ?? .accentColor
        let shape = (try? await API.shape(route: route).lines) ?? []
        if lineRoute == route { lineShape = shape }   // the trip may have closed while the shape was loading
    }

    func clearLine() { lineRoute = nil; lineShape = [] }

    /// A user pan/zoom tucks the card into the dock; it comes back once the map settles (like Apple Maps).
    func cameraMoving() {
        restoreTask?.cancel()
        if restoreDetent == nil, detent != .dock, detent != .large {
            restoreDetent = detent
            withAnimation(.smooth) { detent = .dock }
        }
    }

    func cameraSettled(_ c: CLLocationCoordinate2D) {
        center = c
        guard let back = restoreDetent else { return }
        restoreTask = Task {
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled else { return }
            restoreDetent = nil
            withAnimation(.smooth) { detent = back }
        }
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
        manager.distanceFilter = 50   // Nearby only cares about ~100 m moves; spares the battery and re-renders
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
