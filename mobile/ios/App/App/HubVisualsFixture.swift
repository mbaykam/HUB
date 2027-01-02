#if DEBUG && targetEnvironment(simulator)
import Foundation

/// A chat with one visual of each kind, for the screen pictures.
enum HubVisualsFixture {
    static var chatAsked: Bool { ProcessInfo.processInfo.arguments.contains("--hub-native-visuals-fixture") }

    static func chat(now: Int) -> Data {
        var records: [[String: Any]] = [], seq = 0, turn = 0
        func add(_ type: String, _ data: [String: Any]) {
            seq += 1
            records.append(["event": ["type": type, "seq": seq, "time": now - (400 - seq) * 1_000, "data": data] as [String: Any]])
        }
        func answer(_ question: String, _ reply: String, _ visual: [String: Any]) {
            turn += 1
            add("user/message", ["source": ["kind": "user"], "content": [["type": "text", "text": question]]])
            var meta = visual
            meta["kind"] = "hub-visual"
            add("tool/result", ["turn": turn, "message": ["content": [["type": "tool-result", "toolCallId": "call-\(seq)", "isError": false] as [String: Any]]], "meta": meta])
            add("assistant/message", ["turn": turn, "message": ["content": [["type": "text", "text": reply]]]])
            add("turn/end", ["reason": ["kind": "completed"]])
        }
        func day(_ offset: Int, _ time: String = "") -> String {
            let format = DateFormatter()
            format.locale = Locale(identifier: "en_US_POSIX")
            format.dateFormat = "yyyy-MM-dd"
            return format.string(from: Date().addingTimeInterval(Double(offset) * 86_400)) + (time.isEmpty ? "" : "T" + time)
        }

        answer("How do the common bullet sizes compare?", "The rifle round is the longest, but its bullet is as thin as the one of a .22. The .45 is the widest.",
               ["type": "sizes", "title": "Cartridges side by side", "unit": "mm", "source": "https://cartridges.example/sizes", "items": [
                ["name": ".22 LR", "width": 7.1, "height": 25.4, "shape": "cartridge", "part": 15.6, "tip": 5.7],
                ["name": "9 mm", "width": 9.96, "height": 29.69, "shape": "cartridge", "part": 19.15, "tip": 9.01],
                ["name": ".45 ACP", "width": 12.19, "height": 32.39, "shape": "cartridge", "part": 22.81, "tip": 11.43],
                ["name": "5.56 NATO", "width": 9.6, "height": 57.4, "shape": "cartridge", "part": 44.7, "tip": 5.7],
               ] as [[String: Any]]])
        answer("Where can I walk from the tower to the palace?", "Down to the bridge and along the water. Stop at the spice market on the way.",
               ["type": "map", "title": "From the tower to the palace", "route": true, "mode": "walking", "items": [
                ["name": "Galata Tower", "lat": 41.02564, "lon": 28.97421, "address": "Bereketzade, Beyoğlu", "hours": "Open until 22:00", "rating": 4.6, "phone": "+90 212 000 00 00"],
                ["name": "Galata Bridge", "lat": 41.01990, "lon": 28.97320, "via": true],
                ["name": "Topkapı Palace", "lat": 41.01134, "lon": 28.98320, "address": "Cankurtaran, Fatih", "note": "Closed on Tuesdays.", "url": "https://palace.example/"],
               ] as [[String: Any]]])
        answer("What will the weather be like?", "Dry until the weekend, then rain. Take the long walk tomorrow.",
               ["type": "weather", "title": "Weather in Ankara", "source": "https://open-meteo.com/", "items": [
                ["name": "Ankara", "value": 9, "symbol": "cloud.sun.fill"],
                ["name": day(0), "start": day(0), "high": 15, "low": 3, "symbol": "sun.max.fill", "rain": 0],
                ["name": day(1), "start": day(1), "high": 17, "low": 6, "symbol": "cloud.sun.fill", "rain": 5],
                ["name": day(2), "start": day(2), "high": 13, "low": 8, "symbol": "cloud.rain.fill", "rain": 80],
                ["name": day(3), "start": day(3), "high": 11, "low": 5, "symbol": "cloud.bolt.rain.fill", "rain": 95],
               ] as [[String: Any]]])
        answer("Show me how prices went this year.", "Rent rose the most. Food slowed down after the summer.",
               ["type": "chart", "title": "Prices since January", "chart": "line", "unit": "%", "approximate": true, "items":
                zip(["Jan", "Mar", "May", "Jul", "Sep", "Nov"], [0, 9, 17, 27, 36, 44]).map { ["name": $0, "value": $1, "series": "Rent"] as [String: Any] }
                + zip(["Jan", "Mar", "May", "Jul", "Sep", "Nov"], [0, 8, 15, 21, 24, 26]).map { ["name": $0, "value": $1, "series": "Food"] as [String: Any] }])
        answer("And which month was the most expensive?", "December, because of the heating.",
               ["type": "chart", "title": "Spent per month", "chart": "bar", "unit": "€", "items": [
                ["name": "October", "value": 812], ["name": "November", "value": 934], ["name": "December", "value": 1_240.5]] as [[String: Any]]])
        answer("What is left before the exam?", "Two things, and the second one needs the library.",
               ["type": "steps", "title": "Before the exam", "items": [
                ["name": "Outline", "state": "done"], ["name": "Write chapter 2", "state": "now", "note": "About three evenings."], ["name": "Check the sources", "note": "The library closes at 18:00."]] as [[String: Any]]])
        answer("When is everything?", "The exam is the one date that cannot move.",
               ["type": "dates", "title": "The next dates", "items": [
                ["name": "Meet the supervisor", "start": day(2, "10:30"), "end": day(2, "11:00"), "place": "Room 204"], ["name": "Exam", "start": day(9), "note": "Bring the student card."]] as [[String: Any]]])
        return (try? JSONSerialization.data(withJSONObject: ["type": "snapshot", "records": records])) ?? Data()
    }
}
#endif
