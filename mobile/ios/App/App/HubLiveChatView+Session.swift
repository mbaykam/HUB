import SwiftUI
import UIKit
import HubNative
import UniformTypeIdentifiers
import PhotosUI
import AVFoundation
import ImageIO

// Following the session: streaming, history, helpers, modes and sending.
extension HubLiveChatView {
    /// Keeps the chat's helper list current: often while one runs, rarely otherwise.
    func followHelpers() async {
        while !Task.isCancelled {
            if let work = try? await api.workActivity(), !Task.isCancelled {
                let next = work.helpers(of: chat.sessionId)
                if next != helpers { withAnimation(.easeInOut(duration: 0.2)) { helpers = next } }
            }
            if let mail = try? await api.mail(sessionID: chat.sessionId), !Task.isCancelled {
                let next = mail.drafts ?? []
                if next != mailDrafts { withAnimation(.easeInOut(duration: 0.2)) { mailDrafts = next } }
            }
            let busy = helpers.contains { $0.state == .running } || snapshot?.running == true
            do { try await Task.sleep(nanoseconds: busy ? 3_000_000_000 : 20_000_000_000) } catch { return }
        }
    }

    func stopHelper(_ helper: HubHomeWork.Helper) async {
        do { try await api.cancelChat(sessionID: helper.id) }
        catch { self.error = "Could not stop the helper. Check that HUB is online and try again." }
        if let work = try? await api.workActivity() { helpers = work.helpers(of: chat.sessionId) }
    }

    func loadModelSlots() async {
        guard let value = try? await api.chatCharacters(sessionID: chat.sessionId), !Task.isCancelled else { return }
        modelSlots = value
    }

    /// Switches which model answers in this chat.
    @discardableResult
    func setMode(_ mode: HubMode) async -> Bool {
        guard !slotBusy else { return false }
        slotBusy = true
        defer { slotBusy = false }
        do {
            let current = try await api.chatCharacters(sessionID: chat.sessionId)
            // Switch whenever the chosen model is not the one answering: after a
            // voice call the fast voice model can still be answering this chat.
            if !current.isAnswering(mode.id) {
                _ = try await api.selectChatCharacter(sessionID: chat.sessionId, id: mode.id, revision: current.revision)
            }
            modelSlots = try await api.chatCharacters(sessionID: chat.sessionId)
            error = nil
            return true
        } catch {
            self.error = "Could not switch the mode. Check that HUB is online and try again."
            return false
        }
    }

    /// Answers the last message again with the unrestricted model.
    func retryUnrestricted(after message: HubChatMessage) {
        let messages = olderMessages + (snapshot?.messages ?? [])
        guard let index = messages.firstIndex(where: { $0.id == message.id }),
              let question = messages[..<index].last(where: { $0.role == "user" && !$0.text.isEmpty })?.text else { return }
        Task {
            guard let mode = modelSlots?.retry, await setMode(mode) else { return }
            draft = question
            send()
        }
    }

    /// A short opening window can show both ends at once. Reading the latest
    /// message must not prevent reaching earlier pages in that case.
    func autoLoadEarlier() {
        if !historyAutoPaused && (historyTopVisible || history.restoring) && history.hasMore && !historyLoading && !historyError && !connectionLost {
            historyRequest += 1
        }
    }

    func loadEarlierMessages() async {
        let conversation = chat.sessionId
        let initialCount = history.messages.count
        let anchor = readingMessageID ?? olderMessages.first?.id ?? snapshot?.messages.first?.id
        // A visible batch, not one prompt per tap. A sparse/tool-only journal
        // gets at most 800 raw records per gesture, then an explicit continuation.
        historyAutoPaused = true
        defer { saveTranscript() }
        for _ in 0..<4 {
            guard !Task.isCancelled, let request = history.begin() else { return }
            do {
                let page = try await api.chatHistory(sessionID: conversation, through: request.cursor, before: request.before)
                guard !Task.isCancelled, conversation == chat.sessionId else { history.cancel(request); return }
                guard history.receive(page, for: request) else { return }
                if readingLatest { bottomRequest += 1 }
                else { historyAnchor = anchor }
            } catch {
                if Task.isCancelled { history.cancel(request) }
                else { history.fail(request) }
                return
            }
            if !history.hasMore { return }
            if !history.restoring && history.messages.count - initialCount >= 24 {
                historyAutoPaused = false
                return
            }
        }
    }

    func saveTranscript() {
        guard let snapshot else { return }
        api.cacheTranscript(history.transcript(snapshot), sessionID: chat.sessionId,
                            readingMessageID: readingMessageID, readingLatest: readingLatest, readingOffset: Double(readingOffset))
    }

