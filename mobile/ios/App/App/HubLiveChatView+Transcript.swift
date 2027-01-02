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
        let writing = HubStreamingMarkdown(snapshot?.partial ?? "")
        return GeometryReader { viewport in
            ScrollViewReader { scroll in
                ScrollView {
                    HubChatRows(earlier: olderMessages.count) {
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
                            let layout = HubChatLayout(messages: messages, screenshots: screenshots, files: history.sentFiles + snapshot.sentFiles)
                            let dayStarts = HubDayDivider.starts(messages)
                            let origins = HubThreadOrigins.byTurn(messages)
                            if let thread, thread.isLead, messages.isEmpty, echo == nil, !snapshot.running {
                                HubLeadWelcome(projectID: thread.channelID, name: thread.name)
                            }
                            if let thread, !thread.isMain, !thread.isLead, !messages.isEmpty, !history.hasMore {
                                HubTaskHeader(api: api, projectID: thread.channelID, sessionID: chat.sessionId,
                                              title: renamedTitle ?? snapshot.title ?? chat.title, running: snapshot.running)
                            }
                            ForEach(messages) { message in
                                VStack(alignment: .leading, spacing: 8) {
                                if let day = dayStarts[message.id] { HubDayDividerRow(date: day) }
                                if message.role == "user" {
                                    HStack {
                                        Spacer(minLength: 48)
                                        VStack(alignment: .trailing, spacing: 8) {
                                            if !message.text.isEmpty { HubLinkedText(HubTaskBrief.shown(message.text), links: HubChatPalette.userLink).textSelection(.enabled) }
                                            chatPhotos(message)
                                        }
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 10)
                                        .foregroundStyle(HubChatPalette.userText)
                                        .background(HubChatPalette.userBubble, in: HubBubbleShape())
                                        .contextMenu {
                                            if !message.text.isEmpty {
                                                Button { UIPasteboard.general.string = message.text } label: {
                                                    Label("Copy message", systemImage: "doc.on.doc")
                                                }
                                            }
                                        }
                                    }
                                } else if message.role == HubThreadOrigins.role {
                                    HubThreadOriginLine(sessionID: message.text, open: openChat)
                                } else if message.role == "command" || message.role == "command-error" {
                                    Label {
                                        HubLinkedText(message.text).textSelection(.enabled)
                                    } icon: {
                                        Image(systemName: message.role == "command-error" ? "exclamationmark.circle" : "terminal")
                                    }
                                    .font(.footnote)
                                    .foregroundStyle(message.role == "command-error" ? HubTint.down : Color.secondary)
                                } else {
                                    // Screenshots stay where they were taken: before the turn's
                                    // first message, or after the message sent just before them.
                                    if let turn = message.turn, layout.first[turn] == message.id {
                                        modelMark(activity[turn])
                                        skillMarks(activity[turn], running: turn == currentTurn)
                                        ForEach(layout.screenshotsBefore[turn] ?? []) { screenshotImage($0) }
                                    }
                                    let ended = message.turn.map { layout.last[$0] == message.id && $0 != currentTurn } ?? false
                                    if !message.text.isEmpty {
                                        HubReplyView(source: message.text)
                                            .equatable()
                                            .contextMenu {
                                                Button { UIPasteboard.general.string = message.text } label: {
                                                    Label("Copy message", systemImage: "doc.on.doc")
                                                }
                                                if ended { replyOptions(message, usage: message.turn.flatMap { usage[$0] }) }
                                                if let retry = modelSlots?.retry, !snapshot.running {
                                                    Button { retryUnrestricted(after: message) } label: {
                                                        Label("Ask again in \(retry.title)", systemImage: retry.icon)
                                                    }
                                                }
                                            }
                                    }
                                    chatPhotos(message)
                                    ForEach(layout.screenshotsAfter[message.id] ?? []) { screenshotImage($0) }
                                    if let turn = message.turn, layout.last[turn] == message.id {
                                        if let cards = HubResultCard.latest(activity[turn] ?? []) { HubResultCardsView(cards: cards) }
                                        // After the words, so that a reply never waits for them.
                                        if turn != currentTurn {
                                            let visuals = HubVisual.shown(activity[turn] ?? [])
                                            if !visuals.isEmpty { HubVisualsView(visuals: visuals) }
                                        }
                                        if let from = origins[turn], let thread, !thread.isMain {
                                            HubMadeByThread(api: api, projectID: thread.channelID, sessionID: from)
                                        }
                                        ForEach((activity[turn] ?? []).compactMap(\.started)) { HubStartedThreadCard(started: $0, open: openChat) }
                                        if let web = HubWebSources.combined(activity[turn] ?? []) {
                                            HubWebSourcesView(web: web)
                                        }
                                        if turn != currentTurn, let entries = activity[turn], !entries.isEmpty {
                                            transcriptActivity(entries)
                                        }
                                        if turn != currentTurn {
                                            refusalAction(message)
                                        }
                                    }
                                }
                                ForEach(layout.filesAfter[message.id] ?? []) { sentFileCard($0) }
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
                            if let thread, thread.isLead { HubStartedByUser(projectID: thread.channelID, open: openChat) }
                            ForEach(layout.waitingScreenshots) { screenshotImage($0) }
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
                            ForEach(layout.waitingFiles) { sentFileCard($0) }
                            // HUB found the earlier chat the user meant: continue there.
                            if let earlier = earlierChat(in: snapshot, messages: messages) {
                                HubEarlierChatCard(title: earlier.title) {
                                    composerFocused = false
                                    openChat(HubConversationChoice(sessionId: earlier.id, title: earlier.title, updatedAt: 0))
                                }
                            }
                            if !writing.isEmpty { HubStreamingReply(text: writing) }
                            if let failure = snapshot.failure { Text(failure).font(.footnote).foregroundStyle(HubTint.down) }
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
                                // Until the reply has a first message, its marks stand here.
                                if let liveTurn, layout.first[liveTurn] == nil {
                                    modelMark(snapshot.activity.filter { $0.turn == liveTurn })
                                    skillMarks(snapshot.activity.filter { $0.turn == liveTurn }, running: true)
                                }
                                let thinking = snapshot.partial.isEmpty ? (snapshot.thinking ?? "") : ""
                                if !steps.isEmpty || !thinking.isEmpty { HubLiveStepsView(steps: steps, thinking: thinking, writing: !writing.isEmpty) { composerFocused = false; watchedResearch = $0 } }
                            }
                            // Messages HUB has not taken in yet stay in the chat,
                            // marked as waiting, instead of disappearing.
                            ForEach(shownQueue) { item in
                                pendingBubble(item.text.isEmpty ? "Attachment" : item.text,
                                              caption: item.placement == .steering ? "Steering the current turn" : "Waiting for HUB",
                                              item: item)
                            }
                        } else if let cachedMessages {
                            cachedTranscript(cachedMessages)
                        } else if !connectionLost, !HubNewChats.shared.isUnused(chat.sessionId) {
                            ProgressView().frame(maxWidth: .infinity, minHeight: 120)
                        }
                        // The message just sent and the typing bubble stand last,
                        // whatever else of the chat is there already.
                        if let echo, echo.stands(beside: queuedMessages ?? []) {
                            pendingBubble(echo.text.isEmpty ? (echo.attachments == 1 ? "1 attachment" : "\(echo.attachments) attachments") : echo.text,
                                          caption: sending ? "Sending…" : "Sent", item: nil)
                        }
                        HubOutboxBubbles(items: outbox.items(for: chat.sessionId), remove: { outbox.remove($0.id) }, edit: editWaiting)
                        if atWork && writing.isEmpty { HubTypingBubble() }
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
                    .modifier(HubLiveFloatRoom(top: viewport.frame(in: .global).minY))
                    .background {
                        ChatScrollProbe(access: scrollAccess)
                        GeometryReader { geometry in
                            Color.clear.preference(key: ChatContentHeight.self, value: geometry.size.height)
                        }
                    }
                }
                .coordinateSpace(name: "chatViewport")
                .onAppear { scrollAccess.resized = { if readingLatest, !dragging { holdAtLatest(scroll) } } }
                .onDisappear { scrollAccess.resized = nil }
                .hubPage(item: $openedSkill) { skill, pushed in skillPage(skill, pushed: pushed) }
                .sheet(item: $watchedResearch) { HubResearchWatchView(api: api, sessionID: chat.sessionId, start: $0) }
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
                    // When content gets shorter (the "Sending…" bubble, the steps or
                    // the typing bubble go away), the view can stay scrolled past
                    // its end and show an empty screen. Settle back on the last line.
                    // When the view gets shorter, the newest line can slip below it.
                    if let offset, readingLatest, !dragging, contentHeight > viewport.size.height,
                       offset < viewport.size.height - 40 || offset > viewport.size.height + 24 {
                        holdAtLatest(scroll)
                    }
                }
                .onPreferenceChange(ChatContentHeight.self) { height in
                    let changed = abs(height - contentHeight) > 1
                    contentHeight = height
                    // Rows are measured as they appear; keep the newest line in view.
                    if changed, readingLatest, !dragging { holdAtLatest(scroll) }
                }
                .simultaneousGesture(DragGesture(minimumDistance: 8).onChanged { value in
                    dragging = true
                    readingLatest = false
                    // Scrolling back through the chat puts the keyboard away.
                    if value.translation.height > 12, composerFocused { composerFocused = false }
                }.onEnded { value in
                    dragging = false
                    guard latestVisible else { autoLoadEarlier(); return }
                    // A flick rolls on after the finger has left. Taken for reading
                    // the newest line, it was pulled straight back down.
                    guard value.predictedEndTranslation.height > 60 else { readingLatest = true; return }
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        if !dragging, latestVisible { readingLatest = true }
                    }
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
                .onChange(of: echo?.id) { sent in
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
                .hubFadesAtBottom(!readingLatest && !latestVisible ? 56 : 26)
                .overlay(alignment: .bottom) {
                    if !readingLatest && !latestVisible {
                        Button {
                            readingLatest = true
                            bottomRequest += 1
                        } label: {
                            // Small, in the faded strip above the bar, so it covers few words.
                            Image(systemName: "arrow.down").font(.footnote.weight(.semibold))
                                .frame(width: 32, height: 32)
                                .background(panel, in: Circle())
                                .overlay(Circle().strokeBorder(HubWorkspacePalette.line))
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .offset(y: 5)
                        .accessibilityLabel("Jump to latest")
                    }
                }
            }
        }
    }

    /// A refusal from the normal model: one tap asks the unrestricted one.
    @ViewBuilder func refusalAction(_ message: HubChatMessage) -> some View {
        if let retry = modelSlots?.retry,
           message.id == snapshot?.messages.last(where: { $0.role == "assistant" })?.id,
           HubChatCharacterPicker.looksLikeRefusal(message.text) {
            Button { retryUnrestricted(after: message) } label: {
                Label("Ask again in \(retry.title)", systemImage: retry.icon).frame(minHeight: 44)
            }
            .buttonStyle(.hub)
            .font(.footnote)
            .foregroundStyle(HubTint.warm)
            .disabled(connectionLost || slotBusy || snapshot?.running == true)
            .accessibilityIdentifier("hub.chat.retryUnrestricted")
        }
    }

    /// What else a reply offers, under press and hold.
    @ViewBuilder func replyOptions(_ message: HubChatMessage, usage: HubChatTurnUsage?) -> some View {
        if let sequence = Int(message.id) {
            Button { Task { await branch(sequence) } } label: { Label("New chat from here", systemImage: "arrow.triangle.branch") }
                .disabled(connectionLost || branching)
        }
        if let usage, usage.recordedResponses > 0 {
            Menu {
                Text("Read · \(usage.input.formatted())")
                Text("Written · \(usage.output.formatted())")
                if usage.cacheRead > 0 { Text("Reused · \(usage.cacheRead.formatted())") }
                if usage.cacheWrite > 0 { Text("Kept for reuse · \(usage.cacheWrite.formatted())") }
            } label: { Label("Tokens used", systemImage: "chart.bar") }
        }
    }
    final class ChatScrollAccess {
        weak var view: UIScrollView?
        var messageID: String?
        var offset: CGFloat = 0
        var contentHeight: CGFloat = 0
        var dragging = false
        var holding = false
        var held: [TimeInterval] = []
        /// Counts the looks at the end, so only the last one is checked again.
        var settle = 0
        /// Called when the scroll view itself has got a new height. Rows are
        /// measured before it knows of them, on a busy iPhone well before.
        var resized: (() -> Void)?
        private var watch: NSKeyValueObservation?

        func found(_ scroll: UIScrollView) {
            guard view !== scroll else { return }
            view = scroll
            watch = scroll.observe(\.contentSize, options: [.old, .new]) { [weak self] _, change in
                guard change.oldValue?.height != change.newValue?.height else { return }
                DispatchQueue.main.async { self?.resized?() }
            }
            resized?()
        }
    }

    struct ChatScrollProbe: UIViewRepresentable {
        let access: ChatScrollAccess
        func makeUIView(context: Context) -> UIView { UIView(frame: .zero) }
        func updateUIView(_ view: UIView, context: Context) {
            DispatchQueue.main.async {
                var ancestor = view.superview
                while let candidate = ancestor {
                    if let scroll = candidate as? UIScrollView { access.found(scroll); return }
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
