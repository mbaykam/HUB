import Foundation

/// 3D builds: objects the assistant designs, the PC builds as real solids, and
/// the phone shows, changes and exports. All sizes are millimetres, Z up.
public struct HubBuildSummary: Decodable, Identifiable, Equatable, Sendable {
    public struct Status: Decodable, Equatable, Sendable {
        public enum State: String, Decodable, Sendable { case working, ready, waiting, empty }
        public let state: State
        /// What is being done now, or what the assistant said last.
        public let text: String

        public init(state: State, text: String) { self.state = state; self.text = text }
    }
    public let id: String
    public let title: String
    public let request: String
    public let sessionId: String?
    public let updatedAt: Double
    /// 0 until the first version is ready.
    public let current: Int
    public let size: [Double]
    public let parts: Int
    public let status: Status
}

public struct HubBuildReport: Decodable, Equatable, Sendable {
    public struct Part: Decodable, Equatable, Identifiable, Sendable {
        public let name: String
        public let color: String
        public let made: String
        public let material: String
        public let explode: [Double]
        public let size: [Double]
        public let low: [Double]
        public var id: String { name }
    }
    public struct Size: Decodable, Equatable, Identifiable, Sendable {
        public let name: String
        public let value: Double
        public let min: Double
        public let max: Double
        public let step: Double
        public let note: String
        public var id: String { name }

        /// The nearest value the slider may give.
        public func snapped(_ raw: Double) -> Double {
            guard step > 0 else { return Swift.min(max, Swift.max(min, raw)) }
            let near = min + ((raw - min) / step).rounded() * step
            return (Swift.min(max, Swift.max(min, near)) * 1_000).rounded() / 1_000
        }
    }
    public struct Measure: Decodable, Equatable, Sendable {
        public let label: String
        public let value: Double
        public let wanted: Double
        public let ok: Bool
    }
    public struct Buy: Decodable, Equatable, Sendable { public let name: String; public let count: Int; public let note: String }
    public struct Cut: Decodable, Equatable, Sendable { public let names: [String]; public let count: Int; public let size: [Double]; public let material: String }
    public let parts: [Part]
    public let size: [Double]
    public let sizes: [Size]
    public let measures: [Measure]
    public let problems: [String]
    public let warnings: [String]
    public let steps: [String]
    public let buy: [Buy]
    public let guesses: [String]
    public let cut: [Cut]
}

public struct HubBuild: Decodable, Equatable, Sendable {
    public struct Version: Decodable, Equatable, Identifiable, Sendable {
        public let n: Int
        public let title: String
        public let reason: String
        public let createdAt: Double
        public var id: Int { n }
        public var date: Date { Date(timeIntervalSince1970: createdAt / 1_000) }
    }
    public let id: String
    public let title: String
    public let request: String
    public let sessionId: String?
    public let current: Int
    public let status: HubBuildSummary.Status
    public let versions: [Version]
    public let report: HubBuildReport?

    /// The version undo goes back to, and the one redo goes forward to.
    public var undoVersion: Int? { versions.last { $0.n < current }?.n }
    public var redoVersion: Int? { versions.first { $0.n > current }?.n }
}

public struct HubBuildList: Decodable, Equatable, Sendable {
    /// False when the PC has no 3D tools yet.
    public let installed: Bool
    public let builds: [HubBuildSummary]
}

/// Sizes tried with the sliders: a model to look at, not saved yet.
public struct HubBuildTrial: Decodable, Equatable, Sendable {
    public let trial: String
    public let report: HubBuildReport
}

/// HUB's own words for why a build request did not work.
public struct HubBuildFailure: LocalizedError, Equatable {
    public let message: String
    init(answer: Data) {
        struct Answer: Decodable { let error: String }
        let text = (try? JSONDecoder().decode(Answer.self, from: answer))?.error ?? ""
        message = text.contains(" ") ? text : "HUB could not do this right now. Try again."
    }
    public var errorDescription: String? { message }
}

public enum HubBuildFormat: String, CaseIterable, Identifiable, Sendable {
    case print3MF = "3mf", stl, step
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .print3MF: return "3MF for printing, all parts"
        case .stl: return "STL for printing, one file a part"
        case .step: return "STEP for CAD programs"
        }
    }
}

