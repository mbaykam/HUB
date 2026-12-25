#if DEBUG && targetEnvironment(simulator)
import Foundation
import UIKit

/// Invented 3D builds for simulator pictures: a box with a lid whose length
/// follows its slider, one build in work and one with a question.
enum HubBuildsFixture {
    typealias Answer = (data: Data, type: String)

    private static let lock = NSLock()
    /// The inside length of each version, and the one that was tried last.
    private static var lengths: [Double] = [70, 80]
    private static var current = 2
    private static var tried = 80.0

    static func answer(for request: URLRequest, body: [String: Any]?) -> Answer? {
        guard let url = request.url, url.path.hasPrefix("/api/hub/builds"), request.value(forHTTPHeaderField: "x-hub-builds") == "1" else { return nil }
        lock.lock()
        defer { lock.unlock() }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func asked(_ name: String) -> String? { query.first { $0.name == name }?.value }
        if url.path == "/api/hub/builds/file" {
            let length = asked("trial") != nil ? tried : lengths[min(lengths.count, max(1, Int(asked("version") ?? "") ?? current)) - 1]
            if asked("name") == "thumb.png" { return (thumbnail(length), "image/png") }
            return (asked("name") == "model.glb" ? model(length) : Data("Sample file".utf8), "application/octet-stream")
        }
        if let id = asked("id") { return json(["build": build(id)]) }
        guard request.httpMethod == "POST" else { return json(["installed": true, "builds": ["box", "holder", "tray"].map(summary)]) }
        let id = body?["id"] as? String ?? "box"
        let length = (body?["values"] as? [String: Any])?["Inside length"] as? Double ?? lengths[current - 1]
        switch body?["action"] as? String {
        case "try":
            tried = length
            return json(["trial": "trial-\(length)", "report": report(length)])
        case "keep":
            lengths.append(length)
            current = lengths.count
        case "use": current = min(lengths.count, max(1, body?["version"] as? Int ?? current))
        case "export": return json(["version": current, "files": [body?["format"] as? String == "stl" ? "Box.stl" : "print.3mf"]])
        default: break
        }
        return json(["build": build(id)])
    }

    private static func json(_ value: [String: Any]) -> Answer? {
        (try? JSONSerialization.data(withJSONObject: value)).map { ($0, "application/json") }
    }

    // MARK: What HUB says

    private static func status(_ id: String) -> [String: Any] {
        switch id {
        case "holder": return ["state": "working", "text": "Cutting the slot for the cable"]
        case "tray": return ["state": "waiting", "text": "How wide is the drawer inside? Measure at the back, it is often narrower there."]
        default: return ["state": "ready", "text": "The lid presses in and holds by itself. I left 0.2 mm of room on each side."]
        }
    }

    private static func title(_ id: String) -> String {
        id == "holder" ? "Headphone holder for the edge of the desk, with a place for the cable" : id == "tray" ? "Çekmece için kaşık bölmesi" : "Radio box"
    }

    private static func summary(_ id: String) -> [String: Any] {
        let ready = id == "box", length = lengths[current - 1]
        return ["id": id, "title": title(id), "request": "Sample", "sessionId": "fixture-work", "updatedAt": 1_794_500_000_000.0,
                "current": ready ? current : 0, "size": ready ? [length + 4, 54, 34] : [Double](), "parts": ready ? 2 : 0, "status": status(id)]
    }

    private static func build(_ id: String) -> [String: Any] {
        var value = summary(id)
        guard id == "box" else {
            value["versions"] = [Any]()
            return value
        }
        value["versions"] = lengths.enumerated().map { index, length -> [String: Any] in
            ["n": index + 1, "title": index == 0 ? "First version" : "Inside length \(Int(length)) mm", "reason": index == 1 ? "The board did not fit." : "",
             "createdAt": 1_794_400_000_000.0 + Double(index) * 3_600_000]
        }
        value["report"] = report(lengths[current - 1])
        return value
    }

