import SwiftUI
import MapKit
import HubNative

/// Places on Apple's map, the way through them, and what was found about each.
struct HubMapVisual: View {
    let visual: HubVisual
    let large: Bool
    @StateObject private var way = HubWay()
    @State private var here: CLLocation?

    private var places: [HubVisual.Item] { visual.items.filter { $0.via != true } }
    private var routed: Bool { visual.route == true || visual.fromHere == true }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HubMapCanvas(places: places, lines: way.lines, showsUser: visual.fromHere == true, moves: large)
                .frame(height: large ? 420 : 210)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityLabel(Text("Map of \(places.map(\.name).joined(separator: ", "))"))
            if routed { summary }
            ForEach(Array(places.enumerated()), id: \.offset) { index, place in
                HubPlaceRow(place: place, number: places.count > 1 ? index + 1 : nil, distance: distance(place), mode: visual.mode)
            }
        }
        .task {
            if routed { await way.find(visual) }
            here = await HubPhoneSense.shared.whereNow()
        }
    }

    private var summary: some View {
        HStack(spacing: 10) {
            Image(systemName: visual.mode == "walking" ? "figure.walk" : visual.mode == "transit" ? "tram.fill" : "car.fill").foregroundStyle(HubWorkspacePalette.accent)
            switch way.state {
            case .looking: Text("Finding the way…").foregroundStyle(.secondary)
            case .failed: Text("The way could not be worked out here. Open it in a map app.").foregroundStyle(.secondary)
            case .found(let metres, let seconds):
                VStack(alignment: .leading, spacing: 1) {
                    Text(Self.time(seconds)).font(.body.weight(.semibold))
                    Text(Self.length(metres)).font(.footnote).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            HubOpenInMaps(places: visual.items, route: visual.route == true, fromHere: visual.fromHere == true, mode: visual.mode, title: "Directions")
        }
        .font(.subheadline)
        .accessibilityIdentifier("hub.visual.way")
    }

    private func distance(_ place: HubVisual.Item) -> String? {
        guard let here, let lat = place.lat, let lon = place.lon else { return nil }
        return String(localized: "\(Self.length(here.distance(from: CLLocation(latitude: lat, longitude: lon)))) away")
    }

    static func length(_ metres: Double) -> String {
        let style = MKDistanceFormatter()
        style.unitStyle = .abbreviated
        return style.string(fromDistance: metres)
    }

    static func time(_ seconds: Double) -> String {
        let style = DateComponentsFormatter()
        style.allowedUnits = seconds >= 3_600 ? [.hour, .minute] : [.minute]
        style.unitsStyle = .short
        return style.string(from: max(60, seconds)) ?? ""
    }
}

/// One place: what it is, what is known about it, and the way there.
private struct HubPlaceRow: View {
    let place: HubVisual.Item
    let number: Int?
    let distance: String?
    let mode: String?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if let image = place.image {
                Color.white.opacity(0.06).frame(width: 64, height: 64)
                    .overlay { AsyncImage(url: image) { phase in if let picture = phase.image { picture.resizable().scaledToFill() } } }
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(number.map { "\($0). " + place.name } ?? place.name).font(.subheadline.weight(.semibold))
                let facts = [place.rating.map { "★ " + HubVisual.number($0) }, distance].compactMap { $0 }
                if !facts.isEmpty { Text(facts.joined(separator: " · ")).font(.footnote).foregroundStyle(.secondary) }
                if let hours = place.hours { Text(hours).font(.footnote).foregroundStyle(.secondary) }
                if let address = place.address { Text(address).font(.footnote).foregroundStyle(.secondary).lineLimit(2) }
                if let note = place.note { Text(note).font(.footnote).foregroundStyle(.secondary) }
                HStack(spacing: 18) {
                    HubOpenInMaps(places: [place], route: false, fromHere: true, mode: mode, title: "Directions")
                    if let call { Link("Call", destination: call) }
                    if let page = place.url { Link("Page", destination: page) }
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(HubWorkspacePalette.accent)
            }
            Spacer(minLength: 0)
        }
    }

    private var call: URL? {
        guard let phone = place.phone else { return nil }
        let digits = phone.filter { $0.isASCII && $0.isNumber || $0 == "+" }
        return digits.count >= 5 ? URL(string: "tel:" + digits) : nil
    }
}

