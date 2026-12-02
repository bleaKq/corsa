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
                .overlay { TopBlur(height: geo.safeAreaInsets.top + 16) }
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

/// Sheet content: the current tab's stack, with the tab bar floating over its bottom edge.
/// Lists scroll under the bar and blur through its glass. In the dock only the bar shows and the
/// sheet is its plate; taller, the bar's own glass capsule fades in (it doesn't slide).
struct SheetTabs: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var state = state
        let docked = state.detent == .dock
        ZStack(alignment: .bottom) {
            Group {
                switch state.tab {
                case .search: NavigationStack(path: $state.searchPath) { SearchRoot().routes() }
                case .navigation: NavigationStack { NavigationRoot().sheetGlass() }
                case .favorites: NavigationStack(path: $state.favoritesPath) { FavoritesRoot().routes() }
                case .settings: NavigationStack { SettingsRoot().sheetGlass() }
                }
            }
            .id(state.tab)
            .transition(.blurReplace)   // tabs swap through a blur, header and button included
            .opacity(docked ? 0 : 1)
            .allowsHitTesting(!docked)

            // The keyboard owns the bottom while searching.
            DockBar(docked: docked)
                .opacity(state.searching ? 0 : 1)
                .allowsHitTesting(!state.searching)
        }
        // The bar keeps the same gap to the sheet's edge on every side (concentric corners), home indicator or not.
        .ignoresSafeArea(.container, edges: .bottom)
        .animation(.smooth(duration: 0.25), value: docked)
        .animation(.smooth(duration: 0.3), value: state.tab)
        .animation(.smooth(duration: 0.2), value: state.searching)
    }
}

struct DockBar: View {
    static let height: CGFloat = 64
    static let margin: CGFloat = 12

    @Environment(AppState.self) private var state
    @Environment(\.colorScheme) private var scheme
    let docked: Bool
    @Namespace private var selection

    var body: some View {
        HStack(spacing: 0) {
            ForEach(AppTab.allCases, id: \.self) { t in
                let on = state.tab == t
                Button { state.select(t) } label: {
                    VStack(spacing: 3) {
                        Image(systemName: t.icon).font(.system(size: 22, weight: .medium)).frame(height: 26)
                        Text(t.title).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
                    }
                    .foregroundStyle(on ? Color.accentColor : .primary)
                    .frame(maxWidth: .infinity, minHeight: Self.height - 8)
                    .background {
                        if on { Capsule().fill(Color.black.opacity(scheme == .dark ? 0.3 : 0.08)).matchedGeometryEffect(id: "tab", in: selection) }
                    }
                    .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(4)
        .background {
            if !docked {
                Color.clear
                    .glassEffect(.regular, in: .capsule)
                    .transition(.opacity)
            }
        }
        .padding(Self.margin)
        // Docked, the sheet is exactly the bar's plate: center it so the gaps above and below match.
        .frame(maxHeight: docked ? .infinity : nil)
        .animation(.smooth, value: state.tab)
    }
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
            // Scroll the last row clear of the floating tab bar.
            .contentMargins(.bottom, DockBar.height + DockBar.margin + 8, for: .scrollContent)
    }
}
