import SwiftUI
import UIKit
import HubNative
import UniformTypeIdentifiers

@MainActor
final class HubHomeModel: ObservableObject {
    @Published var connection: HubHomeConnection = .needsSetup
    @Published var draft = ""
    @Published var sending = false
    @Published var refreshing = false
    @Published var incomplete = false
    @Published var uncertainChat: String?
    @Published var sendError: String?
    @Published var knowledge: HubHomeKnowledge?
    @Published var planner: HubHomePlanner?
    @Published var plannerSaving = false
    @Published var plannerError: String?
    @Published var conversations: [HubConversationChoice]?
    @Published var work: HubHomeWork?
    @Published var workUnavailable = false
    @Published var hasActiveVoice = false
    @Published var voiceCall: HubVoiceCallSummary?
    @Published var openNativeChat: HubNativeChatRequest?
    /// Set by a reminder or the morning brief: show today's agenda.
    @Published var openAgenda = false
    /// Set by a scheduled reminder's notification: show that reminder in full.
    @Published var openReminder: String?
    /// Set by a widget, Lock Screen control or Siri: open Notes (or a new note).
    @Published var notesRequest: HubNotesRequest?
    /// Set by the New Chat shortcut: open a new chat.
    @Published var composerRequest = 0
    /// Main's thread, as the last message sent from Home reported it.
    @Published var mainThreadID: String?
}

struct HubNotesRequest: Identifiable, Equatable {
    let id = UUID()
    var startNew = false
    var noteID: String?
}

struct HubNativeChatRequest: Equatable {
    enum ComposerAction: Equatable {
        case commands, files, photos, characters, research, researchTasks, instructions
    }

    let id = UUID()
    let choice: HubConversationChoice
    var initialDraft = ""
    var composerAction: ComposerAction?
}

@MainActor
struct HubHomeView: View {
    static let backgroundColor = HubWorkspacePalette.background

    @ObservedObject var model: HubHomeModel
    var connect: () -> Void
    var voice: () -> Void
    var options: () -> Void
    var openChat: (String) -> Void
    var send: () -> Void
    var addTodo: (UUID, String, HubHomePlanner.Horizon) async -> Bool
    var completeTodo: (HubHomePlanner.Item) -> Void
    var restorePlannerItem: (HubHomePlanner.Item) -> Void
    var savePlannerItem: (HubPlannerDraft) async -> Bool
    var removePlannerItem: (HubHomePlanner.Item) async -> Bool
    /// Deletes one finished or removed item for good, or all of them (nil).
    var purgePlannerItems: (HubHomePlanner.Item?) async -> Bool = { _ in false }
    var readKnowledgeNote: (String) async throws -> HubKnowledgeNote
    var attachments: () -> HubChatAttachmentContext?
    var chatAPI: () -> HubConversationAPI?
    var readTasks: () async throws -> HubWorkspaceTasks
    var appearanceChanged: (HubChatPreferences.Appearance) -> Void
    var voiceControl: (HubVoiceCallControl) -> Void = { _ in }
    /// Starts a call inside a chat (its messages stay), optionally sharing the screen or camera.
    var voiceInChat: (String, HubVoiceCallControl?) -> Void = { _, _ in }

