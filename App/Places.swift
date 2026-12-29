import CoreLocation
import IRichCore
import MapKit
import SwiftUI

/// Finds where the phone is and what that place is called. Nothing is looked up unless the user turned it on or asked for it.
@MainActor
enum Locator {
    static let key = "recordPlace"

    static func here() async -> CLLocation? {
        // Holding a session is what makes iOS ask for permission the first time.
        let session = CLServiceSession(authorization: .whenInUse)
        defer { session.invalidate() }
        return await withTaskGroup(of: CLLocation?.self) { group in
            group.addTask {
                do {
                    for try await update in CLLocationUpdate.liveUpdates() {
                        if let location = update.location, location.horizontalAccuracy >= 0, location.horizontalAccuracy < 150 { return location }
                        if update.authorizationDenied || update.authorizationDeniedGlobally || update.authorizationRestricted { return nil }
                    }
                } catch {}
                return nil
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(15))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    static func name(of location: CLLocation) async -> String {
        guard let request = MKReverseGeocodingRequest(location: location), let item = try? await request.mapItems.first else { return "" }
        return item.address?.shortAddress ?? item.name ?? item.address?.fullAddress ?? ""
    }

    static func position(of address: String) async throws -> CLLocationCoordinate2D? {
        guard let request = MKGeocodingRequest(addressString: address) else { return nil }
        return try await request.mapItems.first?.location.coordinate
    }
}

extension Transaction {
    var coordinate: CLLocationCoordinate2D? {
        guard let latitude, let longitude else { return nil }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    /// Hands the place to Apple Maps.
    var mapsLink: URL? {
        guard !place.isEmpty || coordinate != nil else { return nil }
        var url = URLComponents(string: "https://maps.apple.com/")!
        url.queryItems = [URLQueryItem(name: "q", value: place.isEmpty ? "iRich" : place)]
        if let latitude, let longitude { url.queryItems!.append(URLQueryItem(name: "ll", value: "\(latitude),\(longitude)")) }
        return url.url
    }
}

/// The row in a record's details that shows its place and opens the picker.
struct PlaceField: View {
    @Binding var t: Transaction
    @State private var choosing = false

    var body: some View {
        HStack {
            TextField("Place", text: Binding(get: { t.place }, set: { new in
                // Typing a different place means the old position no longer fits.
                if new != t.place { t.place = new; t.latitude = nil; t.longitude = nil }
            }))
            if t.coordinate != nil { Image(systemName: "mappin.circle.fill").foregroundStyle(.secondary).accessibilityLabel("On the map") }
            Button("Find on the map", systemImage: "map") { choosing = true }.labelStyle(.iconOnly).buttonStyle(.borderless)
        }
        .sheet(isPresented: $choosing) { PlaceSheet(t: $t) }
    }
}

struct PlaceSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var t: Transaction
    @State private var camera = MapCameraPosition.automatic
    @State private var region: MKCoordinateRegion?
    @State private var text = ""
    @State private var found: [MKMapItem] = []
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            List { Group {
                Section {
                    Map(position: $camera) { if let c = t.coordinate { Marker(t.place, coordinate: c) } }
                        .frame(height: 240)
                        .listRowInsets(EdgeInsets())
                        .onMapCameraChange(frequency: .onEnd) { region = $0.region }
                    Button { Task { await useHere() } } label: {
                        HStack { Label("Use where I am now", systemImage: "location"); if busy { Spacer(); ProgressView() } }
                    }
                    .disabled(busy)
                    if t.coordinate != nil || !t.place.isEmpty {
                        Button("Remove the place", systemImage: "xmark.circle", role: .destructive) { t.place = ""; t.latitude = nil; t.longitude = nil }
                    }
                    if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
                }
                if !found.isEmpty {
                    Section("Found") {
                        ForEach(found, id: \.self) { item in
                            Button { pick(item) } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name ?? "").foregroundStyle(Color.primary)
                                    if let address = item.address?.shortAddress { Text(address).font(.caption).foregroundStyle(.secondary) }
                                }
                            }
                        }
                    }
                }
            }.listRowBackground(Color.cardRow) }
            .listLook()
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Shop, building or address")
            .onSubmit(of: .search) { Task { await search() } }
            .navigationTitle(t.place.isEmpty ? String(localized: "Place") : t.place)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onAppear { show() }
        }
    }

    private func show() {
        if let c = t.coordinate { camera = .region(MKCoordinateRegion(center: c, latitudinalMeters: 600, longitudinalMeters: 600)) }
    }

    private func pick(_ item: MKMapItem) {
        t.place = item.name ?? item.address?.shortAddress ?? text
        t.latitude = item.location.coordinate.latitude
        t.longitude = item.location.coordinate.longitude
        found = []
        text = ""
        show()
    }

    private func useHere() async {
        busy = true
        message = nil
        defer { busy = false }
        guard let here = await Locator.here() else { return message = String(localized: "Your location could not be found. Check that iRich may use it in the iPhone's Settings app.") }
        t.latitude = here.coordinate.latitude
        t.longitude = here.coordinate.longitude
        t.place = await Locator.name(of: here)
        show()
    }

    private func search() async {
        message = nil
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        if let region { request.region = region }
        found = (try? await MKLocalSearch(request: request).start().mapItems) ?? []
        if found.isEmpty { message = String(localized: "Nothing was found. Try a different name.") }
    }
}

