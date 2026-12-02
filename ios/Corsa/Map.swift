import MapLibre
import SwiftUI

/// Handle on the MapLibre view for the rest of the app: camera moves, zoom, north.
@MainActor @Observable
final class MapController {
    @ObservationIgnored weak var view: MLNMapView?
    /// Map rotation in degrees, for the compass button.
    var direction: Double = 0
    /// Height the medium sheet covers; focused points are centred in what is left above it.
    @ObservationIgnored var mediumInset: CGFloat = 400
    @ObservationIgnored private var pending: CLLocationCoordinate2D?

    var zoomLevel: Double { view?.zoomLevel ?? 15 }

    func attach(_ view: MLNMapView) {
        self.view = view
        if let c = pending { pending = nil; focus(c) }
    }

    /// Puts a point in the middle of the map area the medium sheet leaves visible.
    func focus(_ c: CLLocationCoordinate2D) {
        guard let view else { pending = c; return }
        let zoom = max(view.zoomLevel, 16)
        // MapLibre's world is 512 pt wide at zoom 0.
        let metersPerPoint = 40_075_016.686 * cos(c.latitude * .pi / 180) / (512 * pow(2, zoom))
        let shift = Double(mediumInset / 2) * metersPerPoint / 111_320
        view.setCenter(.init(latitude: c.latitude - shift, longitude: c.longitude), zoomLevel: zoom, animated: true)
    }

    func center(on c: CLLocationCoordinate2D) {
        view?.setCenter(c, zoomLevel: max(zoomLevel, 15), animated: true)
    }

    func setZoom(_ level: Double) {
        view?.setZoomLevel(min(max(level, 9), 19), animated: false)
    }

    func resetNorth() { view?.resetNorth() }

    var userCoordinate: CLLocationCoordinate2D? { view?.userLocation?.location?.coordinate }
}

/// Our own map: Serbia PMTiles from the server with the Protomaps style, plus stops, the open line and the destination.
struct CorsaMap: UIViewRepresentable {
    let state: AppState
    let stations: [Station]
    let selected: String?
    let line: [[CLLocationCoordinate2D]]
    let lineColor: Color
    let destination: Place?
    let dark: Bool

    func makeCoordinator() -> Coordinator { Coordinator(state: state) }

