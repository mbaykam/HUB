import Accelerate
import CoreGraphics
import CoreVideo
import Foundation
import Vision

/// Keeps an eye on things in the live camera picture while they move. It
/// remembers the last seconds as small pictures, so something pointed at on an
/// older picture is found there first and then followed up to now.
public final class HubObjectFollower: @unchecked Sendable {
    public struct Sighting: Equatable, Sendable {
        public let id: String
        /// Fractions of the camera's own picture, from its top left.
        public let box: CGRect
        /// 0 when it was lost.
        public let confidence: Double
        public let time: TimeInterval
    }

    private struct Picture { let pixels: CVPixelBuffer; let time: TimeInterval }

    private final class Followed {
        let handler = VNSequenceRequestHandler()
        let request: VNTrackObjectRequest
        var last: VNDetectedObjectObservation
        /// Pictures up to this one are done.
        var upTo: TimeInterval
        var misses = 0

        init(box: CGRect, after time: TimeInterval) {
            last = VNDetectedObjectObservation(boundingBox: HubObjectFollower.flipped(box))
            request = VNTrackObjectRequest(detectedObjectObservation: last)
            request.trackingLevel = .fast
            upTo = time
        }
    }

    /// How long an answer may take and still find its picture, in seconds.
    public static let memory: TimeInterval = 12
    public static let spacing: TimeInterval = 0.09
    /// More at once would warm the phone for little.
    public static let most = 6
    private static let longest = 480

    /// Called on a queue of its own with where everything is now.
    public var found: (@Sendable ([Sighting]) -> Void)?

    private let queue = DispatchQueue(label: "hub.camera.follow", qos: .userInitiated)
    private let lock = NSLock()
    private var past: [Picture] = []
    private var followed: [String: Followed] = [:]
    private var order: [String] = []
    private var working = false

    public init() {}

    /// Takes a small copy when the next picture is due; the camera keeps its own.
    public func see(_ picture: CVPixelBuffer, at time: TimeInterval) {
        lock.lock()
        let due = past.last.map { time - $0.time >= Self.spacing } ?? true
        lock.unlock()
        guard due, let small = Self.small(picture) else { return }
        lock.lock()
        past.append(Picture(pixels: small, time: time))
        past.removeAll { time - $0.time > Self.memory }
        lock.unlock()
        work()
    }

    /// Starts at the picture of that moment, or the oldest one still kept.
    public func follow(_ id: String, box: CGRect, from time: TimeInterval) {
        let unit = CGRect(x: 0, y: 0, width: 1, height: 1), middle = CGPoint(x: box.midX, y: box.midY)
        let width = max(0.04, box.width), height = max(0.04, box.height)
        let area = CGRect(x: middle.x - width / 2, y: middle.y - height / 2, width: width, height: height).intersection(unit)
        guard unit.contains(middle), !area.isNull, area.width > 0.01, area.height > 0.01 else { return }
        lock.lock()
        let first = past.last { $0.time <= time + 0.02 } ?? past.first
        followed[id] = Followed(box: area, after: first?.time.nextDown ?? -.infinity)
        order.removeAll { $0 == id }
        order.append(id)
        while order.count > Self.most { followed.removeValue(forKey: order.removeFirst()) }
        lock.unlock()
        work()
    }

    public func leave(_ id: String) {
        lock.lock(); defer { lock.unlock() }
        followed.removeValue(forKey: id)
        order.removeAll { $0 == id }
    }

    public func forget() {
        lock.lock(); defer { lock.unlock() }
        past = []; followed = [:]; order = []
    }

    // MARK: Following

    private func work() {
        lock.lock()
        let begin = !working && !followed.isEmpty
        if begin { working = true }
        lock.unlock()
        if begin { queue.async { [weak self] in self?.catchUp() } }
    }

    private func catchUp() {
        while true {
            lock.lock()
            let pictures = past, items = followed
            let newest = pictures.last?.time ?? -.infinity
            guard items.values.contains(where: { $0.upTo < newest }) else { working = false; lock.unlock(); return }
            lock.unlock()
            var sightings: [Sighting] = []
            for (id, item) in items where item.upTo < newest {
                var sure = 0.0
                for picture in pictures where picture.time > item.upTo {
                    sure = autoreleasepool { Self.advance(item, on: picture.pixels) }
                    item.upTo = picture.time
                    item.misses = sure < 0.3 ? item.misses + 1 : 0
                    if item.misses >= 5 { break }
                }
                let lost = item.misses >= 5
                lock.lock()
                // Pointed at anew meanwhile: that one counts.
                let current = followed[id] === item
                if lost, current { followed.removeValue(forKey: id); order.removeAll { $0 == id } }
                lock.unlock()
                if current { sightings.append(Sighting(id: id, box: Self.flipped(item.last.boundingBox), confidence: lost ? 0 : sure, time: item.upTo)) }
            }
            if !sightings.isEmpty { found?(sightings) }
        }
    }

