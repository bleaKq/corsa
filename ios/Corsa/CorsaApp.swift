import MapKit
import SwiftUI

@main
struct CorsaApp: App {
    @State private var state = AppState()

    var body: some Scene {
        WindowGroup {
            MapScreen().environment(state)
        }
    }
}

/// Full-screen map with a Find My-style sheet: its smallest detent is just the tab bar (the "dock"),
/// and the card unfolds from it. The map stays interactive under the sheet.
struct MapScreen: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var state = state
        Map(position: $state.camera) {
            ForEach(state.lineShape.indices, id: \.self) { i in
                MapPolyline(coordinates: state.lineShape[i])
                    .stroke(state.lineColor, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
            }
            ForEach(state.visibleStops) { stop in
                Annotation(stop.name, coordinate: stop.coordinate, anchor: .center) {
                    StopMarker(selected: stop.id == state.selectedStop) {
                        state.open(StopRef(id: stop.id, name: stop.name, toward: stop.toward))
                    }
                    .accessibilityLabel(Text(verbatim: stop.name))
                }
                .annotationTitles(.hidden)
            }
            if let place = state.destination {
                Marker(place.name, systemImage: "mappin", coordinate: place.coordinate).tint(.red)
            }
            UserAnnotation()
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll))
        .safeAreaPadding(.bottom, 90)   // keeps the Apple Maps logo and legal link above the dock
        .mapControls {
            MapUserLocationButton()
            MapCompass()
        }
        .onMapCameraChange(frequency: .continuous) { _ in state.cameraMoving() }
        .onMapCameraChange(frequency: .onEnd) { ctx in state.cameraSettled(ctx.region) }
        .task { await state.loadStations() }
        .sheet(isPresented: .constant(true)) {
            SheetTabs()
                .environment(state)
                .presentationDetents([.dock, .medium, .large], selection: $state.detent)
                .presentationBackgroundInteraction(.enabled)
                .presentationDragIndicator(.visible)
                .interactiveDismissDisabled()
        }
    }
}

struct StopMarker: View {
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(.white)
                .stroke(selected ? Color.accentColor : Color.gray, lineWidth: selected ? 3.5 : 1.5)
                .frame(width: selected ? 18 : 11, height: selected ? 18 : 11)
                .frame(width: 30, height: 30)       // bigger tap target than the dot
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.smooth, value: selected)
    }
}

/// Sheet content: the current tab's stack above a full-width tab bar.
/// In the dock detent only the bar shows and the sheet itself is its plate (like Find My);
/// taller, the bar gets its own glass capsule.
struct SheetTabs: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var state = state
        let docked = state.detent == .dock
        Group {
            switch state.tab {
            case .search: NavigationStack(path: $state.searchPath) { SearchRoot().routes() }
            case .navigation: NavigationStack { NavigationRoot().sheetGlass() }
            case .favorites: NavigationStack(path: $state.favoritesPath) { FavoritesRoot().routes() }
            case .profile: NavigationStack { ProfileRoot().sheetGlass() }
            }
        }
        .opacity(docked ? 0 : 1)
        .allowsHitTesting(!docked)
        .safeAreaBar(edge: .bottom, spacing: 0) { DockBar(docked: docked) }
        .animation(.smooth, value: docked)
    }
}

struct DockBar: View {
    @Environment(AppState.self) private var state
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
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background {
                        if on { Capsule().fill(.primary.opacity(0.1)).matchedGeometryEffect(id: "tab", in: selection) }
                    }
                    .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(4)
        .background {
            if !docked { Color.clear.glassEffect(.regular, in: .capsule) }
        }
        .padding(.horizontal, docked ? 8 : 14)
        .padding(.bottom, docked ? 4 : 10)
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
        scrollContentBackground(.hidden).containerBackground(.clear, for: .navigation)
    }
}
