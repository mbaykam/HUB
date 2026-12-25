#if DEBUG && targetEnvironment(simulator)
import UIKit
import HubNative

/// Invented work and an invented PC screen, for screenshots without a PC:
/// `--hub-native-live-fixture research`, `pc` or `control`.
@MainActor
enum HubLiveScreenSample {
    private static var started = false

    static func startIfAsked() {
        let arguments = ProcessInfo.processInfo.arguments
        guard !started, let at = arguments.firstIndex(of: "--hub-native-live-fixture"), at + 1 < arguments.count else { return }
        started = true
        let kind = arguments[at + 1], image = kind == "research" ? nil : picture()
        Task {
            // Once Home is there; then as steadily as a real PC answers.
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            HubLiveScreenLink.shared.startSample(kind == "research" ? [research] : [
                HubLiveWork(id: "pc:sample", kind: .pc, text: "Clicking, typing"),
                HubLiveWork(id: "browser:sample", kind: .browser, sessionId: "sample", text: "Opening example.com")
            ], control: kind == "control")
            while let image {
                HubLiveScreenLink.shared.showSample(image)
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    private static var research: HubLiveWork {
        let json = """
        {"id":"sample","sessionId":"sample","kind":"deep","question":"Which small heat pumps are quiet enough for a bedroom?",
         "phase":"reading","text":"Reading, 6 pages so far","startedAt":\(Int(Date().timeIntervalSince1970 - 100) * 1_000),"seq":9,
         "counts":{"found":14,"read":6,"used":3,"skipped":1,"claimsChecked":0},
         "pages":[{"title":"Noise levels compared","site":"example.com","url":"https://example.com/noise","state":"used"},
          {"title":"A page that needs an account to read","site":"example.org","url":"https://example.org/a","state":"skipped","reason":"needs an account"},
          {"title":"Measured at night: nine small units","site":"example.net","url":"https://example.net/night","state":"reading"}]}
        """
        return HubLiveWork(id: "research:sample", kind: .research, sessionId: "sample", text: "Reading, 6 pages so far",
                           research: try? JSONDecoder().decode(HubResearchProgress.self, from: Data(json.utf8)))
    }

    // MARK: Steps on the PC, in a chat

    /// `--hub-native-pc-steps-fixture`: a running turn that works on the PC.
    nonisolated static let stepsAsked = ProcessInfo.processInfo.arguments.contains("--hub-native-pc-steps-fixture")
    nonisolated private static let screenshot = picture().map { UIImage(cgImage: $0).jpegData(compressionQuality: 0.8) ?? Data() } ?? Data()
    nonisolated private static var attachment: [String: Any] {
        ["attachmentId": "sha256:" + String(repeating: "e", count: 64), "mediaType": "image/jpeg", "bytes": screenshot.count]
    }
    nonisolated static var photo: [String: Any] { ["attachment": attachment, "data": screenshot.base64EncodedString()] }

    /// Two tools run at once here and the first of them fails; the last one still runs.
    nonisolated static func steps(now: Int) -> Data {
        func event(_ sequence: Int, _ type: String, _ data: [String: Any]) -> [String: Any] {
            ["event": ["type": type, "seq": sequence, "time": now, "data": data] as [String: Any]]
        }
        func call(_ sequence: Int, _ id: String, _ name: String, _ arguments: String) -> [String: Any] {
            event(sequence, "tool/call", ["turn": 1, "callId": id, "name": name, "arguments": arguments])
        }
        func done(_ sequence: Int, _ id: String, _ words: String) -> [String: Any] {
            let result: [String: Any] = ["type": "tool-result", "toolCallId": id, "isError": false, "content": [["type": "text", "text": #"{"controls":["c1 button \"File\" 246,140","c2 button \"Save\" 270,190"]}"#] as [String: Any],
                                                                                                                 ["type": "image", "attachment": attachment] as [String: Any]]]
            return event(sequence, "tool/result", ["turn": 1, "meta": ["kind": "hub-desktop", "name": words], "message": ["content": [result]]])
        }
        let failed: [String: Any] = ["type": "tool-result", "toolCallId": "c2", "isError": true]
        let records = [
            event(1, "user/message", ["source": ["kind": "user"], "content": [["type": "text", "text": "Save the shopping list on my PC, and see when the library opens."]]]),
            event(2, "turn/start", [:]),
            call(3, "c1", "hub_desktop_look", "{}"),
            done(4, "c1", "Looked at the PC screen"),
            call(5, "c2", "web_fetch", #"{"url":"https://example.com/library"}"#),
            call(6, "c3", "hub_desktop_act", #"{"action":"click","control":"c1"}"#),
            event(7, "tool/result", ["turn": 1, "error": ["name": "Error", "code": "The page did not open"], "message": ["content": [failed]]]),
            done(8, "c3", #"Click button "File""#),
            call(9, "c4", "hub_desktop_act", #"{"action":"click","control":"c2"}"#),
        ]
        return (try? JSONSerialization.data(withJSONObject: ["type": "snapshot", "records": records])) ?? Data()
    }

    nonisolated private static func picture() -> CGImage? {
        let size = CGSize(width: 1368, height: 768), format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            func box(_ rect: CGRect, _ color: UIColor) { color.setFill(); context.fill(rect) }
            func words(_ text: String, _ x: CGFloat, _ y: CGFloat, _ height: CGFloat = 20, _ color: UIColor = .black) {
                (text as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [.font: UIFont.systemFont(ofSize: height), .foregroundColor: color])
            }
            box(CGRect(origin: .zero, size: size), UIColor(red: 0.13, green: 0.32, blue: 0.5, alpha: 1))
            box(CGRect(x: 0, y: 728, width: 1368, height: 40), UIColor(white: 0.12, alpha: 1))
            box(CGRect(x: 220, y: 90, width: 900, height: 560), .white)
            box(CGRect(x: 220, y: 90, width: 900, height: 40), UIColor(white: 0.88, alpha: 1))
            words("Alışveriş listesi - Notepad", 236, 98)
            for (row, text) in ["Un, iki paket", "Kırmızı elma", "Pazar için kahve", "Şarjlı pil"].enumerated() { words(text, 244, 156 + CGFloat(row) * 34, 22) }
            words("14:05", 1296, 736, 18, .white)
        }.cgImage
    }
}
#endif