/// Lets the user choose between Apple's and Google's maps.
private struct HubOpenInMaps: View {
    let places: [HubVisual.Item]
    let route: Bool
    let fromHere: Bool
    let mode: String?
    let title: LocalizedStringKey
    @Environment(\.openURL) private var openURL

    var body: some View {
        Menu {
            if let apple = HubMapLinks.apple(places, route: route, fromHere: fromHere, mode: mode) { Button("Apple Maps") { openURL(apple) } }
            if let google = HubMapLinks.google(places, route: route, fromHere: fromHere, mode: mode) { Button("Google Maps") { openURL(google) } }
        } label: {
            Label(title, systemImage: "arrow.triangle.turn.up.right.diamond").font(.footnote.weight(.semibold)).foregroundStyle(HubWorkspacePalette.accent)
                .frame(minHeight: 36).contentShape(Rectangle())
        }
        .accessibilityIdentifier("hub.visual.directions")
    }
}

/// The way through the places, asked from Apple leg by leg. Found ways are
/// kept while the app runs, so scrolling past a map does not ask again.
@MainActor
final class HubWay: ObservableObject {
    enum State: Equatable { case looking, failed, found(metres: Double, seconds: Double) }
    private struct Found { let lines: [MKPolyline]; let metres: Double; let seconds: Double }
    private static var known: [String: Found] = [:]

    @Published private(set) var state = State.looking
    @Published private(set) var lines: [MKPolyline] = []

    func find(_ visual: HubVisual) async {
        if case .found = state { return }
        let stops: [CLLocationCoordinate2D] = visual.items.compactMap { item in
            guard item.isPlace, let lat = item.lat, let lon = item.lon else { return nil }
            return CLLocationCoordinate2D(latitude: lat, longitude: lon)
        }
        let fromHere = visual.fromHere == true
        // Without a fixed start the way is a new one each time.
        let key = fromHere ? nil : (visual.mode ?? "driving") + stops.map { "|\($0.latitude),\($0.longitude)" }.joined()
        if let key, let found = Self.known[key] { show(found); return }
        state = .looking
        // Only the last place is a goal when the user just wants to get there.
        let goals = visual.route == true ? stops : Array(stops.suffix(1))
        var points = goals.map { MKMapItem(placemark: MKPlacemark(coordinate: $0)) }
        if fromHere {
            guard let here = await HubPhoneSense.shared.whereNow() else { state = .failed; return }
            points.insert(MKMapItem(placemark: MKPlacemark(coordinate: here.coordinate)), at: 0)
        }
        guard points.count > 1 else { state = .failed; return }
        var lines: [MKPolyline] = [], metres = 0.0, seconds = 0.0
        do {
            for (start, end) in zip(points, points.dropFirst()) {
                let request = MKDirections.Request()
                request.source = start
                request.destination = end
                request.transportType = visual.mode == "walking" ? .walking : visual.mode == "transit" ? .transit : .automobile
                if visual.mode == "transit" {
                    // Apple gives the time of public transport to other apps, but not its line.
                    let answer = try await MKDirections(request: request).calculateETA()
                    metres += answer.distance
                    seconds += answer.expectedTravelTime
                } else {
                    guard let route = try await MKDirections(request: request).calculate().routes.first else { state = .failed; return }
                    lines.append(route.polyline)
                    metres += route.distance
                    seconds += route.expectedTravelTime
                }
            }
        } catch {
            if !Task.isCancelled { state = .failed }
            return
        }
        let found = Found(lines: lines, metres: metres, seconds: seconds)
        if let key { Self.known[key] = found }
        show(found)
    }