/// Every record that has a place, on a map.
struct RecordsMap: View {
    @Environment(Store.self) private var store
    @State private var camera = MapCameraPosition.automatic
    @State private var span = 0.3
    @State private var months = 0
    @State private var opened: PlaceGroup?
    @State private var finding = false
    @State private var progress = 0
    @State private var total = 0
    @State private var problem: String?
    @State private var task: Task<Void, Never>?

    private var records: [Transaction] {
        let start = months == 0 ? Date.distantPast : Calendar.current.date(byAdding: .month, value: -months, to: Date())!
        return store.db.transactions.filter { $0.latitude != nil && $0.date >= start }
    }

    var body: some View {
        let groups = store.db.placeGroups(records, size: span / 9), missing = store.db.placesWithoutPosition
        Map(position: $camera) {
            ForEach(groups) { group in
                Annotation(group.name, coordinate: CLLocationCoordinate2D(latitude: group.latitude, longitude: group.longitude)) {
                    Button { opened = group } label: {
                        VStack(spacing: 0) {
                            MoneyText(group.spent, store.db.settings.baseCurrency).font(.caption.weight(.semibold))
                            if group.ids.count > 1 { Text("\(group.ids.count) records").font(.system(size: 9)) }
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(Layout.shared.accentColor, in: Capsule())
                    }
                }
            }
        }
        .onMapCameraChange(frequency: .onEnd) { span = max($0.region.span.longitudeDelta, 0.0005) }
        .overlay {
            if groups.isEmpty, missing.isEmpty {
                EmptyNote(title: "No places yet", icon: "mappin.slash", text: "Add a place under a record's details, or let iRich fill it in. That choice is under Preferences.")
                    .background(.regularMaterial)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if finding || !missing.isEmpty || problem != nil {
                VStack(alignment: .leading, spacing: 8) {
                    if finding {
                        ProgressView(value: Double(progress), total: Double(max(total, 1))) { Text("Finding places: \(progress) of \(total)").font(.footnote) }
                        Button("Stop") { task?.cancel() }.font(.footnote)
                    } else {
                        if let problem { Text(problem).font(.footnote) }
                        if !missing.isEmpty {
                            Text("\(missing.count) places have an address but aren't on the map yet. Finding them sends the addresses to Apple Maps.").font(.footnote)
                            Button("Put them on the map") { find(missing) }.buttonStyle(.borderedProminent)
                        }
                    }
                }
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
                .padding()
            }
        }
        .navigationTitle("Map")
        .toolbar {
            Menu("Dates", systemImage: "calendar") {
                Picker("Dates", selection: $months) {
                    Text("All dates").tag(0); Text("Last month").tag(1); Text("Last 3 months").tag(3); Text("Last year").tag(12)
                }
            }
        }
        .sheet(item: $opened) { group in
            NavigationStack {
                RecordList(transactions: store.db.transactions.filter { Set(group.ids).contains($0.id) }.sorted { $0.date > $1.date }) { EmptyView() }
                    .navigationTitle(group.name.isEmpty ? String(localized: "Records here") : group.name)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { opened = nil } } }
            }
            .presentationDetents([.medium, .large])
        }
        .onDisappear { task?.cancel() }
    }

    private func find(_ places: [String]) {
        finding = true
        problem = nil
        progress = 0
        total = places.count
        task = Task {
            var unknown = 0
            for place in places {
                do {
                    if let c = try await Locator.position(of: place) {
                        store.change { $0.setPosition(of: place, latitude: c.latitude, longitude: c.longitude) }
                    } else { unknown += 1 }
                } catch let error as MKError where error.code == .loadingThrottled {
                    // Apple allows about 50 look-ups a minute.
                    try? await Task.sleep(for: .seconds(30))
                    unknown += 1
                } catch { unknown += 1 }
                progress += 1
                try? await Task.sleep(for: .milliseconds(1300))
                if Task.isCancelled { break }
            }
            finding = false
            if unknown > 0 { problem = String(localized: "\(unknown) places could not be found. You can set them under a record's details.") }
        }
    }
}
