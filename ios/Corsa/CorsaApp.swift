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
            UserAnnotation()
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll))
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

struct SheetTabs: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var state = state
        TabView(selection: $state.tab) {
            Tab("Search", systemImage: "magnifyingglass", value: AppTab.search) {
                NavigationStack(path: $state.searchPath) { SearchRoot().routes() }
            }
            Tab("Favorites", systemImage: "star", value: AppTab.favorites) {
                NavigationStack(path: $state.favoritesPath) { FavoritesRoot().routes() }
            }
            Tab("Profile", systemImage: "person.crop.circle", value: AppTab.profile) {
                NavigationStack { ProfileRoot().sheetGlass() }
            }
        }
    }
}

extension View {
    /// Destinations for every tab's stack; keeps the sheet's glass visible on pushed screens.
    func routes() -> some View {
        sheetGlass().navigationDestination(for: Route.self) { route in
            switch route {
            case .stop(let stop): StopView(stop: stop).sheetGlass()
            case .trip(let trip): TripView(ref: trip).sheetGlass()
            }
        }
    }

    /// Lists draw an opaque background by default; inside the sheet we want its Liquid Glass.
    func sheetGlass() -> some View {
        scrollContentBackground(.hidden).containerBackground(.clear, for: .navigation)
    }
}