public enum HubBuildText {
    public static func number(_ value: Double) -> String {
        let rounded = (value * 100).rounded() / 100
        return rounded == rounded.rounded() && abs(rounded) < 1e9 ? String(Int(rounded)) : String(rounded)
    }

    /// "64 × 44 × 34 mm", or nothing for a build without a size.
    public static func size(_ size: [Double]) -> String {
        size.count == 3 ? size.map(number).joined(separator: " × ") + " mm" : ""
    }

    /// The first message of a new build.
    public static func request(_ words: String, knownSize: String, photos: Int) -> String {
        var lines = [words.trimmingCharacters(in: .whitespacesAndNewlines)]
        let known = knownSize.trimmingCharacters(in: .whitespacesAndNewlines)
        if photos > 0 { lines.append(photos == 1 ? "Use the picture as the source for the shape." : "Use the \(photos) pictures as the source for the shape.") }
        if !known.isEmpty { lines.append("Known size: \(known)") }
        return lines.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// A change asked for on the build's page, about one part when it was tapped.
    public static func change(_ words: String, part: String?) -> String {
        let text = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let part else { return text }
        return "About the part \"\(part)\": \(text)"
    }
}

public enum HubBuildSpace {
    /// How far a part moves when taken apart, from build space (millimetres,
    /// Z up) to the viewer's (metres, Y up). `amount` is 0 to 1.
    public static func offset(_ explode: [Double], amount: Double) -> [Float] {
        guard explode.count == 3, explode.allSatisfy(\.isFinite) else { return [0, 0, 0] }
        let k = amount / 1_000
        return [Float(explode[0] * k), Float(explode[2] * k), Float(-explode[1] * k)]
    }

    /// A box in viewer space from a corner and a size in build space.
    public static func box(low: [Double], size: [Double]) -> (min: [Float], max: [Float])? {
        guard low.count == 3, size.count == 3 else { return nil }
        let far = zip(low, size).map { $0 + $1 }
        return ([Float(low[0] / 1_000), Float(low[2] / 1_000), Float(-far[1] / 1_000)],
                [Float(far[0] / 1_000), Float(far[2] / 1_000), Float(-low[1] / 1_000)])
    }

    /// How far away a camera has to stand to see all of something this big,
    /// from any side. `aspect` is the view's width over its height, and the
    /// angle is the vertical one, in degrees.
    public static func distance(size: [Float], angle: Double, aspect: Double, room: Double) -> Float {
        let radius = max(0.001, Double(size.reduce(0) { $0 + $1 * $1 }.squareRoot()) / 2)
        let half = angle / 2 * .pi / 180
        // The narrow side of the view decides.
        return Float(radius / sin(aspect > 0 && aspect < 1 ? atan(tan(half) * aspect) : half) * room)
    }

    /// The corner and size around the whole build.
    public static func bounds(_ parts: [HubBuildReport.Part]) -> (low: [Double], size: [Double])? {
        let whole = parts.filter { $0.low.count == 3 && $0.size.count == 3 }
        guard !whole.isEmpty else { return nil }
        let low = (0..<3).map { axis in whole.map { $0.low[axis] }.min()! }
        let high = (0..<3).map { axis in whole.map { $0.low[axis] + $0.size[axis] }.max()! }
        return (low, zip(high, low).map { $0 - $1 })
    }
}

extension HubConversationAPI {
    private struct BuildAnswer: Decodable { let build: HubBuild }
    private struct BuildCommand: Encodable {
        var action: String
        var id: String?
        var sessionId: String?
        var request: String?
        var title: String?
        var version: Int?
        var values: [String: Double]?
        var format: String?
    }
    private static let buildHeaders = ["x-hub-builds": "1"]

    private func build(_ command: BuildCommand, timeout: TimeInterval = 30) async throws -> Data {
        try await requestData("api/hub/builds", headers: Self.buildHeaders, body: try JSONEncoder().encode(command),
                              maxBytes: 4_194_304, operationTimeout: timeout)
    }
    private func changed(_ command: BuildCommand, timeout: TimeInterval = 30) async throws -> HubBuild {
        try JSONDecoder().decode(BuildAnswer.self, from: try await build(command, timeout: timeout)).build
    }

