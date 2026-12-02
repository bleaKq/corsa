import CoreLocation
import MapKit
import SwiftUI
import UIKit

// MARK: - Search tab

struct SearchRoot: View {
    @Environment(AppState.self) private var state
    @State private var query = ""
    @State private var nearby: [NearbyStop]?
    @State private var failed = false
    @State private var streets = StreetSearch()
    @State private var open = false
    @FocusState private var searching: Bool

    private var origin: CLLocationCoordinate2D { state.location.coordinate ?? state.center }
    private var originKey: String { String(format: "%.3f,%.3f", origin.latitude, origin.longitude) } // ~100 m steps

    private var results: [Station] {
        let q = fold(query)
        return state.stations.filter { fold($0.name).contains(q) }.prefix(50).map { $0 }
    }

    /// Lines by number ("26" → 26, 26L, 26N…), or by the places in their name once the query is a word.
    private var lineResults: [LineRef] {
        let q = fold(query.trimmingCharacters(in: .whitespaces))
        return state.lines.filter {
            fold($0.name ?? "").hasPrefix(q) || (q.count >= 3 && fold($0.longName ?? "").contains(q))
        }
        .prefix(12).map { $0 }
    }

    private var nothingFound: Bool { results.isEmpty && lineResults.isEmpty && streets.results.isEmpty }

    var body: some View {
        List {
            if query.isEmpty {
                Section {
                    // A row, not a section header: plain-list headers stick to the top instead of scrolling away.
                    (state.location.coordinate == nil ? Text("Around map center") : Text("Nearby"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityAddTraits(.isHeader)
                        .listRowSeparator(.hidden)
                    if let nearby {
                        if nearby.isEmpty { Text("No departures in the next 90 minutes.").foregroundStyle(.secondary) }
                        ForEach(nearby) { s in
                            NavigationLink(value: Route.stop(StopRef(id: s.id, name: s.name, toward: s.toward))) {
                                StopRow(name: s.name, toward: s.toward, distM: s.distM, lines: s.lines)
                            }
                        }
                    } else if failed {
                        RetryRow { await load() }
                    } else {
                        ForEach(0..<4, id: \.self) { _ in StopRow.placeholder }.redacted(reason: .placeholder)
                    }
                }
                .listRowBackground(Color.clear)
            } else {
                if !lineResults.isEmpty {
                    Section("Lines") {
                        ForEach(lineResults) { l in
                            NavigationLink(value: Route.line(l)) {
                                HStack(spacing: 10) {
                                    LineChip(name: l.name, color: l.color, textColor: l.textColor)
                                    Text(verbatim: l.longName ?? "").font(.subheadline).lineLimit(2)
                                }
                            }
                        }
                    }
                    .listRowBackground(Color.clear)
                }
                if !results.isEmpty {
                    Section("Stops") {
                        ForEach(results) { s in
                            NavigationLink(value: Route.stop(StopRef(id: s.id, name: s.name, toward: s.toward))) {
                                StopRow(name: s.name, toward: s.toward)
                            }
                        }
                    }
                    .listRowBackground(Color.clear)
                }
                if !streets.results.isEmpty {
                    Section("Streets") {
                        ForEach(streets.results, id: \.self) { c in
                            Button {
                                searching = false
                                Task { if let place = await streets.place(for: c) { state.directions(to: place) } }
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: c.title)
                                    if !c.subtitle.isEmpty {
                                        Text(verbatim: c.subtitle).font(.subheadline).foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .foregroundStyle(.primary)
                        }
                    }
                    .listRowBackground(Color.clear)
                }
            }
        }
        .listStyle(.plain)
        .scrollDismissesKeyboard(.immediately)
        .overlay { if !query.isEmpty && nothingFound { ContentUnavailableView.search(text: query) } }
        .onChange(of: query) { _, q in streets.update(q) }
        .sheetRoot { header }
        .onChange(of: searching) { _, now in
            state.searching = now
            if now { withAnimation(.smooth) { state.detent = .large } }
        }
        .onChange(of: state.tab) { _, tab in if tab != .search, open { closeSearch() } }
        .task { state.location.request() }
        .task(id: originKey) { await refreshEvery30s(load) }   // restarts when the user or the map moves ~100 m
        .refreshable { await load() }
    }

    /// The round search button stretches into a full search bar in place of the title:
    /// it is one glass capsule whose width animates, so the bar flows out of the button.
    private var header: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                if !open {
                    Text("Search").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                        .transition(.opacity)
                    Spacer(minLength: 0)
                }
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(open ? .secondary : .primary)
                    if open {
                        TextField("Street, stop or line", text: $query)
                            .focused($searching)
                            .submitLabel(.search)
                            .autocorrectionDisabled()
                            .transition(.opacity)
                        if !query.isEmpty {
                            Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                                .buttonStyle(.plain)
                                .foregroundStyle(.secondary)
                                .accessibilityLabel(Text("Clear"))
                        }
                    }
                }
                .padding(.horizontal, open ? 14 : 0)
                .frame(width: open ? nil : 44, height: 44)
                .frame(maxWidth: open ? .infinity : nil, alignment: .leading)
                .contentShape(.capsule)
                .onTapGesture { if !open { openSearch() } }
                .glassEffect(.regular.interactive(), in: .capsule)
                .accessibilityAddTraits(open ? [] : .isButton)

                if open {
                    Button { closeSearch() } label: { HeaderButtonLabel(systemImage: "xmark") }
                        .buttonStyle(.plain)
                        .glassEffect(.regular.interactive(), in: .circle)
                        .transition(.scale(0.5).combined(with: .opacity))
                        .accessibilityLabel(Text("Close"))
                }
            }
        }
        .sheetHeaderPadding()
    }

    private func openSearch() {
        withAnimation(.smooth) { open = true }
        Task {
            try? await Task.sleep(for: .milliseconds(80))   // focus once the field exists
            searching = true
        }
    }

    private func closeSearch() {
        searching = false
        query = ""
        withAnimation(.smooth) { open = false }
    }

    private func load() async {
        do { nearby = try await API.nearby(origin); failed = false } catch { if nearby == nil { failed = true } }
    }

    /// Search ignores case and diacritics; đ is its own letter, so it's mapped to "dj" by hand.
    private func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).replacingOccurrences(of: "đ", with: "dj")
    }
}

