import CoreLocation
import SwiftUI
import UIKit

// MARK: - Search tab

struct SearchRoot: View {
    @Environment(AppState.self) private var state
    @State private var query = ""
    @State private var nearby: [NearbyStop]?
    @State private var failed = false
    @FocusState private var searching: Bool

    private var origin: CLLocationCoordinate2D { state.location.coordinate ?? state.center }
    private var originKey: String { String(format: "%.3f,%.3f", origin.latitude, origin.longitude) } // ~100 m steps

    private var results: [Station] {
        let q = fold(query)
        return state.stations.filter { fold($0.name).contains(q) }.prefix(50).map { $0 }
    }

    var body: some View {
        List {
            if query.isEmpty {
                Section(header: state.location.coordinate == nil ? Text("Around map center") : Text("Nearby")) {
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
                Section("Stops") {
                    ForEach(results) { s in
                        NavigationLink(value: Route.stop(StopRef(id: s.id, name: s.name, toward: s.toward))) {
                            StopRow(name: s.name, toward: s.toward)
                        }
                    }
                }
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .scrollDismissesKeyboard(.immediately)
        .overlay { if !query.isEmpty && results.isEmpty { ContentUnavailableView.search(text: query) } }
        .sheetRoot {
            SheetHeader("Search") {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Stop", text: $query)
                        .focused($searching)
                        .submitLabel(.search)
                        .autocorrectionDisabled()
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                            .accessibilityLabel(Text("Clear"))
                    }
                }
                .padding(.horizontal, 14)
                .frame(height: 44)
                .background(.fill.tertiary, in: .capsule)
            }
        }
        .onChange(of: searching) { _, now in if now { withAnimation(.smooth) { state.detent = .large } } }
        .task { state.location.request() }
        .task(id: originKey) { await load() }   // reload when the user or the map moves ~100 m
        .refreshable { await load() }
    }

    private func load() async {
        do { nearby = try await API.nearby(origin); failed = false } catch { if nearby == nil { failed = true } }
    }

    /// Search ignores case and diacritics; đ is its own letter, so it's mapped to "dj" by hand.
    private func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).replacingOccurrences(of: "đ", with: "dj")
    }
}

// MARK: - Favorites tab

struct FavoritesRoot: View {
    @Environment(AppState.self) private var state

