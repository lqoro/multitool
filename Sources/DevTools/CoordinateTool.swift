import SwiftUI
import MapKit
import CoreLocation
import KitCore

/// One-shot "My Location" request.
@MainActor
final class LocationFinder: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var message: String?
    var onFound: ((CLLocationCoordinate2D) -> Void)?
    private let manager = CLLocationManager()

    override init() {
        super.init()
        manager.delegate = self
    }

    func request() {
        message = "Finding your location…"
        switch manager.authorizationStatus {
        case .denied, .restricted:
            message = "Location access is off for Multitool. Turn it on in System Settings > Privacy & Security > Location Services."
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
            manager.requestLocation()
        default:
            manager.requestLocation()
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let coordinate = locations.last?.coordinate else { return }
        Task { @MainActor in
            self.message = nil
            self.onFound?(coordinate)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.message = "Could not get your location: \(error.localizedDescription)" }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        if status == .authorized || status == .authorizedAlways { manager.requestLocation() }
    }
}

struct CoordinateView: View {
    @State private var pin: GeoPoint?
    @State private var address: String?
    @State private var places = 6
    @State private var search = ""
    @State private var searchMessage: String?
    @State private var paste = ""
    @State private var measuring = false
    @State private var measurePoints: [GeoPoint] = []
    @State private var position: MapCameraPosition = .automatic
    @State private var batchInput = ""
    @State private var batchCSV = ""
    @State private var batchProgress: String?
    @State private var batchTask: Task<Void, Never>?
    @StateObject private var finder = LocationFinder()
    private let metric = Locale.current.measurementSystem == .metric

    var body: some View {
        ToolLayout {
            VStack(spacing: Theme.spacing) {
                searchBar
                mapCard
                batchCard
            }
        } sidebar: {
            VStack(spacing: Theme.spacing) {
                valuesPanel
                measurePanel
                Spacer(minLength: 0)
            }
        }
        .onAppear { finder.onFound = { setPin(GeoPoint(latitude: $0.latitude, longitude: $0.longitude), recenter: true) } }
        .onDisappear { batchTask?.cancel() }
    }

    // MARK: Map

    private var searchBar: some View {
        HStack(spacing: 8) {
            TextField("Search for a place", text: $search).textFieldStyle(.roundedBorder).onSubmit(runSearch)
            Button("Search", action: runSearch).disabled(search.trimmingCharacters(in: .whitespaces).isEmpty)
            TextField("Paste coordinates or a map link", text: $paste).textFieldStyle(.roundedBorder).onSubmit(applyPaste)
                .onChange(of: paste) { applyPaste() }
            Button { finder.request() } label: { Label("My Location", systemImage: "location") }
        }
        .overlay(alignment: .bottomLeading) {
            if let text = searchMessage ?? finder.message {
                Text(text).font(.caption).foregroundStyle(.secondary).offset(y: 18)
            }
        }
        .padding(.bottom, 14)
    }

