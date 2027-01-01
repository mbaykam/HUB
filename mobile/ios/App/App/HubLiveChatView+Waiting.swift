import SwiftUI
import HubNative

// Messages that wait on the phone, and coming back after a break.
extension HubLiveChatView {
    /// Says nothing about a lost connection for a few seconds.
    func stayQuiet() {
        quietCheck = true
        Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            quietCheck = false
        }
    }

    /// Back in the app. After a break the open line is often dead without
    /// saying so; a new one is opened behind the chat that is on screen.
    func returned() {
        let away = leftAt.map { Date().timeIntervalSince($0) } ?? 0
        leftAt = nil
        if connectionLost { stayQuiet(); reconnect() }
        else if away > 10 { attempt += 1 }
    }

    /// Keeps the message here when HUB cannot be reached, or when earlier ones
    /// still wait, so they arrive in the order they were written.
    func sendLater() -> Bool {
        let waiting = outbox.items(for: chat.sessionId).contains { $0.refused == nil }
        guard connectionLost || waiting, canWait else { return false }
        outbox.add(waitingItem(draft, delivery: .queue))
        draft = ""
        composerFocused = false
        readingLatest = true
        bottomRequest += 1
        error = nil
        if !connectionLost { Task { await api.flushOutbox(outbox) } }
        return true
    }

    /// One message with one identity. When no answer comes, it waits on the
    /// phone and is sent again with the same identity, so it arrives once.
    func sendOnce(_ text: String, delivery: HubChatPreferences.Delivery) async throws {
        let item = waitingItem(text, delivery: delivery)
        do { try await api.send(item) }
        catch let failure as HubSendFailure { throw failure }
        catch HubChatSendError.unknownDelivery(_) {
            outbox.add(item)
            echo = nil
            connectionLost = true
            stayQuiet()
            reconnect()
        }
    }

    func editWaiting(_ item: HubOutboxItem) {
        guard let item = outbox.remove(item.id) else { return }
        draft = draft.isEmpty ? item.text : item.text + "\n" + draft
        composerFocused = true
    }

    private func waitingItem(_ text: String, delivery: HubChatPreferences.Delivery) -> HubOutboxItem {
        HubOutboxItem(origin: api.originName, sessionID: chat.sessionId,
                      text: text.trimmingCharacters(in: .whitespacesAndNewlines), delivery: delivery.rawValue)
    }
}

/// What the user wrote while HUB could not be reached.
struct HubOutboxBubbles: View {
    let items: [HubOutboxItem]
    let remove: (HubOutboxItem) -> Void
    let edit: (HubOutboxItem) -> Void

    var body: some View {
        ForEach(items) { item in
            HStack {
                Spacer(minLength: 48)
                VStack(alignment: .trailing, spacing: 4) {
                    Text(verbatim: item.text)
                        .foregroundStyle(HubChatPalette.userText)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(HubChatPalette.userBubble.opacity(0.6), in: HubBubbleShape())
                    HStack(spacing: 4) {
                        Image(systemName: item.refused == nil ? "clock" : "exclamationmark.circle").imageScale(.small)
                        Text(item.refused ?? "Sent as soon as HUB is connected")
                        Menu {
                            Button("Edit") { edit(item) }
                            Button("Remove", role: .destructive) { remove(item) }
                        } label: { Image(systemName: "ellipsis").frame(width: 44, height: 32) }
                            .accessibilityLabel("Waiting message options")
                    }
                    .font(.caption2)
                    .foregroundStyle(item.refused == nil ? Color.secondary : HubTint.down)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("hub.chat.waiting")
        }
    }
}