    private static func advance(_ item: Followed, on pixels: CVPixelBuffer) -> Double {
        item.request.inputObservation = item.last
        do { try item.handler.perform([item.request], on: pixels, orientation: .up) } catch { return 0 }
        guard let seen = item.request.results?.first as? VNDetectedObjectObservation else { return 0 }
        if seen.confidence >= 0.3 { item.last = seen }
        return Double(seen.confidence)
    }

    /// Vision counts from the bottom left.
    fileprivate static func flipped(_ box: CGRect) -> CGRect { CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height) }

    /// A small copy of a camera picture, both of its planes.
    static func small(_ source: CVPixelBuffer) -> CVPixelBuffer? {
        guard CVPixelBufferGetPlaneCount(source) == 2 else { return nil }
        let from = (width: CVPixelBufferGetWidth(source), height: CVPixelBufferGetHeight(source))
        let factor = min(1, Double(longest) / Double(max(from.width, from.height)))
        let width = max(2, Int(Double(from.width) * factor)) & ~1, height = max(2, Int(Double(from.height) * factor)) & ~1
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, CVPixelBufferGetPixelFormatType(source),
                            [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()] as CFDictionary, &made)
        guard let made else { return nil }
        CVPixelBufferLockBaseAddress(source, .readOnly)
        CVPixelBufferLockBaseAddress(made, [])
        defer {
            CVPixelBufferUnlockBaseAddress(made, [])
            CVPixelBufferUnlockBaseAddress(source, .readOnly)
        }
        for plane in 0..<2 {
            var input = buffer(source, plane), output = buffer(made, plane)
            guard input.data != nil, output.data != nil else { return nil }
            let error = plane == 0 ? vImageScale_Planar8(&input, &output, nil, vImage_Flags(kvImageNoFlags))
                : vImageScale_CbCr8(&input, &output, nil, vImage_Flags(kvImageNoFlags))
            guard error == kvImageNoError else { return nil }
        }
        return made
    }

    private static func buffer(_ pixels: CVPixelBuffer, _ plane: Int) -> vImage_Buffer {
        vImage_Buffer(data: CVPixelBufferGetBaseAddressOfPlane(pixels, plane),
                      height: vImagePixelCount(CVPixelBufferGetHeightOfPlane(pixels, plane)),
                      width: vImagePixelCount(CVPixelBufferGetWidthOfPlane(pixels, plane)),
                      rowBytes: CVPixelBufferGetBytesPerRowOfPlane(pixels, plane))
    }
}

/// Decides what a pin holds on to: its place in the room while the thing stays
/// where it is, which is rock steady, or the thing itself once it moves.
public struct HubAnchorFollow: Equatable, Sendable {
    public enum State: Equatable, Sendable { case still, moving, lost }

    public private(set) var state = State.still
    private var awaySince: TimeInterval?
    private var missingSince: TimeInterval?

    public init() {}

    /// `expected` is where its place in the room shows on the same picture.
    /// All in pixels of that picture. Returns true when the pin goes to `seen`.
    public mutating func update(seen: CGPoint, confidence: Double, expected: CGPoint?, size: CGFloat, at time: TimeInterval) -> Bool {
        guard confidence >= 0.45 else {
            let since = missingSince ?? time
            missingSince = since
            awaySince = nil
            // A place in the room stays right without seeing the thing; one that moved does not.
            if state == .moving, confidence == 0 || time - since > 0.6 { state = .lost }
            return false
        }
        missingSince = nil
        switch state {
        case .moving: return true
        case .lost: return false
        case .still:
            // Behind the camera, or where it should be.
            guard let expected, hypot(seen.x - expected.x, seen.y - expected.y) > max(size, 40) * 0.4 else { awaySince = nil; return false }
            let since = awaySince ?? time
            awaySince = since
            guard time - since >= 0.25 else { return false }
            state = .moving
            return true
        }
    }

    /// It was put down: back to holding its place in the room.
    public mutating func settle() { if state == .moving { state = .still; awaySince = nil } }
    /// Seen again after it was lost.
    public mutating func again() { state = .moving; awaySince = nil; missingSince = nil }
}
