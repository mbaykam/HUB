import SwiftUI
import UIKit

/// The rows of a chat, one under the other.
///
/// A lazy stack only guesses how tall the rows are that it has not drawn yet.
/// Near the end of a chat that guess moves the end, which draws other rows,
/// which changes the guess: with the keyboard coming up this went round without
/// end and froze the app. A chat opens with 40 messages at most, so those are
/// measured exactly. Only a long way back in the history the rows are guessed.
struct HubChatRows<Content: View>: View {
    /// This many earlier messages are still measured exactly.
    static var exactHistory: Int { 60 }

    let earlier: Int
    let content: Content

    init(earlier: Int, @ViewBuilder content: () -> Content) {
        self.earlier = earlier
        self.content = content()
    }

    var body: some View {
        if earlier > Self.exactHistory {
            LazyVStack(alignment: .leading, spacing: 12) { content }
        } else {
            VStack(alignment: .leading, spacing: 12) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Becomes true once the view is on the screen or within one screen of it, and
/// stays so. Pictures wait for it, so opening a chat fetches only what is near.
private struct HubNearScreen: ViewModifier {
    @Binding var near: Bool

    func body(content: Content) -> some View {
        content.background {
            if !near {
                GeometryReader { geometry in
                    let close = Self.close(geometry.frame(in: .global))
                    Color.clear
                        .onAppear { if close { near = true } }
                        .onChange(of: close) { if $0 { near = true } }
                }
            }
        }
    }

    private static func close(_ frame: CGRect) -> Bool {
        let height = UIScreen.main.bounds.height
        return frame.maxY > -height && frame.minY < height * 2
    }
}

extension View {
    func hubNearScreen(_ near: Binding<Bool>) -> some View { modifier(HubNearScreen(near: near)) }
}
