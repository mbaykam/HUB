import UIKit
import WebKit
import SafariServices
import SwiftUI
import os
import Network
import HubNative

/// Both installed static UI and remote HUB use a plain, unprivileged web view. No Capacitor
/// bridge, script message handler, injected cookie, or agent-controlled native API.
final class HubConnectionViewController: UIViewController, WKNavigationDelegate, WKUIDelegate {
    private let savedOriginKey = HubClientConfiguration.serverPreferenceKey
    private var server: HubServer?
    private var webView: WKWebView!
    private let home = HubHomeModel()
    private var homeState = HubHomeState()
    private var homeController: UIHostingController<HubHomeView>!
    private let workspaceBar = UIStackView()
    private var conversationAPI: HubConversationAPI?
    private var lastAccessRenewal: Date?
    private var sendTask: Task<Void, Never>?
    private var showingHome = true
    private var firstAppearance = true
    #if DEBUG && targetEnvironment(simulator)
    private let showHomeFixture = ProcessInfo.processInfo.arguments.contains("--hub-native-home-fixture")
    #endif
    /// Home's planner came from the phone's copy and has not been checked yet.
    private var plannerIsSaved = false
    private let bootstrapStarted = ProcessInfo.processInfo.systemUptime
    private var networkMonitor: NWPathMonitor?
    private var networkWasAvailable: Bool?
    private let launchLog = Logger(subsystem: "com.mbaykam.hub", category: "HomeLaunch")
    private let message = UILabel()
    private let recovery = UIStackView()
    private let recoveryVoice = UIButton(type: .system)
    private var probe: Task<Void, Never>?
    /// When HUB last answered Home's connection check (system uptime).
    private var lastHomeCheck: TimeInterval?
    /// The next try by itself after HUB could not be reached.
    private var retryHome: Task<Void, Never>?
    private var homeFailures = 0
    private var api: HubVoiceAPI?
    private var uiAPI: HubInstalledUIAPI?
    private var connectionGeneration = 0
    private var connected = false
    private var chatAttachmentStore: HubAttachmentStore?
    private var chatAttachmentAPI: HubAttachmentAPI?
    private var notificationDestination: HubNotificationDestination?
    private var voice: HubNativeVoice? {
        get { HubAssistantCoordinator.shared.voice }
        set { HubAssistantCoordinator.shared.adopt(newValue) }
    }
    private var deviceState: HubDeviceState?
    private var openChatWhenVoiceConnects = false
    /// The last status noted for a call started without the voice screen.
    private var lastQuietStatus: String?
    /// The current call was started without the voice screen just to share the screen.
    private var callOnlyForScreen = false
    /// Started while the PC was watched: the picture stays, its chat does not open.
    private var callOverPC = false
    private var openCameraWhenVoiceConnects = false
    /// Screen or camera to share as soon as a call started from a chat connects.
    private var shareWhenVoiceConnects: HubVoiceCallControl?
    private var cameraVision: HubCameraVision?
    private var cameraHost: UIViewController?
    private var keyboardObserver: NSObjectProtocol?
    private var lifecycleObservers: [NSObjectProtocol] = []
    private var pageDeadline: Task<Void, Never>?
    private var pageRecovery = HubPageRecovery()
    private var pageEpoch = 0
    private var inspectingPageEpoch: Int?
    private var activeNavigation: WKNavigation?
    private var showingPageLoad = false
    deinit { networkMonitor?.cancel(); sendTask?.cancel(); probe?.cancel(); pageDeadline?.cancel(); api?.invalidate(); uiAPI?.invalidate(); if let keyboardObserver { NotificationCenter.default.removeObserver(keyboardObserver) }; lifecycleObservers.forEach { NotificationCenter.default.removeObserver($0) } }

    override var preferredStatusBarStyle: UIStatusBarStyle {
        showingHome ? .lightContent : .default
    }

