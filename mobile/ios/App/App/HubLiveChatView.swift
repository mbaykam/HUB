import SwiftUI
import UIKit
import HubNative
import UniformTypeIdentifiers
import PhotosUI
import AVFoundation
import ImageIO

struct HubChatAttachmentContext {
    let server: HubServer
    let store: HubAttachmentStore
    let upload: HubAttachmentAPI
}

@MainActor
struct HubLiveChatView: View {
    let chat: HubConversationChoice
    let api: HubConversationAPI
    let back: (String) -> Void
    let voice: () -> Void
    /// Starts a video call in this chat (a voice call with the live camera).
    let videoCall: () -> Void
    /// Starts a call that speaks into this chat, sharing the screen or camera when asked.
    var voiceInChat: (HubVoiceCallControl?) -> Void = { _ in }
    let openChat: (HubConversationChoice) -> Void
    let attachments: () -> HubChatAttachmentContext?
    let requestID: UUID
    let initialDraft: String
    let composerAction: HubNativeChatRequest.ComposerAction?
    let preferences: HubChatPreferences
    /// A call is running: its bar carries the camera, so the header doesn't.
    var callActive = false
    let renamed: (String) -> Void
    @ObservedObject var activity = HubAppActivity.shared
    @Environment(\.hubThread) var thread
    @FocusState var composerFocused: Bool
    @StateObject var dictation = HubDictation()
    @State var dictationBase = ""
    @State var snapshot: HubChatSnapshot?
    @State var screenshots: [HubChatScreenshot] = []
    @State var screenshotListFailed = false
    @State var screenshotRetry = 0
    @State var draft = ""
    @State var openedInitialAction = false
    @State var connectionLost = false
    @State var reconnecting = false
    /// Opening from the saved copy: the connection check stays quiet unless it is slow.
    @State var quietCheck = false
    @State var attempt = 0
    /// Failed connections in a row; each waits longer before the next try.
    @State var failures = 0
    @State var sending = false
    @State var awaitingAfter: String?
    @State var deliveryUncertain = false
    @State var stopRequest: StopRequest?
    /// The choice question the user hid or chose to answer by typing.
    @State var setAsideChoice: Int?
    @State var writingChoice: Int?
    @State var error: String?
    @State var history = HubChatHistoryWindow()
    @State var openedOutput: HubChatSentFile?
    var olderMessages: [HubChatMessage] { history.messages }
    var olderActivity: [HubChatActivity] { history.activity }
    var olderUsage: [Int: HubChatTurnUsage] { history.usageByTurn }
    var historyLoading: Bool { history.loading != nil }
    var historyError: Bool { history.failed }
    @State var historyRequest = 0
    @State var historyAnchor: String?
    @State var readingLatest = true
    @State var historyTopVisible = false
    @State var historyAutoPaused = false
    @State var restoredPosition = false
    @State var pendingReadingPosition: (id: String, offset: CGFloat)?
    @State var scrollAccess = ChatScrollAccess()
    /// The chat's normal and unrestricted models, for the lock and retry.
    @State var modelSlots: HubChatCharacterPicker?
    @State var slotBusy = false
    /// Helpers this chat started, newest first.
    @State var helpers: [HubHomeWork.Helper] = []
    @State var helpersOpen = false
    @State var openHelper: HubHomeWork.Helper?
    @State var quotaResume: HubChatQuotaResume?
    @State var quotaResumeBusy = false
    @State var quotaResumeUnavailable = false
    @State var quotaResumeError: String?
    @State var quotaResumeOpen = false
    /// Emails the assistant wrote for the user to send from their mail app.
    @State var mailDrafts: [HubMailState.Draft] = []
    @State var speedSentAt: Date?
    /// When the last message arrived, so a quick second tap does not stop the reply.
    @State var deliveredAt: Date?
    @State var speedFirstAt: Date?
    @State var speedModel: String?
    @State var speedOpen = false
    @State var latestVisible = false
    /// Height of the chat's content and whether a finger is on it, to catch a
    /// view left scrolled past its end when content gets shorter.
    var contentHeight: CGFloat { get { scrollAccess.contentHeight } nonmutating set { scrollAccess.contentHeight = newValue } }
    var dragging: Bool { get { scrollAccess.dragging } nonmutating set { scrollAccess.dragging = newValue } }
    /// The message being read and its place on screen. These change with every
    /// scrolled point, so they live outside the view's state: nothing is drawn
    /// again because of them.
    var readingMessageID: String? { get { scrollAccess.messageID } nonmutating set { scrollAccess.messageID = newValue } }
    var readingOffset: CGFloat { get { scrollAccess.offset } nonmutating set { scrollAccess.offset = newValue } }
    @State var bottomRequest = 0
    @State var researchMode: ResearchMode?
    @State var watchedResearch: HubResearchWatch?
    @State var addMenuOpen = false
    @State var addChoice: HubAddChoice?
    @State var filePickerOpen = false
    @State var photoPickerOpen = false
    @State var fileDrafts: [HubAttachmentDraft] = []
    @State var attachmentBusy = false
    @State var instructionsOpen = false
    @State var appsOpen = false
    @State var tab = ChatTab.chat
    @State var latestVisual: HubChatPresentation?
    @State var requestedVisual: HubChatPresentation?
    @State var loadedVisual: LoadedVisual?
    @State var seenVisualID: UUID?
    @State var visualExpanded = false
    @State var followVisuals = true
    @State var visualLoadFailed = false
    @State var visualRetry = 0
    @State var visualReset = UUID()
    @State var modelPickerOpen = false
    @State var selectedModel: HubChatModelSelection?
    @State var renamedTitle: String?
    @State var renameOpen = false
    @State var renameDraft = ""
    @State var renaming = false
    @State var branching = false
    @State var commandsOpen = false
    @State var focusAfterCommandPick = false
    @State var queuedMessages: [HubQueuedChatMessage]?
    @State var queueAvailable = true
    @State var queueEdit: HubQueuedChatMessage?
    @State var queueDraft = ""
    @State var queueBusy = false
    /// The message just sent, shown at once until HUB's copy of it arrives,
    /// so a sent message never seems to vanish while HUB gets ready.
    @State var echo: SentEcho?
    /// This chat as it was last time, shown at once until the live copy arrives.
    @State var cachedMessages: [HubChatMessage]?
    /// The live PC screen, shown above the chat while the user wants it.
    @State var screenOpen = false
    @ScaledMetric(relativeTo: .body) var transcriptScale: CGFloat = 1