    func follow() async {
        let conversation = chat.sessionId
        if snapshot == nil {
            if let cached = api.cachedTranscript(sessionID: conversation) {
                readingLatest = cached.readingLatest
                readingMessageID = cached.readingMessageID
                readingOffset = CGFloat(cached.readingOffset)
                snapshot = cached.snapshot
                connectionLost = true
                reconnecting = true
                stayQuiet()
            } else {
                cachedMessages = api.cachedChat(sessionID: conversation)
            }
        }
        queuedMessages = nil
        queueAvailable = true
        if let echo { forgetEcho(echo.id, after: 30) }
        do {
            // A chat that was just opened: HUB may still be making it.
            try await HubNewChats.shared.ready(conversation)
            try await api.followChat(sessionID: conversation, queue: { items in
                guard !Task.isCancelled else { return }
                let waited = echo?.waits(in: queuedMessages ?? []) == true
                queuedMessages = items
                queueAvailable = items != nil
                // HUB has taken it out of the queue. Its place in the chat comes a
                // moment later, or never, if another device removed it.
                if waited, let echo, !echo.waits(in: items ?? []) { forgetEcho(echo.id, after: 30) }
            }) { value in
                guard !Task.isCancelled else { return }
                let completed = snapshot?.running == true && !value.running
                if completed { HubThreadsModel.shared.read(conversation) }
                if value.running || !value.messages.isEmpty { HubNewChats.shared.used(conversation) }
                history.follow(value, previous: snapshot)
                snapshot = value
                cachedMessages = nil
                failures = 0
                if connectionLost || history.messages.isEmpty, !outbox.items(for: conversation).isEmpty { Task { await api.flushOutbox() } }
                connectionLost = false
                reconnecting = false
                autoLoadEarlier()
                if let request = stopRequest, let end = value.lastTurnEndSequence,
                   end > (request.priorEnd ?? -1) {
                    stopRequest = nil
                    awaitingAfter = nil
                    error = nil
                    if echo?.waits(in: queuedMessages ?? []) == false { echo = nil }
                }
                if selectedModel == value.model { selectedModel = nil }
                if renamedTitle == value.title { renamedTitle = nil }
                if value.running || completed || (awaitingAfter != nil && (value.latestUserMessageID ?? "") != awaitingAfter) {
                    awaitingAfter = nil
                }
                // HUB's own copy of the sent message has arrived.
                if var sent = echo {
                    let arrived = sent.arrived(latest: value.latestUserMessageID, queue: queuedMessages ?? [])
                    if arrived { echo = nil } else if sent != echo { echo = sent }
                }
            }
        } catch {
            if !Task.isCancelled {
                HubNewChats.shared.forget(conversation)
                if failures == 0 && !connectionLost { stayQuiet() }
                connectionLost = true
                reconnecting = false
                awaitingAfter = nil
                queuedMessages = nil
                // Try again by itself, quietly; the notice stays until it works.
                let delay = HubConversationAPI.retryDelay(after: failures)
                failures += 1
                do { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) } catch { return }
                if activity.isActive { attempt += 1 }
            }
        }
    }

    /// A sent message whose copy never came does not stand there for good.
    func forgetEcho(_ id: UUID, after seconds: UInt64) {
        Task {
            try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
            if let echo, echo.id == id, !echo.waits(in: queuedMessages ?? []) { self.echo = nil }
        }
    }

    func reconnect() {
        guard !reconnecting else { return }
        reconnecting = true
        attempt += 1
    }

    func loadScreenshots() async {
        screenshotListFailed = false
        do {
            let result = try await api.chatScreenshots(sessionID: chat.sessionId)
            if !Task.isCancelled { screenshots = result }
        } catch {
            if !Task.isCancelled { screenshotListFailed = true }
        }
    }

    func saveTitle(_ name: String) async {
        guard !renaming else { return }
        renaming = true
        defer { renaming = false }
        do {
            let title = try await api.renameChat(sessionID: chat.sessionId, title: name)
            renamedTitle = snapshot?.title == title ? nil : title
            renamed(title)
        } catch {
            self.error = "Could not confirm the new title. Reopen the chat to check."
        }
    }

    func branch(_ sequence: Int) async {
        guard !branching else { return }
        branching = true
        defer { branching = false }
        do {
            let id = try await api.branchChat(sessionID: chat.sessionId, at: sequence)
            openChat(HubConversationChoice(sessionId: id, title: "Branched conversation", updatedAt: 0))
        } catch {
            self.error = "Could not confirm the branch. Check Recents before trying again."
        }
    }

    func send() {
        guard canSubmit else { return }
        dictation.cancel()
        if sendLater() { return }
        let delivery = snapshot?.running == true ? preferences.busyEnter : .queue
        let text = draft
        let files = fileDrafts
        let previous = snapshot?.latestUserMessageID ?? ""
        composerFocused = false
        readingLatest = true
        bottomRequest += 1
        sending = true
        error = nil
        if snapshot?.running != true {
            speedSentAt = Date(); speedFirstAt = nil
            speedModel = (selectedModel ?? snapshot?.model)?.model
        }
        if HubChatCommand.leadingName(in: text) == nil {
            echo = HubSentEcho(text: text, attachments: files.count, isNext: snapshot?.running != true, after: previous)
        }
        Task {
            var delivered = false
            defer {
                sending = false
                if !delivered { echo = nil }
            }
            do {
                var prepared: ([String], [HubChatPhoto]) = ([], [])
                let context = attachments()
                let command: HubChatCommand?
                if let name = HubChatCommand.leadingName(in: text) {
                    do {
                        command = try await api.chatCommands(sessionID: chat.sessionId).first { $0.name == name }
                    } catch {
                        self.error = "Could not check available commands. Your draft is still here."
                        return
                    }
                } else {
                    command = nil
                }
                if !files.isEmpty {
                    guard let context else { throw HubAttachmentError.signInRequired }
                    if let command, command.input?.images != true {
                        self.error = "/\(command.name) does not accept attachments."
                        return
                    }
                    if command != nil, files.contains(where: { file in
                        let type = UTType(filenameExtension: (file.name as NSString).pathExtension)?.preferredMIMEType
                        return !["image/png", "image/jpeg", "image/webp", "image/gif"].contains(type ?? "")
                    }) {
                        self.error = "This command only accepts image attachments."
                        return
                    }
                    prepared = try await prepareFiles(files, context: context)
                }
                if let command {
                    guard prepared.0.isEmpty else {
                        self.error = "This command only accepts image attachments."
                        return
                    }
                    guard let receipt = try await api.runChatCommand(text, sessionID: chat.sessionId, photos: prepared.1) else {
                        self.error = "/\(command.name) is no longer available. Your draft is still here."
                        return
                    }
                    if receipt.result.kind == .error {
                        self.error = receipt.result.text ?? "The command failed. Your draft is still here."
                        return
                    }
                } else {
                    if files.isEmpty { try await sendOnce(text, delivery: delivery) }
                    else { try await api.sendChat(text, sessionID: chat.sessionId, files: prepared.0, photos: prepared.1, delivery: delivery) }
                    delivered = true
                    HubNewChats.shared.used(chat.sessionId)
                }
                deliveredAt = Date()
                if draft == text { draft = "" }
                for file in files {
                    do {
                        try await context?.store.discard(file)
                        fileDrafts.removeAll { $0.id == file.id }
                    } catch {
                        self.error = "Message sent. A local attachment copy could not be cleared."
                        fileDrafts.removeAll { $0.id == file.id }
                    }
                }
                if command == nil, !connectionLost, snapshot?.running != true, (snapshot?.latestUserMessageID ?? "") == previous {
                    awaitingAfter = previous
                    try? await Task.sleep(nanoseconds: 12_000_000_000)
                    if awaitingAfter == previous {
                        awaitingAfter = nil
                        // Still in HUB's queue, it can be changed or taken out there.
                        if echo?.waits(in: queuedMessages ?? []) == true { echo = nil }
                        error = "HUB accepted your message. Reconnecting to check its status."
                        connectionLost = true
                        reconnect()
                    }
                }
            } catch HubChatSendError.unknownDelivery(_) {
                HubNewChats.shared.used(chat.sessionId)
                deliveryUncertain = true
                error = "Delivery could not be confirmed. Check this conversation before sending again."
            } catch HubAttachmentError.invalidFile {
                self.error = "One attachment could not be sent. Photos must be JPEG, PNG, GIF or WebP."
            } catch let failure as HubSendFailure {
                self.error = failure.reason
            } catch {
                self.error = "Message could not be sent. Your text is still here."
            }
        }
    }

    @MainActor func refreshQuotaResume() async {
        guard !quotaResumeBusy else { return }
        let id = chat.sessionId
        do {
            let value = try await api.chatQuotaResume(sessionID: id)
            guard !Task.isCancelled, chat.sessionId == id else { return }
            quotaResume = value
            quotaResumeUnavailable = false
        } catch {
            guard !Task.isCancelled, chat.sessionId == id else { return }
            quotaResumeUnavailable = true
        }
    }

    @MainActor func cancelQuotaResume() async {
        guard !quotaResumeBusy else { return }
        quotaResumeBusy = true
        quotaResumeError = nil
        let id = chat.sessionId
        defer { quotaResumeBusy = false }
        do {
            let current = try await api.chatQuotaResume(sessionID: id)
            let value = try await api.cancelChatQuotaResume(sessionID: id, revision: current.revision)
            guard chat.sessionId == id else { return }
            quotaResume = value
        } catch {
            guard chat.sessionId == id else { return }
            quotaResumeError = "Could not confirm cancellation. Check continuation status; it may still be scheduled."
            if let value = try? await api.chatQuotaResume(sessionID: id) { quotaResume = value }
        }
    }

    func stop() {
        guard stopRequest == nil, snapshot?.running == true || awaitingAfter != nil else { return }
        composerFocused = false
        let request = StopRequest(priorEnd: snapshot?.lastTurnEndSequence)
        stopRequest = request
        error = nil
        Task {
            do {
                try await api.cancelChat(sessionID: chat.sessionId)
                guard stopRequest == request else { return }
                if connectionLost { reconnect() }
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                guard stopRequest == request else { return }
                stopRequest = nil
                awaitingAfter = nil
                error = "HUB received Stop. Checking whether the turn ended."
                connectionLost = true
                reconnect()
            } catch {
                guard stopRequest == request else { return }
                stopRequest = nil
                self.error = "Could not confirm that HUB received Stop."
            }
        }
    }
}
