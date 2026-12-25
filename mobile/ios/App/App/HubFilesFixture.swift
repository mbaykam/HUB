#if DEBUG && targetEnvironment(simulator)
import Foundation
import UIKit
import HubNative

/// Three invented files in the chat's message box, for simulator pictures with
/// `--hub-native-files-fixture`: a picture that has arrived, a list that fails
/// once and then works, and a video that stays on its way.
enum HubFilesFixture {
    static let on = ProcessInfo.processInfo.arguments.contains("--hub-native-files-fixture")

    private static let lock = NSLock()
    private static var failed: Set<String> = []

    /// A new, empty outbox each time, so earlier runs leave nothing behind.
    static func outbox() -> HubAttachmentStore? {
        try? HubAttachmentStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("Fixture-files-" + UUID().uuidString, isDirectory: true))
    }

    static func fill(_ store: HubAttachmentStore, server: HubServer) async {
        for (name, data) in [("Birch shelf.jpg", picture()), ("Kesim listesi.pdf", list()), ("Workshop tour.mov", Data(count: 3_000_000))] {
            _ = try? await store.stage(data: data, name: name, server: server, sessionID: "fixture-work", callID: "text-composer")
        }
    }

    /// What HUB says to one part of a file, and how long that takes.
    static func answer(for request: URLRequest) -> (data: Data, after: TimeInterval)? {
        guard on, let path = request.url?.path, path.hasPrefix("/api/hub/uploads/"), request.value(forHTTPHeaderField: "x-hub-upload") == "1" else { return nil }
        if path == "/api/hub/uploads/state" { return (Data(#"{"reason":null}"#.utf8), 0) }
        guard path == "/api/hub/uploads/part", let total = Int(request.value(forHTTPHeaderField: "x-hub-upload-total") ?? ""),
              let id = request.value(forHTTPHeaderField: "x-hub-upload-id"), let name = request.value(forHTTPHeaderField: "x-hub-file-name") else { return nil }
        func say(_ received: Int, done: Bool) -> Data { Data("{\"received\":\(received),\"done\":\(done)}".utf8) }
        if name.hasSuffix(".mov") {
            let offset = Int(request.value(forHTTPHeaderField: "x-hub-upload-offset") ?? "") ?? 0
            let next = offset + total * (offset == 0 ? 45 : 15) / 100
            return (say(min(next, total), done: next >= total), offset == 0 ? 0.4 : 25)
        }
        lock.lock()
        defer { lock.unlock() }
        // "All of it, but not done" is an answer the app cannot use.
        if name.hasSuffix(".pdf"), failed.insert(id).inserted { return (say(total, done: false), 0.6) }
        return (say(total, done: true), 0.6)
    }

    private static func picture() -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 480, height: 480), format: format).jpegData(withCompressionQuality: 0.8) { context in
            func box(_ rect: CGRect, _ color: UIColor) { color.setFill(); context.fill(rect) }
            box(CGRect(x: 0, y: 0, width: 480, height: 480), UIColor(red: 0.42, green: 0.47, blue: 0.5, alpha: 1))
            for row in 0..<3 { box(CGRect(x: 70, y: 110 + row * 120, width: 340, height: 18), UIColor(red: 0.82, green: 0.68, blue: 0.48, alpha: 1)) }
            for (x, y, height) in [(100, 50, 60), (128, 40, 70), (156, 58, 52), (300, 160, 70), (330, 170, 60), (120, 290, 60)] {
                box(CGRect(x: x, y: y, width: 22, height: height), UIColor(red: 0.3, green: 0.36, blue: 0.5, alpha: 1))
            }
        }
    }

    private static func list() -> Data {
        UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 420, height: 594)).pdfData { context in
            context.beginPage()
            for (row, text) in ["Kesim listesi", "2 × yan parça, 800 × 250 mm", "3 × raf, 564 × 250 mm", "1 × arkalık, 800 × 600 mm"].enumerated() {
                (text as NSString).draw(at: CGPoint(x: 40, y: 50 + CGFloat(row) * 40), withAttributes: [.font: UIFont.systemFont(ofSize: row == 0 ? 28 : 20)])
            }
        }
    }
}
#endif
