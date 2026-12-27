import ARKit
import SwiftUI
import HubNative

/// An overlay as drawn this display frame, in view points.
struct HubProjectedOverlay: Identifiable, Equatable {
    let id: String
    let style: HubCameraOverlay.Style
    let label: String?
    let step: Int?
    var text: String? = nil
    var point: CGPoint
    var rect: CGRect?
    /// A path or the edge of an area.
    var line: [CGPoint] = []
    var radius: CGFloat
    var visible: Bool
    /// Where the off-screen pointer sits, and the direction to the target.
    var edgePoint: CGPoint
    var edgeAngle: Double
}

/// What the assistant points at in the live camera. A pin holds its place in
/// the room, corrected by ARKit as it learns the room; when the thing itself is
/// moved, the pin goes with it.
@MainActor
final class HubCameraPins {
    /// Something the phone recognised, to pin to or to know a thing by.
    struct Thing {
        let world: simd_float3
        let size: CGSize
        let label: String
        let text: String?
    }

    private struct Pin {
        let id: String
        let item: HubCameraOverlay.Item
        let mark: Int?
        /// Where it was pinned; its shape was measured there.
        let home: simd_float3
        let shape: [simd_float3]
        let radius: Float
        var center: simd_float3
        var anchor: ARAnchor?
        var follow = HubAnchorFollow()
        /// How far and how big it was, to tell how far it is from how big it looks.
        var distance: Float = 1
        var side: CGFloat = 0
        var places: [(time: TimeInterval, world: simd_float3)] = []
        var lostAt: Date?
        var words: String?
        var name: String?
    }

    private let room: HubCameraRoom
    private let follower = HubObjectFollower()
    private var pins: [Pin] = []
    /// Where the camera was for the pictures being looked at.
    private var eyes: [HubCameraPose] = []

    init(room: HubCameraRoom) {
        self.room = room
        follower.found = { [weak self] sightings in Task { @MainActor in self?.saw(sightings) } }
    }

    var isEmpty: Bool { pins.isEmpty }
    var marks: Set<Int> { Set(pins.compactMap(\.mark)) }
    func world(ofMark mark: Int) -> simd_float3? { pins.first { $0.mark == mark && $0.follow.state != .lost }?.center }

    func clear() {
        for pin in pins { remove(pin) }
        pins = []
    }

    /// The room is measured anew: nothing from before fits.
    func reset() { clear(); follower.forget(); eyes = [] }

    private func remove(_ pin: Pin) {
        follower.leave(pin.id)
        if let anchor = pin.anchor { room.view?.session.remove(anchor: anchor) }
    }

    // MARK: Pinning

    func add(_ overlay: HubCameraOverlay, pose: HubCameraPose?, marks: [HubVisionScene.Mark], known: (Int) -> Thing?) {
        if overlay.clear { clear() }
        for (index, item) in overlay.drawable.enumerated() {
            guard var pin = made(item, id: "\(overlay.id)-\(index)", pose: pose, known: known) else { continue }
            hold(&pin)
            let look = pose ?? room.pose()
            if let look, let area = watched(item, marks: marks) {
                let box = area.box.applying(look.viewToImage).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
                pin.words = area.mark?.text; pin.name = area.mark?.label
                pin.distance = simd_length(pin.center - look.position)
                pin.side = sqrt(box.width * look.resolution.width * box.height * look.resolution.height)
                // Something as big as the room does not move.
                if !box.isNull, box.width * box.height < 0.35, pin.side > 1 { follower.follow(pin.id, box: box, from: look.time) }
            }
            pins.append(pin)
        }
        while pins.count > 12 { remove(pins.removeFirst()) }
    }

    private func made(_ item: HubCameraOverlay.Item, id: String, pose: HubCameraPose?, known: (Int) -> Thing?) -> Pin? {
        if let mark = item.mark {
            guard let thing = known(mark) else { return nil }
            return Pin(id: id, item: item, mark: mark, home: thing.world,
                       shape: room.corners(around: thing.world, width: thing.size.width + 12, height: thing.size.height + 12),
                       radius: room.radius(at: thing.world, points: max(thing.size.width, thing.size.height) / 2 + 10), center: thing.world)
        }
        guard let x = item.x, let y = item.y, let pose = pose ?? room.pose() else { return nil }
        let size = CGSize(width: item.width ?? 0, height: item.height ?? 0)
        let center = room.place(pose, CGPoint(x: x + size.width / 2, y: y + size.height / 2), otherwise: 0.8)
        let away = simd_length(center - pose.position)
        var shape: [simd_float3] = []
        if let points = item.points, item.style == .path || item.style == .area {
            shape = points.compactMap { point in
                // On the surface it runs along, unless that is something far behind.
                let found = room.place(pose, point, otherwise: away)
                return abs(simd_length(found - pose.position) - away) < away * 0.4 ? found : room.place(pose, point, through: center)
            }
            guard shape.count == points.count else { return nil }
        } else if size.width > 0, size.height > 0 {
            shape = [CGPoint(x: x, y: y), CGPoint(x: x + size.width, y: y), CGPoint(x: x + size.width, y: y + size.height), CGPoint(x: x, y: y + size.height)]
                .compactMap { room.place(pose, $0, through: center) }
            if shape.count != 4 { shape = [] }
        }
        return Pin(id: id, item: item, mark: nil, home: center, shape: shape, radius: room.radius(at: center, points: 30), center: center)
    }