    struct SentEcho: Equatable {
        let text: String
        let attachments: Int
        /// The newest user message before this one was sent.
        let after: String
    }

    struct LoadedVisual {
        let summary: HubChatPresentation
        let document: String
    }

    struct VisualLoad: Equatable {
        let id: UUID?
        let retry: Int
    }

    struct StopRequest: Equatable {
        let id = UUID()
        let priorEnd: Int?
    }

    struct ScreenshotLoad: Equatable {
        let sequence: Int?
        let retry: Int
    }

    enum ChatTab: String { case chat = "Chat", trajectory = "Trajectory" }

    enum ResearchMode: String, Identifiable {
        case new, jobs
        var id: Self { self }
    }

    let panel = HubWorkspacePalette.panel
    let accent = HubWorkspacePalette.accent

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                chatHeader
                if screenOpen {
                    HubScreenLiveCard(api: api, open: $screenOpen, visible: true)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 6)
                }
                if tab == .chat { transcript }
                else { trajectory }
            }
            .frame(height: visualExpanded ? 0 : nil)
            .clipped()
            .allowsHitTesting(!visualExpanded)
            .accessibilityHidden(visualExpanded)
            if tab == .chat, let requestedVisual {
                visualCard(requestedVisual)
                    .frame(height: composerFocused ? 0 : nil)
                    .clipped()
                    .allowsHitTesting(!composerFocused)
                    .accessibilityHidden(composerFocused)
            }
            // During a call the call bar is the message box: one bar, with
            // the user's words written into it as they speak.
            if !visualExpanded && !callActive { composer }
        }
        .task(id: activity.isActive && tab == .chat) {
            if activity.isActive && tab == .chat { await followPresentations() }
        }
        .task(id: VisualLoad(id: activity.isActive ? requestedVisual?.id : nil, retry: visualRetry)) {
            if activity.isActive, let requestedVisual, loadedVisual?.summary.id != requestedVisual.id {
                await loadVisual(requestedVisual)
            }
        }
        .task(id: attempt) { await follow() }
        .onAppear { HubThreadsModel.shared.read(chat.sessionId) }
        .onDisappear {
            saveTranscript()
            HubThreadsModel.shared.read(chat.sessionId)
        }
        .onChange(of: activity.isActive) { active in
            if !active { saveTranscript() }
            if active && connectionLost { reconnect() }
        }
        .task(id: snapshot?.messages.last?.id) {
            do {
                try await Task.sleep(nanoseconds: 500_000_000)
                try Task.checkCancellation()
                saveTranscript()
            } catch { }
        }
        .task(id: activity.isActive ? historyRequest : -1) {
            if activity.isActive && historyRequest != 0 { await loadEarlierMessages() }
        }
        .task(id: snapshot?.running) { await loadModelSlots() }
        .task { await followHelpers() }
        // Speed meter: first words, then end of the reply.
        .onChange(of: snapshot?.partial.isEmpty == false || snapshot?.messages.last?.role == "assistant") { started in
            if started, speedSentAt != nil, speedFirstAt == nil { speedFirstAt = Date() }
        }
        .onChange(of: snapshot?.running) { running in
            guard running == false, let sent = speedSentAt else { return }
            let first = speedFirstAt ?? Date()
            let turn = snapshot?.latestMessageTurn
            let tokens = turn.flatMap { snapshot?.usageByTurn[$0]?.output }
            if let model = speedModel {
                var speed = HubModelSpeed.load()
                speed.record(model: model, sentAt: sent, firstTokenAt: first, endedAt: Date(), outputTokens: tokens)
                speed.save()
            }
            speedSentAt = nil; speedFirstAt = nil
        }
        .hubPage(isPresented: $speedOpen) { pushed in HubModelSpeedView(pushed: pushed) }
        .hubPage(isPresented: $helpersOpen) { pushed in
            HubHelpersSheet(api: api, helpers: helpers, opened: openHelper, stop: stopHelper, pushed: pushed)
        }
        .hubPage(isPresented: $quotaResumeOpen) { pushed in
            HubNavigation(pushed: pushed) {
                Form { HubChatQuotaResumeView(api: api, sessionID: chat.sessionId).id(chat.sessionId) }
                    .navigationTitle("Subscription continuation")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            if !pushed {
                                Button("Done") { quotaResumeOpen = false }
                            }
                        }
                    }
            }
        }
        .task(id: "quota-resume:\(chat.sessionId):\(activity.isActive)") {
            guard activity.isActive else { return }
            while !Task.isCancelled {
                await refreshQuotaResume()
                do { try await Task.sleep(nanoseconds: 15_000_000_000) } catch { return }
            }
        }
        .task(id: ScreenshotLoad(sequence: snapshot?.latestScreenshotSequence, retry: screenshotRetry)) {
            await loadScreenshots()
        }
        .onChange(of: draft) { text in
            if openedInitialAction { HubChatDrafts.save(text, for: chat.sessionId) }
        }
        .onChange(of: chat.sessionId) { id in
            draft = HubChatDrafts.load(id)
            quotaResume = nil
            quotaResumeUnavailable = false
            quotaResumeError = nil
        }
        .task(id: requestID) {
            if !openedInitialAction {
                openedInitialAction = true
                // What you typed and left unsent is still here when you come back.
                draft = initialDraft.isEmpty ? HubChatDrafts.load(chat.sessionId) : initialDraft
                openComposerAction(composerAction)
            }
            await loadFileDrafts()
        }
        .erased()
        .fileImporter(isPresented: $filePickerOpen, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): Task { await stageFiles(urls) }
            case .failure: error = "Could not open the selected files."
            }
        }
        .sheet(isPresented: $photoPickerOpen) {
            HubChatPhotoPicker { result in
                switch result {
                case .success(let items): Task { await stagePicked(items) }
                case .failure: error = "Could not add these photos or videos."
                }
            }
        }
        .hubPage(isPresented: $instructionsOpen) { pushed in
            HubNavigation(pushed: pushed) {
                HubInstructionsView(api: api, sessionID: chat.sessionId)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { if !pushed { Button("Done") { instructionsOpen = false } } }
                    }
            }
        }
        .hubPage(isPresented: $appsOpen) { pushed in HubConversationAppsView(api: api, sessionID: chat.sessionId, pushed: pushed) }
        .hubPage(item: $openedOutput) { receipt, pushed in
            HubConversationAppsView(api: api, sessionID: chat.sessionId, pushed: pushed, initialFile: receipt.file)
        }
        .sheet(isPresented: $commandsOpen, onDismiss: {
            if focusAfterCommandPick {
                focusAfterCommandPick = false
                composerFocused = true
            }
        }) {
            HubChatCommandsView(api: api, sessionID: chat.sessionId, useSkill: { title in
                focusAfterCommandPick = true
                let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                draft = "Use the \"\(title)\" skill: " + text
            }) { name in
                focusAfterCommandPick = true
                let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                if text.isEmpty || (text.hasPrefix("/") && !text.contains(where: \.isWhitespace)) {
                    draft = "/\(name) "
                } else {
                    draft = "/\(name) " + draft
                }
            }
        }
        .sheet(isPresented: $modelPickerOpen) {
            HubChatModelPicker(api: api, sessionID: chat.sessionId, current: selectedModel ?? snapshot?.model) {
                selectedModel = snapshot?.model == $0 ? nil : $0
            }
        }
        .alert("Rename chat", isPresented: $renameOpen) {
            TextField("Chat title", text: $renameDraft)
            Button("Rename") {
                let title = renameDraft
                Task { await saveTitle(title) }
            }
            .disabled(renameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Cancel", role: .cancel) {}
        }
        .sheet(item: $queueEdit) { item in
            NavigationView {
                HubForm {
                    TextEditor(text: $queueDraft).frame(minHeight: 140)
                        .accessibilityLabel("Queued message")
                    if queuedMessages?.contains(item) != true {
                        Text("This message has changed or is no longer waiting.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if let error { Text(error).font(.footnote).foregroundStyle(.secondary) }
                }
                .navigationTitle("Edit queued message")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { queueEdit = nil }.disabled(queueBusy) }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") { changeQueue(item, action: .edit(queueDraft)) }
                            .disabled(queueBusy || queuedMessages?.contains(item) != true ||
                                      queueDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                                      queueDraft.utf8.count > 32_768)
                    }
                }
            }
            .navigationViewStyle(.stack)
            .interactiveDismissDisabled(queueBusy)
        }
        .hubPage(item: $researchMode) { mode, pushed in
            HubResearchView(sessionID: chat.sessionId, api: api, question: draft, showJobs: mode == .jobs,
                            didStart: { question in
                                if draft.trimmingCharacters(in: .whitespacesAndNewlines) ==
                                    question.trimmingCharacters(in: .whitespacesAndNewlines) { draft = "" }
                            }, openChat: openChat, pushed: pushed)
        }
        .foregroundStyle(.primary)
        .tint(accent)
        // Home's living backdrop shows through; it comes alive while you type
        // and while HUB works.
        .preference(key: HubBackdropEnergyPreference.self, value: composerFocused || snapshot?.running == true ? 1 : 0)
    }
}

