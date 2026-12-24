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
         "phase":"reading","text":"Reading, 6 pages so far","startedAt":0,"seq":9,
         "counts":{"found":14,"read":6,"used":3,"skipped":1,"claimsChecked":0},
         "pages":[{"title":"Noise levels compared","site":"example.com","url":"https://example.com/noise","state":"used"},
          {"title":"A page that needs an account to read","site":"example.org","url":"https://example.org/a","state":"skipped","reason":"needs an account"},
          {"title":"Measured at night: nine small units","site":"example.net","url":"https://example.net/night","state":"reading"}]}
        """
        return HubLiveWork(id: "research:sample", kind: .research, sessionId: "sample", text: "Reading, 6 pages so far",
                           research: try? JSONDecoder().decode(HubResearchProgress.self, from: Data(json.utf8)))
    }

    private static func picture() -> CGImage? {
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
            words("Shopping list - Notepad", 236, 98)
            for (row, text) in ["Flour, two bags", "Apples", "Coffee for Sunday", "Batteries"].enumerated() { words(text, 244, 156 + CGFloat(row) * 34, 22) }
            words("14:05", 1296, 736, 18, .white)
        }.cgImage
    }
}
#endif
