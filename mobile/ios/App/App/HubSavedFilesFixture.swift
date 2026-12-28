#if DEBUG && targetEnvironment(simulator)
import UIKit

/// Invented files, so the Files page can be reviewed in simulator pictures.
/// Changes are remembered while the app runs.
enum HubSavedFilesFixture {
    private struct Sample { let id: String; let name: String; let type: String; let kind: String; let days: Double; let chat: String?; let data: Data }
    nonisolated(unsafe) private static var removed: [String: Int] = [:]
    nonisolated(unsafe) private static var names: [String: String] = [:]
    nonisolated(unsafe) private static var removedApps: Set<String> = []
    private static let lock = NSLock()

    static func answer(_ request: URLRequest) -> (data: Data, type: String)? {
        guard let url = request.url else { return nil }
        let ask = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String { ask.first { $0.name == name }?.value ?? "" }
        lock.lock()
        defer { lock.unlock() }
        switch url.path {
        case "/api/hub/apps" where request.value(forHTTPHeaderField: "x-hub-apps") == "1": return json(apps(body(of: request)))
        case "/api/hub/files": return json(list())
        case "/api/hub/files/search":
            let found = samples.filter { $0.type == "text/plain" && String(decoding: $0.data, as: UTF8.self).localizedCaseInsensitiveContains(value("q")) }
            return json(["found": found.map { ["id": $0.id, "text": String(decoding: $0.data, as: UTF8.self)] }])
        case "/api/hub/files/picture":
            guard let sample = samples.first(where: { $0.id == value("id") }), sample.type == "image/jpeg" || sample.kind == "video" else { return nil }
            return (sample.kind == "video" ? scene(3, size: 320) : sample.data, "image/jpeg")
        case "/api/hub/files/file": return samples.first { $0.id == value("id") }.map { ($0.data, "application/octet-stream") }
        case "/api/hub/files/change": return json(change(body(of: request)))
        case "/api/hub/pc/picture": return value("path").hasSuffix("Garden.jpg") ? (scene(1, size: 320), "image/jpeg") : nil
        case "/api/hub/pc/search":
            let now = Int(Date().timeIntervalSince1970 * 1_000)
            let all: [(String, Bool, Int)] = [("Balcony", true, 0), ("Balcony plants.xlsx", false, 48_200), ("Shelf plan.pdf", false, 482_000)]
            return json(["complete": true, "entries": all.filter { $0.0.localizedCaseInsensitiveContains(value("q")) }.map {
                ["name": $0.0, "path": "C:/Sample/" + $0.0, "folder": $0.1, "bytes": $0.2, "modified": now - 86_400_000] as [String: Any]
            }])
        case "/api/hub/pc/change": return json(["name": (body(of: request)["name"] as? String) ?? "", "path": "C:/Sample", "count": 1])
        default: return nil
        }
    }

    private static func json(_ value: [String: Any]) -> (data: Data, type: String)? {
        (try? JSONSerialization.data(withJSONObject: value)).map { ($0, "application/json") }
    }

    private static let samples: [Sample] = {
        func text(_ words: String) -> Data { Data(words.utf8) }
        let all: [(String, String, String, Double, String?, Data)] = [
            ("Balcony at noon.jpg", "image/jpeg", "picture", 0.02, "Plants for a hot balcony", scene(0)),
            ("Plant list.txt", "text/plain", "document", 0.05, "Plants for a hot balcony", text("For the balcony: rosemary, thyme, two olive trees and a lemon tree. Water in the evening.")),
            ("Kitchen window.jpg", "image/jpeg", "picture", 1.05, "Quiet heat pumps", scene(1)),
            ("Heat pump comparison.pdf", "application/pdf", "document", 1.1, "Quiet heat pumps", text("%PDF-1.4 sample")),
            ("Call with the workshop.m4a", "audio/mp4", "sound", 3.2, nil, text("sample")),
            ("Shelf, second try.jpg", "image/jpeg", "picture", 4.1, "A shelf for the hallway", scene(2)),
            ("Walk by the sea.mov", "video/quicktime", "video", 40, nil, text("sample")),
            ("Rent contract 2026.pdf", "application/pdf", "document", 41, nil, text("%PDF-1.4 sample")),
            ("sunset_times.py", "text/x-python", "code", 0.3, "Sunset times", text("print('sunset')")),
            ("resize_photos.py", "text/x-python", "code", 5, nil, text("print('resize')")),
            ("Water tracker.html", "text/html", "app", 6, nil, text("<h1>Water</h1>"))
        ]
        return all.enumerated().map { at, item in
            Sample(id: String(format: "%064x", at + 1), name: item.0, type: item.1, kind: item.2, days: item.3, chat: item.4, data: item.5)
        }
    }()

