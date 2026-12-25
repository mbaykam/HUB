import SwiftUI
import UIKit
import HubNative

/// How far a chat has been pulled to the right. It is its own small model, so
/// only the two layers move with the finger and nothing else is drawn again.
@MainActor
final class HubChatSwipe: ObservableObject {
    @Published var offset: CGFloat = 0
    var leaving = false
    /// Where a row in the chat scrolls sideways, on the screen. A finger that
    /// starts there moves the row, also close to the edge.
    static var keepOut: CGRect?
}

/// The chat on top: it follows the finger.
@MainActor
struct HubChatSwipeLayer: ViewModifier {
    @ObservedObject var swipe: HubChatSwipe

    func body(content: Content) -> some View {
        content
            .offset(x: swipe.offset)
            .shadow(color: .black.opacity(swipe.offset > 0 ? 0.25 : 0), radius: 16)
    }
}

/// The tab under a chat: it shows through while the chat slides away.
@MainActor
struct HubUnderChatLayer: ViewModifier {
    @ObservedObject var swipe: HubChatSwipe
    let covered: Bool

    func body(content: Content) -> some View {
        content.opacity(covered ? min(1, swipe.offset / 320) : 1)
    }
}

/// A swipe from the left edge of a chat goes back to the tab under it.
@MainActor
struct HubChatSwipeGesture: ViewModifier {
    let swipe: HubChatSwipe
    let width: CGFloat
    /// A chat is open and no page covers it.
    let enabled: () -> Bool
    let leave: () -> Void
    @GestureState private var dragging = false

    func body(content: Content) -> some View {
        content
            .simultaneousGesture(DragGesture(minimumDistance: 10, coordinateSpace: .global)
                .updating($dragging) { _, state, _ in state = true }
                .onChanged { value in
                    let dx = value.translation.width
                    if swipe.leaving { swipe.offset = max(0, dx); return }
                    guard HubChatSwipe.keepOut?.contains(value.startLocation) != true else { return }
                    guard HubEdgeSwipe.begins(at: value.startLocation.x, dx: dx, dy: value.translation.height), enabled() else { return }
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    swipe.leaving = true
                    swipe.offset = dx
                }
                .onEnded { value in
                    guard swipe.leaving else { return }
                    swipe.leaving = false
                    let dx = value.translation.width, predicted = value.predictedEndTranslation.width
                    if HubEdgeSwipe.leaves(dx: dx, predicted: predicted, width: width) || HubEdgeSwipe.wasBack(from: value.startLocation, dx: dx, predicted: predicted) {
                        withAnimation(.easeOut(duration: 0.2)) { swipe.offset = width }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                            leave()
                            swipe.offset = 0
                        }
                    } else { settle() }
                })
            // The system can take a drag away without ending it, for a call or
            // the app switcher. The chat must not stay half open.
            .onChange(of: dragging) { active in
                guard !active, swipe.leaving else { return }
                swipe.leaving = false
                settle()
            }
    }

    private func settle() {
        withAnimation(HubHomeView.channelSpring) { swipe.offset = 0 }
    }
}