    /// The app is always dark; only HUB's sign-in web page follows the phone.
    private func applyDarkAppearance() {
        guard showingHome else { return }
        overrideUserInterfaceStyle = .dark
        viewIfLoaded?.window?.overrideUserInterfaceStyle = .dark
        setNeedsStatusBarAppearanceUpdate()
        navigationController?.setNeedsStatusBarAppearanceUpdate()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        applyDarkAppearance()
        view.backgroundColor = HubHomeView.backgroundColor
        navigationController?.setNavigationBarHidden(true, animated: false)
        lifecycleObservers.append(NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.validateForegroundPage()
                await HubNotifications.shared.reportArrived()
            }
        })
        lifecycleObservers.append(NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.cancelPageDeadline() }
        })
        lifecycleObservers.append(NotificationCenter.default.addObserver(forName: HubSiriInbox.arrived, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.deliverSiriMessage() }
        })
        lifecycleObservers.append(NotificationCenter.default.addObserver(forName: HubQuickActions.arrived, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.deliverQuickAction() }
        })
        lifecycleObservers.append(NotificationCenter.default.addObserver(forName: HubScreenShareStatus.activeChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.syncVoiceSummary() }
        })
        // Step notes for phone-only failures go to HUB once it is connected.
        HubDiagnostics.sink = { [weak self] notes in
            guard let self, self.connected, let api = self.conversationAPI else { return false }
            do { try await api.reportDiagnostics(notes); return true } catch { return false }
        }
        // Notes work from the phone's copy; HUB is used whenever it is connected.
        HubNotesModel.shared.api = { [weak self] in
            guard let self, self.connected else { return nil }
            return self.conversationAPI
        }
        message.font = .preferredFont(forTextStyle: .caption1)
        message.adjustsFontForContentSizeCategory = true
        message.textColor = .secondaryLabel
        message.textAlignment = .center
        message.numberOfLines = 0
        message.text = "Connect to your HUB to get started."
        message.accessibilityTraits = .updatesFrequently
        let connectButton = UIButton(type: .system)
        connectButton.setTitle("Connect to HUB", for: .normal)
        connectButton.addAction(UIAction { [weak self] _ in self?.showConnection() }, for: .touchUpInside)
        let retryButton = UIButton(type: .system)
        retryButton.setTitle("Retry", for: .normal)
        retryButton.addAction(UIAction { [weak self] _ in self?.reload() }, for: .touchUpInside)
        recovery.axis = .vertical
        recovery.spacing = 16
        recovery.translatesAutoresizingMaskIntoConstraints = false
        recoveryVoice.setTitle("Open voice controls", for: .normal)
        recoveryVoice.addAction(UIAction { [weak self] _ in self?.showVoice() }, for: .touchUpInside)
        recoveryVoice.isHidden = true
        let recoveryControls: [UIView] = [message, connectButton, retryButton, recoveryVoice]
        recoveryControls.forEach { recovery.addArrangedSubview($0) }
        workspaceBar.translatesAutoresizingMaskIntoConstraints = false
        workspaceBar.alignment = .center
        workspaceBar.isLayoutMarginsRelativeArrangement = true
        workspaceBar.layoutMargins = UIEdgeInsets(top: 0, left: 14, bottom: 0, right: 14)
        let homeButton = UIButton(type: .system)
        homeButton.setTitle("‹ Home", for: .normal)
        homeButton.addAction(UIAction { [weak self] _ in self?.returnHome() }, for: .touchUpInside)
        workspaceBar.addArrangedSubview(homeButton)
        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        homeButton.setContentHuggingPriority(.required, for: .horizontal)
        workspaceBar.addArrangedSubview(spacer)
        view.addSubview(workspaceBar)
        view.addSubview(recovery)
        NSLayoutConstraint.activate([
            workspaceBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            workspaceBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            workspaceBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            workspaceBar.heightAnchor.constraint(equalToConstant: 44),
            recovery.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor),
            recovery.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
            recovery.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24)
        ])
        workspaceBar.isHidden = true
        recovery.isHidden = true

        let screen = HubHomeView(model: home, connect: { [weak self] in self?.performHomeConnectionAction() },
            voice: { [weak self] in self?.openHomeVoice() }, options: { [weak self] in self?.showOptions() },
            openChat: { [weak self] id in self?.openChat(id) },
            send: { [weak self] in self?.sendHomeDraft() },
            addTodo: { [weak self] id, title, horizon in
                await self?.changeHomePlanner { try await $0.addTodo(id: id, title: title, horizon: horizon) } ?? false
            },
            completeTodo: { [weak self] item in
                Task { [weak self] in _ = await self?.changeHomePlanner { try await $0.completeTodo(item) } }
            }, restorePlannerItem: { [weak self] item in
                Task { [weak self] in _ = await self?.changeHomePlanner { try await $0.restorePlannerItem(item) } }
            }, savePlannerItem: { [weak self] draft in
                await self?.changeHomePlanner { try await $0.savePlannerItem(draft) } ?? false
            }, removePlannerItem: { [weak self] item in
                await self?.changeHomePlanner { try await $0.removePlannerItem(item) } ?? false
            }, purgePlannerItems: { [weak self] item in
                await self?.changeHomePlanner { api in
                    if let item { return try await api.purgePlannerItem(item) }
                    return try await api.clearPlannerHistory()
                } ?? false
            }, readKnowledgeNote: { [weak self] id in
                guard let self, self.connected, let api = self.conversationAPI else { throw HubAttachmentError.unavailable }
                let generation = self.connectionGeneration
                let note = try await api.knowledgeNote(id: id)
                guard generation == self.connectionGeneration else { throw CancellationError() }
                return note
            }, attachments: { [weak self] in
                guard let self, self.connected, let server = self.server, let upload = self.chatAttachmentAPI else { return nil }
                if self.chatAttachmentStore == nil,
                   let base = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                          appropriateFor: nil, create: true) {
                    self.chatAttachmentStore = try? HubAttachmentStore(root: base.appendingPathComponent("HubAttachmentOutbox", isDirectory: true))
                }
                guard let store = self.chatAttachmentStore else { return nil }
                return HubChatAttachmentContext(server: server, store: store, upload: upload)
            }, chatAPI: { [weak self] in
                // Also while connecting or offline: chats and pages open with
                // what the phone kept, and catch up once HUB answers.
                guard let self, self.home.connection != .needsSetup, self.home.connection != .signInRequired else { return nil }
                return self.conversationAPI
            }, readTasks: { [weak self] in
                guard let self, self.connected, let api = self.conversationAPI else { throw HubAttachmentError.unavailable }
                let generation = self.connectionGeneration
                let tasks = try await api.workspaceTasks()
                guard generation == self.connectionGeneration else { throw CancellationError() }
                return tasks
            }, voiceControl: { [weak self] control in self?.controlVoice(control) },
            voiceInChat: { [weak self] id, share in self?.startVoiceInChat(id, share: share) })
        HubLiveCall.shared.start = { [weak self] in self?.startCallOverPC() }
        HubLiveCall.shared.mute = { [weak self] in self?.voice?.toggleMute() }
        HubLiveCall.shared.end = { [weak self] in self?.voice?.end() }
        let controller = UIHostingController(rootView: screen)
        homeController = controller
        addChild(controller)
        controller.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(controller.view)
        NSLayoutConstraint.activate([
            // To the very top: SwiftUI keeps content under the clock, the backdrop fills behind it.
            controller.view.topAnchor.constraint(equalTo: view.topAnchor),
            controller.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            controller.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            controller.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        controller.didMove(toParent: self)
        #if DEBUG && targetEnvironment(simulator)
        if showHomeFixture {
            seedHomeFixture()
            return
        }
        #endif
        if let address = UserDefaults.standard.string(forKey: savedOriginKey), let saved = try? HubServer(address: address) {
            // Before the first frame, so Home opens with its last content.
            home.connection = .connecting
            connect(saved)
        }
        HubNotifications.shared.destinationHandler = { [weak self] destination in self?.openNotification(destination) }
        HubNotifications.shared.agendaHandler = { [weak self] in
            guard let self else { return }
            if self.presentedViewController != nil { self.dismiss(animated: true) { self.home.openAgenda = true } }
            else { self.home.openAgenda = true }
        }
        HubNotifications.shared.historyHandler = { [weak self] in
            guard let self else { return }
            if self.presentedViewController != nil { self.dismiss(animated: true) { self.home.openNotifications = true } }
            else { self.home.openNotifications = true }
        }
        HubNotifications.shared.reminderHandler = { [weak self] job in
            guard let self else { return }
            if self.presentedViewController != nil { self.dismiss(animated: true) { self.home.openReminder = job } }
            else { self.home.openReminder = job }
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if showingHome { applyDarkAppearance() }
        syncVoiceSummary()
        if firstAppearance {
            let elapsed = Int((ProcessInfo.processInfo.systemUptime - bootstrapStarted) * 1000)
            launchLog.info("Native Home appeared in \(elapsed, privacy: .public) ms")
            #if DEBUG && targetEnvironment(simulator)
            if showHomeFixture {
                firstAppearance = false
                return
            }
            #endif
            firstAppearance = false
            HubPhoneSense.shared.attach(conversationAPI)
            refreshHome()
            monitorHomeNetwork()
        }
    }

    #if DEBUG && targetEnvironment(simulator)
    private func seedHomeFixture() {
        // What an earlier test typed or moved does not belong to this one.
        let keepsPlace = ProcessInfo.processInfo.arguments.contains("--hub-keep-place")
        for key in UserDefaults.standard.dictionaryRepresentation().keys
        where key.hasPrefix("hub.chat.draft.") && !keepsPlace || ["hub.chats.unused", "hub.live.small", "hub.live.corner"].contains(key) {
            UserDefaults.standard.removeObject(forKey: key)
        }
        let decoder = JSONDecoder()
        let graph = HubBrainFixture.graph ?? """
            {"nodes":[{"id":"note-project","title":"Planning a coding project","kind":"note"},
             {"id":"note-device","title":"Mobile development","kind":"note"},
             {"id":"note-research","title":"Research notes","kind":"note"},
             {"id":"archive-1","title":"An earlier conversation","kind":"conversation"}],
             "edges":[{"source":"note-device","target":"note-project"},{"source":"note-project","target":"note-research"}],
             "domains":[{"id":"coding","title":"Coding Projects","status":"active"},
             {"id":"research","title":"Knowledge AI","status":"active"}],
             "memberships":[{"nodeId":"note-project","domainId":"coding"},{"nodeId":"note-device","domainId":"coding"},
             {"nodeId":"note-research","domainId":"research"}]}
            """
        func day(_ offset: Int) -> String {
            let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: Date().addingTimeInterval(Double(offset) * 86_400))
            return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        }
        let planner = """
            {"revision":1,"items":[{"id":"11111111-1111-4111-8111-111111111111","title":"Review the weekly plan",
             "kind":"todo","state":"open","horizon":"near","deleted":false,"version":1},
             {"id":"22222222-2222-4222-8222-222222222222","title":"Ask the workshop about the birch shelf and its delivery",
             "kind":"todo","state":"open","horizon":"near","deleted":false,"version":1,"date":"\(day(1))"},
             {"id":"33333333-3333-4333-8333-333333333333","title":"Return the library books",
             "kind":"todo","state":"open","horizon":"near","deleted":false,"version":1},
             {"id":"44444444-4444-4444-8444-444444444444","title":"Lunch with Fixture Friend",
             "kind":"event","state":"open","deleted":false,"version":1,"date":"\(day(0))"},
             {"id":"55555555-5555-4555-8555-555555555555","title":"Fixture Friend's birthday",
             "kind":"event","state":"open","deleted":false,"version":1,"date":"\(day(8))","repeat":"yearly"}]}
            """
        let work = """
            {"byId":{"fixture-work":{"title":"Collect reading notes","running":true,"completed":false,
             "failed":false,"stopped":false,"updatedAt":1794500000000}}}
            """
        home.knowledge = try? decoder.decode(HubHomeKnowledge.self, from: Data(graph.utf8))
        home.planner = try? decoder.decode(HubHomePlanner.self, from: Data(planner.utf8))
        home.work = try? decoder.decode(HubHomeWork.self, from: Data(work.utf8))
        let now = Date().timeIntervalSince1970 * 1_000
        home.conversations = [HubConversationChoice(sessionId: "fixture-work", title: "Collect reading notes", updatedAt: 0),
                              HubConversationChoice(sessionId: "fixture-soup", title: "Lentil soup for four", updatedAt: now - 3_000_000),
                              HubConversationChoice(sessionId: "fixture-drill", title: "Which drill bit for birch plywood", updatedAt: now - 90_000_000),
                              HubConversationChoice(sessionId: "fixture-train", title: "Train times to the coast and a place to stay near the harbour", updatedAt: now - 400_000_000)]
        home.connection = .connected
        if ProcessInfo.processInfo.arguments.contains("--hub-native-missing-data") {
            // As after a few tries that did not work: no graph, and an old calendar.
            home.missing = [.graph, .planner]
            home.knowledge = nil
        }
        if Self.voiceBarFixture {
            home.voiceCall = HubVoiceCallSummary(sessionID: "fixture-work", status: "Listening", muted: false,
                                                 hearing: "Can you show me where the reset button is", startedAt: Date().addingTimeInterval(-43))
            HubLiveCall.shared.call = home.voiceCall
        }
        if ProcessInfo.processInfo.arguments.contains("--hub-native-read-fixture"),
           let fixtureServer = try? HubServer(address: "https://hub-workspace-fixture.invalid") {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [HubWorkspaceFixtureProtocol.self]
            let api = HubConversationAPI(server: fixtureServer, configuration: configuration) { [] }
            if ProcessInfo.processInfo.arguments.contains("--hub-native-chat-fixture") {
                api.simulatorChatFrames = HubWorkspaceChatFixture.shared.frames
            }
            conversationAPI = api
            if HubFilesFixture.on, let store = HubFilesFixture.outbox() {
                server = fixtureServer
                chatAttachmentStore = store
                chatAttachmentAPI = HubAttachmentAPI(server: fixtureServer, configuration: configuration) { [] }
                Task { await HubFilesFixture.fill(store, server: fixtureServer) }
            }
            connected = true
        }
    }
    #endif

    private func monitorHomeNetwork() {
        let monitor = NWPathMonitor()
        networkMonitor = monitor
        monitor.pathUpdateHandler = { [weak self] path in
            let available = path.status == .satisfied
            Task { @MainActor [weak self] in
                guard let self else { return }
                let restored = self.networkWasAvailable == false && available
                self.networkWasAvailable = available
                if restored, self.showingHome, self.home.connection != .connected,
                   UIApplication.shared.applicationState == .active {
                    self.homeFailures = 0
                    self.refreshHome(force: true)
                }
            }
        }
        monitor.start(queue: DispatchQueue(label: "com.mbaykam.hub.connectivity"))
    }

    private func prepareWebView() {
        guard webView == nil else { return }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        config.applicationNameForUserAgent = "HUBiOS/0.2"
        // Do not add native message handlers to this configuration.
        webView = HubWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.isOpaque = false
        webView.backgroundColor = .systemBackground
        webView.scrollView.backgroundColor = .systemBackground
        webView.allowsBackForwardNavigationGestures = true
        webView.translatesAutoresizingMaskIntoConstraints = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.keyboardDismissMode = .interactive
        hideKeyboardShortcuts(in: webView)
        keyboardObserver = NotificationCenter.default.addObserver(forName: UIResponder.keyboardWillShowNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in guard let self, let webView = self.webView else { return }; self.hideKeyboardShortcuts(in: webView) }
        }
        view.insertSubview(webView, belowSubview: recovery)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: workspaceBar.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: false)
    }

    private func showContent() { recovery.isHidden = true; webView.isHidden = false }
    // Public UIKit API only: no private WebKit classes, method replacement or
    // privileged script access to the remote page.
    private func hideKeyboardShortcuts(in view: UIView) {
        view.inputAssistantItem.leadingBarButtonGroups = []
        view.inputAssistantItem.trailingBarButtonGroups = []
        for child in view.subviews { hideKeyboardShortcuts(in: child) }
    }
    private func showRecovery(_ text: String) {
        cancelPageDeadline(); showingPageLoad = false
        activeNavigation = nil
        probe?.cancel(); connected = false
        webView?.stopLoading()
        message.text = text; recoveryVoice.isHidden = voice?.isActive != true
        recovery.isHidden = false; webView.isHidden = true
    }
    private func cancelPageDeadline() { pageDeadline?.cancel(); pageDeadline = nil; pageRecovery.cancel() }
    private func watchPage(timeout: UInt64) {
        pageDeadline?.cancel()
        pageEpoch = pageRecovery.begin()
        let epoch = pageEpoch
        pageDeadline = Task { [weak self] in
            for _ in 0..<timeout {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled, let self, UIApplication.shared.applicationState != .background else { return }
                self.inspectVisiblePage()
            }
            guard !Task.isCancelled, let self, UIApplication.shared.applicationState != .background,
                  self.pageRecovery.expired(epoch) else { return }
            self.showRecovery("HUB did not finish opening. Check your connection, then tap Retry. Your conversations stay on HUB.")
        }
    }
    private func preparePageLoad() {
        probe?.cancel(); connected = false; showingPageLoad = true
        message.text = "Opening HUB…"
        recoveryVoice.isHidden = voice?.isActive != true
        recovery.isHidden = false
        // Keep WebKit onscreen so its real renderer can receive animation frames.
        webView.isHidden = false
        watchPage(timeout: 25)
    }
    private func inspectVisiblePage() {
        // During provisional navigation, WebKit still exposes the old document.
        // Its contents must not satisfy the new page's opening deadline.
        guard !webView.isLoading, pageDeadline != nil, inspectingPageEpoch != pageEpoch else { return }
        let epoch = pageEpoch
        inspectingPageEpoch = epoch
        let expression = "!!document.body && (document.body.innerText.trim().length > 0 || !!document.body.querySelector('input,button,iframe'))"
        webView.evaluateJavaScript(expression) { [weak self] value, _ in
            guard let self else { return }
            if self.inspectingPageEpoch == epoch { self.inspectingPageEpoch = nil }
            guard !self.webView.isLoading, value as? Bool == true, self.pageRecovery.visible(epoch) else { return }
            self.pageDeadline?.cancel(); self.pageDeadline = nil
            if self.showingPageLoad { self.showingPageLoad = false; self.showContent() }
        }
    }
    private func validateForegroundPage() {
        guard !firstAppearance else { return }
        if showingHome {
            syncVoiceSummary()
            refreshHome()
            return
        }
        guard isViewLoaded, view.window != nil, let server, recovery.isHidden || showingPageLoad else { return }
        // Inspect first; never reload a healthy page or a user's current draft.
        watchPage(timeout: showingPageLoad ? 25 : 8)
        webView.setNeedsLayout()
        inspectVisiblePage()
        if let url = webView.url, server.contains(url), !webView.isLoading { checkConnection(server) }
    }
    private func showNotice(_ text: String) {
        message.text = text
        guard presentedViewController == nil else { return }
        let alert = UIAlertController(title: "HUB", message: text, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }
    private func showOptions() {
        let sheet = UIAlertController(title: "iPhone", message: message.text, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: voice?.isActive == true ? "Open voice controls" : "Voice", style: .default) { [weak self] _ in self?.afterOptions { $0.showVoice() } })
        sheet.addAction(UIAlertAction(title: "Files", style: .default) { [weak self] _ in self?.afterOptions { $0.showSharedFiles() } })
        sheet.addAction(UIAlertAction(title: "Notifications", style: .default) { [weak self] _ in self?.afterOptions { HubNotifications.shared.show(from: $0) } })
        sheet.addAction(UIAlertAction(title: "Connection", style: .default) { [weak self] _ in self?.afterOptions { $0.showConnection() } })
        let sense = HubPhoneSense.shared
        sheet.addAction(UIAlertAction(title: sense.enabled ? "Phone context: On" : "Phone context: Off", style: .default) { [weak self] _ in
            self?.afterOptions { controller in
                sense.enabled.toggle()
                controller.showNotice(sense.enabled
                    ? "Assistants can ask for this iPhone's location, nearby places and battery while HUB is open."
                    : "Assistants no longer receive this iPhone's location or surroundings.")
            }
        })
        if server != nil {
            sheet.addAction(UIAlertAction(title: "Cloudflare access token", style: .default) { [weak self] _ in self?.afterOptions { $0.showAccessToken() } })
        }
        sheet.addAction(UIAlertAction(title: showingHome ? "Refresh HUB" : "Retry sign-in", style: .default) { [weak self] _ in
            self?.afterOptions { $0.reload() }
        })
        sheet.addAction(UIAlertAction(title: "Sign out on this iPhone", style: .destructive) { [weak self] _ in self?.afterOptions { $0.confirmSignOut() } })
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        sheet.popoverPresentationController?.sourceView = view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.safeAreaInsets.top, width: 1, height: 1)
        present(sheet, animated: true)
    }
    private func afterOptions(_ action: @escaping (HubConnectionViewController) -> Void) {
        dismiss(animated: true) { [weak self] in guard let self else { return }; action(self) }
    }

    private func showConnection(error: String? = nil, address: String? = nil) {
        guard !home.sending else { return }
        guard voice?.isActive != true else { showEndVoiceFirst(); return }
        let sheet = UIAlertController(title: "Connect to HUB", message: error ?? "Enter your secure HUB address. Sign in on the next screen; your session stays on this iPhone.", preferredStyle: .alert)
        sheet.addTextField { field in
            field.placeholder = "https://hub.example.com"
            field.text = address ?? self.server?.origin.absoluteString
            field.keyboardType = .URL
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
            field.accessibilityLabel = "Secure HUB address"
        }
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        sheet.addAction(UIAlertAction(title: "Connect", style: .default) { [weak self, weak sheet] _ in
            let value = sheet?.textFields?.first?.text ?? ""
            guard let candidate = try? HubServer(address: value) else {
                DispatchQueue.main.async { self?.showConnection(error: "Use an HTTPS address with no login token, password, or extra path.", address: value) }
                return
            }
            self?.connect(candidate)
        })
        present(sheet, animated: true)
    }

    private func connect(_ value: HubServer) {
        if let server, server != value {
            HubNotifications.shared.disable()
            home.draft = ""
        }
        connectionGeneration += 1
        probe?.cancel()
        connected = false
        server = value
        let nativeState = HubDeviceState(server: value, store: HubKeychainStore())
        deviceState = nativeState
        // Set before any API session exists, so every request carries it.
        HubAccessHeaders.use(try? nativeState.accessToken(), for: value)
        lastAccessRenewal = nil
        api?.invalidate()
        uiAPI?.invalidate()
        let cookies: () async -> [HTTPCookie] = {
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async {
                    if UIApplication.shared.applicationState == .background {
                        continuation.resume(returning: (try? nativeState.cookies()) ?? [])
                    } else {
                        WKWebsiteDataStore.default().httpCookieStore.getAllCookies {
                            continuation.resume(returning: $0)
                        }
                    }
                }
            }
        }
        api = HubVoiceAPI(server: value, cookies: cookies)
        let shared = HubConversationAPI(server: value, cookies: cookies)
        uiAPI = HubInstalledUIAPI(sharing: shared)
        conversationAPI = shared
        chatAttachmentAPI = HubAttachmentAPI(server: value, cookies: cookies)
        // At launch this waits for the first appearance: it may ask for permission.
        if !firstAppearance { HubPhoneSense.shared.attach(conversationAPI) }
        UserDefaults.standard.set(value.origin.absoluteString, forKey: savedOriginKey)
        // The last content shows at once; what HUB sends replaces it. Work is
        // not kept: an old copy would claim something is still running.
        home.knowledge = nil
        home.planner = conversationAPI?.saved(.planner)
        plannerIsSaved = home.planner != nil
        if let conversationAPI {
            let generation = connectionGeneration
            Task { [weak self] in
                let graph = await conversationAPI.savedInBackground(.knowledge, as: HubHomeKnowledge.self)
                guard let self, generation == self.connectionGeneration, self.home.knowledge == nil,
                      self.home.connection != .signInRequired else { return }
                self.home.knowledge = graph
            }
        }
        home.plannerSaving = false
        home.plannerError = nil
        // The last chat list shows at once; the live one replaces it.
        home.conversations = Self.savedChats(for: value)
        home.work = nil
        home.workUnavailable = false
        home.uncertainChat = nil
        home.sendError = nil
        if !firstAppearance { returnHome() }
    }

    private func refreshHome(force: Bool = false) {
        #if DEBUG && targetEnvironment(simulator)
        if showHomeFixture { return }
        #endif
        guard showingHome, !home.sending, !home.plannerSaving else { return }
        // Back on Home within a few minutes of a good connection check: keep
        // everything usable and refresh the data behind it.
        if !force, connected, server != nil, let conversationAPI, let last = lastHomeCheck,
           ProcessInfo.processInfo.systemUptime - last < 1_800, let attempt = homeState.renew() {
            home.refreshing = true
            home.missing = []
            probe?.cancel()
            probe = Task { [weak self] in
                guard let self else { return }
                async let knowledge: Void = self.loadHomeKnowledge(conversationAPI, attempt: attempt)
                async let planner: Void = self.loadHomePlanner(conversationAPI, attempt: attempt)
                async let chats: Void = self.loadHomeChats(conversationAPI, attempt: attempt)
                async let work: Void = self.loadHomeWork(conversationAPI, attempt: attempt)
                _ = await (knowledge, planner, chats, work)
                guard !Task.isCancelled, self.showingHome, self.homeState.isCurrent(attempt) else { return }
                self.home.refreshing = false
                if self.home.missing.isEmpty { self.lastHomeCheck = ProcessInfo.processInfo.systemUptime }
            }
            return
        }
        let started = ProcessInfo.processInfo.systemUptime
        let attempt = homeState.begin(hasServer: server != nil)
        connected = false
        home.connection = homeState.connection
        home.refreshing = false
        home.missing = []
        guard let server, let uiAPI, let conversationAPI else { return }
        retryHome?.cancel()
        probe?.cancel()
        probe = Task { [weak self] in
            do {
                _ = try await uiAPI.compatibility()
                guard let self, !Task.isCancelled, self.showingHome,
                      self.homeState.resolve(.connected, attempt: attempt) else { return }
                self.connected = true
                self.homeFailures = 0
                self.lastHomeCheck = ProcessInfo.processInfo.systemUptime
                self.home.connection = .connected
                self.home.refreshing = true
                self.message.text = "Connected"
                self.deliverSiriMessage()
                self.deliverQuickAction()
                HubNotesModel.shared.sync()
                Task { await conversationAPI.flushOutbox() }
                self.openPendingNotification()
                guard self.showingHome else { return }
                async let knowledge: Void = self.loadHomeKnowledge(conversationAPI, attempt: attempt)
                async let planner: Void = self.loadHomePlanner(conversationAPI, attempt: attempt)
                async let chats: Void = self.loadHomeChats(conversationAPI, attempt: attempt)
                async let work: Void = self.loadHomeWork(conversationAPI, attempt: attempt)
                _ = await (knowledge, planner, chats, work)
                guard !Task.isCancelled, self.showingHome, self.homeState.isCurrent(attempt) else { return }
                self.home.refreshing = false
                let elapsed = Int((ProcessInfo.processInfo.systemUptime - started) * 1000)
                if self.home.missing.isEmpty {
                    self.launchLog.info("Native Home live data ready in \(elapsed, privacy: .public) ms")
                }
                await self.saveWebSession(server)
            } catch {
                guard let self, !Task.isCancelled, self.showingHome else { return }
                // With a saved Cloudflare token, an expired session renews
                // itself instead of showing the sign-in page.
                if Self.needsSignIn(error), await self.renewSessionWithAccessToken(server),
                   !Task.isCancelled, self.showingHome {
                    self.refreshHome(force: true)
                    return
                }
                self.homeConnectionFailed(error, attempt: attempt)
            }
        }
    }

    private static func needsSignIn(_ error: Error) -> Bool {
        (error as? HubVoiceAPIError) == .signInRequired || (error as? HubAttachmentError) == .signInRequired
    }

    /// Passes Cloudflare Access with the saved service token and lets HUB issue
    /// a fresh session cookie. At most once a minute, so a refused token never loops.
    private func renewSessionWithAccessToken(_ expected: HubServer) async -> Bool {
        guard let state = deviceState, server == expected, let token = try? state.accessToken() else { return false }
        if let last = lastAccessRenewal, Date().timeIntervalSince(last) < 60 { return false }
        lastAccessRenewal = Date()
        do {
            let cookies = try await HubAccessSession.issue(server: expected, token: token)
            guard server == expected else { return false }
            let store = WKWebsiteDataStore.default().httpCookieStore
            for cookie in cookies {
                await withCheckedContinuation { continuation in store.setCookie(cookie) { continuation.resume() } }
            }
            try? state.rememberVerifiedSession(cookies)
            return true
        } catch HubAccessSessionError.tokenRejected {
            message.text = "Cloudflare did not accept the saved access token. Check it in Options → Cloudflare access token."
            return false
        } catch {
            return false
        }
    }

    private func showAccessToken(error: String? = nil) {
        guard let server, let state = deviceState else { showConnection(); return }
        let saved = (try? state.accessToken()) != nil
        let alert = UIAlertController(
            title: "Cloudflare access token",
            message: error ?? (saved
                ? "A service token is saved. HUB connects without the Cloudflare sign-in page. Enter new values to replace it."
                : "Paste the Client ID and Client Secret of a Cloudflare Access service token. HUB will then connect without the sign-in page. They are kept in this iPhone's Keychain."),
            preferredStyle: .alert)
        alert.addTextField { field in
            field.placeholder = "Client ID (ends in .access)"
            field.autocapitalizationType = .none; field.autocorrectionType = .no
            field.accessibilityLabel = "Cloudflare Client ID"
        }
        alert.addTextField { field in
            field.placeholder = "Client Secret"
            field.isSecureTextEntry = true
            field.autocapitalizationType = .none; field.autocorrectionType = .no
            field.accessibilityLabel = "Cloudflare Client Secret"
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        if saved {
            alert.addAction(UIAlertAction(title: "Remove token", style: .destructive) { [weak self] _ in
                try? state.clearAccessToken()
                HubAccessHeaders.use(nil, for: server)
                self?.connect(server)
            })
        }
        alert.addAction(UIAlertAction(title: "Save", style: .default) { [weak self, weak alert] _ in
            let id = alert?.textFields?.first?.text ?? "", secret = alert?.textFields?.last?.text ?? ""
            guard let self else { return }
            guard let token = try? HubAccessToken(clientID: id, clientSecret: secret) else {
                DispatchQueue.main.async { self.showAccessToken(error: "That does not look like a Cloudflare service token. The Client ID ends in .access.") }
                return
            }
            do { try state.rememberAccessToken(token) } catch {
                DispatchQueue.main.async { self.showAccessToken(error: "The token could not be saved. Unlock this iPhone and try again.") }
                return
            }
            Task { @MainActor in
                HubAccessHeaders.use(token, for: server)
                self.lastAccessRenewal = nil
                do {
                    let cookies = try await HubAccessSession.issue(server: server, token: token)
                    let store = WKWebsiteDataStore.default().httpCookieStore
                    for cookie in cookies {
                        await withCheckedContinuation { continuation in store.setCookie(cookie) { continuation.resume() } }
                    }
                    try? state.rememberVerifiedSession(cookies)
                    self.connect(server)
                    self.returnHome()
                    self.showNotice("Saved. HUB now connects without the Cloudflare sign-in page.")
                } catch HubAccessSessionError.tokenRejected {
                    self.showNotice("Saved, but Cloudflare refused this token. Check that the HUB application has a Service Auth policy that includes this token.")
                } catch {
                    self.connect(server)
                    self.showNotice("Saved. HUB could not be reached just now; it will use the token when it is back.")
                }
            }
        })
        present(alert, animated: true)
    }

    private func loadHomeKnowledge(_ api: HubConversationAPI, attempt: UInt64) async {
        do {
            let value = try await loading(.graph) { try await api.knowledge() }
            if showingHome, !Task.isCancelled, homeState.isCurrent(attempt), home.knowledge != value { home.knowledge = value }
        } catch { homeDataFailed(error, .graph, attempt: attempt) }
    }

    private func loadHomePlanner(_ api: HubConversationAPI, attempt: UInt64) async {
        do {
            let value = try await loading(.planner) { try await api.planner() }
            if showingHome, !Task.isCancelled, homeState.isCurrent(attempt), !home.plannerSaving,
               plannerIsSaved || (value.revision ?? 0) >= (home.planner?.revision ?? 0) {
                home.planner = value
                plannerIsSaved = false
            }
        } catch { homeDataFailed(error, .planner, attempt: attempt) }
    }

    private func changeHomePlanner(_ operation: (HubConversationAPI) async throws -> HubHomePlanner) async -> Bool {
        guard showingHome, !home.plannerSaving else { return false }
        guard home.connection == .connected, let conversationAPI else {
            home.plannerError = "Not connected to HUB. Your change was not saved."
            return false
        }
        let generation = connectionGeneration
        home.plannerSaving = true
        home.plannerError = nil
        defer { if generation == connectionGeneration { home.plannerSaving = false } }
        do {
            let planner = try await operation(conversationAPI)
            guard generation == connectionGeneration else { return false }
            home.planner = planner
            plannerIsSaved = false
            return true
        } catch {
            guard generation == connectionGeneration else { return false }
            if error as? HubAttachmentError == .signInRequired {
                let attempt = homeState.begin(hasServer: true)
                homeConnectionFailed(error, attempt: attempt)
            } else {
                home.plannerError = "Could not confirm the change. Check your planner before trying again."
                if let planner = try? await conversationAPI.planner(), generation == connectionGeneration {
                    home.planner = planner
                }
            }
            return false
        }
    }

    private func loadHomeChats(_ api: HubConversationAPI, attempt: UInt64) async {
        do {
            let value = try await loading(.chats) { try await api.list() }
            if showingHome, !Task.isCancelled, homeState.isCurrent(attempt) {
                if home.conversations != value.conversations { home.conversations = value.conversations }
                if let server { Self.saveChats(value.conversations, for: server) }
            }
        } catch { homeDataFailed(error, .chats, attempt: attempt) }
    }

    private static func chatsKey(_ server: HubServer) -> String { "hub.home.chats." + server.origin.absoluteString }

    private static func savedChats(for server: HubServer) -> [HubConversationChoice]? {
        guard let data = UserDefaults.standard.data(forKey: chatsKey(server)) else { return nil }
        return try? JSONDecoder().decode([HubConversationChoice].self, from: data)
    }

    private static func saveChats(_ chats: [HubConversationChoice], for server: HubServer) {
        guard let data = try? JSONEncoder().encode(Array(chats.prefix(300))) else { return }
        UserDefaults.standard.set(data, forKey: chatsKey(server))
    }

    private func loadHomeWork(_ api: HubConversationAPI, attempt: UInt64) async {
        do {
            let value = try await api.workActivity()
            guard showingHome, !Task.isCancelled, homeState.isCurrent(attempt) else { return }
            if home.work != value { home.work = value }
            if home.workUnavailable { home.workUnavailable = false }
        } catch {
            guard showingHome, !Task.isCancelled, homeState.isCurrent(attempt) else { return }
            home.workUnavailable = true
            if error as? HubAttachmentError == .signInRequired { homeDataFailed(error, nil, attempt: attempt) }
        }
    }

    /// Tries a few times before the page says that something is missing. HUB
    /// keeps a note of each failure, so it can be found later which one it was.
    private func loading<Value>(_ what: HubHomeData, _ load: () async throws -> Value) async throws -> Value {
        try await HubQuietRetry.run(failed: { attempt, error in
            HubDiagnostics.note("app", "load-\(what.rawValue)-failed", "try \(attempt): \(HubQuietRetry.reason(error))")
        }, load)
    }

    private func homeDataFailed(_ error: Error, _ what: HubHomeData?, attempt: UInt64) {
        guard showingHome, !Task.isCancelled, homeState.isCurrent(attempt) else { return }
        if error as? HubAttachmentError == .signInRequired {
            let next = homeState.begin(hasServer: server != nil)
            homeConnectionFailed(error, attempt: next)
        } else if let what {
            home.missing.insert(what)
        }
    }

    private func homeConnectionFailed(_ error: Error, attempt: UInt64) {
        let signIn = (error as? HubVoiceAPIError) == .signInRequired
            || (error as? HubAttachmentError) == .signInRequired
        guard homeState.resolve(signIn ? .signInRequired : .unavailable, attempt: attempt) else { return }
        connected = false
        home.connection = homeState.connection
        home.refreshing = false
        if !signIn { retryHomeLater() }
        if signIn {
            home.knowledge = nil; home.planner = nil; home.conversations = nil; home.work = nil
            conversationAPI?.forgetSavedPages()
            if let server { UserDefaults.standard.removeObject(forKey: Self.chatsKey(server)) }
        }
    }

    /// HUB could not be reached: the app tries again by itself while it is on
    /// screen, soon at first and then every half minute.
    private func retryHomeLater() {
        let delay = HubConversationAPI.retryDelay(after: homeFailures)
        homeFailures += 1
        retryHome?.cancel()
        retryHome = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) } catch { return }
            guard let self, self.showingHome, self.home.connection == .unavailable,
                  UIApplication.shared.applicationState == .active else { return }
            self.refreshHome(force: true)
        }
    }

    private func saveWebSession(_ expected: HubServer) async {
        let generation = connectionGeneration
        let cookies: [HTTPCookie] = await withCheckedContinuation { continuation in
            WKWebsiteDataStore.default().httpCookieStore.getAllCookies { continuation.resume(returning: $0) }
        }
        guard !Task.isCancelled, server == expected, generation == connectionGeneration, let state = deviceState else { return }
        do { try state.rememberVerifiedSession(cookies) }
        catch { message.text = "Connected. Sign-in could not be saved on this iPhone." }
        HubNotifications.shared.attach(server: expected, state: state)
    }

    private func performHomeConnectionAction() {
        switch home.connection {
        case .needsSetup: showConnection()
        case .signInRequired:
            if let server {
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.lastAccessRenewal = nil
                    if await self.renewSessionWithAccessToken(server) { self.refreshHome(force: true) }
                    else { self.loadSignIn(server) }
                }
            }
        case .unavailable, .connected: refreshHome(force: true)
        case .connecting: break
        }
    }

    /// A new call starts without a call screen: the call bar shows it at once
    /// (with your words as you speak) and its chat opens when it connects.
    /// During a call, the same button opens the call's controls.
    private func openHomeVoice() {
        if voice?.isActive == true { showVoice() }
        else if home.connection == .connected { showVoice(quiet: true) }
        else { performHomeConnectionAction() }
    }

    private func openChat(_ id: String) {
        guard !home.sending, let server, let destination = try? HubNotificationDestination(server: server, sessionID: id) else { return }
        if home.uncertainChat == id, connected {
            home.uncertainChat = nil
            home.sendError = nil
        }
        openNotification(destination)
    }

    /// A widget, Lock Screen control or Siri asked for a new note, the notes,
    /// a voice chat or a new chat. Notes open at once (they work offline);
    /// voice waits until HUB is connected.
    private func deliverQuickAction() {
        guard showingHome, let action = HubQuickActions.pending else { return }
        switch action {
        case .newNote, .notes:
            _ = HubQuickActions.take()
            home.notesRequest = HubNotesRequest(startNew: action == .newNote)
        case .newChat:
            _ = HubQuickActions.take()
            home.composerRequest += 1
        case .voice:
            guard home.connection == .connected || voice?.isActive == true else { return }
            _ = HubQuickActions.take()
            showVoice()
        }
    }

    /// Sends a message spoken to Siri ("Ask HUB") once HUB is connected.
    private func deliverSiriMessage() {
        // Siri understood "talk to me" or opened a chat it started.
        if HubSiriInbox.shared.takeVoice() { openHomeVoice(); return }
        if showingHome, let id = HubSiriInbox.shared.takeChat() { openChat(id); return }
        guard showingHome, home.connection == .connected, !home.sending, home.uncertainChat == nil,
              let text = HubSiriInbox.shared.take() else { return }
        home.draft = text
        sendHomeDraft()
    }

    private func sendHomeDraft() {
        guard showingHome, home.connection == .connected, !home.sending, home.uncertainChat == nil,
              let conversationAPI, !home.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let draft = home.draft
        let generation = connectionGeneration
        home.sending = true
        home.sendError = nil
        sendTask = Task { [weak self] in
            do {
                // Home is Main's thread: what you type there goes into it.
                let id = try await conversationAPI.sendToMain(draft)
                guard let self, generation == self.connectionGeneration else { return }
                self.home.sending = false
                self.home.draft = ""
                self.home.mainThreadID = id
                self.home.openNativeChat = HubNativeChatRequest(choice: HubConversationChoice(
                    sessionId: id, title: "Main", updatedAt: Date().timeIntervalSince1970 * 1000))
            } catch {
                guard let self, generation == self.connectionGeneration else { return }
                self.home.sending = false
                switch error as? HubChatSendError {
                case .unknownDelivery(let id):
                    self.home.uncertainChat = id
                    self.home.sendError = "Delivery could not be confirmed. Open the conversation before sending again."
                case .signInRequired:
                    let attempt = self.homeState.begin(hasServer: true)
                    self.homeConnectionFailed(HubVoiceAPIError.signInRequired, attempt: attempt)
                case .invalidDraft:
                    self.home.sendError = "This message is too long."
                default:
                    self.home.sendError = "The message could not be sent. Your text is still here."
                }
            }
        }
    }

    private func returnHome(refresh: Bool = true) {
        showingHome = true
        applyDarkAppearance()
        view.backgroundColor = HubHomeView.backgroundColor
        navigationController?.setNeedsStatusBarAppearanceUpdate()
        activeNavigation = nil
        cancelPageDeadline()
        probe?.cancel()
        webView?.stopLoading()
        webView?.isHidden = true
        recovery.isHidden = true
        workspaceBar.isHidden = true
        homeController.view.isHidden = false
        syncVoiceSummary()
        if refresh { refreshHome() }
    }

    private func showSignIn() {
        view.endEditing(true)
        if showingHome {
            probe?.cancel()
            _ = homeState.begin(hasServer: server != nil)
        }
        showingHome = false
        overrideUserInterfaceStyle = .dark
        view.window?.overrideUserInterfaceStyle = .dark
        view.backgroundColor = .systemBackground
        navigationController?.setNeedsStatusBarAppearanceUpdate()
        homeController.view.isHidden = true
        workspaceBar.isHidden = false
        prepareWebView()
    }

    private func loadSignIn(_ server: HubServer) {
        showSignIn()
        preparePageLoad()
        var request = URLRequest(url: server.origin)
        if let token = HubAccessHeaders.token(for: server) {
            request.setValue(token.clientID, forHTTPHeaderField: "CF-Access-Client-Id")
            request.setValue(token.clientSecret, forHTTPHeaderField: "CF-Access-Client-Secret")
        }
        activeNavigation = webView.load(request)
    }

    private func reload() {
        if showingHome { refreshHome(); return }
        if let server { loadSignIn(server) }
        else { returnHome(); showConnection() }
    }

    private func confirmSignOut() {
        guard !home.sending, !home.plannerSaving else { return }
        guard voice?.isActive != true else { showEndVoiceFirst(); return }
        let alert = UIAlertController(title: "Sign out on this iPhone?", message: "Your conversations, files and settings on HUB will stay intact.", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Sign out", style: .destructive) { [weak self] _ in
            guard let self else { return }
            self.connectionGeneration += 1
            self.cancelPageDeadline()
            self.probe?.cancel()
            HubNotifications.shared.disable()
            do { try self.deviceState?.clear() }
            catch { self.showNotice("Sign-out could not clear saved access. Unlock this iPhone and try again."); return }
            if let server = self.server { HubAccessHeaders.use(nil, for: server) }
            HubNotifications.shared.forgetConnection()
            self.connected = false
            self.conversationAPI?.forgetSavedPages()
            HubConversationAPI.forgetSavedChats()
            if let server = self.server { UserDefaults.standard.removeObject(forKey: Self.chatsKey(server)) }
            self.webView?.stopLoading()
            self.server = nil
            UserDefaults.standard.removeObject(forKey: self.savedOriginKey)
            let store = WKWebsiteDataStore.default().httpCookieStore
            store.getAllCookies { cookies in
                let group = DispatchGroup()
                for cookie in cookies { group.enter(); store.delete(cookie) { group.leave() } }
                group.notify(queue: .main) {
                    // Destroy the old web view, including its active sockets and
                    // media, instead of merely hiding a still-running signed-in page.
                    self.api?.invalidate(); self.uiAPI?.invalidate()
                    self.view.window?.rootViewController = HubWorkspaceNavigationController(rootViewController: HubConnectionViewController())
                }
            }
        })
        present(alert, animated: true)
    }

    /// `quiet` starts a call without the voice screen, for camera and screen
    /// sharing: the chat's call bar shows progress and sharing opens once
    /// HUB listens. An active call is never interrupted.
    private func showVoice(resumeLastConversation: Bool = false, quiet: Bool = false) {
        guard let api, let server, let deviceState else { showConnection(); return }
        guard connected || voice?.isActive == true else {
            showConnection(error: "Complete HUB sign-in before starting voice.")
            return
        }
        let pending: HubVoiceAdmission? = voice?.isActive == true ? nil : (try? deviceState.admission())
        let saved: HubVoiceCheckpoint? = pending == nil && voice?.isActive != true ? (try? deviceState.voice()) : nil
        presentVoice(api: api, server: server, deviceState: deviceState, checkpoint: saved, pending: pending, resumeOnlyIfActive: !resumeLastConversation, quiet: quiet)
    }
    /// Mirrors the call into the chat's voice bar and, for a call just started,
    /// takes the user into its conversation as soon as the assistant listens.
    private func voiceChanged(_ model: HubNativeVoice, sheet: UIViewController?) {
        guard voice === model else { return }
        syncVoiceSummary()
        // A call started without the voice screen has no other place to show
        // its progress: note each status, and say why if it ends unconnected.
        let quietStart = sheet == nil && openChatWhenVoiceConnects
        if quietStart, model.status != lastQuietStatus {
            lastQuietStatus = model.status
            HubDiagnostics.note("voice", "status", model.status)
        }
        if !model.isActive {
            if quietStart {
                HubDiagnostics.note("voice", "ended-before-connect", model.status)
                let why = "The call ended before it connected: \(model.status)"
                if HubLiveScreen.open != nil { HubLiveCall.shared.trouble = why } else { showNotice(why) }
            }
            openChatWhenVoiceConnects = false
            openCameraWhenVoiceConnects = false
            shareWhenVoiceConnects = nil
            lastQuietStatus = nil
            callOnlyForScreen = false
            callOverPC = false
            if cameraHost != nil { closeCamera() }
        }
        guard openChatWhenVoiceConnects, model.connectedSessionID != nil,
              let destination = model.conversationDestination() else { return }
        if quietStart { HubDiagnostics.note("voice", "connected", shareWhenVoiceConnects.map { "share \($0)" } ?? (openCameraWhenVoiceConnects ? "camera" : "voice")) }
        callOnlyForScreen = quietStart && shareWhenVoiceConnects == .screen
        lastQuietStatus = nil
        openChatWhenVoiceConnects = false
        // Closing the PC leads back to where it was opened, with the call bar.
        let staysOverPC = callOverPC && HubLiveScreen.open != nil
        callOverPC = false
        if staysOverPC { return }
        let camera = openCameraWhenVoiceConnects
        openCameraWhenVoiceConnects = false
        let share = shareWhenVoiceConnects
        shareWhenVoiceConnects = nil
        if let sheet, presentedViewController === sheet, sheet.presentedViewController == nil {
            dismiss(animated: true) { [weak self] in
                self?.openNotification(destination)
                if camera { self?.presentCamera() } else if let share { self?.controlVoice(share) }
            }
        } else if sheet == nil || presentedViewController == nil {
            // A call started without the voice screen opens its sharing even
            // if another sheet is up; camera and the picker present on top.
            openNotification(destination)
            if camera { presentCamera() } else if let share { controlVoice(share) }
        }
    }

    #if DEBUG && targetEnvironment(simulator)
    private static let voiceBarFixture = ProcessInfo.processInfo.arguments.contains("--hub-native-voice-bar-fixture")
    #else
    private static let voiceBarFixture = false
    #endif

    private func syncVoiceSummary() {
        guard !Self.voiceBarFixture else { return }
        let active = voice?.isActive == true
        if home.hasActiveVoice != active { home.hasActiveVoice = active }
        let summary = voice.flatMap { model in
            model.isActive ? HubVoiceCallSummary(sessionID: model.activeSessionID, status: model.status, muted: model.muted, hearing: model.hearing, saying: model.saying, startedAt: model.connectedAt,
                                                 sharingScreen: HubScreenShareStatus.active) : nil
        }
        if home.voiceCall != summary { home.voiceCall = summary }
        if HubLiveCall.shared.call != summary { HubLiveCall.shared.call = summary }
        if cameraVision?.voice != summary { cameraVision?.voice = summary }
    }

    /// The live camera of the current call. Starting it with no call running
    /// starts the call first and opens the camera once HUB listens.
    private func presentCamera() {
        let context = voice?.attachmentContext()
        guard Self.voiceBarFixture || context != nil else {
            openCameraWhenVoiceConnects = true
            showVoice(quiet: true)
            return
        }
        guard cameraHost == nil else { return }
        let vision = HubCameraVision(context: context, fixture: Self.voiceBarFixture && context == nil)
        vision.voice = home.voiceCall
        cameraVision = vision
        let screen = HubCameraCallView(vision: vision, mute: { [weak self] in self?.voice?.toggleMute() }, endCall: { [weak self] in
            self?.closeCamera { [weak self] in self?.voice?.end() }
        }, close: { [weak self] in self?.closeCamera() })
        let host = UIHostingController(rootView: screen)
        host.modalPresentationStyle = .fullScreen
        host.overrideUserInterfaceStyle = .dark
        cameraHost = host
        var presenter: UIViewController = self
        while let next = presenter.presentedViewController, !next.isBeingDismissed { presenter = next }
        presenter.present(host, animated: true)
    }

    /// Lets HUB see this iPhone's screen during the call, from the call bar.
    private func presentScreenSharing() {
        #if canImport(ScreenCaptureKit)
        if #available(iOS 27.0, *) {
            if HubScreenShare.shared.sharing { HubScreenShare.shared.stop(); return }
            guard let context = voice?.attachmentContext() else {
                // No call yet: start one without the voice screen and open
                // Apple's picker as soon as HUB listens.
                HubDiagnostics.note("screen", "needs-call", voice?.isActive == true ? "call not connected yet" : "no call")
                shareWhenVoiceConnects = .screen
                showVoice(quiet: true)
                return
            }
            HubScreenShare.shared.start(context: context)
            // The call was started only to share the screen: when sharing
            // stops, the call (and its microphone) stops too.
            if callOnlyForScreen {
                callOnlyForScreen = false
                HubScreenShare.shared.onFinished = { [weak self] in
                    guard let voice = self?.voice, voice.isActive else { return }
                    voice.end()
                    self?.showNotice("Screen sharing stopped, and the call it started has ended.")
                }
            }
        }
        #endif
    }

    private func closeCamera(then finish: (() -> Void)? = nil) {
        cameraVision?.stop()
        cameraVision = nil
        guard let host = cameraHost else { finish?(); return }
        cameraHost = nil
        host.dismiss(animated: true, completion: finish)
    }

    private func controlVoice(_ control: HubVoiceCallControl) {
        switch control {
        case .camera: presentCamera()
        case .screen: presentScreenSharing()
        case .open:
            // The chat the call belongs to; the call page only when there is none.
            if let chat = voice?.conversationDestination() { openNotification(chat) } else { showVoice() }
        case .mute: voice?.toggleMute()
        case .end:
            guard let voice, voice.isActive else { return }
            let alert = UIAlertController(title: "End the voice call?", message: "The conversation stays in your chats.", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Keep talking", style: .cancel))
            alert.addAction(UIAlertAction(title: "End call", style: .destructive) { _ in voice.end() })
            present(alert, animated: true)
        }
    }

    /// The call button of the PC on the whole phone. The words show there.
    private func startCallOverPC() {
        guard voice?.isActive != true else { return }
        guard connected, api != nil else {
            HubLiveCall.shared.trouble = String(localized: "HUB is not connected yet. Try again in a moment.")
            return
        }
        callOverPC = true
        showVoice(quiet: true)
    }

    /// A call that speaks into an open chat (its messages stay), optionally
    /// opening screen or camera sharing as soon as it connects.
    private func startVoiceInChat(_ sessionID: String, share: HubVoiceCallControl?) {
        if let voice, voice.isActive {
            if voice.activeSessionID == sessionID, let share { controlVoice(share) } else { showVoice() }
            return
        }
        guard let api, let server, let deviceState else { showConnection(); return }
        guard connected else { showConnection(error: "Complete HUB sign-in before starting voice."); return }
        shareWhenVoiceConnects = share
        // The chat is already on screen; its call bar takes over the message box.
        presentVoice(api: api, server: server, deviceState: deviceState, checkpoint: nil, sessionID: sessionID, quiet: true)
    }

    private func presentVoice(api: HubVoiceAPI, server: HubServer, deviceState: HubDeviceState, checkpoint: HubVoiceCheckpoint?, pending: HubVoiceAdmission? = nil, resumeOnlyIfActive: Bool = false, sessionID: String? = nil, quiet: Bool = false) {
        let startsNewCall = voice?.isActive != true
        let model = voice?.isActive == true ? voice! : HubNativeVoice(api: api, server: server, deviceState: deviceState, resume: checkpoint, pendingAdmission: pending, resumeOnlyIfActive: resumeOnlyIfActive, sessionID: sessionID)
        voice = model
        if startsNewCall { openChatWhenVoiceConnects = true }
        if quiet {
            HubDiagnostics.note("voice", startsNewCall ? "quiet-start" : "quiet-existing", model.status)
            if startsNewCall {
                model.changed = { [weak self, weak model] in
                    if let model { self?.voiceChanged(model, sheet: nil) }
                }
                model.start()
            }
            voiceChanged(model, sheet: nil)
            return
        }
        let sheet = HubVoiceViewController(voice: model, restart: { [weak self] in
            self?.dismiss(animated: true) { [weak self] in self?.showVoice(resumeLastConversation: true) }
        }) { [weak self, weak model] in
            guard let self else { return }
            guard let destination = model?.conversationDestination() else {
                self.showNotice("Wait for voice to connect before opening its conversation.")
                return
            }
            self.dismiss(animated: true) { [weak self] in self?.openNotification(destination) }
        }
        let voiceNavigation = UINavigationController(rootViewController: sheet)
        voiceNavigation.overrideUserInterfaceStyle = overrideUserInterfaceStyle
        present(voiceNavigation, animated: true) { [weak self, weak sheet, weak voiceNavigation] in
            model.changed = { [weak self, weak sheet, weak model, weak voiceNavigation] in
                sheet?.refresh()
                if let model { self?.voiceChanged(model, sheet: voiceNavigation) }
            }
            if !model.isActive { model.start() }
            self?.voiceChanged(model, sheet: voiceNavigation)
        }
    }
    private func showEndVoiceFirst() {
        let alert = UIAlertController(title: "A voice conversation is active", message: "Open Voice and end the conversation before changing the server or signing out.", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }
    private func showSharedFiles() {
        guard connected, let server, let state = deviceState else { showNotice("Sign in to HUB before choosing a file conversation."); return }
        let generation = connectionGeneration
        do {
            let screen = try HubSharedFilesViewController(server: server, state: state, stillConnected: { [weak self] in
                self?.connected == true && self?.connectionGeneration == generation && self?.server == server
            }, openDraft: { [weak self] draft in
                guard let self, self.connected, self.connectionGeneration == generation,
                      draft.origin == server.origin.absoluteString else { return }
                self.openChat(draft.sessionID)
            })
            present(UINavigationController(rootViewController: screen), animated: true)
        } catch { showNotice("Files are unavailable. Unlock the iPhone and check the app's sharing setup; HUB's normal file button remains available.") }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard !showingHome, let url = navigationAction.request.url else { decisionHandler(.cancel); return }
        let mainFrame = navigationAction.targetFrame?.isMainFrame ?? true
        if let server, server.contains(url), URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.contains(where: { $0.name == "hubNative" }) == true {
            decisionHandler(.cancel)
            guard presentedViewController == nil else { return }
            let source = navigationAction.sourceFrame.request.url
            let sourceIsMain = navigationAction.sourceFrame.isMainFrame
            let isLink = navigationAction.navigationType == .linkActivated
            if HubVoiceNavigation.requestsVoice(url: url, source: source, server: server, sourceIsMainFrame: sourceIsMain, targetIsMainFrame: mainFrame, isLink: isLink) {
                if connected || voice?.isActive == true { showVoice() }
                else { showConnection(error: "Complete HUB sign-in before starting voice.") }
            }
            else if HubVoiceNavigation.requestsOptions(url: url, source: source, server: server, sourceIsMainFrame: sourceIsMain, targetIsMainFrame: mainFrame, isLink: isLink) { showOptions() }
            return
        }
        if !mainFrame {
            decisionHandler(["https", "blob", "about", "data"].contains(url.scheme?.lowercased() ?? "") ? .allow : .cancel)
            return
        }
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil else { decisionHandler(.cancel); return }
        if navigationAction.navigationType == .linkActivated && connected && server?.contains(url) != true {
            decisionHandler(.cancel)
            present(SFSafariViewController(url: url), animated: true)
            return
        }
        if server?.contains(url) != true {
            connected = false
            probe?.cancel()
            message.text = "Complete sign-in to connect to HUB."
        }
        // HTTPS authentication redirects may visit Access and the chosen identity
        // provider. Native API requests still target only the exact selected HUB.
        if navigationAction.targetFrame == nil { decisionHandler(.cancel); preparePageLoad(); activeNavigation = webView.load(navigationAction.request); return }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        if !showingHome, navigation !== activeNavigation { preparePageLoad(); activeNavigation = navigation }
    }
    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        guard !showingHome else { decisionHandler(.cancel); return }
        if let response = navigationResponse.response as? HTTPURLResponse,
           HubPageRecovery.failedHTTP(status: response.statusCode, mainFrame: navigationResponse.isForMainFrame) {
            decisionHandler(.cancel)
            showRecovery("HUB returned HTTP \(response.statusCode). Retry or check Connection to sign in again.")
            return
        }
        decisionHandler(.allow)
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard !showingHome, navigation === activeNavigation else { return }
        inspectVisiblePage()
        guard let server, let url = webView.url, server.contains(url) else {
            message.text = "Complete sign-in to connect to HUB."
            return
        }
        checkConnection(server)
    }

    private func checkConnection(_ expected: HubServer) {
        let generation = connectionGeneration
        probe?.cancel()
        guard let api else { return }
        probe = Task { [weak self] in
            do {
                _ = try await api.status()
                guard let self, !Task.isCancelled, generation == self.connectionGeneration,
                      let url = self.webView.url, expected.contains(url) else { return }
                self.connected = true
                if !self.showingPageLoad { self.showContent() }
                self.message.text = "Connected · \(expected.origin.host ?? "HUB")"
                await self.saveWebSession(expected)
                guard !Task.isCancelled, generation == self.connectionGeneration else { return }
                self.returnHome()
            } catch {
                guard let self, !Task.isCancelled, generation == self.connectionGeneration else { return }
                self.connected = false
                self.message.text = error as? HubVoiceAPIError == .signInRequired
                    ? "Sign in to HUB, then choose Reload."
                    : "Connection interrupted. Check Connection or choose Reload."
            }
        }
    }

    private func openNotification(_ destination: HubNotificationDestination) {
        notificationDestination = destination
        guard !firstAppearance else { return }
        guard !home.sending else { return }
        if connected {
            openPendingNotification()
        } else if showingHome {
            if home.connection != .connecting { performHomeConnectionAction() }
        }
    }
    private func openPendingNotification() {
        guard connected, let server, let destination = notificationDestination else { return }
        notificationDestination = nil
        guard destination.server == server else {
            message.text = "This notification belongs to a different HUB. Your connection was not changed."
            return
        }
        if !showingHome { returnHome(refresh: false) }
        let choice = home.conversations?.first(where: { $0.sessionId == destination.sessionID })
            ?? HubConversationChoice(sessionId: destination.sessionID, title: "Conversation", updatedAt: 0)
        home.openNativeChat = HubNativeChatRequest(choice: choice)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { if navigation === activeNavigation { showFailure(error) } }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { if navigation === activeNavigation { showFailure(error) } }
    private func showFailure(_ error: Error) {
        if (error as NSError).code != NSURLErrorCancelled { showRecovery("Could not open HUB. Check your connection, then retry or choose another connection.") }
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard !showingHome else { return }
        cancelPageDeadline()
        connected = false
        showRecovery("Sign-in was interrupted. Tap Retry to continue.")
    }

    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        var parts = URLComponents()
        parts.scheme = origin.protocol; parts.host = origin.host
        if origin.port != 0 { parts.port = origin.port }
        let trusted = parts.url.map { server?.contains($0) == true } ?? false
        // Keep one audio owner in this app, including with an older PWA. Camera
        // uploads still use the standard prompt; web/agent frames get no mic.
        if type == .microphone || type == .cameraAndMicrophone {
            decisionHandler(.deny)
            if trusted && frame.isMainFrame { showNotice("Use the Speak button in HUB for iPhone audio.") }
        } else { decisionHandler(trusted && frame.isMainFrame ? .prompt : .deny) }
    }
}