    public func builds() async throws -> HubBuildList {
        try JSONDecoder().decode(HubBuildList.self, from: try await requestData("api/hub/builds", headers: Self.buildHeaders, maxBytes: 4_194_304))
    }
    public func build(_ id: String) async throws -> HubBuild {
        let data = try await requestData("api/hub/builds", headers: Self.buildHeaders, query: [URLQueryItem(name: "id", value: id)], maxBytes: 4_194_304)
        return try JSONDecoder().decode(BuildAnswer.self, from: data).build
    }

    /// A new build with a conversation of its own, where the work starts at once.
    public func startBuild(_ words: String, knownSize: String, photos: [HubChatPhoto]) async throws -> HubBuild {
        let sessionID = try await createChat()
        let name = words.trimmingCharacters(in: .whitespacesAndNewlines)
        let made = try await changed(BuildCommand(action: "create", sessionId: sessionID, request: name.isEmpty ? "From a picture" : String(name.prefix(2_000))))
        do {
            try await sendChat(HubBuildText.request(words, knownSize: knownSize, photos: photos.count), sessionID: sessionID, photos: photos)
        } catch HubChatSendError.unknownDelivery {
            // It may well have arrived; the page shows what happens.
        } catch {
            _ = try? await deleteBuild(made.id)
            throw error
        }
        return made
    }

    /// Asks for a change in the build's own conversation, or a new one when it has none.
    public func askForChange(_ words: String, part: String?, in build: HubBuild) async throws {
        var session = build.sessionId
        if session == nil {
            let fresh = try await createChat()
            _ = try await changed(BuildCommand(action: "bind", id: build.id, sessionId: fresh))
            session = fresh
        }
        guard let session else { return }
        do { try await sendChat(HubBuildText.change(words, part: part), sessionID: session) } catch HubChatSendError.unknownDelivery {}
    }

    /// Loads the 3D tools on the PC so the next rebuild answers sooner.
    public func prepareBuilds() async { _ = try? await build(BuildCommand(action: "prepare")) }
    public func tryBuild(_ id: String, version: Int, values: [String: Double]) async throws -> HubBuildTrial {
        try JSONDecoder().decode(HubBuildTrial.self, from: try await build(BuildCommand(action: "try", id: id, version: version, values: values), timeout: 200))
    }
    public func keepBuild(_ id: String, version: Int, values: [String: Double]) async throws -> HubBuild {
        try await changed(BuildCommand(action: "keep", id: id, version: version, values: values), timeout: 300)
    }
    public func useBuild(_ id: String, version: Int) async throws -> HubBuild { try await changed(BuildCommand(action: "use", id: id, version: version)) }
    public func renameBuild(_ id: String, title: String) async throws -> HubBuild { try await changed(BuildCommand(action: "rename", id: id, title: title)) }
    public func deleteBuild(_ id: String) async throws { _ = try await build(BuildCommand(action: "delete", id: id)) }

    /// The files of a version in one format, ready for the share sheet.
    public func exportBuild(_ id: String, version: Int, format: HubBuildFormat) async throws -> [(name: String, data: Data)] {
        struct Answer: Decodable { let version: Int; let files: [String] }
        let answer = try JSONDecoder().decode(Answer.self, from: try await build(BuildCommand(action: "export", id: id, version: version, format: format.rawValue), timeout: 300))
        var files: [(name: String, data: Data)] = []
        for name in answer.files { files.append((name, try await buildFile(id, name: name, version: answer.version))) }
        return files
    }

    public func buildFile(_ id: String, name: String, version: Int, trial: String? = nil) async throws -> Data {
        var query = [URLQueryItem(name: "id", value: id), URLQueryItem(name: "name", value: name), URLQueryItem(name: "version", value: String(version))]
        if let trial { query.append(URLQueryItem(name: "trial", value: trial)) }
        return try await requestData("api/hub/builds/file", headers: Self.buildHeaders, query: query,
                                     mediaTypes: ["application/octet-stream", "image/png"], maxBytes: 120_000_000, operationTimeout: 90)
    }
}