/// Street and address suggestions from Apple Maps, limited to Belgrade.
@Observable
final class StreetSearch: NSObject, MKLocalSearchCompleterDelegate {
    var results: [MKLocalSearchCompletion] = []
    private let completer = MKLocalSearchCompleter()

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = .address
        completer.region = MKCoordinateRegion(center: belgrade, latitudinalMeters: 40_000, longitudinalMeters: 40_000)
    }

    func update(_ query: String) {
        if query.trimmingCharacters(in: .whitespaces).count < 3 {
            completer.cancel()
            results = []
        } else {
            completer.queryFragment = query
        }
    }

    func place(for completion: MKLocalSearchCompletion) async -> Place? {
        guard let item = try? await MKLocalSearch(request: .init(completion: completion)).start().mapItems.first else { return nil }
        let c = item.placemark.coordinate
        return Place(name: completion.title, subtitle: completion.subtitle, lat: c.latitude, lon: c.longitude)
    }

    func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) { results = Array(completer.results.prefix(8)) }
    func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) { results = [] }
}

// MARK: - Navigation tab

/// Route planning will live here. For now it holds the destination picked in Search or on a stop.
struct NavigationRoot: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var map = state.map
        List {
            Section {
                LabeledContent {
                    Text("My location")
                } label: {
                    Label("From", systemImage: "location.fill")
                }
                LabeledContent {
                    if let place = state.destination {
                        HStack {
                            Text(verbatim: place.name).lineLimit(1)
                            Button { state.destination = nil } label: { Image(systemName: "xmark.circle.fill") }
                                .buttonStyle(.plain)
                                .foregroundStyle(.secondary)
                                .accessibilityLabel(Text("Clear"))
                        }
                    } else {
                        Text("Choose in Search").foregroundStyle(.secondary)
                    }
                } label: {
                    Label("To", systemImage: "mappin")
                }
            }
            Section {
                ContentUnavailableView("Routes are coming soon",
                                       systemImage: "point.topleft.down.to.point.bottomright.curvepath",
                                       description: Text("Corsa will build routes from the timetable and live GPS."))
            }
            .listRowBackground(Color.clear)
        }
        .sheetRoot {
            SheetHeader("Navigation") {
                // Which map draws the city: ours or Apple's.
                Menu {
                    Picker(selection: $map.engine) {
                        Text(verbatim: "EGO TEAM studio").tag(MapEngine.corsa)
                        Text(verbatim: "Apple Maps").tag(MapEngine.apple)
                    } label: {
                        Text("Map")
                    }
                    .pickerStyle(.inline)
                } label: {
                    HeaderButtonLabel(systemImage: "map")
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .circle)
                .accessibilityLabel(Text("Map"))
            }
        }
    }
}

