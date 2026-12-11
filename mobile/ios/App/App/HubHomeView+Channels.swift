import SwiftUI
import UIKit
import HubNative

// Channels and threads: a swipe to the left from Home opens the channel list;
// each channel (Main included) is one ongoing thread. Pulling down past
// Home's top shows Main's conversation, and Home folds into one line above it.
extension HubHomeView {
    static let channelSpring = Animation.spring(response: 0.42, dampingFraction: 0.9)
    static let edgeWidth: CGFloat = 30

    /// Closes the channel pages (the list and a channel's info).
    func closePanel() {
        channels.listInfo = nil
        channels.info = nil
        channels.listOpen = false
    }

    /// Opens a planner item, unless the touch was the start of a swipe to
    /// the channels.
    func editPlanner(_ item: HubHomePlanner.Item?, kind: HubPlannerDraft.Kind) {
        guard channels.swipingSince == nil else { return }
        plannerEditor = PlannerEdit(item: item, kind: kind)
    }

    func openChannelList() {
        hideKeyboard()
        Task { await loadProjects() }
        channels.listOpen = true
    }

    /// From a chat, a swipe from the left edge goes back Home; on Home, a
    /// swipe to the left opens the channel list.
    func homeSwipe(size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { value in
                channels.lastTouch = Date()
                let dx = value.translation.width, dy = value.translation.height
                if leavingChat { chatSwipe = max(0, dx); return }
                guard !pageOpen, !graphMode, abs(dx) > abs(dy) * 1.2 else { return }
                if value.startLocation.x < Self.edgeWidth && dx > 0 && selectedChat != nil {
                    hideKeyboard()
                    leavingChat = true
                    chatSwipe = dx
                }
            }
            .onEnded { value in
                let dx = value.translation.width
                let predicted = value.predictedEndTranslation.width
                if leavingChat {
                    leavingChat = false
                    if max(dx, predicted) > size.width * 0.35 {
                        withAnimation(.easeOut(duration: 0.2)) { chatSwipe = size.width }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                            selectedChat = nil
                            chatSwipe = 0
                        }
                    } else {
                        withAnimation(Self.channelSpring) { chatSwipe = 0 }
                    }
                    return
                }
            }
    }

    /// Home's swipe to the left. It is caught on the window, not by SwiftUI,
    /// so that it can cancel the touch it started on: a swipe that begins on
    /// a to-do or a note opens the channels and does not also open that row.
    var channelSwipeCatcher: some View {
        HubHomeSwipeCatcher(active: selectedChat == nil && !pageOpen && !graphMode && plannerEditor == nil,
                            excluded: { [channels] in Array(channels.noSwipeAreas.values) },
                            swiping: { [channels] in channels.swipingSince = $0 ? Date() : nil }) {
            // Anything Home opened since the swipe began came from the touch
            // the swipe started on, not from a tap.
            plannerEditor = nil
            openChannelList()
        }
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }

    /// Opens a channel's thread; HUB makes it the first time.
    func openChannel(_ channel: HubChannelRef, fromTop: Bool = false) {
        guard channels.opening == nil, let api = chatAPI() else { return }
        channels.opening = channel.id
        Task {
            defer { channels.opening = nil }
            do {
                let (sessionID, snapshot) = try await api.openChannelThread(channel.id)
                guard chatAPI() === api else { return }
                channels.snapshot = snapshot
                projects = snapshot.projects
                channels.mainFromTop = fromTop && channel.isMain
                let request = HubNativeChatRequest(choice: HubConversationChoice(sessionId: sessionID, title: channel.name, updatedAt: 0))
                closePanel()
                withAnimation(Self.channelSpring) { showChat(request) }
            } catch {
                guard chatAPI() === api else { return }
                let message = String(localized: "Could not open \(channel.name). Check the connection, and that HUB on your PC is up to date.")
                if channels.listOpen { channels.error = message } else { model.sendError = message }
            }
        }
    }

    func openOldChat(_ chat: HubConversationChoice) {
        channels.oldChats.insert(chat.sessionId)
        closePanel()
        showChat(chat)
    }

    /// Back to Home from Main's thread: Home opens up again below it.
    func goHome() {
        hideKeyboard()
        withAnimation(Self.channelSpring) { selectedChat = nil }
    }

    func threadContext(for sessionID: String) -> HubThreadContext? {
        let channels = self.channels
        if let channel = channels.channel(forThread: sessionID) {
            var context = HubThreadContext(channelID: channel.id, name: channel.name, isMain: channel.isMain)
            if channel.isMain {
                context.strip = homeStrip
                let home: () -> Void = { self.goHome() }
                context.home = home
            }
            let info: () -> Void = { channels.info = channel }
            context.info = info
            return context
        }
        guard channels.oldChats.contains(sessionID) else { return nil }
        let channel = channels.channel(forOldChat: sessionID)
        var context = HubThreadContext(channelID: channel.id, name: channel.name, isMain: false)
        context.readOnly = true
        let info: () -> Void = { channels.info = channel }
        let openThread: () -> Void = { self.openChannel(channel) }
        context.info = info
        context.openThread = openThread
        return context
    }

    /// Home folded into one line: the next event today and the to-dos left.
    var homeStrip: String {
        guard let planner = model.planner else { return String(localized: "Home") }
        let now = Date()
        let next = planner.items
            .filter { !$0.deleted && $0.state == "open" && $0.kind == "event" && $0.occurs(on: now) }
            .compactMap { item in HubPlannerDraft.parseInstant(item.start).map { (item, $0) } }
            .filter { $0.1 > now }
            .min { $0.1 < $1.1 }
        let todos = planner.items.filter { !$0.deleted && $0.state == "open" && $0.kind == "todo" && ($0.horizon ?? "near") == "near" }.count
        let event = next.map { "\($0.1.formatted(date: .omitted, time: .shortened)) \($0.0.title)" } ?? String(localized: "Nothing else today")
        return todos == 0 ? event : event + " · " + (todos == 1 ? String(localized: "1 to-do") : String(localized: "\(todos) to-dos"))
    }

    /// Pulling down past Home's top shows Main's conversation above it.
    func homePulled(_ offset: CGFloat?) {
        guard let offset, offset > HubChannelsModel.pullToThread, selectedChat == nil, !pageOpen, !graphMode,
              channels.opening == nil, model.connection == .connected else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        openChannel(.main, fromTop: true)
    }

    func createChannel(_ name: String, parent: HubChannelRef?) async -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        do { return try await changeProjects(.create(name: trimmed, parentID: parent?.id)) != nil }
        catch { channels.error = String(localized: "Could not make the channel. Check the connection and try again."); return false }
    }

    func channelInfo(_ channel: HubChannelRef, pushed: Bool) -> some View {
        Group {
            if let api = chatAPI() {
                HubChannelInfoView(channel: channel, api: api, channels: channels, pushed: pushed,
                                   open: { openChannel($0) }, openOldChat: openOldChat,
                                   save: { try await changeProjects($0) },
                                   create: { await createChannel($0, parent: $1) })
            }
        }
    }

    /// The channel pages, Main's quiet timer and opening on Home.
    func channelPages(_ content: AnyView) -> AnyView {
        AnyView(content
            .hubPage(isPresented: $channels.listOpen) { pushed in
                HubChannelsView(channels: channels, pushed: pushed, open: { openChannel($0) }, reload: loadProjects,
                                create: { await createChannel($0, parent: $1) },
                                remove: { project in _ = try? await changeProjects(.remove(id: project.id)) },
                                info: { channelInfo($0, pushed: true) })
            }
            .hubPage(item: $channels.info) { channel, pushed in channelInfo(channel, pushed: pushed) }
            .onChange(of: model.mainThreadID) { id in if let id { channels.mainThreadID = id } }
            .task(id: selectedChat?.request.choice.sessionId) { await waitForQuietMain() }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
                channels.backgroundedAt = Date()
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
                // Coming back to the app always lands on Home. Unsent text
                // stays in its channel's message box.
                guard channels.backgroundedAt != nil, model.voiceCall == nil else { return }
                channels.backgroundedAt = nil
                returnToHome()
            })
    }

    struct KnowledgeAppsRequest: Equatable {
        let connected: Bool
        let notes: Int
    }

    func returnToHome() {
        hideKeyboard()
        closePanel()
        knowledgeOpen = false
        tasksOpen = false
        usageOpen = false
        settingsOpen = false
        plannerOpen = false
        knowledgeActivityOpen = false
        knowledgeAppsOpen = false
        briefingTopicsOpen = false
        notesOpen = nil
        selectedChat = nil
        graphMode = false
    }

    /// After a chat in Main, Home opens up again once nothing has happened
    /// for a while: no touch, no reply running and nothing left unsent.
    func waitForQuietMain() async {
        guard let id = selectedChat?.request.choice.sessionId, id == channels.mainID else { return }
        channels.lastTouch = Date()
        while !Task.isCancelled {
            do { try await Task.sleep(nanoseconds: 10_000_000_000) } catch { return }
            guard selectedChat?.request.choice.sessionId == id else { return }
            if model.work?.byId[id]?.running == true || pageOpen || !HubChatDrafts.load(id).isEmpty {
                channels.lastTouch = Date()
                continue
            }
            if Date().timeIntervalSince(channels.lastTouch) >= HubChannelsModel.quietBeforeHome {
                goHome()
                return
            }
        }
    }
}