    @StateObject var channels = HubChannelsModel()
    @State var tab = HubTab.home
    @State var seenTabs: Set<HubTab> = []
    @State var homePanel: HomePanel?
    /// Tiles on Home: their order, and the ones put away.
    @AppStorage("hub.home.tiles") var tileOrder = ""
    @AppStorage("hub.home.tiles.hidden") var tilesHidden = ""
    @State var draggingTile: HomeTile?
    /// How far the Brain tab's title and search reach down over the graph.
    @State var brainHeaderHeight: CGFloat = 0
    @StateObject var markets = HubMarketsModel()
    @StateObject var steps = HubStepsModel()
    @State var naming: HubChannelNaming?
    @State var projectToRemove: HubProject?
    @State var chatToRename: ChatRename?
    @State var chatName = ""
    @State var chatNotice: String?
    @State var archivedChats: Set<String> = []
    @State var briefingTopicsOpen = false
    @StateObject var briefing = HubBriefingModel()
    /// A swipe from the left edge of a chat back to Home, and how far it went.
    @State var leavingChat = false
    @State var chatSwipe: CGFloat = 0
    @State var knowledgeOpen = false
    @State var knowledgeDomainsOpen = false
    @State var knowledgeBackupsOpen = false
    @State var knowledgeArchivesOpen = false
    @State var knowledgeSkillsOpen = false
    @State var knowledgeAssetsOpen = false
    @State var openedNoteFile: HubOpenedKnowledgeFile?
    @State var noteFileBusy: String?
    @State var noteFileFailed = false
    @State var knowledgeConnectionsOpen = false
    @State var knowledgeRefreshError = false
    @State var selectedNoteID: String?
    @State var activityDestination: ActivityDestination?
    @State var selectedNote: HubKnowledgeNote?
    @State var selectedKnowledgeSource: HubKnowledgeNote.Source?
    @State var knowledgeForgetOpen = false
    @State var noteLoadFailed = false
    @State var noteAttempt = 0
    @State var noteEditing = false
    @State var noteDraft = ""
    @State var noteSaving = false
    @State var noteSaveFailed = false
    @State var knowledgeScope = HubKnowledgeGraphView.Scope.all
    @State var knowledgeSpatial = false
    @State var knowledgeLiving = true
    @State var knowledgeLocalCenter: String?
    @State var knowledgeFocusedDomain: String?
    @State var knowledgeGraphReset = 0
    @State var knowledgeTab = KnowledgeTab.graph
    @State var knowledgeQuery = ""
    /// Opened from the Brain tab's search: the keyboard is ready at once.
    @State var knowledgeSearchOnOpen = false
    @State var knowledgeSearchResponse: KnowledgeSearchResponse?
    @State var knowledgeSearchRetry = 0
    @State var selectedChat: (request: HubNativeChatRequest, api: HubConversationAPI)?
    @State var notesOpen: HubNotesRequest?
    @ObservedObject var notesModel = HubNotesModel.shared
    @ObservedObject var theme = HubThemeStore.shared
    @State var libraryPlanOpen: HubHomeKnowledge.Library.Plan?
    @State var libraryDeciding = false
    @State var libraryError: String?
    @State var tasksOpen = false
    @State var screenLiveOpen = false
    @State var doneOpen = false
    @State var usageOpen = false
    @State var settingsOpen = false
    @State var chatPreferences = HubChatPreferences.defaults
    @State var openPhoneOptions = false
    @State var knowledgeActivityOpen = false
    @State var creatingChat = false
    @State var projects: [HubProject]?
    @State var projectError: String?
    @State var projectBusy = false
    @State var projectToEdit: HubProject?
    @State var todoDraft = ""
    @State var todoDraftID = UUID()
    @State var todoHorizon = HubHomePlanner.Horizon.near
    @State var agendaDate = Date()
    /// The scheduled reminder whose notification was tapped.
    @State var reminderOpen: String?
    @State var calendarExpanded = false
    @State var confirmClearPlanner = false
    @State var plannerEditor: PlannerEdit?
    @State var knowledgeApps: [HubKnowledgeAsset]?
    @State var storeApps: [HubApp] = []
    @State var appOpenError: String?
    @State var chatBackdropEnergy: Double = 0
    @State var runningStoreApp: HubAppRun?
    @State var knowledgeAppsOpen = false
    @State var openingApp: String?
    @State var runningApp: HubOpenedKnowledgeFile?
    @State var completingTodos: Set<String> = []
    @Namespace var plannerNamespace
    @FocusState var todoFocused: Bool
    let card = HubWorkspacePalette.panel
    let accent = HubWorkspacePalette.accent

    struct PlannerEdit: Identifiable {
        let id = UUID()
        let item: HubHomePlanner.Item?
        let kind: HubPlannerDraft.Kind
    }

    var body: some View {
        GeometryReader { geometry in
            mainLayers
                .simultaneousGesture(homeSwipe(size: geometry.size))
        }
        .foregroundStyle(.primary)
        .tint(accent)
        // The Theme page's font style; reading the theme here also redraws Home at once when it changes.
        .hubThemeFont(theme.choice.font)
        .preferredColorScheme(chatPreferences.appearance.colorScheme)
        .environment(\.locale, chatPreferences.interfaceLanguage.map(Locale.init(identifier:)) ?? .autoupdatingCurrent)
    }

    /// Home's layers, sheets and listeners, built in type-erased stages. As one
    /// modifier chain its SwiftUI type nests so deeply that resolving it at
    /// launch overflowed the iPhone's 1 MB main-thread stack (build 13).
    var mainLayers: some View {
        // Pages slide in from the right over Home or a chat. The call bar sits
        // inside Home and the chat (which make room for it above their message
        // box) and, while a page is open, at the bottom of that page.
        HubNavigationRoot { presentationsAndListeners(channelPages(sheets(AnyView(callLayers)))) }
            .safeAreaInset(edge: .bottom, spacing: 0) { if pageOpen { callBar } }
            .animation(.easeInOut(duration: 0.2), value: model.voiceCall == nil)
    }