    private static func report(_ length: Double) -> [String: Any] {
        func part(_ name: String, _ color: String, _ explode: [Double], _ size: [Double], _ low: [Double]) -> [String: Any] {
            ["name": name, "color": color, "made": "print", "material": "", "explode": explode, "size": size, "low": low]
        }
        func size(_ name: String, _ value: Double, _ low: Double, _ high: Double, _ note: String) -> [String: Any] {
            ["name": name, "value": value, "min": low, "max": high, "step": 1, "note": note]
        }
        func measure(_ label: String, _ value: Double) -> [String: Any] { ["label": label, "value": value, "wanted": value, "ok": true] }
        let outside = length + 4
        return [
            "parts": [part("Box", "#8FB3FF", [0, 0, 0], [outside, 54, 32], [-outside / 2, -27, 0]),
                      part("Lid", "#FFC48F", [0, 0, 40], [outside, 54, 2], [-outside / 2, -27, 32])],
            "size": [outside, 54, 34],
            "sizes": [size("Inside length", length, 30, 200, "What the board needs"), size("Inside width", 50, 20, 150, "")],
            "measures": [measure("Inside length", length), measure("Side wall", 2)],
            "problems": [String](), "warnings": [String](),
            "steps": ["Print the box with its open side up.", "Print the lid upside down.", "Press the lid into the box."],
            "buy": [["name": "M3 × 8 screw", "count": 4, "note": "For the board"] as [String: Any]],
            "guesses": ["The board is 1.6 mm thick."], "cut": [Any](),
        ]
    }

    // MARK: The shape

    /// A cuboid in build space: millimetres, Z up.
    private struct Block {
        let low: [Double], size: [Double]

        /// Its corner as the viewer has it: metres, Y up. Each flag picks the far side.
        func corner(_ x: Bool, _ y: Bool, _ z: Bool) -> [Float] {
            [Float((low[0] + (x ? size[0] : 0)) / 1_000), Float((low[2] + (y ? size[2] : 0)) / 1_000), Float(-(low[1] + (z ? 0 : size[1])) / 1_000)]
        }

        var triangles: [Float] {
            let sides: [[(Bool, Bool, Bool)]] = [
                [(false, false, true), (true, false, true), (true, true, true), (false, true, true)],
                [(true, false, false), (false, false, false), (false, true, false), (true, true, false)],
                [(true, false, true), (true, false, false), (true, true, false), (true, true, true)],
                [(false, false, false), (false, false, true), (false, true, true), (false, true, false)],
                [(false, true, true), (true, true, true), (true, true, false), (false, true, false)],
                [(false, false, false), (true, false, false), (true, false, true), (false, false, true)],
            ]
            return sides.flatMap { side in [0, 1, 2, 0, 2, 3].flatMap { corner(side[$0].0, side[$0].1, side[$0].2) } }
        }

        var edges: [Float] {
            var points: [Float] = []
            for a in [false, true] {
                for b in [false, true] {
                    points += corner(false, a, b) + corner(true, a, b)
                    points += corner(a, false, b) + corner(a, true, b)
                    points += corner(a, b, false) + corner(a, b, true)
                }
            }
            return points
        }
    }

    private static func model(_ length: Double) -> Data {
        let outside = length + 4, x = -outside / 2
        let box = [Block(low: [x, -27, 0], size: [outside, 54, 2]), Block(low: [x, -27, 2], size: [outside, 2, 30]), Block(low: [x, 25, 2], size: [outside, 2, 30]),
                   Block(low: [x, -25, 2], size: [2, 50, 30]), Block(low: [x + outside - 2, -25, 2], size: [2, 50, 30])]
        let lid = Block(low: [x, -27, 32], size: [outside, 54, 2])
        return glb([("Box", [0.27, 0.45, 1, 1], box.flatMap(\.triangles),
                     Block(low: [x, -27, 0], size: [outside, 54, 32]).edges + Block(low: [x + 2, -25, 2], size: [length, 50, 30]).edges),
                    ("Lid", [1, 0.55, 0.27, 1], lid.triangles, lid.edges)])
    }