/// A pan on the window that opens the channel list from Home: a clearly
/// sideways swipe to the left that starts on the right half of the screen,
/// outside the areas that swipe sideways on their own (the week strip).
/// Because it cancels the touches under it, the row a swipe started on is
/// not tapped when the finger lifts.
struct HubHomeSwipeCatcher: UIViewRepresentable {
    var active: Bool
    var excluded: () -> [CGRect]
    /// Told when a swipe starts (true) and a moment after it ends (false).
    var swiping: (Bool) -> Void
    var open: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> Anchor {
        let view = Anchor()
        view.isUserInteractionEnabled = false
        view.coordinator = context.coordinator
        context.coordinator.parent = self
        return view
    }

    func updateUIView(_ view: Anchor, context: Context) {
        context.coordinator.parent = self
        view.coordinator = context.coordinator
    }

    static func dismantleUIView(_ view: Anchor, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class Anchor: UIView {
        weak var coordinator: Coordinator?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            coordinator?.attach(to: window)
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: HubHomeSwipeCatcher?
        private lazy var pan: UIPanGestureRecognizer = {
            let pan = UIPanGestureRecognizer(target: self, action: #selector(changed(_:)))
            pan.delegate = self
            pan.cancelsTouchesInView = true
            pan.maximumNumberOfTouches = 1
            return pan
        }()

        func attach(to window: UIWindow?) {
            guard pan.view !== window else { return }
            detach()
            window?.addGestureRecognizer(pan)
        }

        func detach() {
            pan.view?.removeGestureRecognizer(pan)
        }

        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let parent, parent.active, let view = gesture.view, gesture === pan else { return false }
            // Keyboard, sheets and alerts sit above Home; leave them alone.
            let root = view.window?.rootViewController
            if root?.presentedViewController != nil { return false }
            if let stack = root as? UINavigationController, stack.viewControllers.count > 1 { return false }
            let move = pan.translation(in: view)
            let start = CGPoint(x: pan.location(in: view).x - move.x, y: pan.location(in: view).y - move.y)
            guard move.x < 0, abs(move.x) > abs(move.y) * 1.5, start.x > view.bounds.width * 0.45 else { return false }
            return !parent.excluded().contains { $0.contains(start) }
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true
        }

        /// Ends what the views under the finger were tracking (a row's tap,
        /// a long press), the way a scroll does: switching a recognizer off
        /// and on again cancels it.
        private func cancelTouches(under point: CGPoint, in window: UIView) {
            var next = window.hitTest(point, with: nil)
            while let view = next {
                for recognizer in view.gestureRecognizers ?? [] where recognizer !== pan && !(recognizer is UIPanGestureRecognizer) {
                    guard recognizer.isEnabled else { continue }
                    recognizer.isEnabled = false
                    recognizer.isEnabled = true
                }
                next = view.superview
            }
        }

        @objc func changed(_ gesture: UIPanGestureRecognizer) {
            guard let view = gesture.view else { return }
            switch gesture.state {
            case .began:
                parent?.swiping(true)
                cancelTouches(under: gesture.location(in: view), in: view)
                return
            case .ended, .cancelled, .failed:
                // The row's own touch ends with the swipe; keep taps off until
                // that has passed.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.parent?.swiping(false) }
            default:
                return
            }
            guard gesture.state == .ended else { return }
            let dx = gesture.translation(in: view).x
            let flick = gesture.velocity(in: view).x
            guard dx < -70 || (dx < -30 && flick < -500) else { return }
            parent?.open()
        }
    }
}