    func makeUIView(context: Context) -> MLNMapView {
        let map = MLNMapView(frame: .zero, styleURL: Self.styleURL(dark: dark))
        map.delegate = context.coordinator
        map.setCenter(belgrade, zoomLevel: 14.5, animated: false)
        map.showsUserLocation = true
        map.allowsTilting = false
        map.compassView.compassVisibility = .hidden   // our own compass button sits in the right-hand pill
        map.logoViewPosition = .bottomLeft
        map.logoViewMargins = CGPoint(x: 12, y: 104)  // above the dock
        map.attributionButtonPosition = .bottomLeft
        map.attributionButtonMargins = CGPoint(x: 100, y: 104)

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap(_:)))
        for r in map.gestureRecognizers ?? [] where (r as? UITapGestureRecognizer)?.numberOfTapsRequired == 2 {
            tap.require(toFail: r)   // a double tap zooms; don't also open a stop
        }
        map.addGestureRecognizer(tap)

        context.coordinator.dark = dark
        state.map.attach(map)
        return map
    }

    func updateUIView(_ map: MLNMapView, context: Context) {
        let c = context.coordinator
        c.stations = stations
        c.selected = selected
        c.line = line
        c.lineColor = UIColor(lineColor)
        c.destination = destination
        if c.dark != dark {
            c.dark = dark
            map.styleURL = Self.styleURL(dark: dark)   // overlays come back in didFinishLoading
        } else if let style = map.style {
            c.sync(style)
        }
    }

    /// The server builds the style; labels follow the app language (Serbian labels are Cyrillic for now).
    static func styleURL(dark: Bool) -> URL {
        let lang = Bundle.main.preferredLocalizations.first.map { $0.hasPrefix("sr") ? "sr" : $0 } ?? "en"
        return API.base.appending(path: "api/style.json").appending(queryItems: [
            .init(name: "theme", value: dark ? "dark" : "light"),
            .init(name: "lang", value: lang),
        ])
    }

    @MainActor
    final class Coordinator: NSObject, MLNMapViewDelegate {
        let state: AppState
        var dark = true
        var stations: [Station] = []
        var selected: String?
        var line: [[CLLocationCoordinate2D]] = []
        var lineColor = UIColor.systemBlue
        var destination: Place?

        // What the style currently shows, so updates only touch what changed.
        private var drawnStations = -1
        private var drawnLine = ""
        private var drawnDestination: Place?? = .none

        init(state: AppState) { self.state = state }

        nonisolated func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
            MainActor.assumeIsolated { sync(style) }
        }

        nonisolated func mapView(_ mapView: MLNMapView, regionWillChangeWith reason: MLNCameraChangeReason, animated: Bool) {
            let gestures: MLNCameraChangeReason = [.gesturePan, .gesturePinch, .gestureRotate, .gestureZoomIn,
                                                    .gestureZoomOut, .gestureOneFingerZoom, .gestureTilt]
            guard !reason.isDisjoint(with: gestures) else { return }   // our own camera moves don't hide the card
            MainActor.assumeIsolated { state.cameraMoving() }
        }

        nonisolated func mapViewRegionIsChanging(_ mapView: MLNMapView) {
            MainActor.assumeIsolated { state.map.direction = mapView.direction }
        }

        nonisolated func mapView(_ mapView: MLNMapView, regionDidChangeWith reason: MLNCameraChangeReason, animated: Bool) {
            MainActor.assumeIsolated {
                state.map.direction = mapView.direction
                state.cameraSettled(mapView.centerCoordinate)
            }
        }

        @objc func tap(_ gesture: UITapGestureRecognizer) {
            guard let map = gesture.view as? MLNMapView else { return }
            let p = gesture.location(in: map)
            let hit = map.visibleFeatures(in: CGRect(x: p.x - 14, y: p.y - 14, width: 28, height: 28),
                                          styleLayerIdentifiers: ["stops"])
            guard let id = hit.first?.attribute(forKey: "id") as? String,
                  let s = stations.first(where: { $0.id == id }) else { return }
            state.open(StopRef(id: s.id, name: s.name, toward: s.toward))
        }

        func sync(_ style: MLNStyle) {
            if style.source(withIdentifier: "stops") == nil { addLayers(style) }

            if drawnStations != stations.count, let source = style.source(withIdentifier: "stops") as? MLNShapeSource {
                let points: [MLNShape & MLNFeature] = stations.map { s in
                    let f = MLNPointFeature()
                    f.coordinate = s.coordinate
                    f.attributes = ["id": s.id]
                    return f
                }
                source.shape = MLNShapeCollectionFeature(shapes: points)
                drawnStations = stations.count
            }

            (style.layer(withIdentifier: "stop-selected") as? MLNCircleStyleLayer)?.predicate =
                NSPredicate(format: "id == %@", selected ?? "")

            let lineKey = "\(line.count)|\(line.first?.count ?? 0)|\(line.first?.first?.latitude ?? 0)|\(lineColor)"
            if drawnLine != lineKey, let source = style.source(withIdentifier: "line") as? MLNShapeSource {
                let parts: [MLNShape & MLNFeature] = line.filter { $0.count >= 2 }.map { coords in
                    coords.withUnsafeBufferPointer { MLNPolylineFeature(coordinates: $0.baseAddress!, count: UInt($0.count)) }
                }
                source.shape = MLNShapeCollectionFeature(shapes: parts)
                (style.layer(withIdentifier: "line") as? MLNLineStyleLayer)?.lineColor = NSExpression(forConstantValue: lineColor)
                drawnLine = lineKey
            }

            if drawnDestination != .some(destination), let source = style.source(withIdentifier: "dest") as? MLNShapeSource {
                if let destination {
                    let f = MLNPointFeature()
                    f.coordinate = destination.coordinate
                    source.shape = f
                } else {
                    source.shape = nil
                }
                drawnDestination = .some(destination)
            }
        }

        /// A new style (first load or a light/dark switch) starts empty: add our sources and layers on top.
        private func addLayers(_ style: MLNStyle) {
            let line = MLNShapeSource(identifier: "line", shape: nil, options: nil)
            let stops = MLNShapeSource(identifier: "stops", shape: nil, options: nil)
            let dest = MLNShapeSource(identifier: "dest", shape: nil, options: nil)
            style.addSource(line)
            style.addSource(stops)
            style.addSource(dest)

            let lineLayer = MLNLineStyleLayer(identifier: "line", source: line)
            lineLayer.lineWidth = NSExpression(forConstantValue: 5)
            lineLayer.lineCap = NSExpression(forConstantValue: "round")
            lineLayer.lineJoin = NSExpression(forConstantValue: "round")
            style.addLayer(lineLayer)

            let stopLayer = MLNCircleStyleLayer(identifier: "stops", source: stops)
            stopLayer.minimumZoomLevel = 13.5   // a city's worth of dots is noise when zoomed out
            stopLayer.circleRadius = NSExpression(forConstantValue: 5)
            stopLayer.circleColor = NSExpression(forConstantValue: UIColor.white)
            stopLayer.circleStrokeColor = NSExpression(forConstantValue: UIColor(white: 0.45, alpha: 1))
            stopLayer.circleStrokeWidth = NSExpression(forConstantValue: 1.5)
            style.addLayer(stopLayer)

            let selectedLayer = MLNCircleStyleLayer(identifier: "stop-selected", source: stops)
            selectedLayer.circleRadius = NSExpression(forConstantValue: 8)
            selectedLayer.circleColor = NSExpression(forConstantValue: UIColor.white)
            selectedLayer.circleStrokeColor = NSExpression(forConstantValue: UIColor.systemBlue)
            selectedLayer.circleStrokeWidth = NSExpression(forConstantValue: 3.5)
            selectedLayer.predicate = NSPredicate(format: "id == %@", "")
            style.addLayer(selectedLayer)

            let destLayer = MLNCircleStyleLayer(identifier: "dest", source: dest)
            destLayer.circleRadius = NSExpression(forConstantValue: 8)
            destLayer.circleColor = NSExpression(forConstantValue: UIColor.systemRed)
            destLayer.circleStrokeColor = NSExpression(forConstantValue: UIColor.white)
            destLayer.circleStrokeWidth = NSExpression(forConstantValue: 3)
            style.addLayer(destLayer)

            drawnStations = -1
            drawnLine = ""
            drawnDestination = .none
        }
    }
}