// MARK: - Favorites tab

struct FavoritesRoot: View {
    @Environment(AppState.self) private var state
    @State private var editMode = EditMode.inactive

    var body: some View {
        List {
            ForEach(state.favorites, id: \.id) { f in
                NavigationLink(value: Route.stop(f)) { StopRow(name: f.name, toward: f.toward) }
            }
            .onMove { state.favorites.move(fromOffsets: $0, toOffset: $1) }
            .onDelete { state.favorites.remove(atOffsets: $0) }
            .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .environment(\.editMode, $editMode)
        .overlay {
            if state.favorites.isEmpty {
                ContentUnavailableView("No favorites yet", systemImage: "star",
                                       description: Text("Add a stop from its … menu."))
            }
        }
        .sheetRoot {
            SheetHeader("Favorites") {
                // Sort: the list grows drag handles (≡) to reorder by hand; tap again to finish.
                HeaderButton(systemImage: editMode.isEditing ? "checkmark" : "arrow.up.arrow.down",
                             label: editMode.isEditing ? "Done" : "Reorder") {
                    withAnimation(.smooth) { editMode = editMode.isEditing ? .inactive : .active }
                }
                .disabled(state.favorites.isEmpty)
            }
        }
    }
}

// MARK: - Settings tab

struct SettingsRoot: View {
    @Environment(AppState.self) private var state
    @State private var showProfile = false

    var body: some View {
        @Bindable var state = state
        Form {
            Section {
                // In-app language, independent of the phone's.
                Picker(selection: $state.language) {
                    Text("System").tag("")
                    Text(verbatim: "English").tag("en")
                    Text(verbatim: "Русский").tag("ru")
                    Text(verbatim: "Srpski (latinica)").tag("sr-Latn")
                    Text(verbatim: "Српски (ћирилица)").tag("sr")
                } label: {
                    Label("Language", systemImage: "globe")
                }
                Picker(selection: $state.theme) {
                    Text("System").tag(AppTheme.system)
                    Text("Light").tag(AppTheme.light)
                    Text("Dark").tag(AppTheme.dark)
                } label: {
                    Label("Theme", systemImage: "circle.lefthalf.filled")
                }
            }
            Section("Data") {
                Text("Timetable: City of Belgrade (GTFS). Map: © OpenStreetMap, Protomaps. Street search: Apple Maps.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section {
                LabeledContent("Version", value: "\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—") (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"))")
            }
        }
        .sheetRoot {
            SheetHeader("Settings") {
                HeaderButton(systemImage: "person.crop.circle.fill", label: "Profile") { showProfile = true }
            }
        }
        .sheet(isPresented: $showProfile) {
            ProfileSheet()
                .environment(\.locale, state.locale)
                .preferredColorScheme(state.colorScheme)
        }
    }
}

/// Sign-in / registration. No accounts yet, so it says so instead of pretending.
struct ProfileSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ContentUnavailableView {
                Label("Profile", systemImage: "person.crop.circle")
            } description: {
                Text("Sign in and registration are coming soon. Your favorites will sync across devices.")
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

// MARK: - Stop

struct StopView: View {
    @Environment(AppState.self) private var state
    let stop: StopRef
    @State private var detail: StopDetail?
    @State private var failed = false

    var body: some View {
        List {
            Section {
                Button {
                    if let d = detail { state.directions(to: Place(name: d.name, subtitle: nil, lat: d.lat, lon: d.lon)) }
                } label: {
                    Label("Directions here", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                }
                .disabled(detail == nil)
                if detail?.live != true { ScheduleNote() }
            }
            Section("Lines") {
                if let detail {
                    if detail.lines.isEmpty { Text("No departures in the next 90 minutes.").foregroundStyle(.secondary) }
                    ForEach(detail.lines) { l in
                        NavigationLink(value: Route.trip(TripRef(tripId: l.tripId, fromStop: l.stopId, routeId: l.routeId,
                                                                 name: l.name, color: l.color, textColor: l.textColor, headsign: l.headsign))) {
                            HStack(spacing: 10) {
                                LineChip(name: l.name, color: l.color, textColor: l.textColor)
                                Text(verbatim: l.headsign ?? "").lineLimit(1)
                                Spacer(minLength: 8)
                                WaitsView(waits: l.waits, tracking: l.tracking)
                            }
                        }
                    }
                } else if failed {
                    RetryRow { await load() }
                } else {
                    ForEach(0..<5, id: \.self) { _ in
                        HStack { LineChip(name: "00", color: nil, textColor: nil); Text(verbatim: "Placeholder stop"); Spacer() }
                    }
                    .redacted(reason: .placeholder)
                }
            }
            if let off = detail?.notRunningToday, !off.isEmpty {
                Section("Not running today") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack { ForEach(off) { r in LineChip(name: r.name, color: r.color, textColor: r.textColor, small: true) } }
                    }
                }
            }
        }
        .navigationTitle(Text(verbatim: stop.name))
        .navigationBarTitleDisplayMode(.inline)
        .navigationSubtitle(TowardText(toward: detail?.toward ?? stop.toward).text)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { state.toggleFavorite(StopRef(id: stop.id, name: stop.name, toward: detail?.toward ?? stop.toward)) } label: {
                        if state.isFavorite(stop.id) {
                            Label("Remove from favorites", systemImage: "star.slash")
                        } else {
                            Label("Add to favorites", systemImage: "star")
                        }
                    }
                    ShareLink(item: API.base.appending(queryItems: [.init(name: "s", value: stop.id)])) {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                } label: {
                    Label("More", systemImage: "ellipsis")
                }
            }
        }
        .task { await refreshEvery30s(load) }
        .refreshable { await load() }
        .onAppear { state.selectedStop = stop.id; state.clearLine() }
    }

