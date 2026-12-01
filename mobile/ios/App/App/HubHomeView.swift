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

/// What the chat's voice bar shows while a call is running.
struct HubVoiceCallSummary: Equatable {
    var sessionID: String?
    var status: String
    var muted: Bool
    /// The user's words, live, while they speak.
    var hearing = ""
    /// HUB sees the screen. Inside HUB there is no sharing panel, so the call
    /// bar's screen button stops sharing.
    var sharingScreen = false
}

enum HubVoiceCallControl {
    case open, mute, end, camera, screen
}

/// The running call, at the bottom within thumb reach: what HUB is doing, the
/// user's own words as they are recognised, and the call's controls,
/// including the camera and screen sharing.
struct HubVoiceCallBar: View {
    let call: HubVoiceCallSummary
    let inThisChat: Bool
    var canShareScreen = HubVoiceCallBar.screenSharingAvailable
    let control: (HubVoiceCallControl) -> Void

    static var screenSharingAvailable: Bool {
        #if canImport(ScreenCaptureKit)
        if #available(iOS 27.0, *) { return true }
        #endif
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // The message box of a call: what you say is written here as you
            // speak, like dictation in other assistants.
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: call.muted ? "mic.slash" : "waveform")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(call.muted ? Color.orange : Color.green)
                    .symbolEffectPulse(active: !call.muted && call.hearing.isEmpty)
                    .accessibilityHidden(true)
                Text(call.muted ? "Muted. Tap the microphone to talk." : call.hearing.isEmpty ? "Speak, your words appear here" : call.hearing)
                    .font(.body)
                    .foregroundStyle(call.hearing.isEmpty || call.muted ? Color.secondary : Color.primary)
                    .lineLimit(3)
                    .truncationMode(.head)
                    .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
                    .animation(nil, value: call.hearing)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(HubWorkspacePalette.border.opacity(0.07)))
            .padding(.top, 4)
            .padding(.trailing, 4)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(call.hearing.isEmpty ? Text("Listening") : Text("You said: \(call.hearing)"))
            .accessibilityIdentifier("hub.voice.hearing")
            HStack(spacing: 6) {
                Button { control(.open) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: call.muted ? "mic.slash.fill" : "waveform")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(HubWorkspacePalette.onAccent)
                            .frame(width: 32, height: 32)
                            .background(Circle().fill(call.muted ? Color.orange : Color.green))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(inThisChat ? "Call · this chat" : "Voice call")
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            Text(call.muted ? "Muted" : call.status)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("Open voice controls")
                .accessibilityIdentifier("hub.voice.bar")
                Button { control(.mute) } label: {
                    Image(systemName: call.muted ? "mic.slash" : "mic")
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(call.muted ? "Unmute" : "Mute")
                Button { control(.camera) } label: {
                    Image(systemName: "video.fill")
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Camera")
                .accessibilityHint("Shows HUB your camera, with pointers placed in the room.")
                .accessibilityIdentifier("hub.voice.video")
                if canShareScreen {
                    Button { control(.screen) } label: {
                        Image(systemName: call.sharingScreen ? "rectangle.slash" : "rectangle.inset.filled.and.person.filled")
                            .foregroundStyle(call.sharingScreen ? AnyShapeStyle(Color.red) : AnyShapeStyle(.tint))
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(call.sharingScreen ? "Stop sharing screen" : "Share screen")
                    .accessibilityHint(call.sharingScreen ? "HUB stops seeing your screen." : "Lets HUB see your iPhone screen while you use other apps.")
                    .accessibilityIdentifier("hub.voice.screen")
                }
                Button { control(.end) } label: {
                    Image(systemName: "phone.down.fill")
                        .foregroundStyle(.white)
                        .frame(width: 38, height: 38)
                        .background(Circle().fill(Color.red))
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("End voice call")
            }
        }
        .buttonStyle(.plain)
        .padding(.leading, 8)
        .padding(.trailing, 4)
        .padding(.vertical, 4)
        .hubGlass(RoundedRectangle(cornerRadius: 26, style: .continuous), tint: Color.green.opacity(0.3))
        .animation(.easeOut(duration: 0.2), value: call.hearing.isEmpty)
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
    }
}

extension View {
    /// A gentle pulse on an SF Symbol where iOS has it (17 and later).
    @ViewBuilder func symbolEffectPulse(active: Bool) -> some View {
        if #available(iOS 17.0, *) { symbolEffect(.pulse, isActive: active) } else { self }
    }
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

enum HubWorkspacePalette {
    /// A plain modern charcoal in dark mode, a cool off-white in light mode.
    static let background = UIColor { traits in
        let dark = traits.userInterfaceStyle == .dark
        return HubThemeSettings.background(dark: dark, base: dark ? 0x0B0C0F : 0xF2F3F8)
    }
    /// Solid surfaces: list rows, sheets, chips.
    static let panel = Color(uiColor: dynamic(light: 0xFFFFFF, dark: 0x16181D))
    /// Home cards: one step lighter than the background.
    static let card = Color(uiColor: dynamic(light: 0xFFFFFF, dark: 0x14161B, lightAlpha: 0.9, darkAlpha: 0.96))
    /// The accent from the Theme page (indigo unless the user picked another).
    static let accentUIColor = UIColor { traits in HubThemeSettings.accent(dark: traits.userInterfaceStyle == .dark) }
    static let accent = Color(uiColor: accentUIColor)
    static let onAccent = Color(uiColor: UIColor { traits in HubThemeSettings.onAccent(dark: traits.userInterfaceStyle == .dark) })
    static let muted = Color(uiColor: dynamic(light: 0x5A6275, dark: 0x8D94A7))
    static let border = Color(uiColor: dynamic(light: 0x172233, dark: 0xFFFFFF))

    private static func dynamic(light: UInt32, dark: UInt32, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) -> UIColor {
        UIColor { traits in
            let isDark = traits.userInterfaceStyle == .dark
            let rgb = isDark ? dark : light
            return UIColor(red: CGFloat((rgb >> 16) & 255) / 255,
                           green: CGFloat((rgb >> 8) & 255) / 255, blue: CGFloat(rgb & 255) / 255,
                           alpha: isDark ? darkAlpha : lightAlpha)
        }
    }
}

/// System forms and lists drawn in the HUB workspace colors, so settings and
/// editors match Home instead of the neutral system gray.
struct HubForm<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        Form { Group(content: content).listRowBackground(HubWorkspacePalette.panel) }
            .hubGroupedBackground()
    }
}

struct HubList<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        List { Group(content: content).listRowBackground(HubWorkspacePalette.panel) }
            .hubGroupedBackground()
    }
}

/// "needs-approval" from HUB reads as "Needs approval".
func hubTaskStatusLabel(_ status: String) -> String {
    let words = status.replacingOccurrences(of: "-", with: " ")
    return words.prefix(1).uppercased() + words.dropFirst()
}

/// A small status color: working, waiting on the owner, failed, finished.
func hubTaskStatusColor(_ status: String) -> Color {
    switch status {
    case "working", "running", "checking": return HubWorkspacePalette.accent
    case "needs-approval", "waiting-credit", "blocked": return .orange
    case "failed", "error": return .red
    case "completed", "done": return .green
    default: return HubWorkspacePalette.muted
    }
}

/// A form field with its name shown above the value, so a filled field
/// still says what it is.
struct HubLabeledField<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
            content()
        }
    }
}

extension View {
    @ViewBuilder func hubGroupedBackground() -> some View {
        if #available(iOS 16.0, *) {
            scrollContentBackground(.hidden)
                .hubBackdrop()
        } else {
            self
        }
    }

    /// A quiet filled search field. The system bordered style turns pure
    /// black in the dark workspace.
    func hubSearchField() -> some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            textFieldStyle(.plain)
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
        .background(HubWorkspacePalette.border.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
    }
}

struct HomeScrollOffset: PreferenceKey {
    static let defaultValue: CGFloat? = nil
    static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) { value = nextValue() ?? value }
}

extension View {
    /// The composer is a UIKit text view outside the scroll view, which the
    /// system's scroll dismissal does not always reach, so a drag on the page
    /// also clears its focus directly.
    @ViewBuilder func hubDismissesKeyboardOnScroll(_ hide: @escaping () -> Void) -> some View {
        let drag = DragGesture(minimumDistance: 12).onChanged { value in
            if abs(value.translation.height) > abs(value.translation.width) { hide() }
        }
        if #available(iOS 16.0, *) {
            scrollDismissesKeyboard(.immediately).simultaneousGesture(drag)
        } else {
            simultaneousGesture(drag)
        }
    }
}

extension HubChatPreferences.Appearance {
    var colorScheme: ColorScheme? {
        switch self {
        case .light: .light
        case .dark: .dark
        case .system: nil
        }
    }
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

    private enum Panel {
        case history
        case tools

        var edge: Edge { self == .history ? .leading : .trailing }
    }

    @State private var panel: Panel?
    @State private var draggingPanel: Panel?
    @State private var homeScrollOffset: CGFloat?
    @AppStorage("hub.home.dayCollapsed") private var dayCollapsed = false
    @AppStorage("hub.home.workCollapsed") private var workCollapsed = false
    @AppStorage("hub.home.notesCollapsed") private var notesCollapsed = false
    @AppStorage("hub.home.briefingCollapsed") private var briefingCollapsed = false
    /// Card order on Home, as "notes,day,briefing,work".
    @AppStorage("hub.home.order") private var widgetOrder = ""
    @State private var draggingWidget: HomeWidget?
    /// The knowledge graph has the screen; the cards are hidden.
    @State private var graphMode = false
    @State private var briefingTopicsOpen = false
    @StateObject private var briefing = HubBriefingModel()
    @State private var keyboardShownAt = Date.distantPast
    @State private var panelDrag: CGFloat = 0
    /// A swipe from the left edge of a chat back to Home, and how far it went.
    @State private var leavingChat = false
    @State private var chatSwipe: CGFloat = 0
    @StateObject private var dictation = HubDictation()
    @State private var dictationBase = ""
    @State private var knowledgeOpen = false
    @State private var knowledgeDomainsOpen = false
    @State private var knowledgeBackupsOpen = false
    @State private var knowledgeArchivesOpen = false
    @State private var knowledgeSkillsOpen = false
    @State private var knowledgeAssetsOpen = false
    @State private var openedNoteFile: HubOpenedKnowledgeFile?
    @State private var noteFileBusy: String?
    @State private var noteFileFailed = false
    @State private var knowledgeConnectionsOpen = false
    @State private var knowledgeRefreshError = false
    @State private var selectedNoteID: String?
    @State private var activityDestination: ActivityDestination?
    @State private var selectedNote: HubKnowledgeNote?
    @State private var selectedKnowledgeSource: HubKnowledgeNote.Source?
    @State private var knowledgeForgetOpen = false
    @State private var noteLoadFailed = false
    @State private var noteAttempt = 0
    @State private var noteEditing = false
    @State private var noteDraft = ""
    @State private var noteSaving = false
    @State private var noteSaveFailed = false
    @State private var knowledgeScope = HubKnowledgeGraphView.Scope.all
    @State private var knowledgeSpatial = false
    @State private var knowledgeLiving = true
    @State private var knowledgeLocalCenter: String?
    @State private var knowledgeFocusedDomain: String?
    @State private var knowledgeGraphReset = 0
    @State private var knowledgeTab = KnowledgeTab.graph
    @State private var knowledgeQuery = ""
    @State private var knowledgeSearchResponse: KnowledgeSearchResponse?
    @State private var knowledgeSearchRetry = 0
    @State private var selectedChat: (request: HubNativeChatRequest, api: HubConversationAPI)?
    @State private var notesOpen: HubNotesRequest?
    @ObservedObject private var notesModel = HubNotesModel.shared
    @ObservedObject private var theme = HubThemeStore.shared
    @State private var libraryPlanOpen: HubHomeKnowledge.Library.Plan?
    @State private var libraryDeciding = false
    @State private var libraryError: String?
    @State private var tasksOpen = false
    @State private var screenLiveOpen = false
    @State private var doneOpen = false
    @State private var usageOpen = false
    @State private var settingsOpen = false
    @State private var chatPreferences = HubChatPreferences.defaults
    @State private var openPhoneOptions = false
    @State private var knowledgeActivityOpen = false
    @State private var historyQuery = ""
    @State private var historyResults: HubConversationCatalog?
    @State private var historyFailed = false
    @State private var historyAttempt = 0
    @State private var bookmarks: HubChatBookmarks?
    @State private var bookmarksError = false
    @State private var bookmarksBusy = false
    @State private var creatingChat = false
    @State private var workspaces: [HubWorkspaceItem]?
    @State private var archivedSessions: Set<String> = []
    @State private var sessionToArchive: HubConversationChoice?
    @State private var workspaceChats: [String: HubConversationChoice] = [:]
    @State private var workspaceAttempt = 0
    @State private var workspaceError: String?
    @State private var workspaceBusy = false
    @State private var projects: [HubProject]?
    @State private var projectsExpanded = true
    @State private var expandedProjects: Set<String> = []
    @State private var projectsAttempt = 0
    @State private var projectError: String?
    @State private var projectBusy = false
    @State private var newProjectOpen = false
    @State private var newProjectName = ""
    @State private var projectToEdit: HubProject?
    @State private var projectToRemove: HubProject?
    @State private var todoDraft = ""
    @State private var todoDraftID = UUID()
    @State private var todoHorizon = HubHomePlanner.Horizon.near
    @State private var agendaDate = Date()
    @State private var plannerTab = PlannerTab.todos
    @State private var plannerOpen = false
    /// The scheduled reminder whose notification was tapped.
    @State private var reminderOpen: String?
    @State private var calendarExpanded = false
    @State private var confirmClearPlanner = false
    /// Which week Home's small calendar shows.
    @State private var homeWeekStart = Date()
    @State private var plannerEditor: PlannerEdit?
    @State private var knowledgeApps: [HubKnowledgeAsset]?
    @State private var storeApps: [HubApp] = []
    @State private var appOpenError: String?
    @State private var chatBackdropEnergy: Double = 0
    @State private var runningStoreApp: HubAppRun?
    @State private var knowledgeAppsOpen = false
    @State private var openingApp: String?
    @State private var runningApp: HubOpenedKnowledgeFile?
    @State private var completingTodos: Set<String> = []
    @Namespace private var plannerNamespace
    @FocusState private var composerFocused: Bool
    @FocusState private var todoFocused: Bool
    private let card = HubWorkspacePalette.panel
    private let accent = HubWorkspacePalette.accent

    private enum PlannerTab: CaseIterable {
        case agenda, todos
        var title: LocalizedStringKey { self == .agenda ? "Agenda" : "To-dos" }
    }

    private struct PlannerEdit: Identifiable {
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
    private var mainLayers: some View {
        // Pages slide in from the right over Home or a chat. The call bar sits
        // inside Home and the chat (which make room for it above their message
        // box) and, while a page is open, at the bottom of that page.
        HubNavigationRoot { presentationsAndListeners(sheets(AnyView(callLayers))) }
            .safeAreaInset(edge: .bottom, spacing: 0) { if pageOpen { callBar } }
            .animation(.easeInOut(duration: 0.2), value: model.voiceCall == nil)
    }