    var body: some View {
        List {
            ForEach(state.favorites, id: \.id) { f in
                NavigationLink(value: Route.stop(f)) { StopRow(name: f.name, toward: f.toward) }
            }
            .onDelete { state.favorites.remove(atOffsets: $0) }
            .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .overlay {
            if state.favorites.isEmpty {
                ContentUnavailableView("No favorites yet", systemImage: "star",
                                       description: Text("Add a stop from its … menu."))
            }
        }
        .sheetRoot { SheetHeader("Favorites") }
    }
}

// MARK: - Profile tab

struct ProfileRoot: View {
    var body: some View {
        Form {
            Section("Language") {
                // iOS has a per-app language setting; the app lists en, ru, sr, sr-Latn.
                Link(destination: URL(string: UIApplication.openSettingsURLString)!) {
                    Label("Change in Settings", systemImage: "globe")
                }
            }
            Section("Data") {
                Text("Timetable: City of Belgrade (GTFS). Map: Apple Maps.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section {
                LabeledContent("Version", value: "\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—") (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"))")
            }
        }
        .sheetRoot { SheetHeader("Profile") }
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
            if detail?.live != true { Section { ScheduleNote() } }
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
                                WaitsView(waits: l.waits, live: l.isLive)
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
        .task { await load() }
        .refreshable { await load() }
        .onAppear { state.selectedStop = stop.id; state.clearLine() }
    }

    private func load() async {
        do {
            let d = try await API.stop(stop.id)
            detail = d
            failed = false
            state.focus(CLLocationCoordinate2D(latitude: d.lat, longitude: d.lon))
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
        let now = belgradeNowSeconds()
        ScrollViewReader { proxy in
            List {
                Section { ScheduleNote() }
                Section {
                    if let trip {
                        ForEach(trip.stops) { s in
                            let here = s.stopId == ref.fromStop
                            let past = s.sec < now - 60 && now - s.sec < 12 * 3600
                            NavigationLink(value: Route.stop(StopRef(id: s.stopId, name: s.name ?? "",
                                                                     toward: state.stations.first { $0.id == s.stopId }?.toward))) {
                                HStack(spacing: 12) {
                                    Text(verbatim: timeOfDay(s.sec)).monospacedDigit().foregroundStyle(.secondary)
                                        .frame(width: 48, alignment: .trailing)
                                    Circle()
                                        .fill(here ? lineColor : Color.clear)
                                        .stroke(lineColor, lineWidth: 3)
                                        .frame(width: here ? 16 : 11, height: here ? 16 : 11)
                                        .frame(width: 18)
                                    Text(verbatim: s.name ?? "")
                                        .fontWeight(here ? .bold : .regular)
                                        .foregroundStyle(past ? .secondary : .primary)
                                }
                            }
                            .id(s.id)
                        }
                    } else if failed {
                        RetryRow { await load() }
                    } else {
                        ForEach(0..<10, id: \.self) { _ in Text(verbatim: "00:00   Placeholder stop name") }
                            .redacted(reason: .placeholder)
                    }
                }
            }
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
        .task { await load() }
        // onAppear, not task: coming back from a stop pushed on top must redraw the line that stop cleared.
        .onAppear { Task { await state.showLine(route: ref.routeId, color: Color(hex: ref.color)) } }
        .onDisappear { state.clearLine() }
    }

    private func load() async {
        do { trip = try await API.trip(ref.tripId); failed = false } catch { if trip == nil { failed = true } }
    }
}

// MARK: - Shared pieces

/// Find My-style header: a large title right under the grabber, optional control below it.
/// The navigation bar's large title leaves too much space above itself inside a sheet.
struct SheetHeader<Accessory: View>: View {
    let title: LocalizedStringKey
    let accessory: Accessory

    init(_ title: LocalizedStringKey, @ViewBuilder accessory: () -> Accessory) {
        self.title = title
        self.accessory = accessory()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
            accessory
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 8)
    }
}

extension SheetHeader where Accessory == EmptyView {
    init(_ title: LocalizedStringKey) { self.init(title) { EmptyView() } }
}

extension View {
    /// Tab root: our own header instead of the navigation bar (pushed screens keep the bar and its back button).
    /// safeAreaBar (iOS 26) blurs the list as it scrolls under the header, like the system bars do.
    func sheetRoot<Header: View>(@ViewBuilder header: () -> Header) -> some View {
        toolbarVisibility(.hidden, for: .navigationBar)
            .safeAreaBar(edge: .top, spacing: 0, content: header)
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
                HStack(spacing: 10) {
                    ForEach(lines.prefix(4)) { l in
                        HStack(spacing: 4) {
                            LineChip(name: l.name, color: l.color, textColor: l.textColor, small: true)
                            MinutesText(seconds: l.waits.first ?? 0, live: l.isLive).font(.footnote).foregroundStyle(.secondary)
                        }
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

/// "~5 min" for timetable times, green "5 min" for live ones — never a schedule time shown as live.
struct MinutesText: View {
    let seconds: Int
    let live: Bool

    var body: some View {
        let m = Int((Double(seconds) / 60).rounded())
        if m < 1 {
            Text("now")
        } else if live {
            Text("\(m) min").foregroundStyle(.green)
        } else {
            Text("~\(m) min")
        }
    }
}

struct WaitsView: View {
    let waits: [Int]
    let live: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            MinutesText(seconds: waits.first ?? 0, live: live).font(.title3.weight(.semibold))
            if waits.count > 1 {
                Text(verbatim: waits.dropFirst().map { String(Int((Double($0) / 60).rounded())) }.joined(separator: ", "))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .monospacedDigit()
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

func timeOfDay(_ sec: Int) -> String { String(format: "%02d:%02d", (sec / 3600) % 24, (sec / 60) % 60) }