    private func load() async {
        do {
            let d = try await API.stop(stop.id)
            if detail == nil { state.focus(CLLocationCoordinate2D(latitude: d.lat, longitude: d.lon)) } // not on every refresh
            detail = d
            failed = false
        } catch { if detail == nil { failed = true } }
    }
}

// MARK: - Trip

struct TripView: View {
    @Environment(AppState.self) private var state
    let ref: TripRef
    @State private var trip: Trip?
    @State private var failed = false

    private var lineColor: Color { Color(hex: ref.color) ?? .accentColor }

    var body: some View {
        ScrollViewReader { proxy in
            List {
                if trip?.source != "live" { Section { ScheduleNote() } }
                Section {
                    if let trip {
                        let until = trip.stops.map { secondsUntil($0.sec) }
                        ForEach(Array(trip.stops.enumerated()), id: \.element.id) { i, s in
                            stopRow(i, s, trip: trip, until: until)
                        }
                    } else if failed {
                        RetryRow { await load() }
                    } else {
                        ForEach(0..<10, id: \.self) { _ in Text(verbatim: "00:00   Placeholder stop name") }
                            .redacted(reason: .placeholder)
                    }
                }
            }
            .timelineList()
            .task(id: trip?.tripId) {
                if let id = trip?.stops.first(where: { $0.stopId == ref.fromStop })?.id { proxy.scrollTo(id, anchor: .center) }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack(spacing: 8) {
                    LineChip(name: ref.name, color: ref.color, textColor: ref.textColor)
                    Text(verbatim: ref.headsign ?? "").font(.headline).lineLimit(1)
                }
            }
        }
        .task { await refreshEvery30s(load) }
        // onAppear, not task: coming back from a stop pushed on top must redraw the line that stop cleared.
        .onAppear { Task { await state.showLine(route: ref.routeId, color: Color(hex: ref.color)) } }
        .onDisappear { state.clearLine() }
    }

    private func stopRow(_ i: Int, _ s: TripStop, trip: Trip, until: [Int]) -> some View {
        let here = s.stopId == ref.fromStop
        let past = until[i] < -60
        let nextPast = i + 1 < until.count && until[i + 1] < -60
        let toward = state.stations.first { $0.id == s.stopId }?.toward
        let name = Text(verbatim: s.name ?? "")
            .fontWeight(here ? .bold : .regular)
            .foregroundStyle(past ? Color.secondary : Color.primary)
        return NavigationLink(value: Route.stop(StopRef(id: s.stopId, name: s.name ?? "", toward: toward))) {
            TimelineRow(color: lineColor, first: i == 0, last: i == until.count - 1,
                        dimAbove: past, dimBelow: nextPast, current: here, leadingWidth: 48,
                        leading: Text(verbatim: clockTime(s.sec))
                            .font(.subheadline).monospacedDigit()
                            .foregroundStyle(past ? Color.secondary : Color.primary),
                        label: name)
        }
        .timelineRowInsets()
        .id(s.id)
    }

