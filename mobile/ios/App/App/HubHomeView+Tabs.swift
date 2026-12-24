import SwiftUI
import UIKit
import HubNative

// The main tabs (Home, Projects, Apps, Brain), the bar under them and the
// panels that open from Home's tiles.
extension HubHomeView {
    /// Nothing covers the main tabs.
    var uncovered: Bool { selectedChat == nil && !pageOpen }
    /// Home is on screen with nothing covering it.
    var homeVisible: Bool { tab == .home && uncovered }

    /// A tab is built when it is first opened and then kept, so it comes back
    /// at once and where you left it.
    var workspaceContent: some View {
        AnyView(ZStack {
            HubAurora(tab: tab, moving: uncovered)
            ForEach(HubTab.allCases, id: \.self) { value in
                if value == tab || seenTabs.contains(value) {
                    tabContent(value)
                        .opacity(value == tab ? 1 : 0)
                        .allowsHitTesting(value == tab)
                        .accessibilityHidden(value != tab)
                        // The open tab lies on top: a tab kept underneath, such
                        // as the Brain graph, never takes a touch meant for it.
                        .zIndex(value == tab ? 1 : 0)
                }
            }
        }
        .overlay(alignment: .top) { HubStatusBarShade() }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // While typing, the keyboard has the bottom of the screen.
            if !todoFocused { tabBar }
        }
        .animation(.easeOut(duration: 0.16), value: tab)
        .onChange(of: tab) { value in
            hideKeyboard()
            seenTabs.insert(value)
        }
        .onAppear { seenTabs.insert(tab) }
        .hubChannelNaming($naming) { name, parent in await createChannel(name, parent: parent) }
        .task(id: HomeLoad(api: connectedAPI, visible: homeVisible)) {
            guard homeVisible, let api = chatAPI(), connectedAPI != nil else { return }
            briefing.api = api
            await briefing.load()
        }
        .task(id: HomeLoad(api: connectedAPI, visible: homeVisible)) {
            guard homeVisible, let api = chatAPI(), connectedAPI != nil else { return }
            steps.load()
            markets.api = api
            await markets.follow()
        }
        // Live while Home is on screen: every few seconds when something runs, slowly otherwise.
        .task(id: homeVisible) {
            guard homeVisible else { return }
            while !Task.isCancelled {
                let busy = model.work?.byId.values.contains { $0.running } == true
                do { try await Task.sleep(nanoseconds: busy ? 3_000_000_000 : 15_000_000_000) } catch { return }
                refreshWork()
            }
        })
    }

    struct HomeLoad: Equatable {
        let api: ObjectIdentifier?
        let visible: Bool
    }

    var connectedAPI: ObjectIdentifier? {
        model.connection == .connected ? chatAPI().map { ObjectIdentifier($0) } : nil
    }

    func tabContent(_ value: HubTab) -> AnyView {
        switch value {
        case .home: return AnyView(homeTab)
        case .projects: return AnyView(projectsTab)
        case .apps: return AnyView(appsTab)
        case .brain: return AnyView(brainTab)
        }
    }

    // MARK: - The bar and the assistant

    var tabBar: some View {
        HubTabBar(tab: $tab, assistant: HubAssistantName.current, opening: channels.opening == HubChannelRef.main.id || creatingChat,
                  openAssistant: openAssistant) {
            Button { voice() } label: { Label("Talk", systemImage: "waveform") }
            Button { voiceControl(.camera) } label: { Label("Camera", systemImage: "camera") }
            Divider()
            Button { Task { await newChat() } } label: { Label("New chat", systemImage: "square.and.pencil") }
            startChatAction("Photos", icon: "photo", action: .photos)
            startChatAction("Files", icon: "paperclip", action: .files)
            startChatAction("Research", icon: "magnifyingglass", action: .research)
        }
    }

    func openAssistant() {
        guard model.connection == .connected else { connect(); return }
        openChannel(.main)
    }

    func startChatAction(_ title: LocalizedStringKey, icon: String, action: HubNativeChatRequest.ComposerAction) -> some View {
        Button {
            hideKeyboard()
            Task { await newChat(action: action) }
        } label: { Label(title, systemImage: icon) }
        .disabled(model.connection != .connected)
    }

    var canEditPlanner: Bool {
        model.connection == .connected && !model.plannerSaving
    }

    // MARK: - Panels

    /// What opens over Home from a tile.
    enum HomePanel: String, Identifiable {
        case stocks, news, work, pc
        var id: String { rawValue }
        var title: LocalizedStringKey {
            switch self {
            case .stocks: return "Stocks"
            case .news: return "News"
            case .work: return "Work"
            case .pc: return "Mini PC"
            }
        }
    }

    func homePanelView(_ panel: HomePanel) -> some View {
        HubNavigation {
            ScrollView {
                homePanelContent(panel)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .hubBackdrop()
            .navigationTitle(panel.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { homePanel = nil } } }
        }
        .tint(accent)
        .hubPanelSize()
    }

    @ViewBuilder func homePanelContent(_ panel: HomePanel) -> some View {
        switch panel {
        case .stocks: HubMarketsPanel(model: markets)
        case .news:
            HubBriefingCard(model: briefing) {
                homePanel = nil
                // The topics page opens once the panel has gone down.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { briefingTopicsOpen = true }
            }
        case .work:
            if let work = model.work { workSummary(work) }
            else { Text("Could not load the work on your PC.").foregroundStyle(.secondary) }
        case .pc:
            if let api = chatAPI(), model.connection == .connected {
                HubScreenLiveCard(api: api, open: $screenLiveOpen, visible: homePanel == .pc)
                    .onAppear { screenLiveOpen = true }
                    .onDisappear { screenLiveOpen = false }
            } else {
                Text("Your PC is not connected.").foregroundStyle(.secondary)
            }
        }
    }
}