    private func show(_ found: Found) {
        lines = found.lines
        state = .found(metres: found.metres, seconds: found.seconds)
    }
}

/// Apple's map with numbered places; it moves only over the whole screen, so
/// that it never catches a finger that scrolls the chat.
private struct HubMapCanvas: UIViewRepresentable {
    let places: [HubVisual.Item]
    let lines: [MKPolyline]
    let showsUser: Bool
    let moves: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> HubFittedMap {
        let map = HubFittedMap()
        map.delegate = context.coordinator
        map.overrideUserInterfaceStyle = .dark
        map.isUserInteractionEnabled = moves
        map.showsCompass = false
        let status = HubPhoneSense.shared.authorization
        map.showsUserLocation = showsUser && (status == .authorizedWhenInUse || status == .authorizedAlways)
        var marks: [MKPointAnnotation] = []
        for (index, place) in places.enumerated() {
            guard let lat = place.lat, let lon = place.lon else { continue }
            let mark = MKPointAnnotation()
            mark.coordinate = CLLocationCoordinate2D(latitude: lat, longitude: lon)
            mark.title = place.name
            context.coordinator.numbers[ObjectIdentifier(mark)] = places.count > 1 ? index + 1 : nil
            marks.append(mark)
        }
        map.addAnnotations(marks)
        map.fit(marks.map(\.coordinate), [])
        return map
    }

    func updateUIView(_ map: HubFittedMap, context: Context) {
        guard map.overlays.count != lines.count else { return }
        map.removeOverlays(map.overlays)
        map.addOverlays(lines)
        map.fit(places.compactMap { place in
            guard let lat = place.lat, let lon = place.lon else { return nil }
            return CLLocationCoordinate2D(latitude: lat, longitude: lon)
        }, lines)
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var numbers: [ObjectIdentifier: Int] = [:]

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard let mark = annotation as? MKPointAnnotation else { return nil }
            let view = MKMarkerAnnotationView(annotation: mark, reuseIdentifier: nil)
            view.markerTintColor = HubThemeSettings.accent
            view.glyphTintColor = HubThemeSettings.readable(on: HubThemeSettings.accent)
            view.glyphText = numbers[ObjectIdentifier(mark)].map(String.init)
            view.displayPriority = .required
            return view
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let line = overlay as? MKPolyline else { return MKOverlayRenderer(overlay: overlay) }
            let renderer = MKPolylineRenderer(polyline: line)
            renderer.strokeColor = HubThemeSettings.accent
            renderer.lineWidth = 5
            renderer.lineCap = .round
            return renderer
        }
    }
}

/// A map can only be fitted once it has a size, so it waits for that.
private final class HubFittedMap: MKMapView {
    private var wanted: MKMapRect?
    private var fitted = CGSize.zero

    func fit(_ points: [CLLocationCoordinate2D], _ lines: [MKPolyline]) {
        var area = points.reduce(MKMapRect.null) { $0.union(MKMapRect(origin: MKMapPoint($1), size: MKMapSize(width: 0, height: 0))) }
        for line in lines { area = area.union(line.boundingMapRect) }
        guard !area.isNull else { return }
        // One place, or places next to each other: show the streets around them.
        let least = MKMapPointsPerMeterAtLatitude(points.first?.latitude ?? 0) * 700
        wanted = area.insetBy(dx: -max(0, least - area.width) / 2, dy: -max(0, least - area.height) / 2)
        fitted = .zero
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let wanted, bounds.width > 80, bounds.height > 100, fitted != bounds.size else { return }
        fitted = bounds.size
        setVisibleMapRect(wanted, edgePadding: UIEdgeInsets(top: 44, left: 32, bottom: 24, right: 32), animated: false)
    }
}