    private func load() async {
        do { trip = try await API.trip(ref.tripId); failed = false } catch { if trip == nil { failed = true } }
    }
}

/// "07:05" from seconds since midnight (past-midnight trips wrap).
func clockTime(_ timeOfDay: Int) -> String {
    let t = ((timeOfDay % 86400) + 86400) % 86400
    return String(format: "%02d:%02d", t / 3600, t % 3600 / 60)
}

/// Seconds from now to a time of day; trips crossing midnight wrap within ±12 h.
func secondsUntil(_ timeOfDay: Int) -> Int {
    var d = timeOfDay - belgradeNowSeconds()
    if d < -12 * 3600 { d += 86400 } else if d > 12 * 3600 { d -= 86400 }
    return d
}

// MARK: - Line

/// A line from search: its stops per direction on the timeline stripe, and its shape on the map.
struct LineView: View {
    @Environment(AppState.self) private var state
    let ref: LineRef
    @State private var detail: LineDetail?
    @State private var direction = 0
    @State private var failed = false

    private var lineColor: Color { Color(hex: ref.color) ?? .accentColor }

    var body: some View {
        List {
            if let detail, detail.directions.indices.contains(direction) {
                if detail.directions.count > 1 {
                    Picker("Direction", selection: $direction) {
                        ForEach(detail.directions.indices, id: \.self) { i in
                            Text(verbatim: "→ \(detail.directions[i].headsign ?? "")").tag(i)
                        }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                }
                let stops = detail.directions[direction].stops
                ForEach(Array(stops.enumerated()), id: \.element.id) { i, s in
                    NavigationLink(value: Route.stop(StopRef(id: s.stopId, name: s.name, toward: s.toward))) {
                        TimelineRow(color: lineColor, first: i == 0, last: i == stops.count - 1,
                                    leading: EmptyView(), label: Text(verbatim: s.name))
                    }
                    .timelineRowInsets()
                }
            } else if failed {
                RetryRow { await load() }
            } else {
                ForEach(0..<10, id: \.self) { _ in Text(verbatim: "Placeholder stop name") }
                    .redacted(reason: .placeholder)
            }
        }
        .timelineList()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack(spacing: 8) {
                    LineChip(name: ref.name, color: ref.color, textColor: ref.textColor)
                    Text(verbatim: ref.longName ?? "").font(.headline).lineLimit(1)
                }
            }
        }
        .task { await load() }
        .onAppear { Task { await state.showLine(route: ref.routeId, color: Color(hex: ref.color)) } }
        .onDisappear { state.clearLine() }
    }

    private func load() async {
        do { detail = try await API.line(ref.routeId); failed = false } catch { if detail == nil { failed = true } }
    }
}

// MARK: - Shared pieces

/// Find My-style header: a large title right under the grabber, optional control below it.
/// The navigation bar's large title leaves too much space above itself inside a sheet.
/// Tab header: large title on the left, one round glass button on the right.
struct SheetHeader<Trailing: View>: View {
    let title: LocalizedStringKey
    let trailing: Trailing

    init(_ title: LocalizedStringKey, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(title).font(.largeTitle.bold()).lineLimit(1).minimumScaleFactor(0.7)
                .accessibilityAddTraits(.isHeader)
                .contentTransition(.opacity)
            Spacer(minLength: 0)
            trailing
        }
        .sheetHeaderPadding()
    }
}

extension SheetHeader where Trailing == EmptyView {
    init(_ title: LocalizedStringKey) { self.init(title) { EmptyView() } }
}

/// The 44 pt round icon inside a header button.
struct HeaderButtonLabel: View {
    let systemImage: String
    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 17, weight: .semibold))
            .contentTransition(.symbolEffect(.replace))
            .frame(width: 44, height: 44)
            .contentShape(.circle)
    }
}

struct HeaderButton: View {
    let systemImage: String
    let label: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        Button(action: action) { HeaderButtonLabel(systemImage: systemImage) }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .accessibilityLabel(Text(label))
    }
}

extension View {
    func sheetHeaderPadding() -> some View {
        frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 8)
    }
}

