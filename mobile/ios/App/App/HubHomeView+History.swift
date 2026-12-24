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
            if let archived = try? await api.archivedSessionIDs(), chatAPI() === api { archivedChats = Set(archived) }
            await loadPinned(api)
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

    func newChat(projectID: String? = nil, action: HubNativeChatRequest.ComposerAction? = nil, draft: String = "") async {
        guard !model.sending, !creatingChat, let api = chatAPI() else { return }
        // Started from Home or from the drawer over a chat; give up if the user opens another chat meanwhile.
        let startedIn = selectedChat?.request.id
        creatingChat = true
        let initialDraft = action == nil ? draft : model.draft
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
                channels.snapshot = snapshot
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

    func updateChatTitle(_ id: String, name: String) {
        let choice = HubConversationChoice(sessionId: id, title: name, updatedAt: Date().timeIntervalSince1970 * 1_000)
        if let recent = model.conversations, recent.contains(where: { $0.sessionId == id }) {
            model.conversations = recent.map { $0.sessionId == id ? choice : $0 }
        }
    }

    /// The Notes tab, with nothing over it.
    func showNotes() {
        returnToHome()
        tab = .notes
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

    func showChat(_ request: HubNativeChatRequest) {
        guard let api = chatAPI() else { return }
        dismissKeyboard {
            closePanel()
            knowledgeOpen = false
            closePlan()
            tasksOpen = false
            usageOpen = false
            settingsOpen = false
            plannerEditor = nil
            knowledgeActivityOpen = false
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