    @ViewBuilder private var callBar: some View {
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
    private var pageOpen: Bool {
        knowledgeOpen || tasksOpen || plannerOpen || reminderOpen != nil || usageOpen || settingsOpen || knowledgeActivityOpen ||
            knowledgeAppsOpen || notesOpen != nil || libraryPlanOpen != nil || projectToEdit != nil || briefingTopicsOpen
    }

    private var callLayers: some View {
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

    private func sheets(_ content: AnyView) -> AnyView {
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

    private func presentationsAndListeners(_ content: AnyView) -> some View {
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

    private var workspaceContent: some View { AnyView(homeContent) }

    private static let panelSpring = Animation.spring(response: 0.34, dampingFraction: 0.86)
    private static let edgeWidth: CGFloat = 30

    /// The side panels float above Home and an open chat alike. While a
    /// finger drags from the screen edge the panel follows it.
    @ViewBuilder private func panelLayer(width: CGFloat) -> some View {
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

    private func panelOffset(_ shown: Panel, width: CGFloat) -> CGFloat {
        if panel == nil {
            // Opening from the edge: the panel slides in with the finger.
            return shown == .history ? -width + min(max(panelDrag, 0), width) : width - min(max(-panelDrag, 0), width)
        }
        // Closing: dragging back toward its own edge.
        return shown == .history ? min(0, panelDrag) : max(0, panelDrag)
    }

    /// Left edge: chat history. Right edge: workspace tools, in a chat too.
    /// With history open over a chat, a left-edge swipe goes back Home.
    private func edgeSwipe(size: CGSize) -> some Gesture {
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

    private func beginPanelDrag(_ destination: Panel) {
        hideKeyboard()
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        draggingPanel = destination
    }

    /// Home's cards, in the order you arrange them by dragging their titles.
    private enum HomeWidget: String, CaseIterable { case notes, day, briefing, work }

    private var orderedWidgets: [HomeWidget] {
        var seen = Set<HomeWidget>(), list: [HomeWidget] = []
        for key in widgetOrder.split(separator: ",") {
            if let widget = HomeWidget(rawValue: String(key)), seen.insert(widget).inserted { list.append(widget) }
        }
        for widget in HomeWidget.allCases where !seen.contains(widget) { list.append(widget) }
        return list
    }

    private func moveWidget(_ widget: HomeWidget, to target: HomeWidget) {
        var list = orderedWidgets
        guard let from = list.firstIndex(of: widget), let to = list.firstIndex(of: target), from != to else { return }
        list.remove(at: from)
        list.insert(widget, at: to)
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { widgetOrder = list.map(\.rawValue).joined(separator: ",") }
        UISelectionFeedbackGenerator().selectionChanged()
    }

    private struct HomeWidgetDrop: DropDelegate {
        let target: HomeWidget
        @Binding var dragging: HomeWidget?
        let move: (HomeWidget, HomeWidget) -> Void

        func validateDrop(info: DropInfo) -> Bool { dragging != nil }
        func dropEntered(info: DropInfo) {
            guard let dragging, dragging != target else { return }
            move(dragging, target)
        }
        func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
        func performDrop(info: DropInfo) -> Bool {
            dragging = nil
            return true
        }
    }

    /// A long press on a card's title lifts the card; dropping it on another card puts it there.
    private struct HomeWidgetDragHandle: ViewModifier {
        let widget: HomeWidget?
        @Binding var dragging: HomeWidget?

        @ViewBuilder func body(content: Content) -> some View {
            if let widget {
                content.onDrag {
                    dragging = widget
                    return NSItemProvider(object: widget.rawValue as NSString)
                }
            } else {
                content
            }
        }
    }

    private struct HomeCardStyle: ViewModifier {
        let glass: Bool
        @ViewBuilder func body(content: Content) -> some View {
            if glass { content.hubGlassCard() } else { content.hubCard() }
        }
    }

    /// Knowledge fills the whole screen behind Home's glass cards. The Graph
    /// button hides the cards and hands the graph your fingers; tap it again
    /// to bring the cards back.
    private var homeContent: some View {
        ZStack {
            homeGraphLayer
            VStack(spacing: 0) {
                homeHeader
                ZStack(alignment: .bottom) {
                    homeWidgets
                        .opacity(graphMode ? 0 : 1)
                        .allowsHitTesting(!graphMode)
                        .accessibilityHidden(graphMode)
                    VStack(spacing: 8) {
                        knowledgeToggle
                        if graphMode, let value = model.knowledge {
                            graphOverlay(value)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                    .padding(.bottom, graphMode ? 0 : 6)
                }
                // During a call the call bar is the message box.
                if !graphMode && model.voiceCall == nil {
                    composer.transition(.opacity)
                }
            }
        }
        .overlay(alignment: .leading) { edgeGrabber(.history) }
        .overlay(alignment: .trailing) { edgeGrabber(.tools) }
        .animation(.easeInOut(duration: 0.28), value: graphMode)
        .onChange(of: model.connection) { connection in
            if connection != .connected { graphMode = false }
        }
        .task(id: BriefingLoad(api: model.connection == .connected ? chatAPI().map { ObjectIdentifier($0) } : nil, visible: homeVisible)) {
            guard model.connection == .connected, homeVisible, let api = chatAPI() else { return }
            briefing.api = api
            await briefing.load()
        }
    }

    private struct BriefingLoad: Equatable {
        let api: ObjectIdentifier?
        let visible: Bool
    }

    /// The graph behind the cards. It stands still while the cards are up (so
    /// scrolling stays smooth) and comes alive in Graph mode.
    @ViewBuilder private var homeGraphLayer: some View {
        if let value = model.knowledge, !value.nodes.isEmpty {
            GeometryReader { geometry in
                HubLivingBrainView(graph: value, height: geometry.size.height, interactive: graphMode, active: homeVisible && graphMode,
                                   projects: projects ?? [], allowsPan: graphMode, openRecord: selectKnowledgeNode,
                                   openProject: { id in projectToEdit = projects?.first { $0.id == id } },
                                   openDomain: { id in
                                       showKnowledge()
                                       focusKnowledgeDomain(id)
                                   }, openExplorer: nil)
            }
            .ignoresSafeArea()
            .allowsHitTesting(graphMode)
            .accessibilityHidden(!graphMode)
            .accessibilityIdentifier("hub.home.brain")
        }
    }

    /// Just the greeting: the chat list and the tools open with a swipe from
    /// the left and right edges (or a tap on the thin grabbers there).
    private var homeHeader: some View {
        greeting
            .frame(maxWidth: .infinity, minHeight: 44)
            .padding(.horizontal, 14)
            .padding(.bottom, 4)
    }

    /// Thin grabbers on Home's left and right edges, where the chat list and
    /// the tools slide in from; a tap opens them too.
    private func edgeGrabber(_ destination: Panel) -> some View {
        Button { showPanel(destination) } label: {
            Capsule().fill(HubWorkspacePalette.border.opacity(0.22)).frame(width: 4, height: 40)
                .frame(width: 22, height: 88)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(destination == .history ? "Chat history" : "Workspace tools")
    }

    /// Knowledge's way in, down by the thumb: shows the graph, or the cards again.
    @ViewBuilder private var knowledgeToggle: some View {
        if model.knowledge?.nodes.isEmpty == false {
            Button {
                hideKeyboard()
                graphMode.toggle()
                UISelectionFeedbackGenerator().selectionChanged()
            } label: {
                Label(graphMode ? "Cards" : "Knowledge", systemImage: graphMode ? "rectangle.stack" : "brain")
                    .labelStyle(.titleAndIcon)
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 14)
                    .frame(height: 36)
                    .hubGlass(Capsule(), interactive: true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(graphMode ? "Show cards" : "Explore the knowledge graph")
            .accessibilityIdentifier("hub.home.graphToggle")
        }
    }

    /// In Graph mode: one slim bar with what the graph holds and the ways in.
    /// The graph itself carries the domains; tap one to look inside it.
    private func graphOverlay(_ value: HubHomeKnowledge) -> some View {
        let notes = value.nodes.filter { $0.kind != "conversation" }.count
        return HStack(spacing: 8) {
            Text("\(notes) notes · \(value.nodes.count - notes) chats")
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 4)
            Button { notesOpen = HubNotesRequest() } label: {
                Image(systemName: "note.text").font(.footnote.weight(.semibold)).frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("My Notes")
            Button(action: showKnowledge) {
                Label("Explore", systemImage: "arrow.up.right").font(.footnote.weight(.semibold))
                    .padding(.horizontal, 12).frame(minHeight: 36)
                    .background(HubWorkspacePalette.accent.opacity(0.18), in: Capsule())
            }
            .buttonStyle(.plain)
            .foregroundStyle(accent)
            .accessibilityLabel("Explore knowledge")
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 4)
        .hubGlass(Capsule())
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    private var homeWidgets: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                connectionRow
                if let plan = model.knowledge?.library?.plan { libraryPlanCard(plan) }
                ForEach(orderedWidgets, id: \.self) { widget in
                    homeWidget(widget)
                        .onDrop(of: [UTType.plainText], delegate: HomeWidgetDrop(target: widget, dragging: $draggingWidget, move: moveWidget))
                }
            }
            .padding(.top, 5)
            .padding(.horizontal, 16)
            // Room for the Knowledge button that floats above the message box.
            .padding(.bottom, 56)
            .background(GeometryReader { geometry in
                Color.clear.preference(key: HomeScrollOffset.self, value: geometry.frame(in: .named("homeScroll")).minY)
            })
            .erased()
        }
        .coordinateSpace(name: "homeScroll")
        // Scrolling the page puts the keyboard away, like Messages. The
        // scroll position is the signal: it moves whichever way the page
        // is dragged, and iOS's own scroll as the keyboard appears is
        // ignored for a moment after focus.
        .onPreferenceChange(HomeScrollOffset.self) { offset in
            defer { homeScrollOffset = offset }
            guard composerFocused || todoFocused, let offset, let last = homeScrollOffset, abs(offset - last) > 4,
                  Date().timeIntervalSince(keyboardShownAt) > 0.7 else { return }
            hideKeyboard()
        }
        .onChange(of: composerFocused || todoFocused) { focused in
            if focused { keyboardShownAt = Date() }
        }
        .hubDismissesKeyboardOnScroll(hideKeyboard)
    }

    @ViewBuilder private func homeWidget(_ widget: HomeWidget) -> some View {
        switch widget {
        case .notes:
            // Your own notes, kept apart from Knowledge.
            section("Notes", icon: "note.text", actionLabel: "Open ↗", open: {
                hideKeyboard()
                notesOpen = HubNotesRequest()
            }, collapsed: $notesCollapsed, widget: .notes) {
                homeNotes
            }
        case .day:
            section("Your day", icon: "calendar", actionLabel: "Open ↗", open: {
                hideKeyboard()
                plannerOpen = true
            }, collapsed: $dayCollapsed, widget: .day) {
                if let planner = model.planner {
                    homeDay(planner)
                }
            }
        case .briefing:
            section("Briefing", icon: "newspaper", actionLabel: "Topics", open: {
                hideKeyboard()
                briefingTopicsOpen = true
            }, collapsed: $briefingCollapsed, widget: .briefing) {
                HubBriefingCard(model: briefing) { briefingTopicsOpen = true }
            }
        case .work:
            if let work = model.work {
                section("Your work", icon: "bolt.fill", collapsed: $workCollapsed, widget: .work) {
                    workSummary(work)
                        // Live while Home is on screen: every few seconds when
                        // something runs, slowly otherwise.
                        .task(id: homeVisible) {
                            guard homeVisible else { return }
                            while !Task.isCancelled {
                                let busy = model.work?.byId.values.contains { $0.running } == true
                                try? await Task.sleep(nanoseconds: busy ? 3_000_000_000 : 15_000_000_000)
                                if Task.isCancelled { return }
                                refreshWork()
                            }
                        }
                }
            } else if model.workUnavailable {
                section("Your work", widget: .work) {
                    Button("Retry loading work", action: connect)
                }
            }
        }
    }
    /// "Good evening" with today's date and a small connection dot.
    private var greeting: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let hour = Calendar.current.component(.hour, from: context.date)
            let salutation: LocalizedStringKey = hour < 5 ? "Good night" : hour < 12 ? "Good morning"
                : hour < 18 ? "Good afternoon" : "Good evening"
            VStack(spacing: 1) {
                Text(salutation).font(.headline.weight(.semibold))
                HStack(spacing: 5) {
                    Circle()
                        .fill(model.connection == .connected ? Color.green
                              : model.connection == .connecting ? Color.orange : HubWorkspacePalette.muted)
                        .frame(width: 6, height: 6)
                    Text(context.date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text(salutation) + Text(model.connection == .connected ? ", connected" : ", not connected"))
        }
    }

    /// Home is on screen with nothing covering it.
    private var homeVisible: Bool {
        selectedChat == nil && panel == nil && !knowledgeOpen && !plannerOpen && !tasksOpen &&
            !settingsOpen && !usageOpen && !knowledgeActivityOpen && !knowledgeAppsOpen && runningApp == nil &&
            notesOpen == nil && !briefingTopicsOpen
    }

    /// The web apps Knowledge has saved, one tap from running.
    @ViewBuilder private var knowledgeAppsRow: some View {
        let apps = knowledgeApps ?? []
        if !apps.isEmpty || !storeApps.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Apps").font(.subheadline.weight(.semibold))
                    Text(apps.count + storeApps.count, format: .number).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    Button("See all") { knowledgeAppsOpen = true }
                        .font(.footnote).buttonStyle(.plain).foregroundStyle(accent).frame(minHeight: 36)
                        .accessibilityIdentifier("hub.home.apps.all")
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 14) {
                        ForEach(storeApps.prefix(12)) { app in
                            Button { Task { await runStoreApp(app) } } label: {
                                VStack(spacing: 6) {
                                    ZStack {
                                        HubAppTile(app: app, size: 52)
                                        if openingApp == app.id { ProgressView().tint(.white) }
                                    }
                                    Text(app.title).font(.caption2).lineLimit(1).frame(width: 64)
                                }
                            }
                            .buttonStyle(.plain)
                            .disabled(openingApp != nil)
                            .accessibilityLabel("Open \(app.title)")
                        }
                        ForEach(apps.prefix(max(0, 12 - storeApps.count))) { app in
                            Button { Task { await runApp(app) } } label: {
                                VStack(spacing: 6) {
                                    ZStack {
                                        HubKnowledgeAppIcon(asset: app, size: 52)
                                        if openingApp == app.id { ProgressView().tint(.white) }
                                    }
                                    Text(HubKnowledgeApps.title(app)).font(.caption2).lineLimit(1).frame(width: 64)
                                }
                            }
                            .buttonStyle(.plain)
                            .disabled(openingApp != nil)
                            .accessibilityLabel("Run \(HubKnowledgeApps.title(app))")
                        }
                    }
                    .padding(.vertical, 4)
                }
                if let appOpenError {
                    Label(appOpenError, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
                }
            }
            .padding(.top, 4)
        }
    }

    private func loadKnowledgeApps() async {
        guard model.connection == .connected, let api = chatAPI() else { return }
        if let assets = try? await api.knowledgeAssets(), !Task.isCancelled, chatAPI() === api {
            knowledgeApps = HubKnowledgeApps.apps(in: assets)
        }
        if let snapshot = try? await api.apps(), !Task.isCancelled, chatAPI() === api { storeApps = snapshot.apps }
    }

    private func runStoreApp(_ app: HubApp) async {
        guard openingApp == nil, let api = chatAPI() else { return }
        openingApp = app.id
        appOpenError = nil
        defer { openingApp = nil }
        do { runningStoreApp = HubAppRun(title: app.title, html: try await api.appHTML(app)) }
        catch { appOpenError = "Could not open \(app.title). Check that HUB is online and try again." }
    }

    private func runApp(_ app: HubKnowledgeAsset) async {
        guard openingApp == nil, let api = chatAPI() else { return }
        openingApp = app.id
        appOpenError = nil
        defer { openingApp = nil }
        do { runningStoreApp = try await api.runnableKnowledgeApp(app) }
        catch { appOpenError = "Could not open \(HubKnowledgeApps.title(app)). Check that HUB is online and try again." }
    }

    private func knowledgeSummary(_ graph: HubHomeKnowledge, notes: Int) -> some View {
        let domains = graph.domains?.filter { $0.status == "active" && $0.parentId == nil }.count ?? 0
        let stats = [(notes, "Brain notes"), (domains, "Domains"), (graph.edges.count, "Connections"),
                     (graph.nodes.count - notes, "Chats"), (graph.myNotes?.count ?? 0, "My Notes")]
        return Group {
            if #available(iOS 16.0, *) {
                ViewThatFits(in: .horizontal) {
                    knowledgeStatsLine(stats)
                    knowledgeStatsRows(stats)
                }
            } else {
                knowledgeStatsRows(stats)
            }
        }
        .font(.caption2)
    }

    private func knowledgeStatsLine(_ stats: [(Int, String)]) -> some View {
        HStack(spacing: 7) {
            ForEach(stats.indices, id: \.self) { index in
                knowledgeStat(stats[index].0, label: stats[index].1).fixedSize()
            }
        }
    }

    private func knowledgeStatsRows(_ stats: [(Int, String)]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach([0, 2], id: \.self) { index in
                HStack(spacing: 12) {
                    knowledgeStat(stats[index].0, label: stats[index].1)
                    knowledgeStat(stats[index + 1].0, label: stats[index + 1].1)
                }
            }
        }
    }

    private func knowledgeStat(_ value: Int, label: String) -> some View {
        (Text(value, format: .number).fontWeight(.semibold) + Text(" \(label)").foregroundColor(HubWorkspacePalette.muted))
            .accessibilityElement(children: .combine)
    }

    private func refreshWork() {
        guard model.connection == .connected, let api = chatAPI() else { return }
        Task {
            if let value = try? await api.workActivity(), chatAPI() === api {
                model.work = value
                model.workUnavailable = false
            }
        }
    }

    /// Your work, live: what needs you, what is running (helpers under the chat
    /// that started them) and what finished recently, plus a live view of the
    /// PC's screen that opens only when tapped.
    private func workSummary(_ work: HubHomeWork) -> some View {
        let now = Date().timeIntervalSince1970 * 1_000
        let all = work.byId.map { (id: $0.key, item: $0.value) }
        let top = all.filter { $0.item.origin != "subagent" }
        let helpers = all.filter { $0.item.origin == "subagent" }
        let needsYou = top.filter { $0.item.failed && now - $0.item.updatedAt < 2 * 3_600_000 }.sorted { $0.item.updatedAt > $1.item.updatedAt }
        let running = all.filter { $0.item.running && ($0.item.origin != "subagent" || $0.item.parentId == nil || work.byId[$0.item.parentId!]?.running != true) }
            .sorted { ($0.item.since ?? $0.item.updatedAt) > ($1.item.since ?? $1.item.updatedAt) }
        let done = top.filter { !$0.item.running && ($0.item.completed || $0.item.stopped) && now - $0.item.updatedAt < 2 * 3_600_000 }
            .sorted { $0.item.updatedAt > $1.item.updatedAt }
        let stale = model.connection != .connected || model.workUnavailable
        return VStack(alignment: .leading, spacing: 10) {
            if stale { Text("Status unavailable. Showing the last known work.").font(.footnote).foregroundStyle(.secondary) }
            if let api = chatAPI(), model.connection == .connected {
                HubScreenLiveCard(api: api, open: $screenLiveOpen, visible: homeVisible)
            }
            if !needsYou.isEmpty {
                workGroup("Needs you", tint: .orange)
                ForEach(needsYou, id: \.id) { entry in workRow(entry.id, entry.item, status: "Failed · open to see why", stop: false) }
            }
            if !running.isEmpty {
                workGroup("Working", tint: HubWorkspacePalette.accent)
                ForEach(running, id: \.id) { entry in
                    workRow(entry.id, entry.item, status: Self.doing(entry.item), stop: true)
                    ForEach(helpers.filter { $0.item.parentId == entry.id && $0.item.running }, id: \.id) { helper in
                        workRow(helper.id, helper.item, status: Self.doing(helper.item), stop: true, nested: true)
                    }
                }
            }
            if needsYou.isEmpty && running.isEmpty {
                Text(done.isEmpty ? "Nothing running right now." : "Nothing running right now.").font(.subheadline).foregroundStyle(.secondary)
            }
            if !done.isEmpty {
                DisclosureGroup(isExpanded: $doneOpen) {
                    ForEach(done.prefix(8), id: \.id) { entry in
                        workRow(entry.id, entry.item, status: entry.item.stopped ? "Stopped" : "Done · " + Self.ago(entry.item.updatedAt), stop: false)
                    }
                } label: {
                    Text("Done · \(done.count)").font(.caption.bold()).foregroundStyle(.secondary)
                }
                .accessibilityIdentifier("hub.work.done")
            }
        }
    }

    private func workGroup(_ title: String, tint: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(tint).frame(width: 7, height: 7)
            Text(title).font(.caption.bold()).foregroundStyle(.secondary)
        }
        .padding(.top, 2)
    }

    private func workRow(_ id: String, _ item: HubHomeWork.Item, status: String, stop: Bool, nested: Bool = false) -> some View {
        HStack(alignment: .center, spacing: 10) {
            if nested { Image(systemName: "arrow.turn.down.right").font(.caption).foregroundStyle(.secondary) }
            Button {
                showChat(HubConversationChoice(sessionId: id, title: item.title ?? "Conversation", updatedAt: item.updatedAt))
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title?.isEmpty == false ? item.title! : (nested ? "Helper" : "Conversation")).lineLimit(2)
                    Text(status).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if stop, item.running, let api = chatAPI() {
                Button {
                    Task { try? await api.cancelChat(sessionID: id); refreshWork() }
                } label: {
                    Image(systemName: "stop.circle").font(.title3).frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Stop \(item.title ?? "this work")")
            }
        }
        .padding(.leading, nested ? 14 : 0)
        .disabled(model.connection != .connected)
    }

    /// What a running item is doing, in plain words, and for how long.
    static func doing(_ item: HubHomeWork.Item) -> String {
        let since = item.since.map { " · " + Self.duration(Date().timeIntervalSince1970 * 1_000 - $0) } ?? ""
        guard let tool = item.doing else { return "Working" + since }
        let text: String
        switch true {
        case tool.hasPrefix("camofox_") || tool == "web_fetch": text = "Browsing the web"
        case tool.hasPrefix("hub_desktop") || tool == "hub_capture_desktop": text = "Using the PC screen"
        case tool == "pwsh" || tool.hasPrefix("job_"): text = "Running a command"
        case ["read", "write", "edit", "glob", "grep"].contains(tool): text = "Working on files"
        case tool.hasPrefix("hub_knowledge") || tool == "hub_memory_index": text = "Checking Knowledge"
        case tool.hasPrefix("hub_research"): text = "Researching"
        case tool == "hub_delegate" || tool.hasPrefix("hub_character_"): text = "Starting a helper"
        case tool.hasPrefix("hub_mail"): text = "Reading mail"
        case tool == "hub_present": text = "Building a visual"
        case tool == "hub_send_file": text = "Sending you a file"
        case tool.hasPrefix("hub_skill"): text = "Using a skill"
        case tool.hasPrefix("hub_schedule") || tool == "hub_planner": text = "Planning"
        default: text = "Working"
        }
        return text + since
    }

    static func duration(_ milliseconds: Double) -> String {
        let seconds = max(0, Int(milliseconds / 1_000))
        if seconds < 60 { return "\(seconds)s" }
        if seconds < 3_600 { return "\(seconds / 60)m" }
        return "\(seconds / 3_600)h \(seconds % 3_600 / 60)m"
    }

    static func ago(_ milliseconds: Double) -> String {
        duration(Date().timeIntervalSince1970 * 1_000 - milliseconds) + " ago"
    }
    private func showPanel(_ destination: Panel) {
        hideKeyboard()
        withAnimation(Self.panelSpring) { panelDrag = 0; panel = destination }
    }

    private func closePanel() {
        historyQuery = ""
        historyResults = nil
        historyFailed = false
        withAnimation(Self.panelSpring) { panel = nil; panelDrag = 0; draggingPanel = nil }
    }

    private func dismissKeyboard(then action: () -> Void) {
        hideKeyboard()
        action()
    }

    private func hideKeyboard() {
        composerFocused = false
        todoFocused = false
    }

    private func panelContent(_ destination: Panel) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if destination == .history {
                    Text("Chats").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                } else {
                    Button {
                        closePanel()
                        settingsOpen = true
                    } label: {
                        Label("Settings", systemImage: "gearshape")
                            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                    }
                    .hubGlassButton()
                }
                Spacer()
                Button(action: closePanel) {
                    Image(systemName: "xmark").font(.subheadline.weight(.semibold))
                        .frame(width: 40, height: 40)
                        .hubGlassCircle()
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Close panel")
            }
            if destination == .history {
                historyPanel
            } else {
                workspaceTools
                .disabled(model.connection != .connected)
                Spacer()
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        // A floating glass sheet, inset from the screen edges like the
        // system's own sidebars, darkened enough to read long lists on.
        .background(RoundedRectangle(cornerRadius: 34, style: .continuous).fill(HubWorkspacePalette.panel.opacity(0.62)))
        .hubGlass(RoundedRectangle(cornerRadius: 34, style: .continuous))
        .padding(.vertical, 6)
        .padding(.horizontal, 6)
    }

    private var workspaceTools: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 8) {
                    section("Knowledge", actionLabel: "Explore", open: showKnowledge) {
                        if let graph = model.knowledge {
                            HubLivingBrainView(graph: graph, height: 130, active: panel == .tools, openRecord: selectKnowledgeNode,
                                               openExplorer: showKnowledge)
                            let chats = graph.nodes.filter { $0.kind == "conversation" }.count
                            Text("\(graph.nodes.count - chats) brain notes · \(chats) chats")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    VStack(spacing: 8) {
                        toolTile("Activity", icon: "clock.arrow.circlepath") {
                            closePanel()
                            knowledgeActivityOpen = true
                        }
                        toolTile("Usage", icon: "chart.bar.xaxis") {
                            closePanel()
                            usageOpen = true
                        }
                        toolTile("Apps", icon: "square.grid.2x2") {
                            closePanel()
                            knowledgeAppsOpen = true
                        }
                    }
                    .frame(width: 78)
                    .disabled(model.connection != .connected)
                }
                Button {
                    closePanel()
                    tasksOpen = true
                } label: {
                    section("Schedule") {
                        Text("Reminders, scheduled jobs and the heartbeat").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
                .disabled(model.connection != .connected)
            }
        }
    }

    private func toolTile(_ title: LocalizedStringKey, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: icon).font(.title3)
                Text(title).font(.caption)
            }
            .frame(maxWidth: .infinity, minHeight: 72)
            .background(card, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(HubWorkspacePalette.border.opacity(0.08)))
        }
        .buttonStyle(.plain)
    }