    private var mapCard: some View {
        MapReader { proxy in
            Map(position: $position) {
                if let pin { Marker(address ?? "Pin", coordinate: pin.coordinate) }
                if measuring {
                    ForEach(Array(measurePoints.enumerated()), id: \.offset) { index, point in
                        Annotation("", coordinate: point.coordinate) {
                            Text("\(index + 1)").font(.caption2.bold()).foregroundStyle(.white)
                                .frame(width: 18, height: 18).background(Color.accentColor, in: Circle())
                        }
                    }
                    if measurePoints.count > 1 {
                        MapPolyline(coordinates: measurePoints.map(\.coordinate)).stroke(Color.accentColor, lineWidth: 3)
                    }
                }
            }
            .onTapGesture { location in
                guard let coordinate = proxy.convert(location, from: .local) else { return }
                let point = GeoPoint(latitude: coordinate.latitude, longitude: coordinate.longitude)
                if measuring { measurePoints.append(point) } else { setPin(point, recenter: false) }
            }
        }
        .frame(minHeight: 260)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.separator))
    }

    // MARK: Sidebar

    private var valuesPanel: some View {
        OptionsPanel("Pin") {
            Picker("Decimal places", selection: $places) { ForEach(0...10, id: \.self) { Text("\($0) decimal places").tag($0) } }
            if let pin {
                if let address { Text(address).font(.callout).textSelection(.enabled) }
                ForEach(CoordinateFormat.allCases) { format in
                    ValueRow(label: format.rawValue, value: CoordinateLogic.format(pin, as: format, places: places))
                }
                Button("Open in Maps") { NSWorkspace.shared.open(URL(string: CoordinateLogic.format(pin, as: .appleMaps, places: 6))!) }
                Button("Clear Pin") { self.pin = nil; address = nil }
            } else {
                OptionNote("Click the map, search, paste coordinates, or use My Location to drop a pin.")
            }
        }
    }

    private var measurePanel: some View {
        OptionsPanel("Measure") {
            OptionRow("Measure distance") { Toggle("Measure distance", isOn: $measuring).toggleStyle(.switch) }
            if measuring {
                let total = zip(measurePoints, measurePoints.dropFirst()).reduce(0.0) { $0 + CoordinateLogic.distance($1.0, $1.1) }
                Text(measurePoints.count < 2 ? "Click the map to add points" : CoordinateLogic.formatDistance(total, metric: metric))
                    .font(.title3.monospacedDigit())
                HStack {
                    Button("Undo Point") { _ = measurePoints.popLast() }.disabled(measurePoints.isEmpty)
                    Button("Clear") { measurePoints = [] }.disabled(measurePoints.isEmpty)
                }
                OptionNote("Straight-line distance along the points, over the Earth's surface.")
            }
        }
    }

    private var batchCard: some View {
        DevCard(title: "Batch lookup") {
            HStack(alignment: .top, spacing: Theme.spacing) {
                TextEditor(text: $batchInput).font(.system(.callout, design: .monospaced)).frame(height: 90)
                    .scrollContentBackground(.hidden).background(Theme.inset, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(alignment: .topLeading) {
                        if batchInput.isEmpty {
                            Text("One address or coordinate pair per line").foregroundStyle(.tertiary).padding(8).allowsHitTesting(false)
                        }
                    }
                VStack(alignment: .leading, spacing: 6) {
                    if batchTask == nil {
                        Button("Look Up") { runBatch() }.disabled(batchInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    } else {
                        Button("Cancel") { batchTask?.cancel() }
                    }
                    CopyButton("Copy CSV", text: batchCSV).disabled(batchCSV.isEmpty)
                    Button("Save CSV…") { saveCSV() }.disabled(batchCSV.isEmpty)
                    if let batchProgress { Text(batchProgress).font(.caption).foregroundStyle(.secondary) }
                }
            }
            if !batchCSV.isEmpty {
                ScrollView { Text(batchCSV).font(.system(.caption, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(height: 80)
            }
        }
    }

    // MARK: Actions

    private func setPin(_ point: GeoPoint, recenter: Bool) {
        guard point.isValid else { return }
        pin = point
        address = nil
        if recenter {
            position = .region(MKCoordinateRegion(center: point.coordinate, span: MKCoordinateSpan(latitudeDelta: 0.02, longitudeDelta: 0.02)))
        }
        Task {
            let found = await Geocoding.address(for: point)
            if pin == point { address = found }
        }
    }

    private func applyPaste() {
        guard let point = CoordinateLogic.parse(paste) else { return }
        setPin(point, recenter: true)
    }

    private func runSearch() {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return }
        searchMessage = "Searching…"
        Task {
            let request = MKLocalSearch.Request()
            request.naturalLanguageQuery = query
            do {
                let response = try await MKLocalSearch(request: request).start()
                if let item = response.mapItems.first {
                    let c = item.placemark.coordinate
                    searchMessage = nil
                    setPin(GeoPoint(latitude: c.latitude, longitude: c.longitude), recenter: true)
                } else {
                    searchMessage = "No places found."
                }
            } catch {
                searchMessage = "Search failed: \(error.localizedDescription)"
            }
        }
    }

    private func runBatch() {
        let lines = batchInput.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let decimals = places
        batchCSV = ""
        batchTask = Task {
            var rows = [CoordinateLogic.csvHeader]
            for (index, line) in lines.enumerated() {
                if Task.isCancelled { break }
                batchProgress = "\(index + 1) of \(lines.count)"
                if let point = CoordinateLogic.parse(line) {
                    rows.append(CoordinateLogic.csvRow(input: line, point: point, address: await Geocoding.address(for: point), places: decimals))
                } else {
                    let point = await Geocoding.point(for: line)
                    rows.append(CoordinateLogic.csvRow(input: line, point: point, address: point == nil ? "Not found" : nil, places: decimals))
                }
                batchCSV = rows.joined(separator: "\n")
                try? await Task.sleep(nanoseconds: 250_000_000) // stay under the geocoder's rate limit
            }
            batchProgress = Task.isCancelled ? "Cancelled" : "Done: \(lines.count) lookups"
            batchTask = nil
        }
    }

    private func saveCSV() {
        do { _ = try DevFiles.save(Data(batchCSV.utf8), suggestedName: "coordinates.csv", type: .commaSeparatedText) }
        catch { batchProgress = error.localizedDescription }
    }
}

extension GeoPoint {
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
}

/// Thin wrapper over the system geocoder so views stay free of framework details.
enum Geocoding {
    static func address(for point: GeoPoint) async -> String? {
        let geocoder = CLGeocoder()
        let placemarks = try? await geocoder.reverseGeocodeLocation(CLLocation(latitude: point.latitude, longitude: point.longitude))
        guard let p = placemarks?.first else { return nil }
        let street = [p.subThoroughfare, p.thoroughfare].compactMap { $0 }.joined(separator: " ")
        let parts = [p.name == p.thoroughfare ? street : p.name, street.isEmpty ? nil : street, p.locality, p.administrativeArea, p.country]
        var seen = Set<String>()
        let unique = parts.compactMap { $0 }.filter { !$0.isEmpty && seen.insert($0).inserted }
        return unique.isEmpty ? nil : unique.joined(separator: ", ")
    }

    static func point(for address: String) async -> GeoPoint? {
        let geocoder = CLGeocoder()
        guard let c = (try? await geocoder.geocodeAddressString(address))?.first?.location?.coordinate else { return nil }
        return GeoPoint(latitude: c.latitude, longitude: c.longitude)
    }
}
