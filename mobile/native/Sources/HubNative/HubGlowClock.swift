/// The time the light at the bottom of the screen lives in. It runs faster
/// while HUB works. A change of speed never makes the light jump, and every
/// page reads the same time, so all of them show the same light.
public struct HubGlowClock: Equatable, Sendable {
    public private(set) var speed: Double = 1
    private var since: Double = 0
    private var before: Double = 0

    public init() {}

    public func phase(at time: Double) -> Double { before + (time - since) * speed }

    public mutating func run(at speed: Double, from time: Double) {
        before = phase(at: time)
        since = time
        self.speed = max(0, speed)
    }

    /// The speeds on the way from one to another, slow at both ends.
    public static func steps(from: Double, to: Double, count: Int) -> [Double] {
        guard count > 0 else { return [to] }
        return (1...count).map { step in
            let part = Double(step) / Double(count)
            return from + (to - from) * part * part * (3 - 2 * part)
        }
    }
}