    @ViewBuilder var callBar: some View {
        if let call = model.voiceCall {
            HubVoiceCallBar(call: call, inThisChat: call.sessionID != nil && call.sessionID == selectedChat?.request.choice.sessionId) { control in
                todoFocused = false
                voiceControl(control)
            }
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    /// A page is open over Home or the chat.
    var pageOpen: Bool {
        channels.info != nil || knowledgeOpen || tasksOpen || reminderOpen != nil || usageOpen || settingsOpen || knowledgeActivityOpen ||
            knowledgeAppsOpen || notesOpen != nil || libraryPlanOpen != nil || projectToEdit != nil || briefingTopicsOpen
    }

    var callLayers: some View {
        ZStack {
            workspaceContent
                .opacity(selectedChat == nil ? 1 : min(1, chatSwipe / 320))
                .allowsHitTesting(selectedChat == nil)
                .accessibilityHidden(selectedChat != nil)
            if let selectedChat {
                HubLiveChatView(chat: selectedChat.request.choice, api: selectedChat.api,
                                back: { unsent in
                                    if selectedChat.request.composerAction != nil, model.draft.isEmpty { model.draft = unsent }
                                    goHome()
                                }, voice: { voiceInChat(selectedChat.request.choice.sessionId, nil) }, videoCall: { voiceControl(.camera) },
                                voiceInChat: { share in voiceInChat(selectedChat.request.choice.sessionId, share) }, openChat: showChat, attachments: attachments,
                                requestID: selectedChat.request.id, initialDraft: selectedChat.request.initialDraft,
                                composerAction: selectedChat.request.composerAction, preferences: chatPreferences,
                                callActive: model.voiceCall != nil) { name in
                    if chatAPI() === selectedChat.api { updateChatTitle(selectedChat.request.choice.sessionId, name: name) }
                }
                    .environment(\.hubThread, threadContext(for: selectedChat.request.choice.sessionId))
                    .id(selectedChat.request.choice.sessionId)
                    .background(HubChatPalette.background.ignoresSafeArea())
                    .transition(.opacity)
                    .offset(x: chatSwipe)
                    .shadow(color: .black.opacity(chatSwipe > 0 ? 0.25 : 0), radius: 16)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { if !pageOpen { callBar } }
        .animation(.easeInOut(duration: 0.2), value: model.voiceCall == nil)
        .foregroundStyle(.primary)
        .tint(accent)
        .hubBackdrop()
        .environment(\.hubBackdropEnergy, model.voiceCall != nil ? 1 : chatBackdropEnergy)
        .onPreferenceChange(HubBackdropEnergyPreference.self) { chatBackdropEnergy = $0 }
        .preferredColorScheme(chatPreferences.appearance.colorScheme)
        .environment(\.locale, chatPreferences.interfaceLanguage.map(Locale.init(identifier:)) ?? .autoupdatingCurrent)
    }

    func sheets(_ content: AnyView) -> AnyView {
        AnyView(content
        .hubPage(isPresented: $knowledgeOpen) { pushed in knowledgeScreen(pushed: pushed) }
        .onChange(of: knowledgeOpen) { open in
            guard !open else { return }
            clearKnowledgeSelection()
            knowledgeQuery = ""
            knowledgeSearchOnOpen = false
            knowledgeLocalCenter = nil
            knowledgeFocusedDomain = nil
        }
        .hubPage(isPresented: $tasksOpen) { pushed in
            if let api = chatAPI() { HubScheduleView(api: api, pushed: pushed, load: readTasks, openChat: showChat) }
        }
        .hubPage(isPresented: Binding(get: { reminderOpen != nil }, set: { if !$0 { reminderOpen = nil } })) { pushed in
            if let api = chatAPI(), let job = reminderOpen {
                HubReminderView(api: api, jobID: job, pushed: pushed, openChat: { choice in reminderOpen = nil; showChat(choice) },
                                openSchedule: { reminderOpen = nil; tasksOpen = true })
            }
        }
        .sheet(item: $plannerEditor, content: plannerEditorView)
        .sheet(item: $homePanel, content: homePanelView)
        .hubPage(isPresented: $usageOpen) { pushed in
            if let api = chatAPI() { HubUsageView(api: api, embedded: pushed).navigationTitle("Usage limits").navigationBarTitleDisplayMode(.inline) }
        }
        .onChange(of: settingsOpen) { open in
            // "iPhone settings" opens once Settings has slid away.
            guard !open, openPhoneOptions else { return }
            openPhoneOptions = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { options() }
        }
        .hubPage(isPresented: $settingsOpen) { pushed in
            let api = chatAPI()
            HubWorkspaceSettingsView(api: api, pushed: pushed, preferencesChanged: {
                if let api, api === chatAPI() {
                    chatPreferences = $0
                    appearanceChanged($0.appearance)
                }
            }) {
                openPhoneOptions = true
                settingsOpen = false
            }
        }
        .onChange(of: knowledgeActivityOpen) { open in
            // A record or chat picked in Activity opens once Activity has slid away.
            guard !open, activityDestination != nil else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { openActivityDestination() }
        }
        .hubPage(isPresented: $knowledgeActivityOpen) { pushed in
            if let api = chatAPI() {
                HubKnowledgeActivityView(api: api, pushed: pushed, openRecord: { id in
                    activityDestination = .record(id)
                    knowledgeActivityOpen = false
                }, openConversation: { id in
                    activityDestination = .conversation(id)
                    knowledgeActivityOpen = false
                })
            }
        }
        .hubPage(isPresented: $knowledgeAppsOpen) { pushed in
            if let api = chatAPI() { HubAppsView(api: api, webPage: attachments()?.server.origin.appendingPathComponent("apps"), pushed: pushed) }
        }
        .fullScreenCover(item: $runningApp) { HubKnowledgeAppRunner(file: $0) }
        .fullScreenCover(item: $runningStoreApp) { HubAppRunner(run: $0) })
    }

    func presentationsAndListeners(_ content: AnyView) -> some View {
        content
        .task(id: KnowledgeAppsRequest(connected: model.connection == .connected, notes: model.knowledge?.nodes.count ?? -1)) {
            await loadKnowledgeApps()
        }
        // Channels load once connected, so Main's thread is known before the
        // channel list opens.
        .task(id: model.connection == .connected) { if model.connection == .connected { await loadProjects() } }
        .hubPage(item: $libraryPlanOpen) { plan, pushed in
            HubLibraryPlanView(plan: plan, busy: libraryDeciding, error: libraryError, pushed: pushed,
                               apply: { decideLibrary(plan, approve: true) }, notNow: { decideLibrary(plan, approve: false) })
        }
        .hubPage(item: $notesOpen) { request, pushed in
            HubNotesView(model: HubNotesModel.shared, close: { notesOpen = nil }, startNew: request.startNew, openID: request.noteID, pushed: pushed)
        }
        .hubPage(isPresented: $briefingTopicsOpen) { pushed in
            HubBriefingTopicsView(model: briefing, pushed: pushed)
        }
        .onChange(of: model.notesRequest) { request in
            guard let request else { return }
            model.notesRequest = nil
            notesOpen = request
        }
        .onChange(of: model.composerRequest) { _ in
            notesOpen = nil
            selectedChat = nil
            closePanel()
            Task { await newChat() }
        }
        .task { await notesModel.reload() }
        .hubPage(item: $projectToEdit) { project, pushed in
            HubProjectSettingsView(project: project, pushed: pushed) { change in
                try await changeProjects(change)
            }
        }
        .erased()
        .task(id: model.connection == .connected ? chatAPI().map { ObjectIdentifier($0) } : nil) {
            guard model.connection == .connected, let api = chatAPI(),
                  let value = try? await api.chatPreferences(), !Task.isCancelled else { return }
            chatPreferences = value
            appearanceChanged(value.appearance)
        }
        .onChange(of: model.openNativeChat) { request in
            if let request { showChat(request); model.openNativeChat = nil }
        }
        .onChange(of: model.openAgenda) { open in
            guard open else { return }
            model.openAgenda = false
            selectedChat = nil
            closePanel()
            agendaDate = Date()
            tab = .plan
        }
        .onChange(of: model.openReminder) { job in
            guard let job else { return }
            model.openReminder = nil
            selectedChat = nil
            closePanel()
            reminderOpen = job
        }
        .onChange(of: selectedChat?.request.choice.sessionId) { id in
            HubNotifications.shared.visibleSessionID = id
            // Back on Home: the chat just used belongs in Your work.
            if id == nil { refreshWork() }
        }
        .onChange(of: model.connection) { connection in
            if connection == .needsSetup || connection == .signInRequired {
                chatPreferences = .defaults
                knowledgeOpen = false
                knowledgeDomainsOpen = false
                knowledgeBackupsOpen = false
                knowledgeArchivesOpen = false
                knowledgeSkillsOpen = false
                knowledgeAssetsOpen = false
                knowledgeConnectionsOpen = false
                knowledgeLocalCenter = nil
                knowledgeFocusedDomain = nil
                knowledgeQuery = ""
                knowledgeSearchResponse = nil
                knowledgeRefreshError = false
                clearKnowledgeSelection()
                tasksOpen = false
                usageOpen = false
                knowledgeActivityOpen = false
                selectedChat = nil
                settingsOpen = false
                plannerEditor = nil
                projects = nil
                channels.snapshot = nil
                projectToEdit = nil
                knowledgeApps = nil
                knowledgeAppsOpen = false
                runningApp = nil
                briefingTopicsOpen = false
                homePanel = nil
                archivedChats = []
            }
        }
    }

}