    /// The smallest file the app's reader takes: positions only, no indices.
    private static func glb(_ parts: [(name: String, color: [Double], triangles: [Float], edges: [Float])]) -> Data {
        var bin = Data()
        var views: [[String: Any]] = [], accessors: [[String: Any]] = []
        func add(_ values: [Float]) -> Int {
            views.append(["buffer": 0, "byteOffset": bin.count, "byteLength": values.count * 4])
            accessors.append(["bufferView": views.count - 1, "componentType": 5126, "count": values.count / 3, "type": "VEC3"])
            values.withUnsafeBufferPointer { bin.append(Data(buffer: $0)) }
            return accessors.count - 1
        }
        let meshes = parts.enumerated().map { index, part -> [String: Any] in
            let faces: [String: Any] = ["attributes": ["POSITION": add(part.triangles)], "material": index]
            let edges: [String: Any] = ["attributes": ["POSITION": add(part.edges)], "mode": 1]
            return ["primitives": [faces, edges]]
        }
        let nodes = parts.enumerated().map { index, part -> [String: Any] in ["name": part.name, "mesh": index] }
        let materials = parts.map { part -> [String: Any] in ["pbrMetallicRoughness": ["baseColorFactor": part.color]] }
        let scene: [String: Any] = [
            "asset": ["version": "2.0"], "scene": 0, "scenes": [["nodes": Array(parts.indices)]],
            "nodes": nodes, "meshes": meshes, "materials": materials,
            "bufferViews": views, "accessors": accessors, "buffers": [["byteLength": bin.count]],
        ]
        var text = (try? JSONSerialization.data(withJSONObject: scene)) ?? Data()
        while text.count % 4 != 0 { text.append(0x20) }
        var file = Data()
        func word(_ value: Int) { withUnsafeBytes(of: UInt32(value).littleEndian) { file.append(contentsOf: $0) } }
        word(0x4654_6C67); word(2); word(12 + 8 + text.count + 8 + bin.count)
        word(text.count); word(0x4E4F_534A); file.append(text)
        word(bin.count); word(0x004E_4942); file.append(bin)
        return file
    }

    /// Like HUB's own small picture: the build on near white, from the front right.
    private static func thumbnail(_ length: Double) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 256, height: 256), format: format).pngData { context in
            UIColor(white: 0.99, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 256, height: 256))
            let wide: Double = (length + 4) * 1.5, deep: Double = 81
            func at(_ x: Double, _ y: Double, _ z: Double) -> CGPoint {
                let across: Double = x * wide + y * deep - (wide + deep) / 2
                let down: Double = x * wide - y * deep - (wide - deep) / 2
                return CGPoint(x: 128 + across * 0.87, y: 154 + down * 0.5 - z * 1.6)
            }
            func side(_ points: [CGPoint], _ color: UIColor) {
                let path = UIBezierPath()
                path.move(to: points[0])
                for point in points.dropFirst() { path.addLine(to: point) }
                path.close()
                color.setFill(); path.fill()
                UIColor.black.setStroke(); path.stroke()
            }
            side([at(0, 0, 0), at(1, 0, 0), at(1, 0, 34), at(0, 0, 34)], UIColor(red: 0.37, green: 0.47, blue: 0.68, alpha: 1))
            side([at(1, 0, 0), at(1, 1, 0), at(1, 1, 34), at(1, 0, 34)], UIColor(red: 0.29, green: 0.37, blue: 0.54, alpha: 1))
            side([at(0, 0, 34), at(1, 0, 34), at(1, 1, 34), at(0, 1, 34)], UIColor(red: 0.95, green: 0.74, blue: 0.55, alpha: 1))
        }
    }
}
#endif