#if DEBUG && targetEnvironment(simulator)
private final class HubWorkspaceFixtureProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() { NSObject.cancelPreviousPerformRequests(withTarget: self) }

    // MARK: Home tiles

    private static let tilesLock = NSLock()
    private static var tilesRevision = 1, tilesHidden = HubHomeTiles.hiddenAtFirst, tilesOrder = HubScheduleFixture.tiles
    private static var tilesSizes: [String: String] = HubScheduleFixture.tileSizes
    /// With this argument Home has tiles the assistant made, and a few seconds
    /// later the assistant swaps Stocks for another one.
    private static let madeTiles = ProcessInfo.processInfo.arguments.contains("--hub-native-tiles-fixture")
    private static let shelf = #"{"id":"c-0000000a","kind":"progress","title":"Birch shelf","tint":"warm","icon":"hammer","wide":false,"progress":0.4,"detail":"Sanding next"}"#
    private static let exam: String = {
        let day = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: Date().addingTimeInterval(18 * 86_400))
        let date = String(format: "%04d-%02d-%02d", day.year ?? 0, day.month ?? 0, day.day ?? 0)
        return #"{"id":"c-0000000b","kind":"countdown","title":"Exam","tint":"lilac","icon":"book","wide":false,"date":"\#(date)","detail":"Statics, room 204"}"#
    }()
    private static let list = #"{"id":"c-0000000c","kind":"list","title":"Shopping","tint":"teal","icon":"cart","wide":false,"items":["Wood glue","Sandpaper 240","Coffee"]}"#
    private static let power = #"{"id":"c-0000000d","kind":"chart","title":"Power use","tint":"blue","icon":"bolt","wide":false,"points":[4,5,4.4,6,7.2,6.1,5.2,4.8],"value":"4.8 kWh"}"#
    private static let parcel = #"{"id":"c-0000000e","kind":"number","title":"Parcel","tint":"green","icon":"box","wide":false,"value":"2 stops","detail":"Arrives before 18:00"}"#

    private static func homeTiles() -> Data {
        tilesLock.lock()
        defer { tilesLock.unlock() }
        let swapped = madeTiles && tilesRevision > 1
        let tiles = !madeTiles ? [] : [shelf, exam, list, power] + (swapped ? [parcel] : [])
        var order = tilesOrder
        if madeTiles { order = [swapped ? "c-0000000e" : "stocks", "c-0000000a", "c-0000000b", "c-0000000c", "c-0000000d"] + order.filter { $0 != "stocks" } + (swapped ? ["stocks"] : []) }
        let value: [String: Any] = ["revision": tilesRevision, "order": order, "hidden": tilesHidden + (swapped ? ["stocks"] : []),
                                    "tiles": tiles.compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) },
                                    "removed": [Any](), "sizes": tilesSizes, "canUndo": tilesRevision > 1]
        return (try? JSONSerialization.data(withJSONObject: value)) ?? Data()
    }

    private func respondWithHomeTiles() {
        if request.httpMethod == "POST" {
            guard let command = requestJSON(), let id = command["id"] as? String else { respond(with: nil); return }
            Self.tilesLock.lock()
            if let size = command["size"] as? String { Self.tilesSizes[id] = size }
            Self.tilesHidden.removeAll { $0 == id }
            if command["action"] as? String == "hide" { Self.tilesHidden.append(id) }
            if command["action"] as? String == "move", let to = command["to"] as? Int, Self.tilesOrder.contains(id) {
                Self.tilesOrder.removeAll { $0 == id }
                Self.tilesOrder.insert(id, at: min(to, Self.tilesOrder.count))
            }
            Self.tilesRevision += 1
            Self.tilesLock.unlock()
            respond(with: Self.homeTiles())
        } else if request.url?.query?.contains("after=1") == true, Self.madeTiles {
            perform(#selector(swapTile), with: nil, afterDelay: 6)
        } else if request.url?.query?.contains("after=") == true {
            perform(#selector(sendTiles), with: nil, afterDelay: 20)
        } else {
            respond(with: Self.homeTiles())
        }
    }

    @objc private func sendTiles() { respond(with: Self.homeTiles()) }

    @objc private func swapTile() {
        Self.tilesLock.lock()
        Self.tilesRevision = max(2, Self.tilesRevision)
        Self.tilesLock.unlock()
        sendTiles()
    }

    override func startLoading() {
        if request.url?.path == "/api/session/cancel", request.httpMethod == "POST" {
            respondToCancellation()
            return
        }
        if request.url?.path == "/api/session/attachment", HubLiveScreenSample.stepsAsked, let envelope = rpcEnvelope("session/attachment"),
           let id = envelope["rpcId"] as? String {
            respond(with: rpcResult(id, value: HubLiveScreenSample.photo))
            return
        }
        if let answer = HubFilesFixture.answer(for: request) {
            later = answer.data
            perform(#selector(sendLater), with: nil, afterDelay: answer.after)
            return
        }
        if request.url?.path.hasPrefix("/api/hub/builds") == true,
           let answer = HubBuildsFixture.answer(for: request, body: request.httpMethod == "POST" ? requestJSON() : nil) {
            respond(with: answer.data, mediaType: answer.type)
            return
        }
        if let answer = HubModesFixture.shared.answer(for: request, body: requestJSON) {
            respond(with: answer)
            return
        }
        if let answer = HubScheduleFixture.shared.answer(for: request, body: requestJSON) {
            respond(with: answer)
            return
        }
        if let answer = HubSkillsFixture.shared.answer(for: request, body: requestJSON) {
            respond(with: answer)
            return
        }
        if let answer = HubProjectsFixture.shared.answer(for: request, body: requestJSON) {
            respond(with: answer)
            return
        }
        if request.url?.path == "/api/session/create", let envelope = rpcEnvelope("session/create"), let id = envelope["rpcId"] as? String,
           let args = (envelope["payload"] as? [String: Any])?["args"] as? [String: Any],
           let session = (args["request"] as? [String: Any])?["sessionId"] as? String {
            respond(with: rpcResult(id, value: ["sessionId": session]))
            return
        }
        if request.url?.path == "/api/session/prompt", ProcessInfo.processInfo.arguments.contains("--hub-native-chat-fixture"),
           let envelope = rpcEnvelope("session/prompt"), let id = envelope["rpcId"] as? String,
           let args = (envelope["payload"] as? [String: Any])?["args"] as? [String: Any], let prompt = args["request"] as? [String: Any],
           let session = prompt["sessionId"] as? String, session.hasPrefix("session-"),
           let words = (prompt["content"] as? [[String: Any]])?.first?["text"] as? String {
            respond(with: rpcResult(id, value: ["accepted": true]))
            Task { await HubWorkspaceChatFixture.shared.answer(words, in: session) }
            return
        }
        if request.url?.path == "/api/hub/uploads/send", ProcessInfo.processInfo.arguments.contains("--hub-native-chat-fixture"),
           let prompt = requestJSON(), let session = prompt["sessionId"] as? String, session.hasPrefix("session-"),
           let words = prompt["text"] as? String {
            respond(with: Data(#"{"accepted":true}"#.utf8))
            Task { await HubWorkspaceChatFixture.shared.answer(words, in: session) }
            return
        }
        if request.url?.path == "/api/hub/artifacts", request.httpMethod == "GET",
           request.value(forHTTPHeaderField: "x-hub-session") == "fixture-work",
           request.value(forHTTPHeaderField: "x-hub-daily-use") == "1",
           ProcessInfo.processInfo.arguments.contains("--hub-native-chat-fixture") {
            let id = String(repeating: "c", count: 64)
            if request.value(forHTTPHeaderField: "x-hub-artifact-format") == "file" {
                let fileID = String(repeating: "d", count: 64)
                let bytes = Data("Fixture meeting notes".utf8)
                let metadata: [String: Any] = ["id": fileID, "name": "meeting-notes.txt", "bytes": bytes.count,
                                               "sha256": HubAttachmentStore.digest(bytes)]
                if request.value(forHTTPHeaderField: "x-hub-artifact") == fileID {
                    var file = metadata
                    file["data"] = bytes.base64EncodedString()
                    respond(with: try? JSONSerialization.data(withJSONObject: file))
                } else {
                    respond(with: try? JSONSerialization.data(withJSONObject: ["files": [metadata]]))
                }
            } else if request.value(forHTTPHeaderField: "x-hub-screenshot") == id {
                let image = "iVBORw0KGgoAAAANSUhEUgAAAGAAAAAZCAIAAABB17xmAAAASElEQVR4nO3QMQ0AMAwEseAJj3Iq/DDIVvUHSwfg5OpztVTfD8IDBAgQIEDBAQIECBCg4AABAgQIUHCAAAECBCg4QIAA9UugARgldhmWerIvAAAAAElFTkSuQmCC"
                respond(with: Data(base64Encoded: image), mediaType: "image/png")
            } else {
                respond(with: Data("{\"screenshots\":[{\"id\":\"\(id)\",\"name\":\"Fixture screenshot.png\",\"turn\":1}]}".utf8))
            }
            return
        }
        if request.url?.path == "/api/hub/home-tiles", request.value(forHTTPHeaderField: "x-hub-home-tiles") == "1" {
            respondWithHomeTiles()
            return
        }
        if request.url?.path == "/apps/run/6b1f0c52-3c1d-4b57-8a53-0e9f6f1d2a01", request.httpMethod == "GET" {
            let page = "<!doctype html><meta name=viewport content='width=device-width'><body style='background:#14161f;color:#eee;font:20px system-ui;padding:24px'><h1>Water tracker</h1><p>4 of 8 glasses today</p></body>"
            respond(with: Data(page.utf8), mediaType: "text/html")
            return
        }
        if request.url?.path == "/api/hub/pc/file", request.httpMethod == "GET" {
            respond(with: Data("Milk, bread, oranges".utf8), mediaType: "application/octet-stream")
            return
        }
        if let answer = HubSavedFilesFixture.answer(request) { respond(with: answer.data, mediaType: answer.type); return }
        respond(with: HubSettingsFixture.data(for: request) ?? request.url.flatMap(responseData))
    }

    private var later: Data?
    @objc private func sendLater() { respond(with: later) }

    private func respond(with data: Data?, mediaType: String = "application/json") {
        guard let url = request.url, url.host == "hub-workspace-fixture.invalid",
              request.value(forHTTPHeaderField: "Cookie") == nil, let data,
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                             headerFields: ["Content-Type": mediaType]) else {
            client?.urlProtocol(self, didFailWithError: URLError(.resourceUnavailable))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    private func respondToCancellation() {
        guard request.url?.host == "hub-workspace-fixture.invalid",
              request.value(forHTTPHeaderField: "Cookie") == nil,
              ProcessInfo.processInfo.arguments.contains("--hub-native-chat-fixture"),
              let envelope = rpcEnvelope("session/cancel"), let id = envelope["rpcId"] as? String,
              let payload = envelope["payload"] as? [String: Any], let args = payload["args"] as? [String: Any],
              let command = args["request"] as? [String: String], command == ["sessionId": "fixture-work"] else {
            respond(with: nil)
            return
        }
        respond(with: rpcResult(id, value: ["accepted": true]))
        Task {
            try? await Task.sleep(nanoseconds: 900_000_000)
            await HubWorkspaceChatFixture.shared.stop()
        }
    }

    private func responseData(_ url: URL) -> Data? {
        if request.httpMethod == "GET", url.path == "/minke/api/usage" {
            return Data(#"""
            {"updatedAt":"2026-11-14T17:45:00.000Z",
             "codex":{"state":"ready","rateLimits":[{"id":"codex","windows":[{"remainingPercent":42,"windowSeconds":18000}]}]},
             "openRouter":{"state":"ready","usageDaily":1.25,"limit":{"amount":9,"remaining":6,"reset":"weekly"},
                           "account":{"totalCredits":20,"totalUsage":4}},
             "unlid":{"state":"not-configured"},
             "soniox":{"state":"not-configured"},
             "claudeCode":{"state":"ready","observedAt":"2026-11-14T17:40:00.000Z","windows":[
                {"id":"five_hour","usedPercent":34,"resetsAt":\#(Int(Date().timeIntervalSince1970) + 7_200),"status":"allowed"},
                {"id":"seven_day","usedPercent":86,"resetsAt":\#(Int(Date().timeIntervalSince1970) + 200_000),"status":"allowed_warning"}]}}
            """#.utf8)
        }
        if request.httpMethod == "GET", url.path == "/api/hub/markets", request.value(forHTTPHeaderField: "x-hub-markets") == "1" {
            let now = Int(Date().timeIntervalSince1970 * 1_000)
            return Data("""
            {"updatedAt":\(now),"totals":[{"currency":"USD","value":15310,"change":-186,"missing":0}],"entries":[
             {"symbol":"XU100.IS","name":"BIST 100","by":"user","at":1,"quote":{"symbol":"XU100.IS","name":"BIST 100","currency":"TRY","price":10250.5,
              "previousClose":10169.1,"changePercent":0.8,"decimals":2,"at":\(now - 900_000),"open":true,"kind":"index",
              "points":[10169,10160,10182,10176,10195,10204,10190,10187,10208,10221,10215,10230,10226,10241,10236,10250]}},
             {"symbol":"BTC-USD","name":"Bitcoin USD","by":"assistant","at":2,"amount":0.25,"quote":{"symbol":"BTC-USD","name":"Bitcoin USD","currency":"USD","price":61240,
              "previousClose":61984,"changePercent":-1.2,"decimals":0,"at":\(now - 60_000),"open":true,"kind":"cryptocurrency",
              "points":[61984,61900,62050,61820,61700,61760,61500,61420,61510,61300,61240]}},
             {"symbol":"USDTRY=X","name":"USD/TRY","by":"user","at":3,"failed":true}]}
            """.utf8)
        }
        if url.path == "/api/hub/check-in", request.value(forHTTPHeaderField: "x-hub-check-in") == "1" {
            return Data(#"{"enabled":true,"perDay":2,"said":[],"lastCheckAt":null,"lastError":null}"#.utf8)
        }
        if url.path == "/api/hub/pc", request.httpMethod == "GET" { return HubLiveScreenSample.files(url) }
        if url.path == "/api/hub/research", url.query?.contains("live=1") == true { return HubLiveScreenSample.research }
        if request.httpMethod == "GET", url.path == "/api/hub/channel-files" {
            let now = Int(Date().timeIntervalSince1970 * 1000)
            if request.value(forHTTPHeaderField: "x-hub-channel-file") != nil {
                let bytes = Data("Chapter 2 outline\n\n1. Method\n2. Results".utf8)
                return try? JSONSerialization.data(withJSONObject: ["name": "Outline.txt", "bytes": bytes.count,
                    "sha256": HubAttachmentStore.digest(bytes), "data": bytes.base64EncodedString()])
            }
            return Data("""
            {"channelId":"7d3c4d0e-0d55-4e43-9d1e-5a0c4c1f2b11","files":[
             {"path":"Attachments/Survey results.xlsx","name":"Survey results.xlsx","bytes":48213,"modifiedAt":\(now - 3_600_000),"channelId":"7d3c4d0e-0d55-4e43-9d1e-5a0c4c1f2b11"},
             {"path":"Chapter 2/Outline.txt","name":"Outline.txt","bytes":41,"modifiedAt":\(now - 90_000_000),"channelId":"4f1b8a77-2c55-4c0e-9f6e-0d2b7a9c1e33"},
             {"path":"Draft v3.docx","name":"Draft v3.docx","bytes":220311,"modifiedAt":\(now - 400_000_000),"channelId":"7d3c4d0e-0d55-4e43-9d1e-5a0c4c1f2b11"}]}
            """.utf8)
        }
        if request.httpMethod == "GET", url.path == "/api/hub/conversations" {
            return Data(#"""
            {"hasMore":false,"conversations":[
             {"sessionId":"fixture-work","title":"Collect reading notes","updatedAt":1794500000000},
             {"sessionId":"fixture-project-chat","title":"Literature review plan","updatedAt":1794400000000},
             {"sessionId":"fixture-old-trip","title":"Trip ideas for October","updatedAt":1794300000000},
             {"sessionId":"fixture-old-bike","title":"Bike repair checklist","updatedAt":1794200000000}]}
            """#.utf8)
        }
        if request.httpMethod == "GET", url.path == "/api/hub/voice/profiles" {
            return Data(#"""
            {"revision":3,"selectedId":"216cb7b2-8e8f-48d5-86f9-cf92a29aca14","profiles":[
                {"id":"216cb7b2-8e8f-48d5-86f9-cf92a29aca14","name":"Fixture voice","instructions":"Use short replies.",
                 "route":{"provider":"fixture","model":"fixture-model"},
                 "speech":{"stt":{"engine":"whisper","model":"base"},"tts":{"engine":"supertonic","model":"supertonic-3","voice":"F5"}},
                 "tools":{"mode":"allow","names":["hub_view_screen"]}}]}
            """#.utf8)
        }
        if request.httpMethod == "GET", url.path == "/api/hub/voice/catalog" {
            if url.query == "provider=fixture" {
                return Data(#"{"models":[{"id":"fixture-model","provider":"fixture","name":"Fixture Voice Model","efforts":[]}]}"#.utf8)
            }
            if url.query == nil {
                return Data(#"{"providers":[{"id":"fixture","name":"Fixture Provider"}],"tools":[{"name":"hub_view_screen","description":"Read one consented frame"}],"speech":\#(HubSettingsFixture.speechCatalog)}"#.utf8)
            }
        }
        if request.httpMethod == "GET", url.path.hasPrefix("/api/hub/presentation"),
           request.value(forHTTPHeaderField: "x-hub-session") == "fixture-work",
           ProcessInfo.processInfo.arguments.contains("--hub-native-canvas-fixture") {
            let id = "5b1c2a9e-7d3f-4c1a-9e2b-0f6d8a4c3e21"
            if url.path == "/api/hub/presentation" {
                return Data("{\"presentation\":{\"id\":\"\(id)\",\"title\":\"Pendulum simulator\",\"kind\":\"app\",\"createdAt\":1763359200000}}".utf8)
            }
            guard request.value(forHTTPHeaderField: "x-hub-presentation") == id else { return nil }
            // A small interactive app like the one HUB made in the voice chat.
            let html = #"""
            <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1"><style>
            body{margin:0;background:#0b101b;color:#bfcbff;font:14px -apple-system,sans-serif}
            canvas{display:block;width:100%;height:170px}label{display:block;padding:4px 12px}</style></head><body>
            <canvas id="c" width="600" height="340"></canvas>
            <label>Length <input id="l" type="range" min="80" max="300" value="220"></label>
            <script>
            const c=document.getElementById('c'),x=c.getContext('2d'),l=document.getElementById('l');
            let a=1.1,v=0;function step(){const L=+l.value;v+=-9.8/L*Math.sin(a)*0.6;v*=0.999;a+=v;
            x.clearRect(0,0,600,340);const px=300+L*Math.sin(a),py=20+L*Math.cos(a);
            x.strokeStyle='#a8b3cc';x.lineWidth=3;x.beginPath();x.moveTo(300,20);x.lineTo(px,py);x.stroke();
            x.fillStyle='#bfcbff';x.beginPath();x.arc(px,py,18,0,7);x.fill();requestAnimationFrame(step)}step();
            </script></body></html>
            """#
            return try? JSONSerialization.data(withJSONObject: ["document": html])
        }
        if request.httpMethod == "GET", url.path == "/api/hub/goals",
           request.value(forHTTPHeaderField: "x-hub-goals") == "1" {
            return Data(#"""
            {"characters":[],"goals":[
                {"id":"hub-goal-fixture","title":"Plan the autumn release","state":"active","status":"working",
                 "updatedAt":1763359200000,"objective":"Ship the release notes and the checklist.","revision":2,
                 "plan":[{"id":"m1","title":"Collect changes","status":"done"},
                         {"id":"m2","title":"Draft release notes","status":"working"},
                         {"id":"m3","title":"Review with the team","status":"pending"}],
                 "checkpoint":{"summary":"Changes from the last three weeks are collected.","nextAction":"Draft the release notes."}}]}
            """#.utf8)
        }
        if request.httpMethod == "GET", url.path == "/api/hub/automations",
           request.value(forHTTPHeaderField: "x-hub-automations") == "1" {
            return Data(#"""
            {"revision":1,"automations":[
                {"id":"routine-fixture","title":"Morning brief","state":"active","status":"scheduled",
                 "updatedAt":1763359200000,"nextAt":1763445600000,"prompt":"Summarize today's agenda and open to-dos."}]}
            """#.utf8)
        }
        if request.httpMethod == "GET", url.path == "/api/hub/character-request",
           url.query == "characterId=11111111-1111-4111-8111-111111111111" {
            return Data(#"""
            {"record":{"characterId":"11111111-1111-4111-8111-111111111111","sessionId":"fixture-work","at":1763359200000,"bytes":118,
                       "json":"{\n  \"model\": \"fixture-model\",\n  \"system\": \"You are the assistant in HUB.\\n\\n# How you behave\\nBe calm and direct. Say so when something is not known.\\n\\n# About the user\\nLikes woodworking. Studies in the mornings.\\n\\n# Projects\\nBigger work gets its own thread, and the result comes back to the project.\",\n  \"tools\": [{\"name\": \"web_search\", \"description\": \"Search the web.\"}, {\"name\": \"hub_planner\", \"description\": \"Add or change events and to-dos.\"}],\n  \"messages\": [\n    {\"role\": \"user\", \"content\": \"Fixture request\"}\n  ]\n}"},
             "boundary":"Complete HUB request at LLM dispatch, before provider-adapter translation.",
             "retention":"Latest conversational request per character since this host started; kept in memory only."}
            """#.utf8)
        }
        if url.path == "/api/settings/describe", request.httpMethod == "POST" {
            return settingsDescription()
        }
        guard url.path == "/api/hub/memory", request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "x-hub-memory") == "1" else { return nil }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let view = query.first { $0.name == "view" }?.value
        let id = query.first { $0.name == "id" }?.value
        switch (view, id) {
        case ("search", nil):
            let term = query.first { $0.name == "q" }?.value
            if term?.localizedCaseInsensitiveContains("choosing the tools") == true {
                return Data(#"{"nodes":[{"id":"note-project","title":"Planning a coding project","kind":"note"}]}"#.utf8)
            }
            return Data(#"{"nodes":[]}"#.utf8)
        case ("note", "note-project"):
            return Data(#"""
            {"id":"note-project","title":"Planning a coding project","kind":"note",
             "content":"## First release\n\nSketch the first release before choosing the tools.\n\n```swift\nlet firstRelease = true\n```",
             "sources":[{"id":"fixture-source","completedAt":1794500000000,"channel":"import","reason":"Planning evidence",
                         "evidence":{"quote":"The release plan starts with a sketch."}}]}
            """#.utf8)
        case ("source", "fixture-source"):
            return Data(#"{"id":"fixture-source","content":"The release plan starts with a sketch."}"#.utf8)
        case ("activity", nil):
            return Data(#"""
            {"state":"ready","enabled":true,"total":1,"lastStartedAt":1794499999000,"lastFinishedAt":1794500000000,
             "entries":[{"id":"fixture-pass","status":"review","updatedAt":1794500000000,"startedAt":1794499999000,
                         "finishedAt":1794500000000,"attempts":1,"changes":[],"warnings":[],
                         "source":{"channel":"pwa","recordId":"note-project"}}],"historyNotice":"No recent activity"}
            """#.utf8)
        case ("review", "fixture-pass"):
            return Data(#"""
            {"source":{"content":"Sketch the first release before choosing the tools."},"stale":false,
             "reviewHash":"dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd",
             "plan":{"decision":"organize","reason":"Keep a sourced record","tags":["planning"],
                     "memories":[{"title":"First release planning","category":"projects","evidence":"Sketch the first release"}]}}
            """#.utf8)
        default:
            return nil
        }
    }

    private func settingsDescription() -> Data? {
        guard let envelope = rpcEnvelope("settings/describe"), let rpcID = envelope["rpcId"] as? String else { return nil }
        let namespaces: [[String: Any]] = [
            ["ns": "ui-theme", "revision": 1, "value": ["fontSize": 16, "preference": "dark"]],
            ["ns": "ui-conversation", "revision": 1, "value": ["busyEnter": "steer"]],
            ["ns": "ui-chat", "revision": 1, "value": ["transcriptView": "compact"]],
            ["ns": "locale", "revision": 1, "value": ["preference": "en"]],
        ]
        return rpcResult(rpcID, value: ["writable": true, "namespaces": namespaces])
    }

    private func requestJSON() -> [String: Any]? {
        var body = request.httpBody
        if body == nil, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4_096)
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count > 0 { body = Data(buffer.prefix(count)) }
        }
        return body.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
    }

    private func rpcEnvelope(_ method: String) -> [String: Any]? {
        let body: Data
        if let bytes = request.httpBody {
            body = bytes
        } else if let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4_096)
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0, count < buffer.count else { return nil }
            body = Data(buffer.prefix(count))
        } else {
            return nil
        }
        guard let envelope = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              envelope["type"] as? String == "client-request", envelope["method"] as? String == method else { return nil }
        return envelope
    }

    private func rpcResult(_ id: String, value: [String: Any]) -> Data? {
        return try? JSONSerialization.data(withJSONObject: [
            "type": "server-response", "rpcId": id,
            "result": ["ok": true, "value": value],
        ])
    }
}

private actor HubWorkspaceChatFixture {
    static let shared = HubWorkspaceChatFixture()
    private typealias Stream = AsyncThrowingStream<Data, Error>
    private var observers: [UUID: Stream.Continuation] = [:]
    private var stopped = false
    private let end = #"{"type":"turn/end","seq":4,"data":{"reason":{"kind":"aborted","reason":{"kind":"user"}}}}"#

    nonisolated func frames(_ session: String) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { continuation in
            guard session.hasPrefix("session-") || ["fixture-work", "fixture-thesis-thread", "fixture-outline", "fixture-old-trip"].contains(session) else {
                continuation.finish(throwing: URLError(.resourceUnavailable))
                return
            }
            let id = UUID()
            let registration = Task { await self.register(id, session: session, continuation: continuation) }
            continuation.onTermination = { _ in
                registration.cancel()
                Task { await self.remove(id) }
            }
        }
    }

    private func register(_ id: UUID, session: String, continuation: Stream.Continuation) {
        guard !Task.isCancelled else { return }
        if session.hasPrefix("session-") {
            // A new chat, still empty.
            if case .terminated = continuation.yield(Data(#"{"type":"snapshot","records":[]}"#.utf8)) { return }
            observers[id] = continuation
            return
        }
        let now = Int(Date().timeIntervalSince1970 * 1000), day = 86_400_000
        if HubScheduleFixture.chatAsked {
            if case .terminated = continuation.yield(HubScheduleFixture.chat(now: now)) { return }
            observers[id] = continuation
            return
        }
        if HubVisualsFixture.chatAsked {
            if case .terminated = continuation.yield(HubVisualsFixture.chat(now: now)) { return }
            observers[id] = continuation
            return
        }
        if HubSkillsFixture.chatAsked {
            if case .terminated = continuation.yield(HubSkillsFixture.chat(now: now)) { return }
            observers[id] = continuation
            return
        }
        if session == "fixture-thesis-thread", let lead = HubProjectsFixture.leadChat(now: now) {
            if case .terminated = continuation.yield(lead) { return }
            observers[id] = continuation
            return
        }
        if session == "fixture-outline" {
            // A project's thread over two days, for its day dividers.
            let thread = #"""
            {"type":"snapshot","records":[
             {"event":{"type":"user/message","seq":1,"time":\#(now - day),"data":{"source":{"kind":"user"},"content":[{"type":"text","text":"Can you outline chapter 2 from the survey results?"}]}}},
             {"event":{"type":"assistant/message","seq":2,"time":\#(now - day + 40_000),"data":{"turn":1,"message":{"content":[{"type":"text","text":"Here is a first outline: method, results by question, and what the survey cannot show. I saved it as Outline.txt in Chapter 2."}]}}}},
             {"event":{"type":"turn/end","seq":3,"data":{"reason":{"kind":"completed"}}}},
             {"event":{"type":"user/message","seq":4,"time":\#(now - 600_000),"data":{"source":{"kind":"user"},"content":[{"type":"text","text":"Add a short limitations section."}]}}},
             {"event":{"type":"assistant/message","seq":5,"time":\#(now - 560_000),"data":{"turn":2,"message":{"content":[{"type":"text","text":"Done. The limitations section is at the end of the outline: a small sample and answers given by people in one city."}]}}}},
             {"event":{"type":"turn/end","seq":6,"data":{"reason":{"kind":"completed"}}}}
            ]}
            """#
            if case .terminated = continuation.yield(Data(thread.utf8)) { return }
            observers[id] = continuation
            return
        }
        if session == "fixture-old-trip" {
            // An older chat with a table and lists.
            let old = #"""
            {"type":"snapshot","records":[
             {"event":{"type":"user/message","seq":1,"time":\#(now - 40 * day),"data":{"source":{"kind":"user"},"content":[{"type":"text","text":"Ideas for a long weekend in October?"}]}}},
             {"event":{"type":"assistant/message","seq":2,"time":\#(now - 40 * day + 30_000),"data":{"turn":1,"message":{"content":[{"type":"text","text":"Three fit a long weekend:\n\n| Place | Travel | Two nights |\n|---|---|---|\n| Lake cabin | 2 h | €140 |\n| Old harbour | 3.5 h | €95 |\n| Pine valley | 1 h | €210 |\n\n**Before you go**\n\n1. Check the weather.\n\n   It turns quickly up there.\n2. Pack for rain:\n   - a light jacket\n   - dry shoes\n\n- [x] Book the days off\n- [ ] Choose the place"}]}}}},
             {"event":{"type":"turn/end","seq":3,"data":{"reason":{"kind":"completed"}}}}
            ]}
            """#
            if case .terminated = continuation.yield(Data(old.utf8)) { return }
            observers[id] = continuation
            return
        }
        if HubLiveScreenSample.stepsAsked {
            if case .terminated = continuation.yield(HubLiveScreenSample.steps(now: now)) { return }
            observers[id] = continuation
            return
        }
        let initial = #"""
        {"type":"snapshot","records":[
         {"event":{"type":"user/message","seq":1,"time":\#(now - 120_000),"data":{"source":{"kind":"user"},"content":[{"type":"text","text":"Fixture request"}]}}},
         {"event":{"type":"turn/start","seq":2,"data":{}}},
         {"event":{"type":"assistant/chunk","seq":3,"data":{"chunk":{"type":"text-delta","index":0,"text":"Collecting fixture references…"}}}}
        ]}
        """#
        if case .terminated = continuation.yield(Data(initial.utf8)) { return }
        if stopped { continuation.yield(Data("{\"type\":\"event\",\"event\":\(end)}".utf8)) }
        observers[id] = continuation
    }

    private func remove(_ id: UUID) { observers.removeValue(forKey: id) }

    /// A first message in a new chat, the way HUB takes it in: it waits in the
    /// queue, is taken out, and is written into the chat only seconds later.
    /// Then the answer arrives in pieces that end in the middle of a mark.
    func answer(_ words: String, in session: String) async {
        func send(_ value: [String: Any]) {
            guard let data = try? JSONSerialization.data(withJSONObject: value) else { return }
            for observer in observers.values { observer.yield(data) }
        }
        func queue(_ items: [[String: Any]]) {
            send(["type": "item", "value": ["type": "queue", "sessionId": session, "items": items] as [String: Any]])
        }
        func event(_ type: String, _ seq: Int, _ data: [String: Any]) {
            send(["type": "event", "event": ["type": type, "seq": seq, "time": Int(Date().timeIntervalSince1970 * 1_000), "data": data] as [String: Any]])
        }
        func write(_ seq: Int, _ text: String) {
            event("assistant/chunk", seq, ["turn": 1, "chunk": ["type": "text-delta", "index": 0, "text": text] as [String: Any]])
        }
        func pause(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }
        let content: [[String: Any]] = [["type": "text", "text": words]]
        queue([["id": "queued-1", "placement": "queued", "message": ["content": content]]])
        await pause(0.3)
        event("turn/start", 1, ["turn": 1])
        queue([])
        await pause(8)
        event("user/message", 2, ["source": ["kind": "user"], "content": content])
        await pause(6)
        let parts = ["## Yes, it is\n\nOat milk works in **both", "** of them:\n\n- pancakes\n- **bread", "**, with a little less sugar\n\n| Milk | Per cup |\n|---|---|\n| Oat | 120 ml |\n| Cow",
                     "'s | 100 ml |\n\nIt browns [a little"]
        for (index, part) in parts.enumerated() {
            write(3 + index, part)
            await pause(index == parts.count - 1 ? 12 : 0.6)
        }
        let whole = parts.joined() + " faster](https://example.com/oats), so look early."
        event("assistant/message", 20, ["turn": 1, "message": ["content": [["type": "text", "text": whole]]]])
        event("turn/end", 21, ["turn": 1, "reason": ["kind": "completed"]])
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        let update = Data("{\"type\":\"event\",\"event\":\(end)}".utf8)
        for observer in observers.values { observer.yield(update) }
    }
}
#endif
