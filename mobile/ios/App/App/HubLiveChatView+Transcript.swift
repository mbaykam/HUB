import SwiftUI
import UIKit
import HubNative
import UniformTypeIdentifiers
import PhotosUI
import AVFoundation
import ImageIO

// The transcript: messages, actions and scroll tracking.
extension HubLiveChatView {
    var transcript: some View {
        GeometryReader { viewport in
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if let snapshot {
                            if history.hasMore {
                                // Top-of-viewport loading also works when a sparse
                                // opening window is shorter than the screen.
                                Group {
                                    if historyError {
                                        Button("Retry loading earlier messages") {
                                            readingLatest = false
                                            historyRequest += 1
                                        }
                                        .disabled(historyLoading || connectionLost)
                                    } else if historyLoading {
                                        HStack {
                                            ProgressView().accessibilityLabel("Loading earlier messages")
                                            Button("Cancel") { historyRequest = 0 }
                                                .frame(minHeight: 44)
                                        }
                                    } else {
                                        Button(historyAutoPaused ? "Continue loading earlier messages" : "Load earlier messages") {
                                            readingLatest = false
                                            historyRequest += 1
                                        }
                                        .disabled(connectionLost)
                                        .accessibilityIdentifier("hub.chat.history.earlier")
                                    }
                                }
                                .frame(maxWidth: .infinity)
                                .background {
                                    GeometryReader { geometry in
                                        Color.clear.preference(key: EarlierChatOffset.self,
                                            value: geometry.frame(in: .named("chatViewport")).maxY)
                                    }
                                }
                            }
                            let messages = olderMessages + snapshot.messages
                            let activity = Dictionary(grouping: olderActivity + snapshot.activity, by: \.turn)
                            let usage = olderUsage.merging(snapshot.usageByTurn) { $0.combining($1) }
                            let currentTurn = snapshot.running ? snapshot.latestMessageTurn : nil
                            let sentFiles = history.sentFiles + snapshot.sentFiles
                            let dayStarts = HubDayDivider.starts(messages)
                            ForEach(messages) { message in
                                VStack(alignment: .leading, spacing: 8) {
                                if let day = dayStarts[message.id] { HubDayDividerRow(date: day) }
                                if message.role == "user" {
                                    HStack {
                                        Spacer(minLength: 48)
                                        VStack(alignment: .trailing, spacing: 8) {
                                            if !message.text.isEmpty { Text(message.text).textSelection(.enabled) }
                                            chatPhotos(message)
                                        }
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 10)
                                        .background(HubChatPalette.userBubble, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                                        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(accent.opacity(0.18)))
                                        .contextMenu {
                                            if !message.text.isEmpty {
                                                Button { UIPasteboard.general.string = message.text } label: {
                                                    Label("Copy message", systemImage: "doc.on.doc")
                                                }
                                            }
                                        }
                                    }
                                } else if message.role == "command" || message.role == "command-error" {
                                    Label {
                                        Text(message.text).textSelection(.enabled)
                                    } icon: {
                                        Image(systemName: message.role == "command-error" ? "exclamationmark.circle" : "terminal")
                                    }
                                    .font(.footnote)
                                    .foregroundStyle(message.role == "command-error" ? Color.red : Color.secondary)
                                } else {
                                    // Screenshots stay where they were taken: before the turn's
                                    // first message, or after the message sent just before them.
                                    if let turn = message.turn,
                                       messages.first(where: { $0.turn == turn && $0.role == "assistant" })?.id == message.id {
                                        ForEach(screenshots.filter {
                                            $0.turn == turn && HubChatScreenshot.anchor(of: $0, in: messages) == nil
                                        }) { screenshot in
                                            screenshotImage(screenshot)
                                        }
                                    }
                                    if !message.text.isEmpty {
                                        HubMarkdownText(source: message.text)
                                            .equatable()
                                            .contextMenu {
                                                Button { UIPasteboard.general.string = message.text } label: {
                                                    Label("Copy message", systemImage: "doc.on.doc")
                                                }
                                                if modelSlots?.unrestrictedId != nil, modelSlots?.unlocked == false, !snapshot.running {
                                                    Button { retryUnrestricted(after: message) } label: {
                                                        Label("Retry unrestricted", systemImage: "lock.open")
                                                    }
                                                }
                                            }
                                    }
                                    chatPhotos(message)
                                    ForEach(screenshots.filter {
                                        $0.turn == message.turn && HubChatScreenshot.anchor(of: $0, in: messages) == message.id
                                    }) { screenshot in
                                        screenshotImage(screenshot)
                                    }
                                    if let turn = message.turn, messages.last(where: { $0.turn == turn && $0.role == "assistant" })?.id == message.id {
                                        if let web = HubWebSources.combined(activity[turn] ?? []) {
                                            HubWebSourcesView(web: web)
                                        }
                                        if turn != currentTurn, let entries = activity[turn], !entries.isEmpty {
                                            transcriptActivity(entries)
                                        }
                                        if turn != currentTurn {
                                            messageActions(message, usage: usage[turn])
                                        }
                                    }
                                }
                                ForEach(sentFiles.filter { HubChatSentFile.anchor(of: $0, in: messages) == message.id }) { receipt in
                                    sentFileCard(receipt)
                                }
                                }
                                .id(message.id)
                                .background {
                                    GeometryReader { geometry in
                                        Color.clear.preference(key: ChatReadingRows.self,
                                            value: [message.id: geometry.frame(in: .named("chatViewport"))])
                                    }
                                }
                            }
                            // A screenshot from a turn with no reply yet (still running) shows
                            // at the end. One from an earlier turn whose messages are not
                            // loaded waits for them, instead of appearing out of place here.
                            let oldestLoadedTurn = messages.filter { $0.role == "assistant" }.compactMap(\.turn).min()
                            ForEach(screenshots.filter { screenshot in
                                !messages.contains { $0.role == "assistant" && $0.turn == screenshot.turn } &&
                                    oldestLoadedTurn.map { screenshot.turn > $0 } ?? true
                            }) { screenshot in
                                screenshotImage(screenshot)
                            }
                            if screenshotListFailed && snapshot.latestScreenshotSequence != nil {
                                Button("Retry loading screenshots") { screenshotRetry += 1 }.font(.footnote)
                            }
                            if requestedVisual == nil, let latestVisual {
                                visualReopenCard(latestVisual)
                            }
                            // Emails waiting for the user: HUB never sends them itself.
                            ForEach(mailDrafts) { draft in
                                HubMailDraftCard(draft: draft) {
                                    Task {
                                        _ = try? await api.changeMail(["action": "dismiss", "id": draft.id])
                                        mailDrafts.removeAll { $0.id == draft.id }
                                    }
                                }
                            }
                            // Helpers at work right now, each one tap from its steps.
                            ForEach(helpers.filter { $0.state == .running }) { helper in
                                HubHelperTransparencyCard(api: api, helper: helper) {
                                    composerFocused = false
                                    openHelper = helper
                                    helpersOpen = true
                                }
                            }
                            // HUB asked to see the screen or camera: one tap starts the call.
                            if let request = shareRequest(in: snapshot, messages: messages) {
                                HubShareRequestCard(camera: request.camera, reason: request.reason) {
                                    composerFocused = false
                                    dictation.cancel()
                                    voiceInChat(request.camera ? .camera : .screen)
                                }
                                .disabled(connectionLost)
                            }
                            // A successful file receipt can arrive before the turn's first reply.
                            ForEach(sentFiles.filter { receipt in
                                HubChatSentFile.anchor(of: receipt, in: messages) == nil &&
                                    (oldestLoadedTurn.map { receipt.turn >= $0 } ?? true)
                            }) { receipt in
                                sentFileCard(receipt)
                            }
                            // HUB found the earlier chat the user meant: continue there.
                            if let earlier = earlierChat(in: snapshot, messages: messages) {
                                HubEarlierChatCard(title: earlier.title) {
                                    composerFocused = false
                                    openChat(HubConversationChoice(sessionId: earlier.id, title: earlier.title, updatedAt: 0))
                                }
                            }
                            if !snapshot.partial.isEmpty { Text(snapshot.partial) }
                            if let failure = snapshot.failure { Text(failure).font(.footnote).foregroundStyle(.red) }
                            if snapshot.running && !connectionLost {
                                let asked = messages.last(where: { $0.role == "user" }).flatMap { Int($0.id) }
                                // Only the running turn's steps: its newest
                                // activity, even before its message arrives,
                                // so an earlier request's steps never carry over.
                                let liveTurn = snapshot.activity.compactMap(\.turn).max()
                                let steps = HubLiveSteps.steps(snapshot.activity.filter { entry in
                                    if let liveTurn, entry.turn != liveTurn { return false }
                                    if let asked { return entry.sequence > asked }
                                    return liveTurn != nil || (currentTurn != nil && entry.turn == currentTurn)
                                })
                                let thinking = snapshot.partial.isEmpty ? (snapshot.thinking ?? "") : ""
                                if !steps.isEmpty || !thinking.isEmpty { HubLiveStepsView(steps: steps, thinking: thinking) }
                                if snapshot.partial.isEmpty && steps.isEmpty && thinking.isEmpty { HubThinkingIndicator() }
                            }
                            // Messages HUB has not taken in yet stay in the chat,
                            // marked as waiting, instead of disappearing.
                            ForEach(queuedMessages ?? []) { item in
                                pendingBubble(item.text.isEmpty ? "Attachment" : item.text,
                                              caption: item.placement == .steering ? "Steering the current turn" : "Waiting for HUB",
                                              item: item)
                            }
                            if let echo {
                                pendingBubble(echo.text.isEmpty ? (echo.attachments == 1 ? "1 attachment" : "\(echo.attachments) attachments") : echo.text,
                                              caption: sending ? "Sending…" : "Sent", item: nil)
                                if !snapshot.running && awaitingAfter != nil && !connectionLost { HubThinkingIndicator() }
                            }
                        } else if let cachedMessages {
                            cachedTranscript(cachedMessages)
                        } else if !connectionLost {
                            ProgressView("Loading chat…")
                        }
                        Color.clear.frame(height: 1).id("latest")
                            .background {
                                GeometryReader { geometry in
                                    Color.clear.preference(key: LatestChatOffset.self,
                                                           value: geometry.frame(in: .named("chatViewport")).maxY)
                                }
                            }
                    }
                    .font(.system(size: CGFloat(preferences.fontSize) * transcriptScale))
                    .foregroundStyle(HubChatPalette.text)
                    .padding(16)
                    .background {
                        ChatScrollProbe(access: scrollAccess)
                        GeometryReader { geometry in
                            Color.clear.preference(key: ChatContentHeight.self, value: geometry.size.height)
                        }
                    }
                }
                .coordinateSpace(name: "chatViewport")
                .onPreferenceChange(ChatReadingRows.self) { rows in
                    if let pending = pendingReadingPosition, let frame = rows[pending.id], let nativeScroll = scrollAccess.view {
                        pendingReadingPosition = nil
                        nativeScroll.setContentOffset(CGPoint(x: nativeScroll.contentOffset.x,
                            y: nativeScroll.contentOffset.y + frame.minY - pending.offset), animated: false)
                    } else if restoredPosition, !readingLatest,
                              let row = rows.filter({ $0.value.maxY > 0 && $0.value.minY < viewport.size.height })
                                .min(by: { $0.value.minY < $1.value.minY }) {
                        readingMessageID = row.key
                        readingOffset = row.value.minY
                    }
                }
                .onPreferenceChange(EarlierChatOffset.self) { offset in
                    let visible = offset.map { $0 >= -320 && $0 <= viewport.size.height } ?? false
                    let appeared = visible && !historyTopVisible
                    historyTopVisible = visible
                    if appeared { autoLoadEarlier() }
                }
                .onPreferenceChange(LatestChatOffset.self) { offset in
                    latestVisible = offset.map { $0 <= viewport.size.height + 24 && $0 >= 0 } ?? false
                    // In Main, pulling on past the newest message opens Home again below it.
                    if dragging, let home = thread?.home, let offset, latestVisible,
                       offset < min(viewport.size.height, contentHeight) - 120 {
                        dragging = false
                        home()
                        return
                    }
                    // When content gets shorter (the "Sending…" bubble, the steps or
                    // the thinking dots go away), the view can stay scrolled past
                    // its end and show an empty screen. Settle back on the last line.
                    if let offset, readingLatest, !dragging, contentHeight > viewport.size.height,
                       offset < viewport.size.height - 40 {
                        scroll.scrollTo("latest", anchor: .bottom)
                    }
                }
                .onPreferenceChange(ChatContentHeight.self) { height in
                    let changed = abs(height - contentHeight) > 1
                    contentHeight = height
                    // Rows are measured as they appear; keep the newest line in view.
                    if changed, readingLatest, !dragging { scroll.scrollTo("latest", anchor: .bottom) }
                }
                .simultaneousGesture(DragGesture(minimumDistance: 8).onChanged { value in
                    dragging = true
                    readingLatest = false
                    // Scrolling back through the chat puts the keyboard away.
                    if value.translation.height > 12, composerFocused { composerFocused = false }
                }.onEnded { _ in
                    dragging = false
                    if latestVisible { readingLatest = true } else { autoLoadEarlier() }
                })
                .onChange(of: snapshot?.messages.last?.id) { _ in
                    if readingLatest { scroll.scrollTo("latest", anchor: .bottom) }
                }
                .onChange(of: snapshot?.partial) { _ in
                    if readingLatest { scroll.scrollTo("latest", anchor: .bottom) }
                }
                .onChange(of: screenshots.map(\.id)) { _ in
                    if readingLatest { scroll.scrollTo("latest", anchor: .bottom) }
                }
                .onChange(of: echo) { sent in
                    // Sending always brings the newest line into view, settled
                    // twice so estimated row heights cannot leave it off.
                    if sent != nil { readingLatest = true; settleAtLatest(scroll) }
                    else if readingLatest { scroll.scrollTo("latest", anchor: .bottom) }
                }
                .onChange(of: snapshot?.running) { running in
                    if running == false { saveTranscript() }
                }
                .task(id: snapshot != nil || cachedMessages != nil) {
                    guard !restoredPosition, snapshot != nil || cachedMessages != nil else { return }
                    if !readingLatest, let readingMessageID {
                        pendingReadingPosition = (readingMessageID, readingOffset)
                        scroll.scrollTo(readingMessageID, anchor: .top)
                    } else { scroll.scrollTo("latest", anchor: .bottom) }
                    restoredPosition = true
                }
                .onChange(of: queuedMessages?.count) { _ in
                    if readingLatest { scroll.scrollTo("latest", anchor: .bottom) }
                }
                .onChange(of: bottomRequest) { _ in settleAtLatest(scroll) }
                .onChange(of: historyAnchor) { anchor in
                    if let anchor {
                        pendingReadingPosition = (anchor, readingOffset)
                        scroll.scrollTo(anchor, anchor: .top)
                        historyAnchor = nil
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if !readingLatest && !latestVisible {
                        Button {
                            readingLatest = true
                            bottomRequest += 1
                        } label: {
                            Image(systemName: "arrow.down").frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("Jump to latest")
                        .background(panel, in: Circle())
                        .padding(12)
                    }
                }
            }
        }
    }

    func messageActions(_ message: HubChatMessage, usage: HubChatTurnUsage?) -> some View {
        HStack(spacing: 6) {
            // A refusal from the normal model: one tap asks the unrestricted one.
            if let modelSlots, modelSlots.unrestrictedId != nil, !modelSlots.unlocked,
               message.id == snapshot?.messages.last(where: { $0.role == "assistant" })?.id,
               HubChatCharacterPicker.looksLikeRefusal(message.text) {
                Button { retryUnrestricted(after: message) } label: {
                    Label("Retry unrestricted", systemImage: "lock.open").frame(minHeight: 36)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.orange)
                .disabled(connectionLost || slotBusy || snapshot?.running == true)
                .accessibilityIdentifier("hub.chat.retryUnrestricted")
            }
            if let sequence = Int(message.id) {
                Button {
                    Task { await branch(sequence) }
                } label: {
                    Image(systemName: "arrow.triangle.branch").frame(width: 44, height: 36)
                }
                .buttonStyle(.plain)
                .disabled(connectionLost || branching)
                .accessibilityLabel("Branch conversation from this turn")
            }
            if let usage, usage.recordedResponses > 0 {
                Menu {
                    Text("Input · \(usage.input.formatted())")
                    Text("Output · \(usage.output.formatted())")
                    if usage.cacheRead > 0 { Text("Cache read · \(usage.cacheRead.formatted())") }
                    if usage.cacheWrite > 0 { Text("Cache write · \(usage.cacheWrite.formatted())") }
                    Text("Recorded responses · \(usage.recordedResponses)")
                } label: {
                    Label("Tokens", systemImage: "chart.bar").frame(minHeight: 36)
                }
                .accessibilityLabel("Recorded token usage for this turn")
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }

    final class ChatScrollAccess {
        weak var view: UIScrollView?
    }

    struct ChatScrollProbe: UIViewRepresentable {
        let access: ChatScrollAccess
        func makeUIView(context: Context) -> UIView { UIView(frame: .zero) }
        func updateUIView(_ view: UIView, context: Context) {
            DispatchQueue.main.async {
                var ancestor = view.superview
                while let candidate = ancestor {
                    if let scroll = candidate as? UIScrollView { access.view = scroll; return }
                    ancestor = candidate.superview
                }
            }
        }
    }

    struct ChatReadingRows: PreferenceKey {
        static var defaultValue: [String: CGRect] = [:]
        static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
            value.merge(nextValue(), uniquingKeysWith: { _, new in new })
        }
    }

    struct EarlierChatOffset: PreferenceKey {
        static let defaultValue: CGFloat? = nil
        static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) { value = nextValue() ?? value }
    }

    struct LatestChatOffset: PreferenceKey {
        static let defaultValue: CGFloat? = nil
        static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) { value = nextValue() ?? value }
    }

    struct ChatContentHeight: PreferenceKey {
        static let defaultValue: CGFloat = 0
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
    }

    func chatPhotos(_ message: HubChatMessage) -> some View {
        ForEach(message.photos) { photo in
            HubChatImageView(name: photo.name ?? "Photo") {
                try await api.chatPhoto(sessionID: chat.sessionId, photo: photo)
            }
        }
    }

    func screenshotImage(_ screenshot: HubChatScreenshot) -> some View {
        HubChatImageView(name: screenshot.name, canSave: true) {
            try await api.chatScreenshot(sessionID: chat.sessionId, id: screenshot.id)
        }
    }
}
