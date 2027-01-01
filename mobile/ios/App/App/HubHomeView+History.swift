import SwiftUI
import UIKit
import HubNative
import UniformTypeIdentifiers

// Workspace tools, channels (HUB projects) and opening chats.
extension HubHomeView {
    func dismissKeyboard(then action: () -> Void) {
        hideKeyboard()
        action()
    }

    func hideKeyboard() {
        todoFocused = false
    }

    func loadProjects() async {
        guard let api = chatAPI() else { return }
        do {
            let snapshot = try await api.projects()
            guard !Task.isCancelled, chatAPI() === api else { return }
            projects = snapshot.projects
            channels.snapshot = snapshot
            channels.error = nil
            projectError = nil
            await HubThreadsModel.shared.load(api, projects: snapshot)
        } catch {
            if !Task.isCancelled && chatAPI() === api {
                projectError = "Projects need HUB 1.10.18 or newer on your PC."
                // With the last list on screen, a refresh that failed says nothing.
                if channels.snapshot == nil { channels.error = "Could not load your projects. Check the connection and try again." }
            }
        }
    }

    @discardableResult
    func changeProjects(_ change: HubProjectChange) async throws -> HubProjectsSnapshot? {
        guard !projectBusy, let api = chatAPI() else { return nil }
        projectBusy = true
        defer { projectBusy = false }
        do {
            let snapshot = try await api.changeProject(change)
            guard chatAPI() === api else { return nil }
            projects = snapshot.projects
            channels.snapshot = snapshot
            projectError = nil
            return snapshot
        } catch {
            if chatAPI() === api { projectError = "Could not update projects. Check the connection and try again." }
            throw error
        }
    }

    /// A new chat, ready to type in. The page shows at once; HUB makes the chat
    /// behind it, and one nobody writes in is opened again next time.
    func newChat(projectID: String? = nil, action: HubNativeChatRequest.ComposerAction = .type, draft: String = "") {
        guard let api = chatAPI() else { return }
        let words = action == .type ? draft : model.draft
        let id = HubNewChats.shared.open(in: projectID, startsWithWords: !words.isEmpty, api: api)
        if action != .type { model.draft = "" }
        withAnimation(.easeOut(duration: 0.18)) {
            showChat(HubNativeChatRequest(choice: HubConversationChoice(sessionId: id, title: String(localized: "New chat"), updatedAt: 0),
                                          initialDraft: words, composerAction: action), keepingDrawer: channels.drawerOpen)
        }
    }

    func updateChatTitle(_ id: String, name: String) {
        HubThreadsModel.shared.renamed(id, name)
        let choice = HubConversationChoice(sessionId: id, title: name, updatedAt: Date().timeIntervalSince1970 * 1_000)
        if let recent = model.conversations, recent.contains(where: { $0.sessionId == id }) {
            model.conversations = recent.map { $0.sessionId == id ? choice : $0 }
        }
    }

    /// The notes, with nothing over them.
    func showNotes() {
        returnToHome()
        openNotes()
    }

    func closePlan() {
        planScheduleOpen = false
        planOpen = false
    }

    func showKnowledge() {
        dismissKeyboard {
            closePanel()
            knowledgeOpen = true
        }
    }

    enum ActivityDestination {
        case record(String)
        case conversation(String)
    }

    func openActivityDestination() {
        let destination = activityDestination
        activityDestination = nil
        switch destination {
        case .record(let id): selectKnowledgeNode(id)
        case .conversation(let id): openChat(id)
        case nil: break
        }
    }

    func showChat(_ chat: HubConversationChoice) {
        showChat(HubNativeChatRequest(choice: chat))
    }

    func showChat(_ request: HubNativeChatRequest, keepingDrawer: Bool = false) {
        guard let api = chatAPI() else { return }
        dismissKeyboard {
            closePanel(keepingDrawer: keepingDrawer)
            knowledgeOpen = false
            closePlan()
            tasksOpen = false
            usageOpen = false
            model.openNotifications = false
            settingsOpen = false
            plannerEditor = nil
            knowledgeActivityOpen = false
            channels.behind = channels.lead(behind: request.choice.sessionId, now: selectedChat?.request.choice.sessionId)
            selectedChat = (request, api)
        }
    }

    func clearKnowledgeSelection() {
        selectedNoteID = nil
        selectedNote = nil
        selectedKnowledgeSource = nil
        knowledgeForgetOpen = false
        noteLoadFailed = false
        noteEditing = false
        noteDraft = ""
        noteSaveFailed = false
    }

    func selectKnowledgeNode(_ id: String) {
        showKnowledge()
        selectedNoteID = id
        selectedNote = nil
        noteLoadFailed = false
        noteAttempt += 1
    }
}