/// Find My-style pill at the top right: my location and a compass that points north on tap.
struct MapButtons: View {
    @Environment(AppState.self) private var state

    var body: some View {
        VStack(spacing: 0) {
            Button { state.centerOnUser() } label: {
                Image(systemName: "location").frame(width: 44, height: 44)
            }
            .accessibilityLabel(Text("Show my location"))
            Divider().frame(width: 26)
            Button { state.map.resetNorth() } label: {
                Image(systemName: "location.north.line")
                    .rotationEffect(.degrees(-state.map.direction))
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(Text("Point north"))
        }
        .font(.system(size: 17, weight: .medium))
        .foregroundStyle(.primary)
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
    }
}

/// Zoom by sliding a finger along the right edge of the screen. A glass slider follows the finger;
/// the first few times the map goes full screen, a finger and a soft glow from the edge show the gesture.
struct EdgeZoom: View {
    @Environment(AppState.self) private var state
    @Environment(\.colorScheme) private var scheme
    @AppStorage("edgeZoomHintsShown") private var hintsShown = 0
    @State private var startZoom: Double?
    @State private var fingerY: CGFloat = 0
    @State private var level = 0
    @State private var hint = false
    @State private var hintUp = false

    private let pointsPerLevel: CGFloat = 90
    private var glow: Color { scheme == .dark ? .white : .blue }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topTrailing) {
                Group {
                    if hint {
                        Capsule()
                            .fill(glow.opacity(0.6))
                            .frame(width: 16, height: 180)
                            .blur(radius: 14)
                            .offset(x: 10, y: geo.size.height / 2 - 90)
                            .transition(.opacity)
                        Image(systemName: "hand.point.up.left.fill")
                            .font(.system(size: 30))
                            .foregroundStyle(glow)
                            .shadow(color: glow.opacity(0.5), radius: 8)
                            .offset(x: -14, y: geo.size.height / 2 - 18 + (hintUp ? -50 : 50))
                            .transition(.opacity)
                    }
                }
                .allowsHitTesting(false)

                slider
                    .offset(x: startZoom == nil ? 70 : -10, y: min(max(fingerY - 60, 0), geo.size.height - 120))
                    .opacity(startZoom == nil ? 0 : 1)
                    .allowsHitTesting(false)

                Color.clear
                    .frame(width: 28)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(drag)
                    .accessibilityElement()
                    .accessibilityLabel(Text("Zoom"))
                    .accessibilityAdjustableAction { direction in
                        state.map.setZoom(state.map.zoomLevel + (direction == .increment ? 1 : -1))
                    }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .animation(.spring(duration: 0.35, bounce: 0.25), value: startZoom == nil)
        .sensoryFeedback(.selection, trigger: level)
        .onChange(of: state.detent) { _, detent in
            if detent == .dock, hintsShown < 3 { showHint() }
        }
    }

    private var slider: some View {
        VStack(spacing: 0) {
            Image(systemName: "plus")
            Spacer()
            Capsule().fill(.primary.opacity(0.35)).frame(width: 4, height: 30)
            Spacer()
            Image(systemName: "minus")
        }
        .font(.system(size: 15, weight: .semibold))
        .padding(.vertical, 14)
        .frame(width: 44, height: 120)
        .glassEffect(.regular, in: .capsule)
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { g in
                if startZoom == nil {
                    startZoom = state.map.zoomLevel
                    withAnimation(.easeOut(duration: 0.2)) { hint = false }
                }
                fingerY = g.location.y
                let z = (startZoom ?? 15) - g.translation.height / pointsPerLevel   // up = closer
                state.map.setZoom(z)
                level = Int(z.rounded(.down))
            }
            .onEnded { _ in startZoom = nil }
    }

    private func showHint() {
        hintsShown += 1
        hintUp = false
        withAnimation(.easeOut(duration: 0.3)) { hint = true }
        withAnimation(.easeInOut(duration: 0.7).repeatCount(3, autoreverses: true)) { hintUp = true }
        Task {
            try? await Task.sleep(for: .seconds(2.4))
            withAnimation(.easeIn(duration: 0.4)) { hint = false }
        }
    }
}

/// A soft blur behind the status bar and Dynamic Island, so the clock stays readable over the map.
struct TopBlur: View {
    let height: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(.ultraThinMaterial)
                .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.55),
                                             .init(color: .clear, location: 1)],
                                     startPoint: .top, endPoint: .bottom))
                .frame(height: height)
            Spacer(minLength: 0)
        }
        .ignoresSafeArea(edges: .top)
        .allowsHitTesting(false)
    }
}
