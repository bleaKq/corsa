import SwiftUI

@main
struct CorsaApp: App {
    @State private var state = AppState()

    var body: some Scene {
        WindowGroup {
            MapScreen()
                .environment(state)
                .environment(\.locale, state.locale)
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
        .onAppear { state.applyTheme() }
        .task { await state.loadStations() }
        .sheet(isPresented: .constant(true)) {
            SheetTabs()
                .environment(state)
                .environment(\.locale, state.locale)
                .presentationDetents([.dock, .medium, .large], selection: $state.detent)
                .presentationBackgroundInteraction(.enabled)
                .presentationContentInteraction(.scrolls)
                .presentationDragIndicator(.visible)
                .interactiveDismissDisabled()
        }
    }
}

/// Sheet content: every tab's stack, with our tab bar pinned to the sheet's bottom edge.
/// (The system TabView inside a sheet drew an opaque plate and sat on top of the card — not Find My.)
/// All four stay alive so switching keeps scroll and pushed screens, and the old header can blur out
/// while the new one blurs in; the rest swaps instantly. In the dock the sheet itself is the bar's
/// plate; as the card is pulled up, the content and the bar's own glass fade in with its height.
struct SheetTabs: View {
    static let dockHeight = DockBar.plate

    @Environment(AppState.self) private var state
    @State private var height: CGFloat = 0

    /// 0 in the dock, 1 a good way towards medium. Follows the sheet live while it's dragged.
    private var reveal: Double {
        let start = Self.dockHeight + 50, span: CGFloat = 200
        return Double(min(max((height - start) / span, 0), 1))
    }

    var body: some View {
        @Bindable var state = state
        ZStack(alignment: .bottom) {
            ZStack {
                stack(.search, path: state.searchPath) {
                    NavigationStack(path: $state.searchPath) { SearchRoot().routes() }
                }
                stack(.navigation) { NavigationStack { NavigationRoot().sheetGlass() } }
                stack(.favorites, path: state.favoritesPath) {
                    NavigationStack(path: $state.favoritesPath) { FavoritesRoot().routes() }
                }
                stack(.settings) { NavigationStack { SettingsRoot().sheetGlass() } }
            }
            .opacity(reveal)
            .allowsHitTesting(reveal > 0.6)

            // The keyboard owns the bottom while searching.
            DockBar(reveal: reveal)
                .opacity(state.searching ? 0 : 1)
                .allowsHitTesting(!state.searching)
        }
        // Same gap from the bar to the sheet's edge on every side, home indicator or not.
        .ignoresSafeArea(.container, edges: .bottom)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .animation(.smooth(duration: 0.2), value: reveal)
        .animation(.smooth(duration: 0.2), value: state.searching)
    }

    /// One tab's stack. Hidden tabs keep their root's header around to blur it out; a pushed screen hides at once.
    private func stack<S: View>(_ tab: AppTab, path: [Route] = [], @ViewBuilder _ content: () -> S) -> some View {
        let active = state.tab == tab
        return content()
            .environment(\.tabActive, active)
            .opacity(active || path.isEmpty ? 1 : 0)
            .animation(nil, value: active)
            .allowsHitTesting(active)
            .accessibilityHidden(!active)
            .zIndex(active ? 1 : 0)
    }
}

struct DockBar: View {
    static let height: CGFloat = 64
    static let margin: CGFloat = 12
    /// The docked sheet: just the bar with an equal margin all round.
    static let plate = height + 2 * margin

    @Environment(AppState.self) private var state
    @Environment(\.colorScheme) private var scheme
    let reveal: Double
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
                    .transaction { $0.animation = nil }   // icons just change tint; only the pill moves
                    .frame(maxWidth: .infinity)
                    .frame(height: Self.height - 8)       // fixed: a flexible height let the pill get squashed
                    .background {
                        if on {
                            Capsule().fill(Color.black.opacity(scheme == .dark ? 0.3 : 0.08))
                                .matchedGeometryEffect(id: "tab", in: selection)
                        }
                    }
                    .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(4)
        .frame(height: Self.height)
        .background {
            // Docked there's no capsule: the sheet is the plate. It fades in as the card grows.
            Color.clear
                .glassEffect(.regular, in: .capsule)
                .opacity(reveal)
        }
        .padding(Self.margin)
        .animation(.smooth, value: state.tab)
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
            // Scroll the last row clear of the floating tab bar.
            .contentMargins(.bottom, DockBar.height + DockBar.margin + 8, for: .scrollContent)
    }
}