/// The chat's own colours: a softer charcoal than the app's near-black, with
/// off-white text, so long reading is easier on the eyes.
enum HubChatPalette {
    /// The chat background from the Theme page: soft (default), the app's own, or warm paper.
    static let background = Color(uiColor: UIColor { traits in
        let dark = traits.userInterfaceStyle == .dark
        switch HubThemeSettings.current.chatTone {
        case .soft: return HubThemeSettings.rgb(dark ? 0x10121A : 0xF4F5F8)
        case .app: return HubWorkspacePalette.background.resolvedColor(with: traits)
        case .paper: return HubThemeSettings.rgb(dark ? 0x24211C : 0xFBF7EE)
        }
    })
    /// Your own messages: tinted with the accent, or neutral grey.
    static var userBubble: Color {
        HubThemeSettings.current.bubble == .neutral ? Color(uiColor: .tertiarySystemFill) : HubWorkspacePalette.accent.opacity(0.16)
    }
    static let text = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 0.86, alpha: 1) : UIColor(white: 0.13, alpha: 1)
    })
}

/// Unsent text per chat, kept on the phone so leaving a chat and coming back
/// does not lose it. Cleared when the message is sent (the draft becomes empty).
enum HubChatDrafts {
    private static func key(_ sessionID: String) -> String { "hub.chat.draft." + sessionID }
    static func load(_ sessionID: String) -> String {
        UserDefaults.standard.string(forKey: key(sessionID)) ?? ""
    }
    static func save(_ text: String, for sessionID: String) {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            UserDefaults.standard.removeObject(forKey: key(sessionID))
        } else {
            UserDefaults.standard.set(String(text.prefix(20_000)), forKey: key(sessionID))
        }
    }
}
