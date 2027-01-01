import SwiftUI
import UIKit
import HubNative

// How a chat is drawn: its colours, the user's bubbles and the round button.

enum HubChatPalette {
    /// Your own messages: the colour of the app, or plain dark grey.
    static var userBubble: Color { isTinted ? HubWorkspacePalette.accent : replyBubble }
    /// What is written in them.
    static var userText: Color { isTinted ? HubWorkspacePalette.onAccent : .white }
    static var userLink: Color { isTinted ? HubWorkspacePalette.onAccent : HubWorkspacePalette.accent }
    /// The assistant's messages.
    static var replyBubble: Color { Color(uiColor: HubThemeSettings.rgb(0x1D1D1F)) }
    private static var isTinted: Bool { HubThemeSettings.current.bubble == .accent }
    static let text = Color.white
}

/// The user's bubble: round, with one small corner towards the bar.
struct HubBubbleShape: Shape {
    var radius: CGFloat = 21
    var corner: CGFloat = 6

    func path(in rect: CGRect) -> Path {
        let r = min(radius, rect.width / 2, rect.height / 2), c = min(corner, r)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.maxY), radius: r)
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.maxY), radius: c)
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.minY), radius: r)
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.minY), radius: r)
        path.closeSubpath()
        return path
    }
}

/// A reply: its words in bubbles on the left, and what needs room across the
/// whole chat.
struct HubReplyView: View, Equatable {
    let source: String

    var body: some View {
        let parts = HubReplyBubbles.split(source)
        VStack(alignment: .leading, spacing: 6) {
            ForEach(parts.indices, id: \.self) { index in
                switch parts[index] {
                case .bubble(let text): HubReplyBubble(source: text)
                case .wide(let text): HubMarkdownText(source: text).equatable().padding(.vertical, 4)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct HubReplyBubble: View {
    let source: String

    var body: some View {
        HStack(spacing: 0) {
            HubMarkdownText(source: source, hugs: true).equatable()
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(HubChatPalette.replyBubble, in: HubBubbleShape().scale(x: -1, y: 1))
            Spacer(minLength: 24)
        }
    }
}

/// The one coloured button of a bar: call, send or stop.
struct HubRoundFace: View {
    let systemName: String

    var body: some View {
        Image(systemName: systemName).font(.system(size: 17, weight: .bold))
            .foregroundColor(HubWorkspacePalette.onAccent)
            .frame(width: 38, height: 38)
            .background(Circle().fill(HubWorkspacePalette.accent))
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
    }
}

extension View {
    /// Fades out the top of what scrolls, so its words never show behind the
    /// title of the page.
    func hubFadesAtTop(_ height: CGFloat = 10) -> some View {
        mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: height)
                Rectangle().ignoresSafeArea(edges: [.bottom, .horizontal])
            }
        }
    }

    /// Fades out the bottom of what scrolls, so nothing is cut off hard above
    /// a bar. With `under`, nothing shows below it either.
    func hubFadesAtBottom(_ height: CGFloat = 26, under: Bool = false) -> some View {
        mask {
            VStack(spacing: 0) {
                Rectangle().ignoresSafeArea(edges: under ? [.top, .horizontal] : [])
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: height)
            }
        }
    }
}