    /// What to keep an eye on, as fractions of what the user saw, and the
    /// recognised thing it is.
    private func watched(_ item: HubCameraOverlay.Item, marks: [HubVisionScene.Mark]) -> (box: CGRect, mark: HubVisionScene.Mark?)? {
        func box(_ mark: HubVisionScene.Mark) -> CGRect { CGRect(x: mark.x, y: mark.y, width: mark.width, height: mark.height) }
        if let id = item.mark { return marks.first { $0.id == id }.map { (box($0), $0) } }
        guard let x = item.x, let y = item.y else { return nil }
        if let width = item.width, let height = item.height {
            let area = CGRect(x: x, y: y, width: width, height: height)
            return (area, marks.first { area.contains(CGPoint(x: $0.x + $0.width / 2, y: $0.y + $0.height / 2)) })
        }
        if let points = item.points, let first = points.first {
            // A way through the room belongs to the room.
            guard item.style == .area else { return nil }
            return (points.reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }, nil)
        }
        // A single point: the smallest recognised thing around it, or a hand's width.
        if let mark = marks.filter({ box($0).contains(CGPoint(x: x, y: y)) }).min(by: { $0.width * $0.height < $1.width * $1.height }),
           mark.width * mark.height < 0.2 { return (box(mark), mark) }
        let size = room.size, ratio = size.height > 0 ? size.width / size.height : 0.46
        return (CGRect(x: x - 0.08, y: y - 0.08 * ratio, width: 0.16, height: 0.16 * ratio), nil)
    }

    /// ARKit keeps an anchor right when it learns more about the room.
    private func hold(_ pin: inout Pin) {
        var transform = matrix_identity_float4x4
        transform.columns.3 = simd_float4(pin.center, 1)
        let anchor = ARAnchor(name: "hub", transform: transform)
        room.view?.session.add(anchor: anchor)
        pin.anchor = anchor
    }

    // MARK: Following

    /// Each display frame; the follower takes what it needs.
    func see(_ frame: ARFrame) {
        if eyes.last.map({ frame.timestamp - $0.time >= HubObjectFollower.spacing * 0.5 }) ?? true {
            eyes.append(HubCameraPose(frame))
            eyes.removeAll { frame.timestamp - $0.time > 3 }
        }
        follower.see(frame.capturedImage, at: frame.timestamp)
    }

    private func saw(_ sightings: [HubObjectFollower.Sighting]) {
        for sighting in sightings {
            guard let index = pins.firstIndex(where: { $0.id == sighting.id }),
                  let eye = eyes.min(by: { abs($0.time - sighting.time) < abs($1.time - sighting.time) }) else { continue }
            var pin = pins[index]
            defer { pins[index] = pin }
            let size = eye.resolution
            let seen = CGPoint(x: sighting.box.midX * size.width, y: sighting.box.midY * size.height)
            let side = max(1, sqrt(sighting.box.width * size.width * sighting.box.height * size.height))
            let before = pin.follow.state
            let moved = pin.follow.update(seen: seen, confidence: sighting.confidence, expected: eye.pixel(pin.center), size: side, at: sighting.time)
            if pin.follow.state == .lost, pin.lostAt == nil { pin.lostAt = Date() }
            guard moved else { continue }
            if let anchor = pin.anchor { room.view?.session.remove(anchor: anchor); pin.anchor = nil }
            // Twice as big is half as far.
            let distance = min(pin.distance * 4, max(pin.distance / 4, pin.distance * Float(pin.side / side)))
            let world = eye.position + eye.direction(seen) * distance
            pin.center = before == .still ? world : simd_mix(pin.center, world, simd_float3(repeating: 0.6))
            pin.places.append((sighting.time, pin.center))
            pin.places.removeAll { sighting.time - $0.time > 1.5 }
            // Put down: its place in the room is steadier than following it.
            if let first = pin.places.first, sighting.time - first.time > 1.2,
               pin.places.allSatisfy({ simd_length($0.world - pin.center) < distance * 0.02 }) {
                pin.follow.settle()
                pin.places = []
                pin.distance = distance; pin.side = side
                hold(&pin)
            }
        }
    }

    /// One that went out of sight is known again by its words or its name.
    func recognise(_ found: [(box: CGRect, label: String, text: String?)], pose: HubCameraPose) {
        for index in pins.indices where pins[index].follow.state == .lost {
            let words = pins[index].words?.lowercased(), name = pins[index].name
            guard let match = found.first(where: { thing in
                if let words { return thing.text?.lowercased() == words }
                guard let name, !["Text", "Panel", "Object", "Fingertip"].contains(name) else { return false }
                return thing.label == name
            }) else { continue }
            let box = match.box.applying(pose.viewToImage).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            guard !box.isNull, box.width > 0, box.height > 0 else { continue }
            let center = CGPoint(x: match.box.midX, y: match.box.midY)
            pins[index].center = room.place(pose, center, otherwise: pins[index].distance)
            pins[index].distance = simd_length(pins[index].center - pose.position)
            pins[index].side = max(1, sqrt(box.width * pose.resolution.width * box.height * pose.resolution.height))
            pins[index].places = []
            pins[index].lostAt = nil
            pins[index].follow.again()
            follower.follow(pins[index].id, box: box, from: pose.time)
        }
        for pin in pins where pin.lostAt.map({ Date().timeIntervalSince($0) > 30 }) == true { remove(pin) }
        pins.removeAll { $0.lostAt.map { Date().timeIntervalSince($0) > 30 } == true }
    }

    // MARK: Drawing

    /// Everything where it is on the screen for this display frame.
    func project() -> [HubProjectedOverlay] {
        guard !pins.isEmpty, let view = room.view, let frame = room.frame else { return [] }
        let size = view.bounds.size, bounds = CGRect(origin: .zero, size: size)
        let camera = frame.camera.transform
        let right = simd_float3(camera.columns.0.x, camera.columns.0.y, camera.columns.0.z)
        let held = Set(pins.compactMap { $0.anchor?.identifier })
        let anchors = Dictionary(frame.anchors.filter { held.contains($0.identifier) }.map { ($0.identifier, $0.transform.position) }, uniquingKeysWith: { first, _ in first })
        return pins.indices.compactMap { index in
            if let id = pins[index].anchor?.identifier, let place = anchors[id] { pins[index].center = place }
            let pin = pins[index]
            // Nobody knows where it is: better nothing than the wrong place.
            guard pin.follow.state != .lost else { return nil }
            let shift = pin.center - pin.home
            let ahead = room.point(pin.center)
            let behind = view.projectPoint(SCNVector3(pin.center))
            let point = ahead ?? CGPoint(x: CGFloat(behind.x), y: CGFloat(behind.y))
            let line = pin.shape.compactMap { room.point($0 + shift) }
            var rect: CGRect?
            if ahead != nil, line.count == pin.shape.count, let first = line.first, pin.item.style != .path {
                rect = line.reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
            }
            let edge = view.projectPoint(SCNVector3(pin.center + right * pin.radius))
            let drawn = pin.item.style == .path || pin.item.style == .area
            let visible = ahead != nil && (bounds.insetBy(dx: -10, dy: -10).contains(point) || drawn && line.contains { bounds.contains($0) })
            let pointer = Self.edge(toward: point, ahead: ahead != nil, in: size)
            return HubProjectedOverlay(id: pin.id, style: pin.item.style, label: pin.item.label, step: pin.item.step, text: pin.item.text,
                                       point: point, rect: rect, line: drawn && line.count == pin.shape.count ? line : [],
                                       radius: min(140, max(18, abs(CGFloat(edge.x) - point.x))), visible: visible,
                                       edgePoint: pointer.point, edgeAngle: pointer.angle)
        }
    }

    /// Where a pointer to an off-screen target sits on the screen's edge.
    static func edge(toward point: CGPoint, ahead: Bool, in size: CGSize) -> (point: CGPoint, angle: Double) {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        var dx = point.x - center.x, dy = point.y - center.y
        if !ahead { dx = -dx; dy = -dy }
        if abs(dx) < 0.001 && abs(dy) < 0.001 { dy = 1 }
        let angle = atan2(Double(dy), Double(dx))
        let inset = CGSize(width: size.width / 2 - 44, height: size.height / 2 - 150)
        let scale = min(inset.width / max(0.001, abs(dx)), inset.height / max(0.001, abs(dy)))
        return (CGPoint(x: center.x + dx * scale, y: center.y + dy * scale), angle)
    }
}