extension View {
    /// Tab root: our own header instead of the navigation bar (pushed screens keep the bar and its back button).
    func sheetRoot<Header: View>(@ViewBuilder header: () -> Header) -> some View {
        modifier(SheetRoot(header: header()))
    }
}

/// Half-open, the header scrolls away with the list to leave room for content, and an arrow at the
/// top right brings the list back to the top. Full-screen, the header stays pinned and the list
/// blurs under it (safeAreaBar's scroll edge effect).
struct SheetRoot<Header: View>: ViewModifier {
    @Environment(AppState.self) private var state
    let header: Header
    @State private var scrolled: CGFloat = 0
    @State private var headerHeight: CGFloat = 0
    @State private var position = ScrollPosition(edge: .top)

    @Environment(\.tabActive) private var active

    func body(content: Content) -> some View {
        let pinned = state.detent == .large
        content
            .opacity(active ? 1 : 0)   // the body swaps instantly; only the header blurs across
            .animation(nil, value: active)
            .toolbarVisibility(.hidden, for: .navigationBar)
            .scrollPosition($position)
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, y in
                scrolled = y
            }
            .safeAreaBar(edge: .top, spacing: 0) {
                header
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
                    .offset(y: pinned ? 0 : -min(max(scrolled, 0), headerHeight))
                    .blur(radius: active ? 0 : 10)
                    .opacity(active ? 1 : 0)
                    .animation(.smooth(duration: 0.3), value: active)
            }
            .scrollEdgeEffectHidden(!pinned, for: .top)
            .overlay(alignment: .topTrailing) {
                if active && !pinned && scrolled > headerHeight {
                    Button { withAnimation(.smooth) { position.scrollTo(edge: .top) } } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 15, weight: .semibold))
                            .frame(width: 36, height: 36)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .padding(.top, 14)
                    .padding(.trailing, 16)
                    .transition(.scale(0.6).combined(with: .opacity))
                    .accessibilityLabel(Text("Back to top"))
                }
            }
            .animation(.smooth(duration: 0.25), value: !pinned && scrolled > headerHeight)
            .animation(.smooth, value: pinned)
    }
}

struct StopRow: View {
    let name: String
    let toward: String?
    var distM: Int? = nil
    var lines: [Line] = []

    static let placeholder = StopRow(name: "Placeholder stop", toward: "Placeholder", distM: 100)

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: name)
            HStack(spacing: 8) {
                TowardText(toward: toward)
                if let distM {
                    Text(Measurement(value: Double(distM), unit: UnitLength.meters),
                         format: .measurement(width: .abbreviated, usage: .asProvided))
                }
            }
            .font(.subheadline).foregroundStyle(.secondary)
            if !lines.isEmpty {
                // Just which lines stop here; times are on the stop screen.
                let unique = lines.reduce(into: [Line]()) { acc, l in if !acc.contains(where: { $0.routeId == l.routeId }) { acc.append(l) } }
                HStack(spacing: 6) {
                    ForEach(unique.prefix(7), id: \.routeId) { l in
                        LineChip(name: l.name, color: l.color, textColor: l.textColor, small: true)
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }
}

struct LineChip: View {
    let name: String?
    let color: String?
    let textColor: String?
    var small = false

    var body: some View {
        Text(verbatim: name ?? "")
            .font(small ? .caption.weight(.bold) : .subheadline.weight(.bold))
            .monospacedDigit()
            .padding(.horizontal, small ? 5 : 7)
            .padding(.vertical, small ? 1 : 3)
            .frame(minWidth: small ? 28 : 38)
            .foregroundStyle(Color(hex: textColor) ?? .white)
            .background(Color(hex: color) ?? .gray, in: .rect(cornerRadius: small ? 5 : 7))
    }
}

/// Reloads while the screen is shown, so minutes tick down (and roll) without a pull to refresh.
func refreshEvery30s(_ load: () async -> Void) async {
    while !Task.isCancelled {
        await load()
        try? await Task.sleep(for: .seconds(30))
    }
}

/// Whole minutes, never hours: 75, not 1:15.
func minutes(_ seconds: Int) -> Int { max(0, Int((Double(seconds) / 60).rounded())) }

extension Tracking {
    var color: Color? {
        switch self { case .live: .green; case .estimate: .yellow; case .schedule: nil }
    }
    var label: Text {
        switch self { case .live: Text("Live GPS"); case .estimate: Text("GPS, traffic may delay"); case .schedule: Text("Timetable") }
    }
}

/// The nearest arrival in minutes, no units. One digit sits in a circle, more stretch it into a capsule.
/// Green frame + GPS mark = tracked; yellow = tracked but traffic may shift it; no frame = timetable only.
struct ArrivalBadge: View {
    let seconds: Int
    let tracking: Tracking
    var small = false

    var body: some View {
        let m = minutes(seconds)
        let side: CGFloat = small ? 26 : 34
        Text(verbatim: String(m))
            .font(small ? .subheadline.weight(.semibold) : .title3.weight(.semibold))
            .monospacedDigit()                                   // equal-width digits: no jitter while the drum rolls
            .contentTransition(.numericText(value: Double(m)))   // the drum roll
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, small ? 6 : 8)
            .frame(minWidth: side, minHeight: side)
            .background(.primary.opacity(0.08), in: .capsule)
            .overlay {
                if let c = tracking.color { Capsule().strokeBorder(c, lineWidth: 2) }
            }
            .overlay(alignment: .topTrailing) {
                if let c = tracking.color {
                    Image(systemName: "location.fill")
                        .font(.system(size: small ? 6 : 8, weight: .bold))
                        .foregroundStyle(.black)
                        .padding(small ? 2.5 : 3)
                        .background(c, in: .circle)
                        .offset(x: 3, y: -3)
                }
            }
            .animation(.snappy, value: m)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("\(m) min") + Text(verbatim: ", ") + tracking.label)
    }
}

