import SwiftUI

@main
struct CorsaApp: App {
    @State private var state = AppState()

    var body: some Scene {
        WindowGroup {
            MapScreen()
                .environment(state)
                .environment(\.locale, state.locale)
                .preferredColorScheme(state.colorScheme)
        }
    }
}

/// Full-screen map with a Find My-style sheet: its smallest detent is just the tab bar (the "dock"),
/// and the card unfolds from it. The map stays interactive under the sheet.
struct MapScreen: View {
    @Environment(AppState.self) private var state
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        @Bindable var state = state
        GeometryReader { geo in
            Group {
                if state.map.engine == .apple {
                    AppleMap()
                } else {
                    CorsaMap(state: state, stations: state.stations, selected: state.selectedStop, line: state.lineShape,
                             lineColor: state.lineColor, destination: state.destination, dark: scheme == .dark,
                             lang: state.mapLanguage)
                }
            }
                .ignoresSafeArea()
                .overlay { TopBlur(height: (geo.safeAreaInsets.top + 16) / 2) }
                .overlay(alignment: .topTrailing) {
                    MapButtons().padding(.top, 8).padding(.trailing, 12)
                }
                .overlay(alignment: .trailing) {
                    // Between the buttons and the sheet: the right edge zooms.
                    EdgeZoom()
                        .padding(.top, 120)
                        .padding(.bottom, state.detent == .dock ? 110 : geo.size.height / 2 + 16)
                }
                .onAppear { state.map.mediumInset = geo.size.height / 2; state.map.viewSize = geo.size }
                .onChange(of: geo.size) { _, size in state.map.mediumInset = size.height / 2; state.map.viewSize = size }
        }
        .task { await state.loadStations() }
        .sheet(isPresented: .constant(true)) {
            SheetTabs()
                .environment(state)
                .environment(\.locale, state.locale)
                .preferredColorScheme(state.colorScheme)
                .presentationDetents([.dock, .medium, .large], selection: $state.detent)
                .presentationBackgroundInteraction(.enabled)
                .presentationDragIndicator(.visible)
                .interactiveDismissDisabled()
        }
    }
}

/// Sheet content: the system tab bar inside the sheet, the way Find My does it (per Apple: a tab
/// controller presented in the sheet). The system keeps the bar pinned while the sheet is dragged and
/// fits it to the sheet's corners. In the dock only the bar shows; the content fades in with the height.
struct SheetTabs: View {
    /// The docked sheet: just the tab bar with its margins.
    static let dockHeight: CGFloat = 88

    @Environment(AppState.self) private var state
    @State private var height: CGFloat = 0

    /// 0 in the dock, 1 a good way towards medium. Follows the sheet live while it's dragged.
    private var reveal: Double {
        let start = Self.dockHeight + 50, span: CGFloat = 200
        return Double(min(max((height - start) / span, 0), 1))
    }

    var body: some View {
        @Bindable var state = state
        // Taps go through select(): the same tab opens the card, pops to root, then docks it.
        let selection = Binding(get: { state.tab }, set: { state.select($0) })
        TabView(selection: selection) {
            ForEach(AppTab.allCases, id: \.self) { t in
                Tab(t.title, systemImage: t.icon, value: t) {
                    Group {
                        switch t {
                        case .search: NavigationStack(path: $state.searchPath) { SearchRoot().routes() }
                        case .navigation: NavigationStack { NavigationRoot().sheetGlass() }
                        case .favorites: NavigationStack(path: $state.favoritesPath) { FavoritesRoot().routes() }
                        case .settings: NavigationStack { SettingsRoot().sheetGlass() }
                        }
                    }
                    .environment(\.tabActive, state.tab == t)
                    .opacity(reveal)
                    .allowsHitTesting(reveal > 0.6)
                    // The keyboard owns the bottom while searching.
                    .toolbarVisibility(state.searching ? .hidden : .visible, for: .tabBar)
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .animation(.smooth(duration: 0.2), value: reveal)
    }
}

extension EnvironmentValues {
    /// Whether this tab is the one on screen: its header blurs in when it becomes active.
    @Entry var tabActive = true
}

extension View {
    /// Destinations for every tab's stack; keeps the sheet's glass visible on pushed screens.
    func routes() -> some View {
        sheetGlass().navigationDestination(for: Route.self) { route in
            switch route {
            case .stop(let stop): StopView(stop: stop).sheetGlass()
            case .trip(let trip): TripView(ref: trip).sheetGlass()
            case .line(let line): LineView(ref: line).sheetGlass()
            }
        }
    }

    /// Lists draw an opaque background by default; inside the sheet we want its Liquid Glass.
    func sheetGlass() -> some View {
        scrollContentBackground(.hidden)
            .containerBackground(.clear, for: .navigation)
    }
}