    private var historyPanel: some View {
        let query = String(historyQuery.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
        return VStack(alignment: .leading, spacing: 10) {
            TextField("Search chats", text: $historyQuery)
                .hubSearchField()
                .submitLabel(.search)
                .disabled(model.connection != .connected)
            Button { Task { await newChat() } } label: {
                Label("New chat", systemImage: "square.and.pencil")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 36)
            }
            .hubGlassButton(prominent: true)
            .disabled(creatingChat || model.connection != .connected)
            .opacity(creatingChat || model.connection != .connected ? 0.5 : 1)
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if query.isEmpty {
                        projectsSection
                        pinnedHistory
                    }
                    if let results = query.isEmpty ? model.conversations : historyResults?.conversations {
                        let pinnedIDs = query.isEmpty ? Set(bookmarks?.sessionIds ?? []) : []
                        // Chats in a project are listed under it, not twice.
                        let projectIDs = query.isEmpty ? Set((projects ?? []).flatMap(\.sessionIds)) : []
                        let conversations = results.filter {
                            !archivedSessions.contains($0.sessionId) && !pinnedIDs.contains($0.sessionId) && !projectIDs.contains($0.sessionId)
                        }
                        if conversations.isEmpty && pinnedIDs.isEmpty {
                            Text(query.isEmpty ? "No conversations yet" : "No matching conversations")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 12)
                        }
                        if query.isEmpty {
                            ForEach(historyGroups(conversations)) { group in
                                historySectionLabel(group.title)
                                ForEach(group.chats, id: \.sessionId) { chat in historyRow(chat) }
                            }
                        } else {
                            ForEach(conversations, id: \.sessionId) { chat in
                                historyRow(chat)
                            }
                        }
                        if !query.isEmpty, historyResults?.hasMore == true {
                            Text("Narrow your search to see more matches.").font(.footnote).foregroundStyle(.secondary)
                        }
                    } else if model.connection != .connected || (query.isEmpty && model.incomplete) {
                        connectionRow
                    } else if historyFailed {
                        Button("Retry search") { historyAttempt += 1 }.frame(minHeight: 44)
                    } else {
                        ProgressView(query.isEmpty ? "Loading conversations…" : "Searching…").padding(.vertical, 8)
                    }
                }
            }
            // Voice chats are ordinary chats: they are in this list, not in a
            // separate Voice History.
        }
        .task(id: model.connection == .connected) { await loadBookmarks() }
        .task(id: WorkspaceRequest(connected: model.connection == .connected, attempt: workspaceAttempt)) {
            if model.connection == .connected { await loadWorkspaces() }
        }
        .task(id: WorkspaceRequest(connected: model.connection == .connected, attempt: projectsAttempt)) {
            if model.connection == .connected { await loadProjects() }
        }
        .task(id: HistoryRequest(query: query, attempt: historyAttempt, connected: model.connection == .connected)) {
            historyResults = nil
            historyFailed = false
            guard !query.isEmpty, let api = chatAPI() else { return }
            do {
                try await Task.sleep(nanoseconds: 250_000_000)
                let result = try await api.list(search: query)
                if !Task.isCancelled { historyResults = result }
            } catch {
                if !Task.isCancelled { historyFailed = true }
            }
        }
    }

    private struct KnowledgeAppsRequest: Equatable {
        let connected: Bool
        let notes: Int
    }

    private struct WorkspaceRequest: Equatable {
        let connected: Bool
        let attempt: Int
    }

    /// Projects sit at the top of the panel: a collapsible list, each project
    /// opening to its chats. Creating one only asks for a name.
    private var projectsSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { projectsExpanded.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Text("Projects").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .rotationEffect(.degrees(projectsExpanded ? 90 : 0))
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .frame(minHeight: 36)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("hub.projects.toggle")
                .accessibilityLabel(projectsExpanded ? "Projects, expanded" : "Projects, collapsed")
                Button {
                    newProjectName = ""
                    newProjectOpen = true
                } label: {
                    Image(systemName: "plus").font(.footnote.weight(.semibold)).frame(width: 44, height: 36)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("hub.projects.new")
                .accessibilityLabel("New project")
                .disabled(projectBusy || model.connection != .connected)
            }
            .padding(.top, 8)
            if projectsExpanded {
                if let projectError {
                    Text(projectError).font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 10)
                    Button("Retry") { projectsAttempt += 1 }.font(.footnote).frame(minHeight: 44).padding(.horizontal, 10)
                }
                if let projects {
                    if projects.isEmpty {
                        Button {
                            newProjectName = ""
                            newProjectOpen = true
                        } label: {
                            Label("New project", systemImage: "folder.badge.plus")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 10)
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                    }
                    ForEach(projects) { project in projectRow(project) }
                } else if projectError == nil && model.connection == .connected {
                    ProgressView().padding(.horizontal, 10).frame(minHeight: 44)
                }
            }
        }
    }

    private func projectRow(_ project: HubProject) -> some View {
        let open = expandedProjects.contains(project.id)
        let chats = project.sessionIds.filter { !archivedSessions.contains($0) }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        if open { expandedProjects.remove(project.id) } else { expandedProjects.insert(project.id) }
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: open ? "folder.fill" : "folder")
                            .font(.caption)
                            .foregroundStyle(accent)
                            .frame(width: 18)
                        Text(project.name).font(.subheadline.weight(.medium)).lineLimit(1)
                        Spacer()
                        if !chats.isEmpty {
                            Text("\(chats.count)").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("hub.project.\(project.id)")
                .accessibilityLabel("\(project.name), \(chats.count) chats")
                Menu {
                    Button { Task { await newChat(projectID: project.id) } } label: {
                        Label("New chat in project", systemImage: "square.and.pencil")
                    }
                    Button { closePanel(); projectToEdit = project } label: {
                        Label("Instructions and note", systemImage: "doc.text")
                    }
                    Button(role: .destructive) { projectToRemove = project } label: {
                        Label("Remove project", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis").frame(width: 44, height: 44)
                }
                .disabled(projectBusy)
                .accessibilityLabel("Options for \(project.name)")
            }
            if open {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(chats, id: \.self) { id in
                        historyRow(workspaceChats[id] ?? HubConversationChoice(sessionId: id, title: "Untitled conversation", updatedAt: 0))
                    }
                    Button { Task { await newChat(projectID: project.id) } } label: {
                        Label("New chat in project", systemImage: "plus")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .disabled(creatingChat || projectBusy)
                }
                .padding(.leading, 14)
            }
        }
    }

    private func loadProjects() async {
        guard let api = chatAPI() else { if projects == nil { projects = [] }; return }
        do {
            let snapshot = try await api.projects()
            guard !Task.isCancelled, chatAPI() === api else { return }
            projects = snapshot.projects
            projectError = nil
            // Chats only listed under a project still need their titles.
            let missing = snapshot.projects.flatMap(\.sessionIds).filter { workspaceChats[$0] == nil }
            if !missing.isEmpty, let titles = try? await api.workspaceChatTitles(), chatAPI() === api {
                workspaceChats.merge(titles) { cached, _ in cached }
            }
        } catch {
            if !Task.isCancelled && chatAPI() === api {
                projectError = "Projects need HUB 1.10.18 or newer on your PC."
            }
        }
    }

    @discardableResult
    private func changeProjects(_ change: HubProjectChange) async throws -> HubProjectsSnapshot? {
        guard !projectBusy, let api = chatAPI() else { return nil }
        projectBusy = true
        defer { projectBusy = false }
        do {
            let snapshot = try await api.changeProject(change)
            guard chatAPI() === api else { return nil }
            projects = snapshot.projects
            projectError = nil
            return snapshot
        } catch {
            if chatAPI() === api { projectError = "Could not update projects. Check the connection and try again." }
            throw error
        }
    }

    private func createProject(_ name: String) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let snapshot = try? await changeProjects(.create(name: trimmed)),
              let created = snapshot.projects.first else { return }
        projectsExpanded = true
        expandedProjects.insert(created.id)
    }

    private func loadWorkspaces() async {
        guard let api = chatAPI() else { return }
        workspaceError = nil
        do {
            let snapshot = try await api.workspaces()
            let items = snapshot.items
            guard !Task.isCancelled, chatAPI() === api, !workspaceBusy else { return }
            workspaces = items
            archivedSessions = Set(snapshot.archivedSessionIds)
            // Titles are a nicety: the workspaces stay listed if they fail.
            var known = Dictionary(model.conversations?.map { ($0.sessionId, $0) } ?? [], uniquingKeysWith: { a, _ in a })
            known.merge(workspaceChats) { _, cached in cached }
            workspaceChats = known
            if items.contains(where: { $0.sessionIds.contains { known[$0] == nil } }),
               let titles = try? await api.workspaceChatTitles() {
                guard !Task.isCancelled, chatAPI() === api else { return }
                workspaceChats = titles
            }
        } catch {
            if !Task.isCancelled && chatAPI() === api { workspaceError = "Could not refresh workspaces." }
        }
    }

    private func archiveSession(_ id: String) async {
        guard !workspaceBusy, let api = chatAPI() else { return }
        workspaceBusy = true
        defer { workspaceBusy = false }
        do {
            let archived = try await api.archiveWorkspaceSession(id)
            guard chatAPI() === api else { return }
            archivedSessions = archived
            workspaceAttempt += 1
        } catch {
            if chatAPI() === api { workspaceError = "Could not confirm the archive. Refresh workspaces to check." }
        }
    }

    /// Pinned chats sit on top only when there are some; pin and unpin from a row's long-press menu.
    @ViewBuilder private var pinnedHistory: some View {
        if let bookmarks {
            let byID = Dictionary((model.conversations ?? []).map { ($0.sessionId, $0) }, uniquingKeysWith: { first, _ in first })
            let visible = bookmarks.sessionIds.filter { !archivedSessions.contains($0) }
            if !visible.isEmpty {
                historySectionLabel("Pinned")
                ForEach(visible, id: \.self) { id in
                    historyRow(byID[id] ?? HubConversationChoice(sessionId: id, title: "Pinned conversation", updatedAt: 0))
                }
            }
        }
        if bookmarksError {
            Button("Retry loading pinned chats") { Task { await loadBookmarks() } }
                .font(.footnote)
                .frame(minHeight: 44)
        }
    }

    private struct HistoryGroup: Identifiable {
        let title: String
        let chats: [HubConversationChoice]
        var id: String { title }
    }

    private func historyGroups(_ chats: [HubConversationChoice]) -> [HistoryGroup] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        let week = calendar.date(byAdding: .day, value: -7, to: today) ?? today
        var buckets: [[HubConversationChoice]] = [[], [], [], []]
        for chat in chats {
            let date = Date(timeIntervalSince1970: chat.updatedAt / 1_000)
            let index = chat.updatedAt <= 0 ? 3 : date >= today ? 0 : date >= yesterday ? 1 : date >= week ? 2 : 3
            buckets[index].append(chat)
        }
        let titles = ["Today", "Yesterday", "Previous 7 days", "Earlier"]
        return titles.indices.compactMap { index in
            buckets[index].isEmpty ? nil : HistoryGroup(title: titles[index], chats: buckets[index])
        }
    }

    private func historySectionLabel(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.top, 14)
            .padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private func historyTime(_ updatedAt: Double) -> String? {
        guard updatedAt > 0 else { return nil }
        let date = Date(timeIntervalSince1970: updatedAt / 1_000)
        if Calendar.current.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
        if Calendar.current.isDateInYesterday(date) { return String(localized: "Yesterday") }
        return date.formatted(.dateTime.day().month(.abbreviated))
    }

    private func historyRow(_ chat: HubConversationChoice) -> some View {
        let pinned = bookmarks?.sessionIds.contains(chat.sessionId) == true
        return HStack(spacing: 6) {
            Button { showChat(chat) } label: {
                HStack(spacing: 10) {
                    Image(systemName: pinned ? "pin.fill" : "bubble.left")
                        .font(.caption)
                        .foregroundStyle(pinned ? accent : HubWorkspacePalette.muted)
                        .frame(width: 18)
                    Text(chat.title)
                        .font(.subheadline)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let time = historyTime(chat.updatedAt) {
                        Text(time).font(.caption2).foregroundStyle(.secondary).fixedSize()
                    }
                }
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("hub.history.\(chat.sessionId)")
            .accessibilityLabel(pinned ? "\(chat.title), pinned" : chat.title)
            .accessibilityAction(named: pinned ? "Unpin" : "Pin") {
                Task { await setPinned(chat.sessionId, pinned: !pinned) }
            }
            .contextMenu {
                if bookmarks != nil {
                    Button { Task { await setPinned(chat.sessionId, pinned: !pinned) } } label: {
                        Label(pinned ? "Unpin" : "Pin to top", systemImage: pinned ? "pin.slash" : "pin")
                    }
                    .disabled(bookmarksBusy)
                }
                if let projects, !projects.isEmpty {
                    let current = projects.first { $0.sessionIds.contains(chat.sessionId) }
                    Menu {
                        ForEach(projects.filter { $0.id != current?.id }) { project in
                            Button(project.name) { Task { try? await changeProjects(.add(id: project.id, sessionID: chat.sessionId)) } }
                        }
                    } label: {
                        Label(current == nil ? "Add to project" : "Move to project", systemImage: "folder")
                    }
                    .disabled(projectBusy)
                    if current != nil {
                        Button { Task { try? await changeProjects(.detach(sessionID: chat.sessionId)) } } label: {
                            Label("Remove from project", systemImage: "folder.badge.minus")
                        }
                        .disabled(projectBusy)
                    }
                }
                Button(role: .destructive) { sessionToArchive = chat } label: {
                    Label("Archive conversation", systemImage: "archivebox")
                }
                .disabled(workspaceBusy)
            }
        }
        .buttonStyle(.plain)
        .disabled(model.connection != .connected)
    }

    private func loadBookmarks() async {
        guard !bookmarksBusy, let api = chatAPI() else { return }
        bookmarksBusy = true
        defer { bookmarksBusy = false }
        do {
            let value = try await api.chatBookmarks()
            if !Task.isCancelled { bookmarks = value; bookmarksError = false }
        } catch {
            if !Task.isCancelled { bookmarksError = true }
        }
    }

    private func setPinned(_ id: String, pinned: Bool) async {
        guard !bookmarksBusy, let api = chatAPI() else { return }
        bookmarksBusy = true
        defer { bookmarksBusy = false }
        do {
            let value = try await api.setChatPinned(sessionID: id, pinned: pinned)
            guard chatAPI() === api else { return }
            bookmarks = value
            bookmarksError = false
        } catch {
            if chatAPI() === api { bookmarksError = true }
        }
    }

    private func newChat(projectID: String? = nil, action: HubNativeChatRequest.ComposerAction? = nil) async {
        guard !model.sending, !creatingChat, let api = chatAPI() else { return }
        // Started from Home or from the drawer over a chat; give up if the user opens another chat meanwhile.
        let startedIn = selectedChat?.request.id
        creatingChat = true
        let initialDraft = action == nil ? "" : model.draft
        defer { creatingChat = false }
        do {
            let id = try await api.createChat()
            guard chatAPI() === api else { return }
            if let projectID {
                // The chat joins the project before its first message, so its
                // first reply already sees the project's instructions and note.
                let snapshot = try await api.changeProject(.add(id: projectID, sessionID: id))
                guard chatAPI() === api else { return }
                projects = snapshot.projects
                workspaceChats[id] = HubConversationChoice(sessionId: id, title: "New chat", updatedAt: Date().timeIntervalSince1970 * 1_000)
            }
            guard selectedChat?.request.id == startedIn else { return }
            if action != nil, model.draft == initialDraft { model.draft = "" }
            showChat(HubNativeChatRequest(choice: HubConversationChoice(sessionId: id, title: "New chat", updatedAt: 0),
                                          initialDraft: initialDraft, composerAction: action))
        } catch {
            if chatAPI() === api {
                if projectID != nil { projectError = "Could not open a chat in this project." }
                else { model.sendError = "Could not open a new conversation. Try again when connected." }
            }
        }
    }

    private func updateChatTitle(_ id: String, name: String) {
        let choice = HubConversationChoice(sessionId: id, title: name, updatedAt: Date().timeIntervalSince1970 * 1_000)
        if let recent = model.conversations, recent.contains(where: { $0.sessionId == id }) {
            model.conversations = recent.map { $0.sessionId == id ? choice : $0 }
        }
        workspaceChats[id] = choice
    }

    private struct HistoryRequest: Equatable {
        let query: String
        let attempt: Int
        let connected: Bool
    }

    private func showKnowledge() {
        dismissKeyboard {
            closePanel()
            knowledgeOpen = true
        }
    }

    private enum ActivityDestination {
        case record(String)
        case conversation(String)
    }

    private func openActivityDestination() {
        let destination = activityDestination
        activityDestination = nil
        switch destination {
        case .record(let id): selectKnowledgeNode(id)
        case .conversation(let id): openChat(id)
        case nil: break
        }
    }

    private func showChat(_ chat: HubConversationChoice) {
        showChat(HubNativeChatRequest(choice: chat))
    }

    private func showChat(_ request: HubNativeChatRequest) {
        guard let api = chatAPI() else { return }
        dismissKeyboard {
            closePanel()
            knowledgeOpen = false
            tasksOpen = false
            usageOpen = false
            settingsOpen = false
            plannerOpen = false
            plannerEditor = nil
            knowledgeActivityOpen = false
            selectedChat = (request, api)
        }
    }

    private func clearKnowledgeSelection() {
        selectedNoteID = nil
        selectedNote = nil
        selectedKnowledgeSource = nil
        knowledgeForgetOpen = false
        noteLoadFailed = false
        noteEditing = false
        noteDraft = ""
        noteSaveFailed = false
    }

    private func selectKnowledgeNode(_ id: String) {
        showKnowledge()
        selectedNoteID = id
        selectedNote = nil
        noteLoadFailed = false
        noteAttempt += 1
    }

    private var knowledgeManageMenu: some View {
        Menu {
            Button("Domains") { knowledgeDomainsOpen = true }
            Button("Backups") { knowledgeBackupsOpen = true }
            Button("Conversation archives") { knowledgeArchivesOpen = true }
            Button("Skills") { knowledgeSkillsOpen = true }
            Button("Attachments") { knowledgeAssetsOpen = true }
        } label: {
            Image(systemName: "ellipsis.circle").frame(minWidth: 44, minHeight: 36)
        }
        .accessibilityLabel("Manage Knowledge")
        .disabled(model.connection != .connected)
    }

    private func knowledgeScreen(pushed: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if !pushed { HStack {
                if selectedNoteID != nil {
                    Button(action: clearKnowledgeSelection) { Label("Knowledge", systemImage: "chevron.left") }
                        .disabled(noteSaving || noteEditing)
                } else {
                    Text("Knowledge").font(.headline).accessibilityAddTraits(.isHeader)
                    Menu {
                        Button("Domains") { knowledgeDomainsOpen = true }
                        Button("Backups") { knowledgeBackupsOpen = true }
                        Button("Conversation archives") { knowledgeArchivesOpen = true }
                        Button("Skills") { knowledgeSkillsOpen = true }
                        Button("Attachments") { knowledgeAssetsOpen = true }
                    } label: {
                        Image(systemName: "ellipsis").frame(width: 44, height: 36)
                    }
                    .accessibilityLabel("Manage Knowledge")
                    .disabled(model.connection != .connected)
                }
                Spacer()
                Button("Done") { knowledgeOpen = false }.disabled(noteSaving || noteEditing)
            } }
            if let id = selectedNoteID {
                Group {
                    if let note = selectedNote {
                        knowledgeNote(note)
                    } else if noteLoadFailed {
                        Button("Retry loading note") { noteLoadFailed = false; noteAttempt += 1 }
                    } else {
                        ProgressView("Loading note…")
                    }
                }
                .task(id: noteAttempt) {
                    do {
                        let note = try await readKnowledgeNote(id)
                        if !Task.isCancelled, selectedNoteID == id { selectedNote = note }
                    } catch {
                        if !Task.isCancelled, selectedNoteID == id { noteLoadFailed = true }
                    }
                }
            } else if let graph = model.knowledge {
                knowledgeOverview(graph)
            } else {
                connectionRow
                if model.connection == .connected && !model.refreshing && !model.incomplete {
                    Button("Load Knowledge", action: connect)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, pushed ? 4 : 18)
        .padding(.bottom, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(.primary)
        .tint(accent)
        .hubBackdrop()
        .interactiveDismissDisabled(noteSaving || noteEditing)
        .navigationTitle("Knowledge")
        .navigationBarTitleDisplayMode(.inline)
        // A note opened inside Knowledge has its own way back to the overview.
        .navigationBarBackButtonHidden(selectedNoteID != nil || noteSaving || noteEditing)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                if selectedNoteID != nil {
                    Button(action: clearKnowledgeSelection) { Label("Knowledge", systemImage: "chevron.left").labelStyle(.titleAndIcon) }
                        .disabled(noteSaving || noteEditing)
                }
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                if selectedNoteID == nil { knowledgeManageMenu }
            }
        }
        .hubPage(isPresented: $knowledgeDomainsOpen) { pushed in
            if let api = chatAPI() {
                HubKnowledgeDomainsView(api: api, pushed: pushed, changed: refreshKnowledgeGraph, openNote: { id in
                    knowledgeDomainsOpen = false
                    selectKnowledgeNode(id)
                })
            }
        }
        .hubPage(isPresented: $knowledgeBackupsOpen) { pushed in
            if let api = chatAPI() { HubKnowledgeBackupsView(api: api, pushed: pushed) }
        }
        .hubPage(isPresented: $knowledgeArchivesOpen) { pushed in
            if let api = chatAPI() { HubKnowledgeArchivesView(api: api, pushed: pushed, changed: refreshKnowledgeGraph) }
        }
        .hubPage(isPresented: $knowledgeSkillsOpen) { pushed in
            if let api = chatAPI() { HubKnowledgeSkillsView(api: api, pushed: pushed, changed: refreshKnowledgeGraph) }
        }
        .hubPage(isPresented: $knowledgeAssetsOpen) { pushed in
            if let api = chatAPI() {
                HubKnowledgeAssetsView(api: api, note: selectedNote, pushed: pushed) { updated in
                    if let updated, selectedNoteID == updated.id { selectedNote = updated }
                    await refreshKnowledgeGraph()
                }
            }
        }
        .hubPage(isPresented: $knowledgeConnectionsOpen) { pushed in
            if let api = chatAPI(), let note = selectedNote {
                HubKnowledgeConnectionsView(api: api, note: note, pushed: pushed) { id in
                    knowledgeConnectionsOpen = false
                    selectKnowledgeNode(id)
                }
            }
        }
        .hubPage(item: $selectedKnowledgeSource) { source, pushed in
            if let api = chatAPI() { HubKnowledgeOriginalSourceView(api: api, source: source, pushed: pushed) }
        }
        .sheet(isPresented: $knowledgeForgetOpen) {
            if let api = chatAPI(), let note = selectedNote {
                HubKnowledgeForgetView(api: api, note: note) { updated in
                    if selectedNoteID == updated.id, chatAPI() === api { selectedNote = updated }
                    await refreshKnowledgeGraph()
                }
            }
        }
    }

    private func refreshKnowledgeGraph() async {
        guard let api = chatAPI() else { return }
        do {
            let graph = try await api.knowledge()
            guard chatAPI() === api else { return }
            model.knowledge = graph
            knowledgeRefreshError = false
        } catch {
            if chatAPI() === api { knowledgeRefreshError = true }
        }
    }

    private func knowledgeNote(_ note: HubKnowledgeNote) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(note.title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                if noteEditing {
                    Button("Cancel") { noteEditing = false; noteSaveFailed = false }.disabled(noteSaving)
                    Button("Save") { Task { await saveNote(note) } }.disabled(noteSaving || noteDraft == note.content || noteSaveFailed)
                } else if note.kind != "conversation", note.protected != true, note.hash != nil {
                    Button("Edit") { noteDraft = note.content; noteEditing = true }
                    Button { knowledgeAssetsOpen = true } label: { Image(systemName: "paperclip").frame(minWidth: 44, minHeight: 44) }
                        .accessibilityLabel("Attach file to note")
                        .disabled(model.connection != .connected)
                    Menu {
                        Button("Forget a passage", role: .destructive) { knowledgeForgetOpen = true }
                    } label: { Image(systemName: "ellipsis").frame(minWidth: 44, minHeight: 44) }
                    .accessibilityLabel("Note actions")
                    .disabled(model.connection != .connected)
                }
            }
            if noteEditing {
                TextEditor(text: $noteDraft).disabled(noteSaving).accessibilityLabel("Note content")
                if noteSaving { ProgressView("Saving…") }
                if noteSaveFailed {
                    Text("Could not confirm the save. Copy your draft before reopening this note to check the saved version.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if !note.pictureSessions.isEmpty, let api = chatAPI() {
                            HubConversationPicturesStrip(api: api, sessionIDs: note.pictureSessions)
                        }
                        HubMarkdownText(source: note.content)
                        noteFiles(note.content)
                        Button {
                            knowledgeConnectionsOpen = true
                        } label: {
                            Label("Connections and sources", systemImage: "point.3.connected.trianglepath.dotted")
                        }
                        .frame(minHeight: 44)
                        if model.knowledge?.nodes.contains(where: { $0.id == note.id }) == true {
                            Button {
                                knowledgeLocalCenter = note.id
                                knowledgeFocusedDomain = nil
                                knowledgeTab = .graph
                                clearKnowledgeSelection()
                            } label: { Label("Local graph", systemImage: "point.3.connected.trianglepath.dotted") }
                            .frame(minHeight: 44)
                        }
                        knowledgeLinks("Links", nodes: note.links ?? [])
                        knowledgeLinks("Backlinks", nodes: note.backlinks ?? [])
                        knowledgeSources(note.sources ?? [])
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    /// Files a note links to (an HTML game, a document, an image), opened inside HUB.
    @ViewBuilder private func noteFiles(_ content: String) -> some View {
        let files = HubKnowledgeAttachmentLink.find(in: content)
        if !files.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Files").font(.subheadline.bold()).foregroundStyle(.secondary)
                ForEach(files) { file in
                    Button { Task { await openNoteFile(file) } } label: {
                        HStack(spacing: 12) {
                            Image(systemName: file.isHTML ? "play.rectangle.fill" : "doc.fill")
                                .font(.title3).foregroundStyle(accent)
                                .frame(width: 40, height: 40)
                                .background(accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(file.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                                Text(file.isHTML ? "Open and run in HUB" : "Open in HUB").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 4)
                            if noteFileBusy == file.id { ProgressView() } else { Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary) }
                        }
                        .padding(10)
                        .background(card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(noteFileBusy != nil || model.connection != .connected)
                    .accessibilityIdentifier("hub.knowledge.file.\(file.fileName)")
                }
                if noteFileFailed {
                    Text("Could not open this file. Check the connection and try again.").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .hubPage(item: $openedNoteFile) { file, pushed in
                HubNavigation(pushed: pushed) {
                    HubKnowledgeFilePreview(name: file.asset.name, mediaType: file.asset.mediaType, data: file.data)
                        .navigationTitle(file.asset.name)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { if !pushed { Button("Done") { openedNoteFile = nil } } }
                            ToolbarItem(placement: .primaryAction) { HubShareFileButton(bytes: file.data, name: file.asset.name, label: "Share or save file") }
                        }
                }
            }
        }
    }

    private func openNoteFile(_ file: HubKnowledgeAttachmentLink) async {
        guard noteFileBusy == nil, let api = chatAPI() else { return }
        noteFileBusy = file.id
        noteFileFailed = false
        defer { noteFileBusy = nil }
        do {
            guard let asset = file.asset(in: try await api.knowledgeAssets()) else { throw HubAttachmentError.invalidResponse }
            let data = try await api.knowledgeAssetBytes(asset)
            openedNoteFile = HubOpenedKnowledgeFile(asset: asset, data: data)
        } catch {
            noteFileFailed = true
        }
    }

    @ViewBuilder private func knowledgeLinks(_ title: String, nodes: [HubHomeKnowledge.Node]) -> some View {
        if !nodes.isEmpty {
            DisclosureGroup(title) {
                ForEach(nodes, id: \.id) { node in
                    Button(node.title ?? "Knowledge record") { selectKnowledgeNode(node.id) }
                        .frame(minHeight: 44)
                }
            }
        }
    }

    @ViewBuilder private func knowledgeSources(_ sources: [HubKnowledgeNote.Source]) -> some View {
        if !sources.isEmpty {
            DisclosureGroup("Sources") {
                ForEach(sources.indices, id: \.self) { index in
                    let source = sources[index]
                    VStack(alignment: .leading, spacing: 5) {
                        Button {
                            if let id = source.conversationId { selectKnowledgeNode(id) }
                            else { selectedKnowledgeSource = source }
                        } label: {
                            Label(source.channel.capitalized, systemImage: "doc.text.magnifyingglass").frame(minHeight: 44)
                        }
                        let time = source.evidence?.occurredAt ?? source.completedAt
                        if time.isFinite, time > 0 {
                            Text(Date(timeIntervalSince1970: time / 1000).formatted()).font(.caption).foregroundStyle(.secondary)
                        }
                        if let reason = source.reason { Text(reason).font(.footnote) }
                        if let quote = source.evidence?.quote { Text(quote).italic().font(.footnote).textSelection(.enabled) }
                    }
                }
            }
        }
    }

    private func saveNote(_ note: HubKnowledgeNote) async {
        guard !noteSaving, let api = chatAPI() else { return }
        noteSaving = true
        defer { noteSaving = false }
        do {
            let saved = try await api.saveKnowledgeNote(note, content: noteDraft)
            guard selectedNoteID == note.id else { return }
            selectedNote = saved
            noteEditing = false
            noteSaveFailed = false
        } catch {
            if selectedNoteID == note.id { noteSaveFailed = true }
        }
    }

    private func knowledgeOverview(_ graph: HubHomeKnowledge) -> some View {
        let query = knowledgeQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let api = chatAPI()
        let neighborhood = knowledgeLocalCenter.flatMap { graph.neighborhood(of: $0) }
        let domainGraph = knowledgeFocusedDomain.flatMap { graph.graphForDomain($0) }
        let graphToShow = neighborhood ?? domainGraph ?? graph
        let graphScope: HubKnowledgeGraphView.Scope = knowledgeFocusedDomain == HubKnowledgeLayout.archiveID && domainGraph != nil
            ? .archive : neighborhood != nil || domainGraph != nil ? .all : knowledgeScope
        let search = KnowledgeSearch(query: query, scope: knowledgeScope, retry: knowledgeSearchRetry, apiID: api.map { ObjectIdentifier($0) })
        let response = knowledgeSearchResponse.flatMap { $0.request == search ? $0 : nil }
        let records = (query.isEmpty ? (knowledgeTab == .graph ? graphToShow.nodes : graph.nodes) : response?.nodes ?? [])
            .filter { (query.isEmpty && knowledgeTab == .graph ? graphScope : knowledgeScope).includes($0) }
        return ScrollView(.vertical, showsIndicators: true) {
            LazyVStack(alignment: .leading, spacing: 8) {
                if knowledgeRefreshError {
                    Button("Retry refreshing Knowledge") { Task { await refreshKnowledgeGraph() } }
                        .font(.footnote).frame(minHeight: 44)
                }
                Picker("Knowledge view", selection: $knowledgeTab) {
                    Text("Graph").tag(KnowledgeTab.graph)
                    Text("Records").tag(KnowledgeTab.records)
                }
                .pickerStyle(.segmented)
                Picker("Knowledge scope", selection: $knowledgeScope) {
                    ForEach(HubKnowledgeGraphView.Scope.allCases) { scope in Text(scope.rawValue).tag(scope) }
                }
                .pickerStyle(.segmented)
                if knowledgeTab == .graph {
                    knowledgeGraphSection(graph, displayed: graphToShow, neighborhood: neighborhood,
                                          domainGraph: domainGraph, scope: graphScope)
                }
                TextField("Find records", text: $knowledgeQuery).hubSearchField().submitLabel(.search)
                if query.utf16.count > 200 {
                    Text("Use 200 characters or fewer.").foregroundStyle(.secondary)
                } else if !query.isEmpty, let response, response.nodes == nil {
                    Button("Retry searching Knowledge") { knowledgeSearchRetry += 1 }
                } else if response == nil && !query.isEmpty {
                    ProgressView("Searching Knowledge…")
                } else if records.isEmpty {
                    Text("No matching records").foregroundStyle(.secondary)
                }
                ForEach(records, id: \.id) { node in
                    Button { selectKnowledgeNode(node.id) } label: {
                        HStack {
                            Text(node.title ?? "Untitled").lineLimit(2)
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("hub.knowledge.record.\(node.id)")
                    Divider()
                }
            }
        }
        .task(id: search) { await searchKnowledge(search, api: api) }
    }

    private func knowledgeGraphSection(
        _ graph: HubHomeKnowledge, displayed: HubHomeKnowledge, neighborhood: HubHomeKnowledge?,
        domainGraph: HubHomeKnowledge?, scope: HubKnowledgeGraphView.Scope
    ) -> some View {
        let canFocus = neighborhood == nil && domainGraph == nil
        let domains = canFocus ? (graph.domains ?? []).filter { $0.status != "merged" } : []
        let onDomain: ((String) -> Void)? = canFocus ? { id in self.focusKnowledgeDomain(id) } : nil
        let canvas = HubKnowledgeGraphView(graph: displayed, height: 400, scope: scope, spatial: knowledgeSpatial,
                                           focusID: neighborhood == nil ? nil : knowledgeLocalCenter,
                                           selectDomain: onDomain, select: selectKnowledgeNode)
        let identity = [scope.rawValue, String(knowledgeSpatial), String(knowledgeLiving), knowledgeLocalCenter ?? "",
                        knowledgeFocusedDomain ?? "", String(knowledgeGraphReset)].joined(separator: "/")
        return VStack(alignment: .leading, spacing: 8) {
            knowledgeGraphHeader(graph, neighborhood: neighborhood, domainGraph: domainGraph)
            Group {
                if knowledgeLiving {
                    HubLivingBrainView(graph: displayed, height: 460, interactive: true, scope: scope,
                                       active: knowledgeOpen && !knowledgeDomainsOpen, nodeLimit: 420,
                                       openRecord: selectKnowledgeNode, openDomain: onDomain)
                        .background(Color(uiColor: HubWorkspacePalette.background).opacity(0.7), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                } else {
                    canvas
                }
            }
            .id(identity).overlay(alignment: .topTrailing) {
                knowledgeGraphMenu(domains: domains, canFocus: canFocus)
            }
            if canFocus, scope != .archive {
                // A legend that doubles as navigation: tap a domain to look inside it.
                let summary = HubKnowledgeLayout.summary(graph)
                if !summary.isEmpty {
                    HubKnowledgeDomainStrip(domains: summary, limit: 12) { id in focusKnowledgeDomain(id) }
                }
            }
        }
    }

    @ViewBuilder private func knowledgeGraphHeader(_ graph: HubHomeKnowledge, neighborhood: HubHomeKnowledge?,
                                                  domainGraph: HubHomeKnowledge?) -> some View {
        if let center = knowledgeLocalCenter, let neighborhood {
            let title = neighborhood.nodes.first { $0.id == center }?.title ?? "Local graph"
            knowledgeScopeHeader(title: title, identifier: "hub.knowledge.leave-local-graph") { knowledgeLocalCenter = nil }
            if neighborhood.edges.isEmpty {
                Text("This record has no connections yet.").font(.footnote).foregroundStyle(.secondary)
            }
        }
        if let domain = knowledgeFocusedDomain, let domainGraph {
            knowledgeScopeHeader(title: domainTitle(domain, in: graph), identifier: "hub.knowledge.leave-domain") { knowledgeFocusedDomain = nil }
            if domainGraph.nodes.isEmpty {
                Text("No records in this domain.").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func knowledgeScopeHeader(title: String, identifier: String, close: @escaping () -> Void) -> some View {
        HStack {
            Button(action: close) { Label("All knowledge", systemImage: "chevron.left") }
                .accessibilityIdentifier(identifier)
            Spacer()
            Text(title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    private var knowledgeGraphModeName: String {
        knowledgeLiving ? "Brain" : knowledgeSpatial ? "3D" : "2D"
    }

    private func knowledgeGraphMenu(domains: [HubHomeKnowledge.Domain], canFocus: Bool) -> some View {
        Menu {
            Button("Brain") { knowledgeLiving = true }
            Button("2D") { knowledgeLiving = false; knowledgeSpatial = false }
            Button("3D") { knowledgeLiving = false; knowledgeSpatial = true }
            Button("Reset view") { knowledgeGraphReset += 1 }
            Button("Refresh graph") { Task { await refreshKnowledgeGraph() } }
            if canFocus {
                Section("Focus domain") {
                    ForEach(domains) { domain in Button(domain.title) { focusKnowledgeDomain(domain.id) } }
                    Button("Chat archive") { focusKnowledgeDomain(HubKnowledgeLayout.archiveID) }
                }
            }
        } label: {
            Text(knowledgeGraphModeName).font(.caption.weight(.semibold))
                .padding(.horizontal, 12)
                .frame(minWidth: 44, minHeight: 36)
                .hubGlass(Capsule(), interactive: true)
                .frame(minHeight: 44)
        }
        .padding(6)
        .accessibilityLabel("Graph view")
        .accessibilityValue(knowledgeGraphModeName)
    }

    private func domainTitle(_ id: String, in graph: HubHomeKnowledge) -> String {
        if id == HubKnowledgeLayout.archiveID { return "Chat archive" }
        return graph.domains?.first { $0.id == id }?.title ?? "Domain"
    }

    private func focusKnowledgeDomain(_ id: String) {
        knowledgeLocalCenter = nil
        knowledgeFocusedDomain = id
    }

    private enum KnowledgeTab { case graph, records }

    private struct KnowledgeSearch: Equatable {
        let query: String
        let scope: HubKnowledgeGraphView.Scope
        let retry: Int
        let apiID: ObjectIdentifier?
    }

    private struct KnowledgeSearchResponse {
        let request: KnowledgeSearch
        let nodes: [HubHomeKnowledge.Node]?
    }

    private func searchKnowledge(_ search: KnowledgeSearch, api: HubConversationAPI?) async {
        guard !Task.isCancelled, !search.query.isEmpty, search.query.utf16.count <= 200 else { return }
        guard let api else {
            knowledgeSearchResponse = KnowledgeSearchResponse(request: search, nodes: nil)
            return
        }
        let scope: HubHomeKnowledge.SearchScope = search.scope == .all ? .all : search.scope == .notes ? .brain : .archive
        do {
            try await Task.sleep(nanoseconds: 250_000_000)
            let records = try await api.searchKnowledge(search.query, scope: scope)
            if !Task.isCancelled, chatAPI() === api {
                knowledgeSearchResponse = KnowledgeSearchResponse(request: search, nodes: records)
            }
        } catch {
            if !Task.isCancelled, chatAPI() === api {
                knowledgeSearchResponse = KnowledgeSearchResponse(request: search, nodes: nil)
            }
        }
    }

    @ViewBuilder private var connectionRow: some View {
        switch model.connection {
        case .connected:
            if model.refreshing {
                Text("Updating your workspace…").font(.footnote).foregroundStyle(.secondary)
            } else if model.incomplete {
                Button("Retry loading workspace data", action: connect).font(.footnote)
            }
        case .connecting:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Connecting to HUB…")
            }
            .font(.footnote).foregroundStyle(.secondary)
            .accessibilityIdentifier("hub.home.connecting")
        case .needsSetup, .signInRequired, .unavailable:
            let title = model.connection == .needsSetup ? "Connect to HUB"
                : model.connection == .signInRequired ? "Sign in to HUB" : "Reconnect"
            Button(action: connect) { Label(title, systemImage: "arrow.clockwise") }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("hub.home.connection")
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let error = model.sendError {
                Text(error).font(.footnote).foregroundStyle(.secondary)
            }
            if let notice = dictation.notice {
                Text(notice).font(.footnote).foregroundStyle(.secondary)
                    .accessibilityIdentifier("hub.home.dictation.notice")
            }
            if let id = model.uncertainChat {
                Button("Open conversation to check") { dismissKeyboard { openChat(id) } }
                    .font(.footnote)
                    .disabled(model.connection != .connected)
            }
            HStack(alignment: .bottom, spacing: 3) {
                HubComposerField(text: $model.draft, focus: $composerFocused, identifier: "hub.home.draft", live: dictation.isActive) {
                    if canSend {
                        dictation.cancel()
                        dismissKeyboard(then: send)
                    }
                }
                .submitLabel(.send)
                .disabled(model.sending || creatingChat)
                .padding(.leading, 12)
                // While voice typing only the microphone (to stop) and Send stay.
                if !dictation.isActive {
                Menu {
                    startChatAction("Commands & skills", icon: "terminal", action: .commands)
                    startChatAction("Files", icon: "paperclip", action: .files)
                    startChatAction("Photos", icon: "photo", action: .photos)
                    startChatAction("Research…", icon: "magnifyingglass", action: .research)
                    startChatAction("Research tasks", icon: "list.bullet.rectangle", action: .researchTasks)
                    startChatAction("Instructions", icon: "doc.text", action: .instructions)
                } label: {
                    Image(systemName: "plus").frame(width: 44, height: 44)
                }
                .accessibilityLabel("More actions")
                .disabled(model.connection != .connected || model.sending || creatingChat || model.uncertainChat != nil)
                }
                HubDictationButton(dictation: dictation, identifier: "hub.home.dictate") {
                    if !dictation.isActive { dictationBase = model.draft }
                    dictation.toggle(api: chatAPI())
                }
                .disabled(!dictation.isActive && (model.sending || creatingChat || model.hasActiveVoice))
                if !dictation.isActive {
                    Button {
                        dictation.cancel()
                        dismissKeyboard(then: voice)
                    } label: {
                        Image(systemName: "waveform").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(model.hasActiveVoice ? "Open voice controls" : "Speak")
                }
                Button {
                    dictation.cancel()
                    dismissKeyboard(then: send)
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.body.weight(.bold))
                        .foregroundColor(canSend ? HubWorkspacePalette.onAccent : HubWorkspacePalette.muted)
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(canSend ? accent : accent.opacity(0.10)))
                        .frame(width: 44, height: 44)
                        .animation(.easeOut(duration: 0.15), value: canSend)
                }
                .accessibilityLabel("Send")
                .accessibilityIdentifier("hub.home.send")
                .disabled(!canSend)
            }
            .buttonStyle(.plain)
            .padding(5)
            .hubGlass(RoundedRectangle(cornerRadius: 26, style: .continuous))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .onReceive(dictation.$text) { spoken in
            if dictation.isActive { model.draft = HubDictationTranscript.join(dictationBase, spoken) }
        }
        .onDisappear { dictation.cancel() }
    }

    private func startChatAction(_ title: LocalizedStringKey, icon: String, action: HubNativeChatRequest.ComposerAction) -> some View {
        Button {
            hideKeyboard()
            Task { await newChat(action: action) }
        } label: { Label(title, systemImage: icon) }
    }

    private var canSend: Bool {
        model.connection == .connected && !model.sending && !creatingChat && model.uncertainChat == nil
            && !model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var canEditPlanner: Bool {
        model.connection == .connected && !model.plannerSaving
    }

    private func plannerEditorView(_ selection: PlannerEdit) -> some View {
        HubPlannerEditor(item: selection.item, kind: selection.kind, day: agendaDate, horizon: todoHorizon,
                         save: savePlannerItem, remove: removePlannerItem, openSource: { id in
                             plannerEditor = nil
                             plannerOpen = false
                             openChat(id)
                         })
    }

    private func personalPlanner(_ planner: HubHomePlanner) -> some View {
        let openTodos = planner.items.filter { !$0.deleted && $0.state == "open" && $0.kind == "todo" }
        let nearCount = openTodos.filter { ($0.horizon ?? "near") == "near" }.count
        let laterCount = openTodos.filter { $0.horizon == "later" }.count
        let todayEvents = planner.items.filter { !$0.deleted && $0.state == "open" && $0.kind == "event" && $0.occurs(on: Date()) }.count
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                plannerSwitcher(todos: openTodos.count, events: todayEvents)
                Spacer(minLength: 0)
                Button {
                    hideKeyboard()
                    plannerEditor = PlannerEdit(item: nil, kind: plannerTab == .agenda ? .event : .todo)
                } label: {
                    Image(systemName: "plus").font(.body.weight(.semibold)).frame(width: 40, height: 40)
                        .hubGlassCircle()
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(plannerTab == .agenda ? "Add event" : "Add to-do with details")
                .disabled(!canEditPlanner)
            }
            if plannerTab == .agenda {
                agendaView(planner)
            } else {
                todoList(planner, nearCount: nearCount, laterCount: laterCount)
            }
            if model.plannerSaving { ProgressView().accessibilityLabel("Saving to planner") }
            if let error = model.plannerError {
                Label(error, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange)
            }
        }
    }

    /// Agenda | To-dos as a pill switcher, with what each holds today.
    private func plannerSwitcher(todos: Int, events: Int) -> some View {
        HStack(spacing: 2) {
            ForEach(PlannerTab.allCases, id: \.self) { tab in
                let selected = plannerTab == tab
                Button {
                    hideKeyboard()
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { plannerTab = tab }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: tab == .agenda ? "calendar" : "checklist").font(.footnote.weight(.semibold))
                        Text(tab.title).font(.subheadline.weight(.semibold))
                        let count = tab == .agenda ? events : todos
                        if count > 0 {
                            Text(count.formatted()).font(.caption2.weight(.bold).monospacedDigit())
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Capsule().fill(selected ? HubWorkspacePalette.onAccent.opacity(0.18) : HubWorkspacePalette.border.opacity(0.1)))
                        }
                    }
                    .foregroundStyle(selected ? HubWorkspacePalette.onAccent : Color.primary.opacity(0.75))
                    .padding(.horizontal, 14)
                    .frame(minHeight: 40)
                    .background {
                        if selected {
                            Capsule().fill(accent).matchedGeometryEffect(id: "plannerTab", in: plannerNamespace)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(tab == .agenda ? "hub.planner.agenda" : "hub.planner.todos")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Capsule().fill(HubWorkspacePalette.border.opacity(0.07)))
        .frame(minHeight: 44)
    }

    /// Home's short view of the day: what is on today and tomorrow, the next
    /// special day, and the to-dos for soon. The full week opens from here.
    private func homeDay(_ planner: HubHomePlanner) -> some View {
        let calendar = Calendar.current
        let now = Date()
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now
        let open = planner.items.filter { !$0.deleted && $0.state == "open" && $0.kind == "event" }
        let order: (HubHomePlanner.Item, HubHomePlanner.Item) -> Bool = { ($0.start ?? "") < ($1.start ?? "") }
        let today = open.filter { $0.occurs(on: now) }.sorted(by: order)
        let next = open.filter { $0.occurs(on: tomorrow) }.sorted(by: order)
        let special = HubSpecialDays.upcoming(open, within: 30).first { !calendar.isDateInToday($0.date) && !calendar.isDateInTomorrow($0.date) }
        let todos = planner.items.filter { !$0.deleted && $0.state == "open" && $0.kind == "todo" && ($0.horizon ?? "near") == "near" }
            .sorted { ($0.date ?? "9999") < ($1.date ?? "9999") }
        return VStack(alignment: .leading, spacing: 10) {
            homeWeekStrip(open)
            if today.isEmpty && next.isEmpty {
                Text("Nothing planned for today or tomorrow.").font(.subheadline).foregroundStyle(.secondary)
            }
            if !today.isEmpty { homeDayGroup("Today", today) }
            if !next.isEmpty { homeDayGroup("Tomorrow", next) }
            if let special {
                Button {
                    agendaDate = special.date
                    plannerTab = .agenda
                    plannerOpen = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: special.symbol).font(.caption).foregroundStyle(HubSpecialDays.tint)
                        Text(special.title).font(.footnote).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(HubSpecialDays.countdown(to: special.date)).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10).frame(minHeight: 36)
                    .background(Capsule().fill(HubSpecialDays.tint.opacity(0.1)))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            if !todos.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(todos.prefix(3).enumerated()), id: \.element.id) { index, item in
                        if index > 0 { Divider().padding(.leading, 48) }
                        todoRow(item)
                    }
                }
                if todos.count > 3 {
                    Button("\(todos.count - 3) more to-dos") { plannerTab = .todos; plannerOpen = true }
                        .font(.footnote).foregroundStyle(accent).frame(minHeight: 36)
                }
            }
            quickTodo
            if let error = model.plannerError {
                Label(error, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange)
            }
        }
    }

    /// A slim week on Home: today in the accent, a dot for plans and a warm
    /// dot for special days. Swipe for other weeks; a day opens Your day there.
    private func homeWeekStrip(_ open: [HubHomePlanner.Item]) -> some View {
        let calendar = Calendar.current
        let days = weekDays(of: homeWeekStart)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(homeWeekStart.formatted(.dateTime.month(.wide).year()))
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                if !days.contains(where: { calendar.isDateInToday($0) }) {
                    Button("Today") { withAnimation(.easeInOut(duration: 0.2)) { homeWeekStart = Date() } }
                        .font(.caption.weight(.semibold)).foregroundStyle(accent).buttonStyle(.plain)
                }
            }
            HStack(spacing: 2) {
                ForEach(days, id: \.self) { day in
                    let today = calendar.isDateInToday(day)
                    let busy = open.contains { !HubSpecialDays.isSpecial($0) && $0.occurs(on: day) }
                    let special = isSpecialDay(day, open)
                    let past = day < calendar.startOfDay(for: Date())
                    Button {
                        agendaDate = day
                        plannerTab = .agenda
                        plannerOpen = true
                    } label: {
                        VStack(spacing: 4) {
                            Text(day.formatted(.dateTime.weekday(.narrow)))
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(today ? HubWorkspacePalette.onAccent.opacity(0.85) : .secondary)
                            Text(day.formatted(.dateTime.day()))
                                .font(.subheadline.weight(today ? .bold : .medium).monospacedDigit())
                                .foregroundStyle(today ? HubWorkspacePalette.onAccent : past ? Color.secondary : Color.primary)
                            HStack(spacing: 3) {
                                Circle().fill(today ? HubWorkspacePalette.onAccent : accent).frame(width: 4, height: 4).opacity(busy ? 1 : 0)
                                if special { Circle().fill(HubSpecialDays.tint).frame(width: 4, height: 4) }
                            }
                            .frame(height: 4)
                        }
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background {
                            if today { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(accent) }
                            else if special { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(HubSpecialDays.tint.opacity(0.1)) }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(day.formatted(date: .complete, time: .omitted) + (special ? ", special day" : "") + (busy ? ", has plans" : ""))
                    .accessibilityHint("Opens Your day on this date")
                }
            }
            .simultaneousGesture(DragGesture(minimumDistance: 20).onEnded { value in
                let dx = value.translation.width
                guard abs(dx) > 50, abs(dx) > abs(value.translation.height) * 1.5 else { return }
                withAnimation(.easeInOut(duration: 0.22)) {
                    homeWeekStart = calendar.date(byAdding: .day, value: dx < 0 ? 7 : -7, to: homeWeekStart) ?? homeWeekStart
                }
                UISelectionFeedbackGenerator().selectionChanged()
            })
            .accessibilityIdentifier("hub.home.week")
        }
    }

    private func homeDayGroup(_ title: LocalizedStringKey, _ events: [HubHomePlanner.Item]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(events.prefix(3)) { item in
                let zone = item.timeZone.flatMap(TimeZone.init(identifier:)) ?? .current
                let special = HubSpecialDays.isSpecial(item)
                Button { plannerEditor = PlannerEdit(item: item, kind: .event) } label: {
                    HStack(spacing: 10) {
                        Group {
                            if special { Image(systemName: HubSpecialDays.symbol(for: item)).foregroundStyle(HubSpecialDays.tint) }
                            else if let start = HubPlannerDraft.parseInstant(item.start) { Text(start, style: .time).monospacedDigit() }
                            else { Text("All day").foregroundStyle(.secondary) }
                        }
                        .font(.caption.weight(.semibold))
                        .environment(\.timeZone, zone)
                        .frame(width: 52, alignment: .leading)
                        Text(item.title).font(.subheadline).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 34)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!canEditPlanner || item.version == nil)
            }
            if events.count > 3 {
                Text("+\(events.count - 3) more").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    /// Weeks start on Monday, the way the week strip shows them.
    private static var weekCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2
        return calendar
    }

    private func weekDays(of date: Date) -> [Date] {
        let calendar = Self.weekCalendar
        let first = calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: first) }
    }

    private func isSpecialDay(_ day: Date, _ events: [HubHomePlanner.Item]) -> Bool {
        HubSpecialDays.holiday(on: day) != nil || events.contains { HubSpecialDays.isSpecial($0) && $0.occurs(on: day) }
    }

    /// The agenda: a week at a time (swipe for the next or previous one), each
    /// day with its plans, special days marked, and what is coming up.
    private func agendaView(_ planner: HubHomePlanner) -> some View {
        let calendar = Calendar.current
        let open = planner.items.filter { !$0.deleted && $0.state == "open" && $0.kind == "event" }
        let upcoming = HubSpecialDays.upcoming(open)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 4) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { calendarExpanded.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Text(agendaDate.formatted(.dateTime.month(.wide).year())).font(.headline)
                        Image(systemName: "chevron.down").font(.caption.weight(.bold))
                            .rotationEffect(.degrees(calendarExpanded ? 180 : 0))
                            .foregroundStyle(accent)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(calendarExpanded ? "Show the week" : "Show the month")
                Spacer()
                if !calendar.isDateInToday(agendaDate) {
                    Button("Today") { withAnimation { agendaDate = Date() } }
                        .font(.footnote.weight(.semibold)).buttonStyle(.plain).foregroundStyle(accent)
                        .padding(.horizontal, 8).frame(minHeight: 44)
                }
                weekStep(-1, icon: "chevron.left", label: calendarExpanded ? "Previous month" : "Previous week")
                weekStep(1, icon: "chevron.right", label: calendarExpanded ? "Next month" : "Next week")
            }
            if calendarExpanded {
                HubMonthGrid(selection: $agendaDate,
                             busy: { day in open.contains { !HubSpecialDays.isSpecial($0) && $0.occurs(on: day) } },
                             special: { day in isSpecialDay(day, open) }, accent: accent)
            } else {
                agendaWeek(busyDays: open)
            }
            if !upcoming.isEmpty { comingUp(Array(upcoming.prefix(4))) }
            VStack(alignment: .leading, spacing: 8) {
                ForEach(weekDays(of: agendaDate), id: \.self) { day in agendaDay(day, open: open) }
            }
            .contentShape(Rectangle())
            .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { value in
                let dx = value.translation.width
                guard abs(dx) > 70, abs(dx) > abs(value.translation.height) * 1.8 else { return }
                withAnimation(.easeInOut(duration: 0.22)) {
                    agendaDate = Calendar.current.date(byAdding: .day, value: dx < 0 ? 7 : -7, to: agendaDate) ?? agendaDate
                }
                UISelectionFeedbackGenerator().selectionChanged()
            })
            .accessibilityElement(children: .contain)
            .accessibilityLabel("This week")
        }
    }

    /// One day of the week list: its date, a holiday if it is one, and its plans.
    private func agendaDay(_ day: Date, open: [HubHomePlanner.Item]) -> some View {
        let calendar = Calendar.current
        let events = open.filter { $0.occurs(on: day) }.sorted {
            (HubSpecialDays.isSpecial($0) ? 0 : 1, $0.start ?? "") < (HubSpecialDays.isSpecial($1) ? 0 : 1, $1.start ?? "")
        }
        let holiday = HubSpecialDays.holiday(on: day)
        let today = calendar.isDateInToday(day)
        let selected = calendar.isDate(day, inSameDayAs: agendaDate)
        let past = day < calendar.startOfDay(for: Date())
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { agendaDate = day }
            } label: {
                HStack(spacing: 6) {
                    Text(day.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(today ? accent : past ? Color.secondary : Color.primary)
                    if today {
                        Text("Today").font(.caption2.weight(.bold)).foregroundStyle(HubWorkspacePalette.onAccent)
                            .padding(.horizontal, 6).padding(.vertical, 2).background(Capsule().fill(accent))
                    }
                    Spacer(minLength: 4)
                    if events.isEmpty && holiday == nil {
                        Text("Free").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .frame(minHeight: 30)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            if let holiday {
                Label(holiday.title, systemImage: "flag.fill").font(.caption.weight(.medium))
                    .foregroundStyle(HubSpecialDays.tint)
            }
            ForEach(events) { item in eventRow(item) }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(selected ? accent.opacity(0.07) : HubWorkspacePalette.border.opacity(0.03)))
        .opacity(past && !today ? 0.7 : 1)
    }

    /// Birthdays, anniversaries and holidays in the next two months.
    private func comingUp(_ days: [(date: Date, title: String, symbol: String)]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Coming up").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(Array(days.enumerated()), id: \.offset) { _, day in
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { agendaDate = day.date }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: day.symbol).font(.footnote).foregroundStyle(HubSpecialDays.tint)
                            .frame(width: 28, height: 28).background(Circle().fill(HubSpecialDays.tint.opacity(0.15)))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(day.title).font(.subheadline).lineLimit(1)
                            Text(day.date.formatted(.dateTime.weekday(.abbreviated).day().month(.wide)))
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        Text(HubSpecialDays.countdown(to: day.date)).font(.caption.weight(.semibold))
                            .foregroundStyle(Calendar.current.isDateInToday(day.date) ? HubSpecialDays.tint : .secondary)
                    }
                    .frame(minHeight: 40)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(HubSpecialDays.tint.opacity(0.07)))
    }

    private func weekStep(_ direction: Int, icon: String, label: LocalizedStringKey) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) {
                agendaDate = calendarExpanded
                    ? Calendar.current.date(byAdding: .month, value: direction, to: agendaDate) ?? agendaDate
                    : Calendar.current.date(byAdding: .day, value: 7 * direction, to: agendaDate) ?? agendaDate
            }
        } label: {
            Image(systemName: icon).font(.footnote.weight(.semibold)).frame(width: 34, height: 34)
                .hubGlassCircle().frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func eventRow(_ item: HubHomePlanner.Item) -> some View {
        let zone = item.timeZone.flatMap(TimeZone.init(identifier:)) ?? .current
        let start = HubPlannerDraft.parseInstant(item.start)
        let end = HubPlannerDraft.parseInstant(item.end)
        let special = HubSpecialDays.isSpecial(item)
        let tone = special ? HubSpecialDays.tint : Color(hue: HubBrainSimulation.unit(item.id) * 0.25 + 0.55, saturation: 0.55, brightness: 0.95)
        return Button {
            plannerEditor = PlannerEdit(item: item, kind: .event)
        } label: {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .trailing, spacing: 2) {
                    if special {
                        Image(systemName: HubSpecialDays.symbol(for: item)).font(.subheadline).foregroundStyle(tone)
                    } else if let start {
                        Text(start, style: .time).font(.subheadline.weight(.semibold).monospacedDigit())
                        if let end { Text(end, style: .time).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
                    } else {
                        Text("All day").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    }
                }
                .environment(\.timeZone, zone)
                .frame(width: 58, alignment: .trailing)
                Capsule().fill(tone).frame(width: 4).frame(minHeight: 34)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title).font(.subheadline.weight(special ? .semibold : .medium)).lineLimit(2).multilineTextAlignment(.leading)
                    if let place = item.location, !place.isEmpty {
                        Label(place, systemImage: "mappin.and.ellipse").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    if let details = item.details?.trimmingCharacters(in: .whitespacesAndNewlines), !details.isEmpty {
                        Text(details).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if item.repeats {
                    Image(systemName: "repeat").font(.caption2).foregroundStyle(.secondary)
                        .accessibilityLabel(item.repeat == "yearly" ? "Every year" : item.repeat == "monthly" ? "Every month" : "Every week")
                }
            }
            .padding(10)
            .frame(minHeight: 44)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(tone.opacity(special ? 0.12 : 0.08)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canEditPlanner || item.version == nil)
        .contextMenu {
            Button { plannerEditor = PlannerEdit(item: item, kind: .event) } label: { Label("Edit", systemImage: "pencil") }
            if let place = item.location, !place.isEmpty {
                Button { HubMaps.directions(to: place) } label: { Label("Directions in Google Maps", systemImage: "map") }
            }
            Button(role: .destructive) { Task { _ = await removePlannerItem(item) } } label: { Label("Delete", systemImage: "trash") }
        }
        .overlay(alignment: .bottomTrailing) {
            if let place = item.location, !place.isEmpty {
                Button { HubMaps.directions(to: place) } label: {
                    Image(systemName: "map.fill").font(.caption).foregroundStyle(tone)
                        .frame(width: 36, height: 36).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Directions to \(place) in Google Maps")
            }
        }
    }

    private func agendaWeek(busyDays events: [HubHomePlanner.Item]) -> some View {
        let calendar = Calendar.current
        let days = weekDays(of: agendaDate)
        return HStack(spacing: 4) {
            ForEach(days, id: \.self) { day in
                let selected = calendar.isDate(day, inSameDayAs: agendaDate)
                let today = calendar.isDateInToday(day)
                let busy = events.contains { !HubSpecialDays.isSpecial($0) && $0.occurs(on: day) }
                let special = isSpecialDay(day, events)
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { agendaDate = day }
                } label: {
                    VStack(spacing: 5) {
                        Text(day.formatted(.dateTime.weekday(.narrow))).font(.caption2.weight(.medium))
                            .foregroundStyle(selected ? HubWorkspacePalette.onAccent.opacity(0.8) : .secondary)
                        Text(day.formatted(.dateTime.day())).font(.callout.weight(selected || today ? .bold : .regular).monospacedDigit())
                            .foregroundStyle(selected ? HubWorkspacePalette.onAccent : today ? accent : .primary)
                        HStack(spacing: 3) {
                            Circle().fill(selected ? HubWorkspacePalette.onAccent : accent).frame(width: 4, height: 4).opacity(busy ? 1 : 0)
                            if special { Circle().fill(HubSpecialDays.tint).frame(width: 5, height: 5) }
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 58)
                    .background {
                        if selected {
                            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(accent)
                                .matchedGeometryEffect(id: "agendaDay", in: plannerNamespace)
                        } else if special {
                            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(HubSpecialDays.tint.opacity(0.12))
                        } else if today {
                            RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(accent.opacity(0.5), lineWidth: 1)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(day.formatted(date: .complete, time: .omitted) + (special ? ", special day" : "") + (busy ? ", has plans" : ""))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .simultaneousGesture(DragGesture(minimumDistance: 20).onEnded { value in
            let dx = value.translation.width
            guard abs(dx) > 50, abs(dx) > abs(value.translation.height) * 1.5 else { return }
            withAnimation(.easeInOut(duration: 0.22)) {
                agendaDate = Calendar.current.date(byAdding: .day, value: dx < 0 ? 7 : -7, to: agendaDate) ?? agendaDate
            }
        })
    }

    private func todoList(_ planner: HubHomePlanner, nearCount: Int, laterCount: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                horizonChip(.near, count: nearCount)
                horizonChip(.later, count: laterCount)
                Spacer()
            }
            .onChange(of: todoHorizon) { _ in todoDraftID = UUID() }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("To-do list")
            quickTodo
            let items = planner.items.filter {
                !$0.deleted && $0.state == "open" && $0.kind == "todo" && ($0.horizon ?? "near") == todoHorizon.rawValue
            }.sorted { ($0.date ?? "9999") < ($1.date ?? "9999") }
            if items.isEmpty {
                HStack(spacing: 12) {
                    Image(systemName: todoHorizon == .near ? "checkmark.seal" : "sparkles").font(.title3)
                        .foregroundStyle(accent.opacity(0.8))
                        .frame(width: 40, height: 40).background(Circle().fill(accent.opacity(0.12)))
                    Text(todoHorizon == .near ? "All clear. Add something you want to get done." : "Keep your longer-term plans here.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { Divider().padding(.leading, 48) }
                        todoRow(item)
                    }
                }
            }
            let past = planner.items.filter { $0.deleted || $0.state == "done" }
                .sorted { ($0.updatedAt ?? 0) > ($1.updatedAt ?? 0) }
            if !past.isEmpty {
                DisclosureGroup {
                    ForEach(past.prefix(50)) { item in
                        HStack(spacing: 6) {
                            Image(systemName: item.deleted ? "minus.circle" : "checkmark.circle.fill")
                                .foregroundStyle(item.deleted ? Color.secondary : Color.green.opacity(0.8))
                                .accessibilityLabel(item.deleted ? "Removed" : "Done")
                            Text(item.title).lineLimit(2).hubStrikethrough(!item.deleted).foregroundStyle(.secondary)
                            Spacer()
                            Button(item.deleted ? "Restore" : "Reopen") { restorePlannerItem(item) }
                                .font(.footnote.weight(.semibold))
                                .disabled(!canEditPlanner || item.version == nil)
                                .frame(minHeight: 44)
                            Button {
                                Task { _ = await purgePlannerItems(item) }
                            } label: {
                                Image(systemName: "trash").font(.footnote).foregroundStyle(.red.opacity(0.85)).frame(width: 40, height: 44)
                            }
                            .buttonStyle(.plain)
                            .disabled(!canEditPlanner || item.version == nil)
                            .accessibilityLabel("Delete \(item.title) for good")
                        }
                    }
                    Button(role: .destructive) { confirmClearPlanner = true } label: {
                        Label("Delete all for good", systemImage: "trash").font(.footnote.weight(.semibold)).frame(minHeight: 44)
                    }
                    .disabled(!canEditPlanner)
                    .confirmationDialog("Delete \(past.count) finished and removed items for good?", isPresented: $confirmClearPlanner,
                                        titleVisibility: .visible) {
                        Button("Delete all", role: .destructive) { Task { _ = await purgePlannerItems(nil) } }
                    } message: {
                        Text("Open to-dos and events stay. This cannot be undone.")
                    }
                } label: {
                    Text("Completed & removed · \(past.count)").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func horizonChip(_ horizon: HubHomePlanner.Horizon, count: Int) -> some View {
        let selected = todoHorizon == horizon
        return Button {
            withAnimation(.easeInOut(duration: 0.18)) { todoHorizon = horizon }
        } label: {
            HStack(spacing: 5) {
                Text(horizon == .near ? "Soon" : "Later").font(.footnote.weight(.semibold))
                if count > 0 { Text(count.formatted()).font(.caption2.weight(.bold).monospacedDigit()).opacity(0.7) }
            }
            .foregroundStyle(selected ? accent : Color.secondary)
            .padding(.horizontal, 12)
            .frame(minHeight: 32)
            .background(Capsule().fill(selected ? accent.opacity(0.16) : HubWorkspacePalette.border.opacity(0.05)))
            .overlay(Capsule().strokeBorder(selected ? accent.opacity(0.35) : .clear, lineWidth: 0.8))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.plannerSaving)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func todoRow(_ item: HubHomePlanner.Item) -> some View {
        let done = completingTodos.contains(item.id)
        return HStack(spacing: 6) {
            Button {
                guard !done else { return }
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { _ = completingTodos.insert(item.id) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                    completeTodo(item)
                    completingTodos.remove(item.id)
                }
            } label: {
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(done ? Color.green : HubWorkspacePalette.muted)
                    .scaleEffect(done ? 1.12 : 1)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Complete \(item.title)")
            Button {
                plannerEditor = PlannerEdit(item: item, kind: .todo)
            } label: {
                HStack(spacing: 8) {
                    Text(item.title).font(.subheadline).lineLimit(2).multilineTextAlignment(.leading)
                        .hubStrikethrough(done).foregroundStyle(done ? Color.secondary : Color.primary)
                    Spacer(minLength: 4)
                    if let due = item.date { dueChip(due) }
                    if item.sourceSessionId != nil {
                        Image(systemName: "bubble.left").font(.caption2).foregroundStyle(.secondary)
                            .accessibilityLabel("From a chat")
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("hub.planner.todo.\(item.id)")
        }
        .buttonStyle(.plain)
        .disabled(!canEditPlanner || item.version == nil)
        .contextMenu {
            Button { plannerEditor = PlannerEdit(item: item, kind: .todo) } label: { Label("Edit", systemImage: "pencil") }
            Button { completeTodo(item) } label: { Label("Mark done", systemImage: "checkmark.circle") }
            Button(role: .destructive) { Task { _ = await removePlannerItem(item) } } label: { Label("Delete", systemImage: "trash") }
        }
    }

    /// "Today", "Tomorrow", "Overdue" or a short date for a to-do's day.
    private func dueChip(_ day: String) -> some View {
        let parser = DateFormatter()
        parser.calendar = Calendar(identifier: .gregorian)
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.dateFormat = "yyyy-MM-dd"
        let date = parser.date(from: day)
        let calendar = Calendar.current
        let label: String, tone: Color
        if let date {
            if calendar.isDateInToday(date) { label = NSLocalizedString("Today", comment: "To-do due today"); tone = accent }
            else if calendar.isDateInTomorrow(date) { label = NSLocalizedString("Tomorrow", comment: "To-do due tomorrow"); tone = .secondary }
            else if date < calendar.startOfDay(for: Date()) { label = NSLocalizedString("Overdue", comment: "To-do past its day"); tone = .red }
            else { label = date.formatted(.dateTime.day().month(.abbreviated)); tone = .secondary }
        } else {
            label = day; tone = .secondary
        }
        return Text(label).font(.caption2.weight(.semibold)).foregroundStyle(tone)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(Capsule().fill(tone.opacity(0.12)))
    }

    private var quickTodo: some View {
        let empty = todoDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return HStack(spacing: 8) {
            Image(systemName: "plus.circle.fill").font(.title3).foregroundStyle(accent.opacity(0.85))
                .accessibilityHidden(true)
            TextField("What needs doing?", text: $todoDraft,
                      prompt: Text(todoHorizon == .near ? "Add a to-do" : "Add something for later").foregroundColor(HubWorkspacePalette.muted))
                .focused($todoFocused)
                .frame(minHeight: 44)
                .submitLabel(.done)
                .onSubmit(submitTodo)
                .onChange(of: todoDraft) { _ in todoDraftID = UUID() }
                .accessibilityLabel("What needs doing?")
            Button {
                if empty {
                    hideKeyboard()
                    plannerEditor = PlannerEdit(item: nil, kind: .todo)
                } else { submitTodo() }
            } label: {
                Image(systemName: empty ? "slider.horizontal.3" : "arrow.up")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(empty ? HubWorkspacePalette.muted : HubWorkspacePalette.onAccent)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(empty ? HubWorkspacePalette.border.opacity(0.08) : accent))
                    .frame(width: 44, height: 44)
                    .animation(.easeOut(duration: 0.15), value: empty)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(empty ? "Add with details" : "Add")
        }
        .padding(.leading, 12)
        .padding(.trailing, 2)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(HubWorkspacePalette.border.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(
            todoFocused ? accent.opacity(0.5) : HubWorkspacePalette.border.opacity(0.08), lineWidth: 0.8))
        .disabled(!canEditPlanner)
    }

    private func submitTodo() {
        let title = todoDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canEditPlanner, !title.isEmpty else { return }
        let id = todoDraftID
        let horizon = todoHorizon
        todoFocused = false
        Task {
            if await addTodo(id, title, horizon), id == todoDraftID { todoDraft = "" }
        }
    }

    /// The Knowledge graph on Home: about half the screen.
    static var brainHeight: CGFloat { max(300, min(520, UIScreen.main.bounds.height * 0.46)) }

    private func knowledgeSectionChip(_ title: LocalizedStringKey, icon: String, count: Int, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.caption)
                Text(title).font(.caption).lineLimit(1)
                Text(count, format: .number).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 32)
            .overlay(Capsule().strokeBorder(HubWorkspacePalette.border.opacity(0.18), style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
        }
        .buttonStyle(.plain)
    }

    /// Knowledge AI's proposal for the whole library, waiting for the user.
    private func libraryPlanCard(_ plan: HubHomeKnowledge.Library.Plan) -> some View {
        Button { libraryPlanOpen = plan } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "books.vertical").font(.title3).foregroundStyle(HubWorkspacePalette.accent)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Knowledge AI has a plan for your library").font(.subheadline.weight(.semibold))
                    Text("\(plan.changes.count) changes · review before anything moves").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }
            .padding(12)
            .background(HubWorkspacePalette.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("hub.knowledge.libraryPlan")
    }

    private func decideLibrary(_ plan: HubHomeKnowledge.Library.Plan, approve: Bool) {
        guard let api = chatAPI(), !libraryDeciding else { return }
        libraryDeciding = true
        libraryError = nil
        Task {
            defer { libraryDeciding = false }
            do {
                try await api.decideLibraryPlan(id: plan.id, approve: approve)
                libraryPlanOpen = nil
                await refreshKnowledgeGraph()
            } catch {
                libraryError = "HUB could not save your answer. Check the connection and try again."
            }
        }
    }

    /// Pinned notes first, then the latest, with a button for a new one.
    @ViewBuilder private var homeNotes: some View {
        let shown = Array(notesModel.index.notes.prefix(3))
        VStack(alignment: .leading, spacing: 8) {
            ForEach(shown) { note in
                Button {
                    hideKeyboard()
                    notesOpen = HubNotesRequest(noteID: note.id)
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: note.pinned ? "pin.fill" : note.checklist.total > 0 ? "checklist" : "note.text")
                            .font(.caption).foregroundStyle(.secondary).frame(width: 16)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(note.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                            Text(note.snippet.isEmpty ? HubNotesView.when(note.updatedAt) : note.snippet)
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("hub.home.note.\(note.id)")
            }
            Button {
                hideKeyboard()
                notesOpen = HubNotesRequest(startNew: true)
            } label: {
                Label("New Note", systemImage: "square.and.pencil").font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 40)
                    .background(HubWorkspacePalette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .foregroundStyle(HubWorkspacePalette.accent)
            .accessibilityIdentifier("hub.home.newNote")
        }
    }

    private func section<Content: View>(_ title: LocalizedStringKey, icon: String? = nil, actionLabel: LocalizedStringKey = "Open", open: (() -> Void)? = nil,
                                        collapsed: Binding<Bool>? = nil, widget: HomeWidget? = nil,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                // A collapsible section folds and unfolds from its title.
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { collapsed?.wrappedValue.toggle() }
                } label: {
                    HStack(spacing: 8) {
                        if let icon {
                            Image(systemName: icon)
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(accent)
                                .frame(width: 26, height: 26)
                                .background(accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .accessibilityHidden(true)
                        }
                        Text(title)
                            .font(.headline)
                        if let collapsed {
                            Image(systemName: "chevron.down")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .rotationEffect(.degrees(collapsed.wrappedValue ? -90 : 0))
                                .accessibilityHidden(true)
                        }
                    }
                    .frame(minHeight: 40)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .allowsHitTesting(collapsed != nil)
                .accessibilityAddTraits(.isHeader)
                .accessibilityValue(collapsed.map { Text($0.wrappedValue ? "Collapsed" : "Expanded") } ?? Text(""))
                if let open {
                    Spacer()
                    Button(action: open) { Text(actionLabel).font(.footnote).foregroundStyle(accent).frame(minHeight: 40) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(actionLabel))
                }
            }
            .modifier(HomeWidgetDragHandle(widget: widget, dragging: $draggingWidget))
            if collapsed?.wrappedValue != true { content() }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(HomeCardStyle(glass: widget != nil))
    }

}

@MainActor
private struct HubTasksView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var tasks: HubWorkspaceTasks?
    @State private var failed = false
    @State private var attempt = 0
    @State private var changing = false
    @State private var changeError = false
    @State private var pending: PendingAction?
    @State private var taskEditor: TaskEdit?
    @State private var exportingOutput = false
    @State private var output: HubWorkspaceTask.OutputFile?
    @State private var outputError: String?
    @State private var loadingOutput: String?
    var load: () async throws -> HubWorkspaceTasks
    let api: HubConversationAPI
    let openChat: (HubConversationChoice) -> Void
    var pushed = false

    private struct PendingAction {
        let action: HubWorkspaceTaskAction
        let label: String
        let task: HubWorkspaceTask
        let routine: Bool
        var approvalID: String?
        var approvalDescription: String?
    }

    private struct TaskEdit: Identifiable {
        let id = UUID()
        let taskID: String?
        let routine: Bool
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !pushed {
                HStack {
                    Text("Tasks").font(.headline).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("Done") { dismiss() }
                }
            }
            if let tasks {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        taskSection("Goals", tasks.goals, routine: false)
                        taskSection("Routines", tasks.routines, routine: true)
                    }
                }
                Button("Refresh") { attempt += 1 }
                if let outputError { Text(outputError).font(.footnote).foregroundStyle(.secondary) }
                if changeError { Text("Could not confirm the change. Refresh the task before trying again.").font(.footnote) }
            } else if failed {
                Button("Retry loading tasks") { failed = false; attempt += 1 }
            } else {
                ProgressView("Loading tasks…")
            }
        }
        .task(id: attempt) {
            do {
                let result = try await load()
                if !Task.isCancelled { tasks = result; failed = false }
            } catch {
                if !Task.isCancelled { tasks = nil; failed = true }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(.primary)
        .hubBackdrop()
        .navigationTitle("Tasks")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $taskEditor) { edit in
            if edit.routine {
                HubRoutineEditorView(api: api, id: edit.taskID, goals: tasks?.goals ?? []) { attempt += 1 }
            } else {
                HubGoalEditorView(api: api, id: edit.taskID) { attempt += 1 }
            }
        }
        .fileExporter(isPresented: $exportingOutput, document: output.map { HubFileDocument(bytes: $0.data) },
                      contentType: output.flatMap { UTType(filenameExtension: ($0.name as NSString).pathExtension) } ?? .data,
                      defaultFilename: output?.name, onCompletion: { result in
            output = nil
            if case .failure = result { outputError = "Could not save the file to the chosen location." }
        })
        .confirmationDialog(pending?.label ?? "Confirm task action",
                            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                            titleVisibility: .visible, presenting: pending) { command in
            Button(command.label, role: destructive(command.action) ? .destructive : nil) {
                Task { await change(command) }
            }
        } message: { command in
            Text(command.approvalDescription ?? command.task.title)
        }
    }

    private func taskSection(_ title: String, _ items: [HubWorkspaceTask], routine: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Button { taskEditor = TaskEdit(taskID: nil, routine: routine) } label: {
                    Label(routine ? "New routine" : "New goal", systemImage: "plus").frame(minHeight: 44)
                }
            }
            let visible = items.filter { $0.state != "archived" }.sorted { $0.updatedAt > $1.updatedAt }
            if visible.isEmpty { Text("No \(title.lowercased())").foregroundStyle(.secondary) }
            ForEach(visible) { task in
                DisclosureGroup {
                    if let detail = task.objective ?? task.prompt { Text(detail).textSelection(.enabled) }
                    if let reason = task.reason ?? task.lastError { Text(reason).font(.footnote).foregroundStyle(.secondary) }
                    if let nextAt = task.nextAt, task.state == "active" {
                        Text(Date(timeIntervalSince1970: nextAt / 1_000).formatted()).foregroundStyle(.secondary)
                    }
                    taskDetails(task, routine: routine)
                    taskActions(task, routine: routine)
                    if (routine ? !["running", "checking"].contains(task.status) : !["stopped", "archived"].contains(task.state)) {
                        Button(routine ? "Edit routine" : "Edit goal") {
                            taskEditor = TaskEdit(taskID: task.id, routine: routine)
                        }
                        .frame(minHeight: 44)
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(task.title).font(.body.weight(.medium))
                        HStack(spacing: 6) {
                            Circle().fill(hubTaskStatusColor(task.status)).frame(width: 7, height: 7).accessibilityHidden(true)
                            Text(hubTaskStatusLabel(task.status)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .frame(minHeight: 44, alignment: .leading)
                }
                Divider()
            }
        }
    }

    @ViewBuilder private func taskDetails(_ task: HubWorkspaceTask, routine: Bool) -> some View {
        if let checkpoint = task.checkpoint {
            DisclosureGroup("Checkpoint") {
                Text(checkpoint.summary).textSelection(.enabled)
                Text(checkpoint.nextAction).font(.footnote)
                if let result = checkpoint.result { Text(result).textSelection(.enabled) }
            }
        }
        if let plan = task.plan, !plan.isEmpty {
            DisclosureGroup("Milestones") {
                ForEach(plan) { step in
                    Label(step.title, systemImage: step.status == "done" ? "checkmark.circle" : "circle")
                }
            }
        }
        if let evidence = task.evidence, !evidence.isEmpty {
            DisclosureGroup("Evidence & output") {
                ForEach(evidence.reversed()) { entry in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(entry.label).font(.subheadline.weight(.semibold))
                        Text(Date(timeIntervalSince1970: entry.at / 1_000).formatted()).font(.caption).foregroundStyle(.secondary)
                        Text(entry.detail).textSelection(.enabled)
                        if entry.kind == "file", entry.sha256 != nil {
                            Button(loadingOutput == entry.id ? "Preparing file…" : "Save to Files") {
                                Task { await saveOutput(task, evidence: entry) }
                            }
                            .disabled(loadingOutput != nil || exportingOutput)
                        }
                    }
                    .padding(.vertical, 5)
                }
            }
        }
        if let runs = task.runs ?? task.rounds, !runs.isEmpty {
            DisclosureGroup("Runs") {
                ForEach(Array(runs.suffix(20).reversed())) { run in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(run.status.capitalized).font(.subheadline.bold())
                        Text(Date(timeIntervalSince1970: run.at / 1000).formatted()).font(.caption)
                        Text("Estimated cost $\(run.estimatedCost, specifier: "%.4f")").font(.caption)
                        if let detail = run.result ?? run.summary ?? run.error {
                            Text(detail).lineLimit(4)
                        }
                        Button("Open work session") {
                            openChat(HubConversationChoice(sessionId: run.sessionId, title: task.title, updatedAt: run.at))
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
        }
        if !routine, let approvals = task.approvals?.filter({ $0.status == "pending" }), !approvals.isEmpty {
            DisclosureGroup("Pending approvals") {
                ForEach(approvals) { approval in
                    Text(approval.description)
                    Text(approval.tool).font(.caption)
                    if let arguments = approval.arguments, !arguments.displayText.isEmpty {
                        Text(arguments.displayText).font(.footnote.monospaced()).textSelection(.enabled)
                        taskAction("Approve once", action: .approve, task: task, routine: false, approval: approval)
                    }
                    taskAction("Deny request", action: .deny, task: task, routine: false, approval: approval)
                }
            }
        }
    }

    private func saveOutput(_ task: HubWorkspaceTask, evidence: HubWorkspaceTask.Evidence) async {
        guard loadingOutput == nil, !exportingOutput else { return }
        output = nil
        loadingOutput = evidence.id
        outputError = nil
        defer { loadingOutput = nil }
        do {
            output = try await api.workspaceTaskOutput(goalID: task.id, evidence: evidence)
            exportingOutput = true
        } catch {
            outputError = "Could not retrieve the verified file. Refresh the goal and try again."
        }
    }

    @ViewBuilder private func taskActions(_ task: HubWorkspaceTask, routine: Bool) -> some View {
        if task.state == "active" { taskAction("Pause", action: .pause, task: task, routine: routine) }
        if task.state == "paused" { taskAction("Resume", action: .resume, task: task, routine: routine) }
        if task.status == "waiting-credit" {
            taskAction("Credits restored", action: .resumeCredit, task: task, routine: routine)
        }
        if routine {
            if task.state != "cancelled" {
                taskAction("Run once", action: .runOnce, task: task, routine: true)
                taskAction("Cancel routine", action: .cancel, task: task, routine: true)
            }
        } else {
            if task.state == "draft" { taskAction("Start goal", action: .start, task: task, routine: false) }
            if ["active", "paused", "draft"].contains(task.state) {
                taskAction("Stop goal", action: .stop, task: task, routine: false)
            }
            if ["completed", "stopped"].contains(task.state) {
                taskAction("Archive goal", action: .archive, task: task, routine: false)
            }
            if task.status == "needs-approval", task.approvals?.contains(where: { $0.status == "pending" }) != true {
                taskAction("Accept result", action: .acceptResult, task: task, routine: false)
            }
        }
    }

    private func taskAction(_ label: String, action: HubWorkspaceTaskAction, task: HubWorkspaceTask,
                            routine: Bool, approval: HubWorkspaceTask.Approval? = nil) -> some View {
        Button(label) {
            let command = PendingAction(action: action, label: label, task: task, routine: routine,
                                        approvalID: approval?.id, approvalDescription: approval?.description)
            if action == .pause { Task { await change(command) } }
            else { pending = command }
        }
        .disabled(changing || (routine ? tasks?.routinesRevision : task.revision) == nil)
    }

    private func destructive(_ action: HubWorkspaceTaskAction) -> Bool {
        [.stop, .archive, .cancel, .deny].contains(action)
    }

    private func change(_ command: PendingAction) async {
        guard !changing, let revision = command.routine ? tasks?.routinesRevision : command.task.revision else { return }
        changing = true
        changeError = false
        defer { changing = false }
        do {
            try await api.changeWorkspaceTask(command.action, id: command.task.id, revision: revision,
                                              routine: command.routine, approvalID: command.approvalID)
        }
        catch { changeError = true }
        attempt += 1
    }
}

struct HubFileDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.data]
    let bytes: Data

    init(bytes: Data) { self.bytes = bytes }
    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.bytes = bytes
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: bytes) }
}

/// A project's name, instructions and shared note. Every chat in the project
/// reads the instructions and note; HUB keeps the note up to date as you work.
struct HubProjectSettingsView: View {
    let project: HubProject
    var pushed = false
    let save: (HubProjectChange) async throws -> HubProjectsSnapshot?
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var instructions: String
    @State private var note: String
    @State private var saving = false
    @State private var failure: String?

    init(project: HubProject, pushed: Bool = false, save: @escaping (HubProjectChange) async throws -> HubProjectsSnapshot?) {
        self.project = project
        self.pushed = pushed
        self.save = save
        _name = State(initialValue: project.name)
        _instructions = State(initialValue: project.instructions)
        _note = State(initialValue: project.note)
    }

    private var changed: Bool {
        name.trimmingCharacters(in: .whitespacesAndNewlines) != project.name || instructions != project.instructions || note != project.note
    }

    var body: some View {
        HubNavigation(pushed: pushed) {
            HubForm {
                Section("Name") {
                    TextField("Project name", text: $name).accessibilityIdentifier("hub.project.name")
                }
                Section {
                    TextEditor(text: $instructions)
                        .frame(minHeight: 120)
                        .accessibilityIdentifier("hub.project.instructions")
                } header: { Text("Instructions") } footer: {
                    Text("How HUB should work in this project, for example \"Answer in Turkish, be formal, the deadline is 1 March.\"")
                }
                Section {
                    TextEditor(text: $note)
                        .font(.callout.monospaced())
                        .frame(minHeight: 220)
                        .accessibilityIdentifier("hub.project.note")
                } header: { Text("Project note") } footer: {
                    Text("Shared memory for every chat in this project. HUB updates it as decisions and progress come up.")
                }
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Folder on your PC").font(.subheadline)
                        Text(project.folder).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    HStack {
                        Text("Chats")
                        Spacer()
                        Text("\(project.sessionIds.count)").foregroundStyle(.secondary)
                    }
                }
                if let failure {
                    Section { Text(failure).foregroundStyle(.red).font(.footnote) }
                }
            }
            .navigationTitle(project.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // As a page: the back button leaves; with unsaved changes, Cancel replaces it.
                ToolbarItem(placement: .cancellationAction) { if !pushed || changed { Button("Cancel") { dismiss() } } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await commit() } }
                        .disabled(!changed || saving || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .navigationBarBackButtonHidden(pushed && changed)
            .interactiveDismissDisabled(changed)
        }
    }

    private func commit() async {
        saving = true
        defer { saving = false }
        failure = nil
        do {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed != project.name { _ = try await save(.rename(id: project.id, name: trimmed)) }
            if instructions != project.instructions { _ = try await save(.instructions(id: project.id, text: instructions)) }
            if note != project.note { _ = try await save(.note(id: project.id, text: note)) }
            dismiss()
        } catch {
            failure = "Could not save. Check the connection and try again; your text is still here."
        }
    }
}
/// The pictures that belong with a Knowledge record: photos shared in its
/// chats and screenshots HUB took there, side by side. Each opens full size.
struct HubConversationPicturesStrip: View {
    let api: HubConversationAPI
    let sessionIDs: [String]
    private struct Picture: Identifiable {
        enum Source { case photo(HubChatMessage.Photo), screenshot(HubChatScreenshot), web(URL) }
        let id: String
        let session: String
        let source: Source
    }
    @State private var pictures: [Picture] = []

    var body: some View {
        Group {
            if !pictures.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Pictures · \(pictures.count)").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(pictures) { picture in
                                Group {
                                    switch picture.source {
                                    case .photo(let photo):
                                        HubChatImageView(name: photo.name ?? "Photo", canSave: true) {
                                            try await api.chatPhoto(sessionID: picture.session, photo: photo)
                                        }
                                    case .screenshot(let shot):
                                        HubChatImageView(name: shot.name, canSave: true) {
                                            try await api.chatScreenshot(sessionID: picture.session, id: shot.id)
                                        }
                                    case .web(let url):
                                        AsyncImage(url: url) { phase in
                                            if let image = phase.image { image.resizable().scaledToFill() }
                                            else if phase.error != nil { Image(systemName: "photo").foregroundStyle(.secondary) }
                                            else { ProgressView() }
                                        }
                                        .background(HubWorkspacePalette.panel)
                                    }
                                }
                                .frame(width: 220, height: 165)
                                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            }
                        }
                    }
                }
                .accessibilityIdentifier("hub.knowledge.pictures")
            }
        }
        .task(id: sessionIDs) {
            var found: [Picture] = []
            for session in sessionIDs.prefix(5) {
                guard let artifacts = try? await api.chatArtifacts(sessionID: session), !Task.isCancelled else { continue }
                found += (artifacts.photos ?? []).map { Picture(id: session + "/" + $0.attachmentId, session: session, source: .photo($0)) }
                found += artifacts.screenshots.map { Picture(id: session + "/" + $0.id, session: session, source: .screenshot($0)) }
                found += (artifacts.imageLinks ?? []).compactMap { link in URL(string: link.url).map { Picture(id: session + "/" + link.url, session: session, source: .web($0)) } }
            }
            if !Task.isCancelled { pictures = Array(found.prefix(30)) }
        }
    }
}
/// One scheduled reminder in full, opened from its notification. The banner
/// cuts a long reminder short, and a reminder is not a calendar entry, so the
/// agenda had nothing to show for it.
@MainActor
struct HubReminderView: View {
    let api: HubConversationAPI
    let jobID: String
    var pushed = false
    let openChat: (HubConversationChoice) -> Void
    let openSchedule: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var job: HubSchedule.Job?
    @State private var missing = false
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        HubNavigation(pushed: pushed) {
            HubList {
                if let job {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            Label(job.name, systemImage: "bell").font(.headline)
                            Text(HubScheduleView.when(job)).font(.caption).foregroundStyle(.secondary)
                            Text(job.text)
                                .font(.body)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, 4)
                        }
                        .padding(.vertical, 4)
                        .accessibilityIdentifier("hub.reminder.text")
                    }
                    Section {
                        if let session = job.sourceSessionId {
                            Button {
                                openChat(HubConversationChoice(sessionId: session, title: job.name, updatedAt: 0))
                            } label: { Label("Open the chat it was set in", systemImage: "text.bubble") }
                        }
                        Button { openSchedule() } label: { Label("Open Schedule", systemImage: "clock") }
                    }
                } else if missing {
                    Text("This reminder is no longer listed. HUB keeps a sent reminder for three days, and a deleted one is gone.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Button { openSchedule() } label: { Label("Open Schedule", systemImage: "clock") }
                } else if failed {
                    Text("Could not load the reminder. Check that HUB is online.").font(.subheadline).foregroundStyle(.secondary)
                    Button("Retry") { failed = false; attempt += 1 }
                } else {
                    ProgressView("Loading the reminder…")
                }
            }
            .navigationTitle("Reminder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { if !pushed { Button("Done") { dismiss() } } }
            }
            .task(id: attempt) {
                do {
                    let schedule = try await api.schedule()
                    guard !Task.isCancelled else { return }
                    job = schedule.jobs.first { $0.id == jobID }
                    missing = job == nil
                } catch {
                    if !Task.isCancelled { failed = true }
                }
            }
        }
    }
}

/// Reminders, scheduled jobs and the heartbeat: the whole "do something at a
/// time" system on one screen, modelled on OpenClaw. HUB adds jobs here when
/// asked in any chat; the user can add, edit, run, pause or delete them.
@MainActor
struct HubScheduleView: View {
    let api: HubConversationAPI
    var pushed = false
    var load: () async throws -> HubWorkspaceTasks
    let openChat: (HubConversationChoice) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var schedule: HubSchedule?
    @State private var failed = false
    @State private var attempt = 0
    @State private var busy = false
    @State private var notice: String?
    @State private var editing: Editing?
    @State private var heartbeatOpen = false
    @State private var olderOpen = false

    private struct Editing: Identifiable {
        let id = UUID()
        let draft: HubScheduleDraft
    }

    var body: some View {
        HubNavigation(pushed: pushed) {
            HubList {
                if let notice { Text(notice).font(.footnote).foregroundStyle(.secondary) }
                if let schedule {
                    Section {
                        heartbeatRow(schedule.heartbeat)
                    } header: {
                        Text("Heartbeat")
                    } footer: {
                        Text("Every so often HUB goes through this list and messages you only when something needs you. An empty list costs nothing.")
                    }
                    Section("Scheduled") {
                        if schedule.jobs.isEmpty {
                            Text("Nothing scheduled. Ask HUB in any chat (\"remind me tomorrow at 9…\") or tap + to add one.")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        ForEach(schedule.jobs) { jobRow($0) }
                    }
                    Section {
                        Button { olderOpen = true } label: {
                            Label("Older goals and automations", systemImage: "archivebox")
                        }
                    }
                } else if failed {
                    Button("Retry loading the schedule") { failed = false; attempt += 1 }
                } else {
                    ProgressView("Loading the schedule…")
                }
            }
            .disabled(busy)
            .navigationTitle("Schedule")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { if !pushed { Button("Done") { dismiss() } } }
                ToolbarItem(placement: .primaryAction) {
                    Button { editing = Editing(draft: HubScheduleDraft()) } label: { Image(systemName: "plus") }
                        .accessibilityLabel("Add a reminder or job")
                        .disabled(schedule == nil)
                }
            }
            .refreshable { await reload() }
            .task(id: attempt) { await reload() }
            .sheet(item: $editing) { target in
                HubScheduleJobEditor(draft: target.draft) { await change($0.command()) }
            }
            .sheet(isPresented: $heartbeatOpen) {
                if let schedule {
                    HubHeartbeatEditor(heartbeat: schedule.heartbeat) { await change($0) }
                }
            }
            .hubPage(isPresented: $olderOpen) { pushed in HubTasksView(load: load, api: api, openChat: openChat, pushed: pushed) }
        }
    }

    private func heartbeatRow(_ heartbeat: HubSchedule.Heartbeat) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: Binding(get: { heartbeat.enabled }, set: { on in
                if on && heartbeat.checklist.isEmpty { heartbeatOpen = true; return }
                Task { await change(["action": "heartbeat", "heartbeat": ["enabled": on]]) }
            })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(heartbeat.enabled ? "On" : "Off").font(.body.weight(.semibold))
                    Text("Every \(Self.interval(heartbeat.everyMinutes)), \(heartbeat.start)–\(heartbeat.end)")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .accessibilityIdentifier("hub.schedule.heartbeat")
            Button { heartbeatOpen = true } label: {
                Text(heartbeat.checklist.isEmpty ? "Add things to check…" : heartbeat.checklist)
                    .font(.subheadline)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .foregroundStyle(heartbeat.checklist.isEmpty ? HubWorkspacePalette.accent : Color.primary)
            if let last = heartbeat.last {
                Text("Last check \(Self.ago(last.at)): \(last.text ?? last.status)")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .padding(.vertical, 2)
    }

    private func jobRow(_ job: HubSchedule.Job) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: job.isReminder ? "bell" : "sparkles")
                .foregroundStyle(job.enabled ? HubWorkspacePalette.accent : Color.secondary)
                .frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(job.name).font(.body.weight(.semibold))
                Text(Self.when(job)).font(.caption).foregroundStyle(.secondary)
                if !job.isReminder, let last = job.last {
                    Text("Last run \(Self.ago(last.at)): \(last.text ?? last.status)")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                if let error = job.error, job.status == "failed" || job.state == "paused" {
                    Text(error).font(.caption).foregroundStyle(.orange).lineLimit(2)
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .onTapGesture { if job.when.kind != "other" { editing = Editing(draft: HubScheduleDraft(job)) } }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) { Task { await change(["action": "delete", "id": job.id]) } } label: {
                Label("Delete", systemImage: "trash")
            }
            Button { Task { await change(["action": job.enabled ? "pause" : "resume", "id": job.id]) } } label: {
                Label(job.enabled ? "Pause" : "Resume", systemImage: job.enabled ? "pause" : "play")
            }
            .tint(.gray)
        }
        .contextMenu {
            if job.when.kind != "other" {
                Button { editing = Editing(draft: HubScheduleDraft(job)) } label: { Label("Edit", systemImage: "pencil") }
            }
            Button { Task { await change(["action": "run-once", "id": job.id]) } } label: {
                Label(job.isReminder ? "Send now" : "Run now", systemImage: "play.circle")
            }
            Button { Task { await change(["action": job.enabled ? "pause" : "resume", "id": job.id]) } } label: {
                Label(job.enabled ? "Pause" : "Resume", systemImage: job.enabled ? "pause" : "play")
            }
            if let session = job.sessionId {
                Button {
                    dismiss()
                    openChat(HubConversationChoice(sessionId: session, title: job.name, updatedAt: 0))
                } label: { Label("Open last run", systemImage: "text.bubble") }
            }
            Button(role: .destructive) { Task { await change(["action": "delete", "id": job.id]) } } label: {
                Label("Delete", systemImage: "trash")
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("hub.schedule.job.\(job.id)")
    }

    private func reload() async {
        do {
            let value = try await api.schedule()
            if !Task.isCancelled { schedule = value; failed = false }
        } catch {
            if !Task.isCancelled && schedule == nil { failed = true }
        }
    }

    /// Sends one change; the reply is the whole new schedule.
    @discardableResult
    private func change(_ command: [String: Any]) async -> Bool {
        busy = true
        defer { busy = false }
        do {
            schedule = try await api.changeSchedule(command)
            notice = nil
            return true
        } catch {
            notice = "Could not save that change. Check that HUB is online, then try again."
            await reload()
            return false
        }
    }

    static func interval(_ minutes: Int) -> String {
        if minutes % 1_440 == 0 { return minutes == 1_440 ? "day" : "\(minutes / 1_440) days" }
        if minutes % 60 == 0 { return minutes == 60 ? "hour" : "\(minutes / 60) hours" }
        return "\(minutes) min"
    }

    static func ago(_ milliseconds: Double) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: Date(timeIntervalSince1970: milliseconds / 1_000), relativeTo: Date())
    }

    static func when(_ job: HubSchedule.Job) -> String {
        let next = job.nextAt.map { Date(timeIntervalSince1970: $0 / 1_000) }
        let paused = job.enabled ? "" : " · paused"
        switch job.when.kind {
        case "once":
            let at = Date(timeIntervalSince1970: (job.when.at ?? 0) / 1_000)
            let done = job.state == "completed" ? " · done" : ""
            return at.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()) + done + paused
        case "every":
            return "Every \(interval(job.when.minutes ?? 60))" + (next.map { " · next " + $0.formatted(.dateTime.hour().minute()) } ?? "") + paused
        case "daily":
            let time = String(format: "%02d:%02d", job.when.hour ?? 0, job.when.minute ?? 0)
            return days(job.when.days ?? Array(0...6)) + " at " + time + paused
        default:
            return (job.when.summary ?? "Automation") + paused
        }
    }

    static func days(_ days: [Int]) -> String {
        let set = Set(days)
        if set.count == 7 { return "Every day" }
        if set == [1, 2, 3, 4, 5] { return "Weekdays" }
        if set == [0, 6] { return "Weekends" }
        let names = Calendar.current.shortWeekdaySymbols
        return days.sorted().compactMap { names.indices.contains($0) ? names[$0] : nil }.joined(separator: ", ")
    }
}

/// Add or change one reminder or job.
@MainActor
private struct HubScheduleJobEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var draft: HubScheduleDraft
    let save: (HubScheduleDraft) async -> Bool
    @State private var saving = false

    private static let everyChoices = [15, 30, 60, 120, 240, 480, 720, 1_440]

    var body: some View {
        NavigationView {
            HubForm {
                Section {
                    Picker("Kind", selection: $draft.kind) {
                        Text("Reminder").tag(HubScheduleDraft.Kind.reminder)
                        Text("HUB does it").tag(HubScheduleDraft.Kind.task)
                    }
                    .pickerStyle(.segmented)
                } footer: {
                    Text(draft.kind == .reminder
                         ? "At the time, your phone gets this text as a notification."
                         : "At the time, HUB does this in the background and tells you only if something needs you.")
                }
                Section {
                    TextField("Name", text: $draft.name)
                    TextEditor(text: $draft.text)
                        .frame(minHeight: 90)
                        .accessibilityLabel(draft.kind == .reminder ? "Reminder text" : "What HUB should do")
                } header: { Text(draft.kind == .reminder ? "Reminder" : "What HUB should do") }
                Section("When") {
                    Picker("Repeat", selection: $draft.repeats) {
                        Text("Once").tag(HubScheduleDraft.Repeat.once)
                        Text("Daily").tag(HubScheduleDraft.Repeat.daily)
                        Text("Every…").tag(HubScheduleDraft.Repeat.every)
                    }
                    .pickerStyle(.segmented)
                    switch draft.repeats {
                    case .once:
                        DatePicker("Date and time", selection: $draft.at, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                    case .daily:
                        DatePicker("Time", selection: $draft.at, displayedComponents: .hourAndMinute)
                        dayPicker
                    case .every:
                        Picker("Every", selection: $draft.everyMinutes) {
                            ForEach(Self.everyChoices, id: \.self) { Text(HubScheduleView.interval($0)).tag($0) }
                        }
                    }
                }
            }
            .disabled(saving)
            .navigationTitle(draft.id == nil ? "New" : "Edit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        saving = true
                        Task {
                            if await save(draft) { dismiss() }
                            saving = false
                        }
                    }
                    .disabled(!draft.isValid || saving)
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private var dayPicker: some View {
        let names = Calendar.current.veryShortWeekdaySymbols
        return HStack(spacing: 6) {
            ForEach(0..<7, id: \.self) { day in
                let on = draft.days.contains(day)
                Button {
                    if on { draft.days.remove(day) } else { draft.days.insert(day) }
                } label: {
                    Text(names.indices.contains(day) ? names[day] : "\(day)")
                        .font(.footnote.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(on ? HubWorkspacePalette.accent.opacity(0.25) : HubWorkspacePalette.border.opacity(0.06),
                                    in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Calendar.current.weekdaySymbols.indices.contains(day) ? Calendar.current.weekdaySymbols[day] : "\(day)")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

/// The heartbeat: how often, between which hours, and what to check.
@MainActor
private struct HubHeartbeatEditor: View {
    @Environment(\.dismiss) private var dismiss
    let save: ([String: Any]) async -> Bool
    @State private var enabled: Bool
    @State private var every: Int
    @State private var start: Date
    @State private var end: Date
    @State private var checklist: String
    @State private var saving = false

    private static let everyChoices = [30, 60, 120, 240, 480]

    init(heartbeat: HubSchedule.Heartbeat, save: @escaping ([String: Any]) async -> Bool) {
        self.save = save
        _enabled = State(initialValue: heartbeat.enabled || heartbeat.checklist.isEmpty)
        _every = State(initialValue: Self.everyChoices.contains(heartbeat.everyMinutes) ? heartbeat.everyMinutes : 60)
        _start = State(initialValue: Self.time(heartbeat.start) ?? Self.time("08:00")!)
        _end = State(initialValue: Self.time(heartbeat.end) ?? Self.time("23:00")!)
        _checklist = State(initialValue: heartbeat.checklist)
    }

    var body: some View {
        NavigationView {
            HubForm {
                Section {
                    Toggle("Heartbeat on", isOn: $enabled)
                    Picker("Check every", selection: $every) {
                        ForEach(Self.everyChoices, id: \.self) { Text(HubScheduleView.interval($0)).tag($0) }
                    }
                    DatePicker("From", selection: $start, displayedComponents: .hourAndMinute)
                    DatePicker("Until", selection: $end, displayedComponents: .hourAndMinute)
                } footer: {
                    Text("Outside these hours HUB does not check at all.")
                }
                Section {
                    TextEditor(text: $checklist).frame(minHeight: 140).accessibilityLabel("Things to check")
                } header: {
                    Text("Things to check")
                } footer: {
                    Text("One per line, for example \"anything due today in my planner I haven't done\". HUB stays quiet when there is nothing to tell you.")
                }
            }
            .disabled(saving)
            .navigationTitle("Heartbeat")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        saving = true
                        let list = checklist.trimmingCharacters(in: .whitespacesAndNewlines)
                        let command: [String: Any] = ["action": "heartbeat", "heartbeat": [
                            "enabled": enabled && !list.isEmpty, "everyMinutes": every,
                            "start": Self.text(start), "end": Self.text(end), "checklist": list,
                            "timezone": TimeZone.current.identifier]]
                        Task {
                            if await save(command) { dismiss() }
                            saving = false
                        }
                    }
                    .disabled(saving || Self.text(start) == Self.text(end))
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private static func time(_ text: String) -> Date? {
        let parts = text.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2 else { return nil }
        return Calendar.current.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: Date())
    }

    private static func text(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }
}
/// The PC's whole screen, live: closed until tapped, about one picture a
/// second while open and the app is in front, full screen with pinch zoom.
@MainActor
struct HubScreenLiveCard: View {
    let api: HubConversationAPI
    @Binding var open: Bool
    let visible: Bool
    @ObservedObject private var activity = HubAppActivity.shared
    @State private var image: UIImage?
    @State private var updated: Date?
    @State private var failed = false
    @State private var fullScreen = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeOut(duration: 0.2)) { open.toggle() }
                if !open { image = nil; failed = false }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "display").foregroundStyle(HubWorkspacePalette.accent)
                    Text("PC screen").font(.subheadline.weight(.semibold))
                    if open, updated != nil {
                        Circle().fill(Color.red).frame(width: 6, height: 6).accessibilityHidden(true)
                        Text("Live").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(open ? "Hide" : "Watch").font(.footnote).foregroundStyle(HubWorkspacePalette.accent)
                }
                .frame(minHeight: 40)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("hub.work.screen")
            if open {
                Button { fullScreen = true } label: {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.black.opacity(0.35))
                        if let image {
                            Image(uiImage: image).resizable().scaledToFit()
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        } else if failed {
                            Text("The PC screen could not be captured. HUB may be restarting.")
                                .font(.footnote).foregroundStyle(.secondary).padding()
                        } else {
                            ProgressView()
                        }
                    }
                    .aspectRatio(16 / 9, contentMode: .fit)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("PC screen. Tap for full screen.")
            }
        }
        .task(id: open && visible && activity.isActive && !fullScreen) { await stream(open && visible && activity.isActive && !fullScreen) }
        .fullScreenCover(isPresented: $fullScreen) {
            HubScreenFullView(api: api)
        }
    }

    private func stream(_ running: Bool) async {
        guard running else { return }
        while !Task.isCancelled {
            do {
                let data = try await api.screenFrame()
                if let picture = UIImage(data: data) { image = picture; updated = Date(); failed = false }
            } catch {
                if Task.isCancelled { return }
                failed = image == nil
            }
            try? await Task.sleep(nanoseconds: 900_000_000)
        }
    }
}

/// Full-screen live PC screen with pinch zoom; turn the phone for a bigger view.
@MainActor
struct HubScreenFullView: View {
    let api: HubConversationAPI
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var activity = HubAppActivity.shared
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            if let image {
                HubLiveScreenImage(image: image).ignoresSafeArea()
            } else if failed {
                Text("The PC screen could not be captured.").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.headline).frame(width: 44, height: 44)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .padding(16)
            .accessibilityLabel("Close")
        }
        .preferredColorScheme(.dark)
        .task(id: activity.isActive) {
            guard activity.isActive else { return }
            while !Task.isCancelled {
                do {
                    let data = try await api.screenFrame()
                    if let picture = UIImage(data: data) { image = picture; failed = false }
                } catch {
                    if Task.isCancelled { return }
                    failed = image == nil
                }
                try? await Task.sleep(nanoseconds: 700_000_000)
            }
        }
    }
}

/// A picture you can pinch to zoom and drag, keeping its zoom between updates.
struct HubLiveScreenImage: UIViewRepresentable {
    let image: UIImage

    func makeUIView(context: Context) -> UIScrollView {
        let scroll = UIScrollView()
        scroll.minimumZoomScale = 1
        scroll.maximumZoomScale = 6
        scroll.backgroundColor = .black
        scroll.showsVerticalScrollIndicator = false
        scroll.showsHorizontalScrollIndicator = false
        scroll.delegate = context.coordinator
        let view = UIImageView(image: image)
        view.contentMode = .scaleAspectFit
        view.tag = 7
        scroll.addSubview(view)
        return scroll
    }

    func updateUIView(_ scroll: UIScrollView, context: Context) {
        guard let view = scroll.viewWithTag(7) as? UIImageView else { return }
        view.image = image
        if scroll.zoomScale == 1 { view.frame = scroll.bounds; scroll.contentSize = scroll.bounds.size }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        func viewForZooming(in scrollView: UIScrollView) -> UIView? { scrollView.viewWithTag(7) }
        func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
            if scale <= 1, let view { view.frame = scrollView.bounds; scrollView.contentSize = scrollView.bounds.size }
        }
    }
}

/// Knowledge AI's plan for the whole library, in plain sentences, with the
/// choice to apply it. Approving also lets later reviews apply directly.
struct HubLibraryPlanView: View {
    let plan: HubHomeKnowledge.Library.Plan
    let busy: Bool
    let error: String?
    var pushed = false
    let apply: () -> Void
    let notNow: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        HubNavigation(pushed: pushed) {
            List {
                Section {
                    Text(plan.note).font(.body)
                } header: { Text("Knowledge AI") } footer: {
                    Text("Nothing changes until you apply. Every change is saved in the domain history and can be undone. After you approve this once, Knowledge AI keeps the library in order by itself.")
                }
                Section("Changes") {
                    ForEach(plan.changes.indices, id: \.self) { index in
                        Text(plan.changes[index]).font(.subheadline)
                    }
                }
                if let error { Section { Text(error).foregroundStyle(.red) } }
            }
            .navigationTitle("Library Plan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) { if !pushed { Button("Close") { dismiss() } } }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button("Not Now", role: .destructive) { notNow() }.disabled(busy)
                    Spacer()
                    Button { apply() } label: {
                        if busy { ProgressView() } else { Text("Apply Plan").font(.body.weight(.semibold)) }
                    }
                    .disabled(busy)
                    .accessibilityIdentifier("hub.knowledge.libraryPlan.apply")
                }
            }
        }
    }
}