    /// The Apps page. Deleting works as on the PC, with a way back.
    private static func apps(_ command: [String: Any]) -> [String: Any] {
        if let id = command["id"] as? String {
            if command["action"] as? String == "remove" { removedApps.insert(id) }
            if command["action"] as? String == "restore" { removedApps.remove(id) }
        }
        let all = [("01", "Water tracker", "W", "#3F7FB5"), ("02", "Shelf cut list", "S", "#A8714A"), ("03", "Exam countdown", "E", "#6B5BB0")]
        let shown = all.map { end, title, icon, color -> [String: Any] in
            ["id": "6b1f0c52-3c1d-4b57-8a53-0e9f6f1d2a" + end, "title": title, "description": "", "icon": icon, "color": color,
             "createdAt": 0, "updatedAt": 0, "bytes": 4_200, "shares": [String]()]
        }.filter { !removedApps.contains($0["id"] as? String ?? "") }
        return ["sharing": ["accountKey": false], "apps": shown]
    }

    private static func list() -> [String: Any] {
        let now = Date().timeIntervalSince1970
        let all = samples.map { sample -> [String: Any] in
            var file: [String: Any] = ["id": sample.id, "name": names[sample.id] ?? sample.name, "mediaType": sample.type, "bytes": sample.data.count,
                                       "kind": sample.kind, "added": Int((now - sample.days * 86_400) * 1_000)]
            if let chat = sample.chat { file["chat"] = ["id": "fixture-soup", "title": chat]; file["by"] = "user" }
            if let at = removed[sample.id] { file["removed"] = at }
            return file
        }
        return ["files": all.filter { $0["removed"] == nil }, "removed": all.filter { $0["removed"] != nil }, "keptDays": 30]
    }

    private static func change(_ command: [String: Any]) -> [String: Any] {
        let ids = command["ids"] as? [String] ?? []
        switch command["action"] as? String {
        case "remove": for id in ids { removed[id] = Int(Date().timeIntervalSince1970 * 1_000) }
        case "restore": for id in ids { removed[id] = nil }
        case "rename":
            guard let id = command["id"] as? String, let name = command["name"] as? String, let old = samples.first(where: { $0.id == id }) else { break }
            let ending = "." + (old.name as NSString).pathExtension
            names[id] = name.hasSuffix(ending) ? name : name + ending
            return ["id": id, "name": names[id] ?? name]
        default: break
        }
        return ["ids": ids]
    }

    private static func body(of request: URLRequest) -> [String: Any] {
        var data = request.httpBody ?? Data()
        if data.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4_096)
            while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { data.append(contentsOf: buffer.prefix(count)) }
        }
        return ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any]) ?? [:]
    }

    /// A simple landscape: a sky, a sun and hills, in other colours each time.
    private static func scene(_ number: Int, size: CGFloat = 900) -> Data {
        let skies: [(UIColor, UIColor)] = [(.systemTeal, .systemGreen), (.systemOrange, .brown), (.systemIndigo, .systemGray), (.systemPink, .systemBlue)]
        let (sky, land) = skies[number % skies.count], area = CGSize(width: size, height: size * 0.75), format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: area, format: format).jpegData(withCompressionQuality: 0.8) { context in
            sky.setFill(); context.fill(CGRect(origin: .zero, size: area))
            UIColor.white.withAlphaComponent(0.9).setFill()
            context.cgContext.fillEllipse(in: CGRect(x: size * (0.2 + 0.15 * CGFloat(number)), y: size * 0.12, width: size * 0.16, height: size * 0.16))
            land.setFill()
            context.cgContext.fillEllipse(in: CGRect(x: -size * 0.3, y: size * 0.45, width: size * 1.1, height: size * 0.8))
            land.withAlphaComponent(0.7).setFill()
            context.cgContext.fillEllipse(in: CGRect(x: size * 0.3, y: size * 0.5, width: size * 1.1, height: size * 0.8))
        }
    }
}
#endif