/// The nearest arrival as a badge, then the next two as plain numbers.
struct WaitsView: View {
    let waits: [Int]
    let tracking: Tracking

    var body: some View {
        HStack(spacing: 10) {
            ArrivalBadge(seconds: waits.first ?? 0, tracking: tracking)
            ForEach(Array(waits.dropFirst().prefix(2).enumerated()), id: \.offset) { _, w in
                Text(verbatim: String(minutes(w)))
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
                    .contentTransition(.numericText(value: Double(minutes(w))))
                    .foregroundStyle(.secondary)
            }
        }
        .animation(.snappy, value: waits)
    }
}

/// A stop on a line: dot on a continuous coloured stripe that runs through all rows (first and last stop cap it).
/// Rows need zero vertical insets for the stripe to join — use `.timelineRowInsets()`.
struct TimelineRow<Leading: View, Title: View>: View {
    let color: Color
    let first: Bool
    let last: Bool
    var dimAbove = false
    var dimBelow = false
    var current = false
    var leadingWidth: CGFloat = 0
    let leading: Leading
    let label: Title

    var body: some View {
        HStack(spacing: 12) {
            if leadingWidth > 0 { leading.frame(width: leadingWidth, alignment: .trailing) }
            Circle()
                .fill(current ? color : Color(.systemBackground))
                .stroke(color, lineWidth: 3)
                .frame(width: current ? 16 : 11, height: current ? 16 : 11)
                .frame(width: 18)
            label
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background(alignment: .leading) {
            VStack(spacing: 0) {
                Rectangle().fill(first ? Color.clear : color.opacity(dimAbove ? 0.35 : 1))
                Rectangle().fill(last ? Color.clear : color.opacity(dimBelow ? 0.35 : 1))
            }
            .frame(width: 4)
            .padding(.vertical, -0.5)
            .padding(.leading, (leadingWidth > 0 ? leadingWidth + 12 : 0) + 7)
        }
    }
}

extension View {
    func timelineRowInsets() -> some View {
        listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }

    /// Plain list without cell plates or a minimum row height: grouped cells left gaps in the stripe.
    func timelineList() -> some View {
        listStyle(.plain).environment(\.defaultMinListRowHeight, 0)
    }
}

struct TowardText: View {
    let toward: String?
    var text: Text { toward.map { Text(verbatim: "→ \($0)") } ?? Text("Terminus") }
    var body: some View { text }
}

struct ScheduleNote: View {
    var body: some View {
        Label("No GPS data. Times are from the timetable — the bus may be late or not come.",
              systemImage: "antenna.radiowaves.left.and.right.slash")
            .font(.footnote)
            .foregroundStyle(.secondary)
    }
}

struct RetryRow: View {
    let retry: () async -> Void
    var body: some View {
        Button("Can't reach the server. Try again.") { Task { await retry() } }
    }
}

