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
    /// Set by the New Chat shortcut: show Home with the composer ready.
    @Published var composerRequest = 0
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

    enum Panel {
        case history
        case tools

        var edge: Edge { self == .history ? .leading : .trailing }
    }

    @State var panel: Panel?
    @State var draggingPanel: Panel?
    @State var homeScrollOffset: CGFloat?
    @AppStorage("hub.home.dayCollapsed") var dayCollapsed = false
    @AppStorage("hub.home.workCollapsed") var workCollapsed = false
    @AppStorage("hub.home.notesCollapsed") var notesCollapsed = false
    @AppStorage("hub.home.briefingCollapsed") var briefingCollapsed = false
    /// Card order on Home, as "notes,day,briefing,work".
    @AppStorage("hub.home.order") var widgetOrder = ""
    @State var draggingWidget: HomeWidget?
    /// The knowledge graph has the screen; the cards are hidden.
    @State var graphMode = false
    @State var briefingTopicsOpen = false
    @StateObject var briefing = HubBriefingModel()
    @State var keyboardShownAt = Date.distantPast
    @State var panelDrag: CGFloat = 0
    /// A swipe from the left edge of a chat back to Home, and how far it went.
    @State var leavingChat = false
    @State var chatSwipe: CGFloat = 0
    @StateObject var dictation = HubDictation()
    @State var dictationBase = ""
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
    @State var historyQuery = ""
    @State var historyResults: HubConversationCatalog?
    @State var historyFailed = false
    @State var historyAttempt = 0
    @State var bookmarks: HubChatBookmarks?
    @State var bookmarksError = false
    @State var bookmarksBusy = false
    @State var creatingChat = false
    @State var workspaces: [HubWorkspaceItem]?
    @State var archivedSessions: Set<String> = []
    @State var sessionToArchive: HubConversationChoice?
    @State var workspaceChats: [String: HubConversationChoice] = [:]
    @State var workspaceAttempt = 0
    @State var workspaceError: String?
    @State var workspaceBusy = false
    @State var projects: [HubProject]?
    @State var projectsExpanded = true
    @State var expandedProjects: Set<String> = []
    @State var projectsAttempt = 0
    @State var projectError: String?
    @State var projectBusy = false
    @State var newProjectOpen = false
    @State var newProjectName = ""
    @State var projectToEdit: HubProject?
    @State var projectToRemove: HubProject?
    @State var todoDraft = ""
    @State var todoDraftID = UUID()
    @State var todoHorizon = HubHomePlanner.Horizon.near
    @State var agendaDate = Date()
    @State var plannerTab = PlannerTab.todos
    @State var plannerOpen = false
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
    @FocusState var composerFocused: Bool
    @FocusState var todoFocused: Bool
    let card = HubWorkspacePalette.panel
    let accent = HubWorkspacePalette.accent

    enum PlannerTab: CaseIterable {
        case agenda, todos
        var title: LocalizedStringKey { self == .agenda ? "Agenda" : "To-dos" }
    }

    struct PlannerEdit: Identifiable {
        let id = UUID()
        let item: HubHomePlanner.Item?
        let kind: HubPlannerDraft.Kind
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                mainLayers
                panelLayer(width: min(geometry.size.width * 0.85, 380))
            }
            .simultaneousGesture(edgeSwipe(size: geometry.size))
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
        HubNavigationRoot { presentationsAndListeners(sheets(AnyView(callLayers))) }
            .safeAreaInset(edge: .bottom, spacing: 0) { if pageOpen { callBar } }
            .animation(.easeInOut(duration: 0.2), value: model.voiceCall == nil)
    }

    @ViewBuilder var callBar: some View {
        if let call = model.voiceCall {
            HubVoiceCallBar(call: call, inThisChat: call.sessionID != nil && call.sessionID == selectedChat?.request.choice.sessionId) { control in
                composerFocused = false
                todoFocused = false
                voiceControl(control)
            }
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    /// A page is open over Home or the chat (the side panels stay closed then).
    var pageOpen: Bool {
        knowledgeOpen || tasksOpen || plannerOpen || reminderOpen != nil || usageOpen || settingsOpen || knowledgeActivityOpen ||
            knowledgeAppsOpen || notesOpen != nil || libraryPlanOpen != nil || projectToEdit != nil || briefingTopicsOpen
    }

    var callLayers: some View {
        ZStack {
            workspaceContent
                .opacity(selectedChat == nil ? 1 : min(1, chatSwipe / 320))
                .allowsHitTesting(selectedChat == nil && panel == nil)
                .accessibilityHidden(selectedChat != nil || panel != nil)
            if let selectedChat {
                HubLiveChatView(chat: selectedChat.request.choice, api: selectedChat.api,
                                back: { unsent in
                                    if selectedChat.request.composerAction != nil, model.draft.isEmpty { model.draft = unsent }
                                    self.selectedChat = nil
                                }, voice: { voiceInChat(selectedChat.request.choice.sessionId, nil) }, videoCall: { voiceControl(.camera) },
                                voiceInChat: { share in voiceInChat(selectedChat.request.choice.sessionId, share) }, openChat: showChat, attachments: attachments,
                                requestID: selectedChat.request.id, initialDraft: selectedChat.request.initialDraft,
                                composerAction: selectedChat.request.composerAction, preferences: chatPreferences,
                                callActive: model.voiceCall != nil) { name in
                    if chatAPI() === selectedChat.api { updateChatTitle(selectedChat.request.choice.sessionId, name: name) }
                }
                    .id(selectedChat.request.choice.sessionId)
                    .background(HubChatPalette.background.ignoresSafeArea())
                    .offset(x: chatSwipe)
                    .shadow(color: .black.opacity(chatSwipe > 0 ? 0.25 : 0), radius: 16)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { if !pageOpen { callBar } }
        .animation(.easeInOut(duration: 0.2), value: model.voiceCall == nil)
        .foregroundStyle(.primary)
        .tint(accent)
        .hubBackdrop()
        .environment(\.hubBackdropEnergy, composerFocused || model.voiceCall != nil ? 1 : chatBackdropEnergy)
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
        .hubPage(isPresented: $plannerOpen) { pushed in
            VStack(alignment: .leading, spacing: 12) {
                if !pushed {
                    HStack {
                        Text("Your day").font(.title2.bold())
                        Spacer()
                        Button("Done") { plannerOpen = false }.hubGlassButton()
                    }
                }
                ScrollView {
                    if let planner = model.planner { personalPlanner(planner) }
                    else { connectionRow }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, pushed ? 0 : 18)
            .foregroundStyle(.primary)
            .hubBackdrop()
            .navigationTitle("Your day")
            .sheet(item: $plannerEditor, content: plannerEditorView)
        }
        .sheet(item: Binding(get: { plannerOpen ? nil : plannerEditor }, set: { plannerEditor = $0 }), content: plannerEditorView)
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
            composerFocused = true
        }
        .task { await notesModel.reload() }
        .hubPage(item: $projectToEdit) { project, pushed in
            HubProjectSettingsView(project: project, pushed: pushed) { change in
                try await changeProjects(change)
            }
        }
        .erased()
        .alert("New project", isPresented: $newProjectOpen) {
            TextField("Project name", text: $newProjectName)
            Button("Create") {
                let name = newProjectName
                Task { await createProject(name) }
            }
            .disabled(newProjectName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("HUB makes a folder for it on your PC and keeps a shared note every chat in the project can use.")
        }
        .alert("Remove project?", isPresented: Binding(
            get: { projectToRemove != nil }, set: { if !$0 { projectToRemove = nil } }), presenting: projectToRemove) { project in
            Button("Remove", role: .destructive) { Task { try? await changeProjects(.remove(id: project.id)) } }
            Button("Cancel", role: .cancel) {}
        } message: { project in
            Text("\(project.name) leaves the list. Its chats go back to your history, and its folder and note stay on your PC.")
        }
        .alert("Archive conversation?", isPresented: Binding(
            get: { sessionToArchive != nil }, set: { if !$0 { sessionToArchive = nil } }), presenting: sessionToArchive) { chat in
            Button("Archive", role: .destructive) { Task { await archiveSession(chat.sessionId) } }
            Button("Cancel", role: .cancel) {}
        } message: { chat in
            Text("\(chat.title) will be hidden from the conversation lists. Its messages are kept on HUB.")
        }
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
            plannerTab = .agenda
            plannerOpen = true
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
                bookmarks = nil
                settingsOpen = false
                plannerOpen = false
                plannerEditor = nil
                workspaces = nil
                archivedSessions = []
                sessionToArchive = nil
                workspaceChats = [:]
                projects = nil
                expandedProjects = []
                newProjectOpen = false
                projectToEdit = nil
                projectToRemove = nil
                knowledgeApps = nil
                knowledgeAppsOpen = false
                runningApp = nil
                briefingTopicsOpen = false
                graphMode = false
            }
        }
    }

    var workspaceContent: some View { AnyView(homeContent) }

    static let panelSpring = Animation.spring(response: 0.34, dampingFraction: 0.86)
    static let edgeWidth: CGFloat = 30

    /// The side panels float above Home and an open chat alike. While a
    /// finger drags from the screen edge the panel follows it.
    @ViewBuilder func panelLayer(width: CGFloat) -> some View {
        if let shown = panel ?? draggingPanel {
            let offset = panelOffset(shown, width: width)
            let progress = max(0, min(1, 1 - abs(offset) / width))
            ZStack(alignment: shown.edge == .trailing ? .trailing : .leading) {
                Color.black.opacity(0.46 * progress)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { closePanel() }
                    .accessibilityHidden(true)
                panelContent(shown)
                    .frame(width: width)
                    .offset(x: offset)
                    .shadow(color: .black.opacity(0.25 * progress), radius: 18)
                    .transition(.move(edge: shown.edge))
            }
        }
    }

    func panelOffset(_ shown: Panel, width: CGFloat) -> CGFloat {
        if panel == nil {
            // Opening from the edge: the panel slides in with the finger.
            return shown == .history ? -width + min(max(panelDrag, 0), width) : width - min(max(-panelDrag, 0), width)
        }
        // Closing: dragging back toward its own edge.
        return shown == .history ? min(0, panelDrag) : max(0, panelDrag)
    }

    /// Left edge: chat history. Right edge: workspace tools, in a chat too.
    /// With history open over a chat, a left-edge swipe goes back Home.
    func edgeSwipe(size: CGSize) -> some Gesture {
        let width = min(size.width * 0.85, 380)
        return DragGesture(minimumDistance: 10)
            .onChanged { value in
                let dx = value.translation.width, dy = value.translation.height
                if leavingChat { chatSwipe = max(0, dx); return }
                if panel == nil && draggingPanel == nil {
                    // On a page the left edge swipe goes back, and the graph takes its own drags.
                    guard !pageOpen, !graphMode, abs(dx) > abs(dy) * 1.2 else { return }
                    if value.startLocation.x < Self.edgeWidth && dx > 0 && selectedChat != nil {
                        // In a chat the left edge goes back Home; from Home it opens the chat list.
                        hideKeyboard()
                        leavingChat = true
                        chatSwipe = dx
                        return
                    }
                    if value.startLocation.x < Self.edgeWidth && dx > 0 { beginPanelDrag(.history) }
                    else if value.startLocation.x > size.width - Self.edgeWidth && dx < 0 { beginPanelDrag(.tools) }
                    else { return }
                }
                if draggingPanel != nil || (panel != nil && abs(dx) > 12 && abs(dx) > abs(dy) * 1.5) { panelDrag = dx }
                else if panel != nil && panelDrag != 0 && abs(dy) > abs(dx) { panelDrag = 0 }
            }
            .onEnded { value in
                let dx = value.translation.width, predicted = value.predictedEndTranslation.width
                if leavingChat {
                    leavingChat = false
                    if max(dx, predicted) > size.width * 0.35 {
                        withAnimation(.easeOut(duration: 0.2)) { chatSwipe = size.width }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                            selectedChat = nil
                            chatSwipe = 0
                        }
                    } else {
                        withAnimation(Self.panelSpring) { chatSwipe = 0 }
                    }
                    return
                }
                if let opening = draggingPanel {
                    let travel = opening == .history ? max(dx, predicted) : -min(dx, predicted)
                    withAnimation(Self.panelSpring) {
                        if travel > width * 0.3 { panel = opening }
                        draggingPanel = nil
                        panelDrag = 0
                    }
                    return
                }
                guard let open = panel else { panelDrag = 0; return }
                // Scrolling the panel's list is a vertical drag; only a mostly
                // sideways drag of real length may close the panel.
                let dy = value.translation.height
                guard abs(dx) > 30, abs(dx) > abs(dy) * 1.5 else {
                    withAnimation(Self.panelSpring) { panelDrag = 0 }
                    return
                }
                if open == .history, selectedChat != nil, value.startLocation.x < Self.edgeWidth, dx > 50, abs(dx) > abs(value.translation.height) {
                    // Second swipe from the left edge: leave the chat for Home.
                    selectedChat = nil
                    closePanel()
                    return
                }
                let travel = open == .history ? -min(dx, predicted) : max(dx, predicted)
                if travel > width * 0.3 { closePanel() }
                else { withAnimation(Self.panelSpring) { panelDrag = 0 } }
            }
    }

    func beginPanelDrag(_ destination: Panel) {
        hideKeyboard()
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        draggingPanel = destination
    }
}
