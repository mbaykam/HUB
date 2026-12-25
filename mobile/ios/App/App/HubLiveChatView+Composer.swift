import SwiftUI
import UIKit
import HubNative
import UniformTypeIdentifiers
import PhotosUI
import AVFoundation
import ImageIO

// The message box, choices, queue and attachments.
extension HubLiveChatView {
    var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let choice = pendingChoice {
                // Other keeps the question and its options in view while the
                // answer is typed; only the close button sets it aside.
                HubChoiceBar(choice: choice, writing: writingChoice == choice.sequence, answer: answerChoice, other: {
                    writingChoice = choice.sequence
                    composerFocused = true
                }, dismiss: { setAsideChoice = choice.sequence })
                .disabled(sending || deliveryUncertain)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if let hidden = hiddenChoice {
                // A question set aside stays unanswered until the next message,
                // so it can be brought back while the assistant keeps working.
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { setAsideChoice = nil }
                } label: {
                    Label(hidden.question, systemImage: "questionmark.bubble")
                        .font(.footnote.weight(.semibold))
                        .lineLimit(1)
                        .padding(.vertical, 7)
                        .padding(.horizontal, 12)
                        .background(HubWorkspacePalette.accent.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                .foregroundStyle(HubWorkspacePalette.accent)
                .accessibilityLabel("Show the question again: " + hidden.question)
                .accessibilityIdentifier("hub.chat.choice.reopen")
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if let error { Text(error).font(.footnote).foregroundStyle(.secondary) }
            if let notice = dictation.notice {
                Text(notice).font(.footnote).foregroundStyle(.secondary)
            }
            if stopRequest != nil {
                ProgressView("Stopping…").font(.footnote)
            } else if !connectionLost && snapshot?.lastTurnWasStopped == true {
                Label("Stopped", systemImage: "stop.circle").font(.footnote).foregroundStyle(.secondary)
            }
            if !queueAvailable && !connectionLost {
                Button("Refresh message queue") { attempt += 1 }.font(.footnote)
            }
            VStack(alignment: .leading, spacing: 0) {
            HubAttachmentStrip(files: fileDrafts, context: attachments(), preparing: attachmentBusy,
                               locked: sending || deliveryUncertain, dictating: dictation.isActive, draft: $draft,
                               tools: .shared, remove: { file in Task { await removeFile(file) } },
                               add: { items in Task { await stagePicked(items) } })
            VStack(alignment: .leading, spacing: 2) {
                HubComposerField(text: $draft, focus: $composerFocused, identifier: "hub.chat.draft", live: dictation.isActive) {
                    send()
                }
                .submitLabel(.send)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)

                // Keep controls below the field so long messages use the full width.
                HStack(spacing: 6) {
                    // While voice typing only the microphone (to stop) and Send stay.
                    if !dictation.isActive {
                        Menu {
                            Button {
                                composerFocused = false
                                commandsOpen = true
                            } label: { Label("Commands & skills", systemImage: "terminal") }
                            .disabled(connectionLost)
                            Button {
                                composerFocused = false
                                filePickerOpen = true
                            } label: { Label("Files", systemImage: "paperclip") }
                            .disabled(sending || attachmentBusy || deliveryUncertain)
                            Button {
                                composerFocused = false
                                photoPickerOpen = true
                            } label: { Label("Photos", systemImage: "photo") }
                            .disabled(sending || attachmentBusy || deliveryUncertain)
                            if HubCameraPicker.available {
                                Button {
                                    composerFocused = false
                                    HubAttachmentTools.shared.cameraOpen = true
                                } label: { Label("Take photo or video", systemImage: "camera") }
                                .disabled(sending || attachmentBusy || deliveryUncertain)
                                .accessibilityIdentifier("hub.chat.camera")
                            }
                            Button { HubAttachmentTools.shared.paste() } label: { Label("Paste", systemImage: "doc.on.clipboard") }
                            .disabled(sending || attachmentBusy || deliveryUncertain)
                            .accessibilityIdentifier("hub.chat.paste")
                            Button {
                                composerFocused = false
                                researchMode = .new
                            } label: { Label("Research…", systemImage: "magnifyingglass") }
                            .disabled(!fileDrafts.isEmpty)
                            Button {
                                composerFocused = false
                                researchMode = .jobs
                            } label: { Label("Research tasks", systemImage: "list.bullet.rectangle") }
                            Button {
                                composerFocused = false
                                instructionsOpen = true
                            } label: { Label("Instructions", systemImage: "doc.text") }
                            Button {
                                composerFocused = false
                                appsOpen = true
                            } label: { Label("Conversation outputs", systemImage: "doc.richtext") }
                        } label: {
                            Image(systemName: "plus")
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                                .accessibilityElement(children: .ignore)
                        }
                        .accessibilityLabel("More actions")
                        .accessibilityIdentifier("hub.chat.more")
                    }
                    Spacer(minLength: 0)
                    HubDictationButton(dictation: dictation, identifier: "hub.chat.dictate") {
                        if !dictation.isActive { dictationBase = draft }
                        dictation.toggle(api: api)
                    }
                    .disabled(!dictation.isActive && connectionLost)
                    if !dictation.isActive && !callActive {
                        // One button for sharing: the menu asks camera or screen.
                        Menu {
                            Button {
                                composerFocused = false
                                videoCall()
                            } label: { Label("Share camera", systemImage: "camera") }
                            .accessibilityIdentifier("hub.chat.video")
                            #if canImport(ScreenCaptureKit)
                            if #available(iOS 27.0, *) {
                                // Starts a call in this chat (no voice screen) and opens Apple's screen picker.
                                Button {
                                    composerFocused = false
                                    voiceInChat(.screen)
                                } label: { Label("Share iPhone screen", systemImage: "rectangle.on.rectangle") }
                                .accessibilityIdentifier("hub.chat.shareScreen")
                            }
                            #endif
                        } label: {
                            Image(systemName: "video")
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                                .accessibilityElement(children: .ignore)
                        }
                        .disabled(connectionLost)
                        .accessibilityLabel("Share camera or screen")
                        .accessibilityHint("Starts a call where HUB sees your camera or iPhone screen.")
                        .accessibilityIdentifier("hub.chat.share")
                    }
                    if !dictation.isActive {
                        Button {
                            dictation.cancel()
                            composerFocused = false
                            voice()
                        } label: {
                            Image(systemName: "waveform")
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                                .accessibilityElement(children: .ignore)
                        }
                        // A call needs the chat to be there already.
                        .disabled(snapshot == nil && HubNewChats.shared.isUnused(chat.sessionId))
                        .accessibilityLabel("Voice")
                        .accessibilityIdentifier("hub.chat.voice")
                    }
                    let working = snapshot?.running == true || awaitingAfter != nil
                    // With something to send, the round button sends and Stop
                    // stands apart, smaller: nobody stops the work by mistake.
                    if working {
                        Button {
                            // The second tap of a quick double tap on Send lands here.
                            if deliveredAt.map({ Date().timeIntervalSince($0) > 0.8 }) ?? true { stop() }
                        } label: {
                            Image(systemName: "stop.fill")
                                .font(hasDraft ? .caption : .body)
                                .foregroundColor(hasDraft ? HubWorkspacePalette.muted : HubWorkspacePalette.onAccent)
                                .frame(width: hasDraft ? 30 : 40, height: hasDraft ? 30 : 40)
                                .background(Circle().fill(hasDraft ? accent.opacity(0.14) : accent))
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                                .accessibilityElement(children: .ignore)
                        }
                        .accessibilityLabel("Stop")
                        .accessibilityIdentifier("hub.chat.stop")
                        .disabled(stopRequest != nil)
                        .padding(.trailing, hasDraft ? 6 : 0)
                    }
                    if !working || hasDraft {
                        Button { send() } label: {
                            Image(systemName: "arrow.up")
                                .font(.body.weight(.bold))
                                .foregroundColor(canSubmit ? HubWorkspacePalette.onAccent : HubWorkspacePalette.muted)
                                .frame(width: 40, height: 40)
                                .background(Circle().fill(canSubmit ? accent : accent.opacity(0.10)))
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                                .accessibilityElement(children: .ignore)
                                .animation(.easeOut(duration: 0.15), value: canSubmit)
                        }
                        .accessibilityLabel("Send")
                        .accessibilityIdentifier("hub.chat.send")
                        .disabled(!canSubmit)
                    }
                }
            }
            .buttonStyle(.plain)
            .padding(5)
            .hubGlass(RoundedRectangle(cornerRadius: 26, style: .continuous))
            }
            if deliveryUncertain {
                Button("I checked the conversation") {
                    deliveryUncertain = false
                    error = nil
                }
                .font(.footnote)
                .disabled(connectionLost)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .onReceive(dictation.$text) { spoken in
            if dictation.isActive { draft = HubDictationTranscript.join(dictationBase, spoken) }
        }
        .onDisappear { dictation.cancel() }
    }

    /// Jumps to the newest message. The chat list builds rows lazily, so the
    /// first jump from far up lands on estimated heights and overshoots; two
    /// quick corrections settle it on the real bottom.
    func settleAtLatest(_ scroll: ScrollViewProxy) {
        scroll.scrollTo("latest", anchor: .bottom)
        for delay in [0.15, 0.4] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                if readingLatest { scroll.scrollTo("latest", anchor: .bottom) }
            }
        }
    }
    func sentFileCard(_ receipt: HubChatSentFile) -> some View {
        Button {
            composerFocused = false
            openedOutput = receipt
        } label: {
            VStack(alignment: .leading, spacing: 0) {
            // Pictures show themselves in the chat; tap for full size.
            if HubImageFileView.canShow(receipt.file.name) && receipt.file.bytes <= HubSentImagePreview.maxBytes {
                HubSentImagePreview(api: api, sessionID: chat.sessionId, file: receipt.file)
            }
            HStack(spacing: 12) {
                Image(systemName: HubModel3DView.canShow(receipt.file.name) ? "cube.transparent"
                      : HubImageFileView.canShow(receipt.file.name) ? "photo" : "doc.fill")
                    .font(.title3).foregroundStyle(accent)
                VStack(alignment: .leading, spacing: 3) {
                    Text(receipt.file.name).font(.subheadline.weight(.semibold)).lineLimit(2)
                    Text(ByteCountFormatter.string(fromByteCount: Int64(receipt.file.bytes), countStyle: .file) +
                         " · Version " + String(receipt.file.sha256.prefix(8)))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(.secondary)
            }
            .frame(minHeight: 44).padding(14)
            }
            .background(panel, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("hub.chat.sentFile.\(receipt.id)")
    }
    /// The earlier chat HUB offered to go back to since the user last wrote.
    func earlierChat(in snapshot: HubChatSnapshot, messages: [HubChatMessage]) -> (id: String, title: String)? {
        let asked = messages.last(where: { $0.role == "user" }).flatMap { Int($0.id) } ?? -1
        for call in snapshot.activity.reversed() where call.title == "hub_find_chat" && call.sequence > asked && !call.failed {
            guard let data = call.detail?.data(using: .utf8),
                  let arguments = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let id = (arguments["open"] as? String)?.trimmingCharacters(in: .whitespaces), !id.isEmpty,
                  id != chat.sessionId else { continue }
            let title = (arguments["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Earlier chat"
            return (id, title)
        }
        return nil
    }

    /// The saved copy of this chat: plain bubbles, marked as updating.
    @ViewBuilder
    func cachedTranscript(_ messages: [HubChatMessage]) -> some View {
        ForEach(messages.filter { $0.role == "user" || $0.role == "assistant" }) { message in
            if message.role == "user" {
                HStack {
                    Spacer(minLength: 48)
                    Text(message.text.isEmpty ? "Photo" : message.text)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(HubChatPalette.userBubble, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
            } else if !message.text.isEmpty {
                HubMarkdownText(source: message.text)
                    .equatable()
            }
        }
        Label(connectionLost ? "Offline · showing the saved copy" : "Updating…", systemImage: connectionLost ? "wifi.slash" : "arrow.triangle.2.circlepath")
            .font(.caption).foregroundStyle(.secondary)
            .accessibilityIdentifier("hub.chat.cached")
    }

    /// HUB's open hub_ask_choice question, unless the user set it aside.
    var pendingChoice: HubChatChoice? {
        guard !connectionLost, let snapshot,
              let choice = HubChatChoice.pending(in: snapshot.activity, afterUserMessage: snapshot.latestUserMessageID),
              choice.sequence != setAsideChoice else { return nil }
        return choice
    }

    /// The unanswered question the user closed, which a button can reopen.
    var hiddenChoice: HubChatChoice? {
        guard !connectionLost, let snapshot, let setAsideChoice,
              let choice = HubChatChoice.pending(in: snapshot.activity, afterUserMessage: snapshot.latestUserMessageID),
              choice.sequence == setAsideChoice else { return nil }
        return choice
    }

    /// Sends the tapped option; anything already typed goes along with it.
    func answerChoice(_ label: String) {
        let typed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        draft = typed.isEmpty ? label : "\(label): \(typed)"
        send()
    }

    /// HUB's latest hub_request_share since the user last wrote, if any.
    func shareRequest(in snapshot: HubChatSnapshot, messages: [HubChatMessage]) -> (camera: Bool, reason: String)? {
        let asked = messages.last(where: { $0.role == "user" }).flatMap { Int($0.id) } ?? -1
        guard let call = snapshot.activity.last(where: { $0.title == "hub_request_share" && $0.sequence > asked && !$0.failed }) else { return nil }
        let arguments = call.detail.flatMap { $0.data(using: .utf8) }
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        return (arguments["kind"] as? String == "camera", (arguments["reason"] as? String) ?? "")
    }

    /// A sent message HUB has not taken in yet: drawn like the user's other
    /// messages, a little faded, with what it is waiting for underneath.
    func pendingBubble(_ text: String, caption: String, item: HubQueuedChatMessage?) -> some View {
        HStack {
            Spacer(minLength: 48)
            VStack(alignment: .trailing, spacing: 4) {
                Text(verbatim: text)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(accent.opacity(0.22), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                HStack(spacing: 4) {
                    Image(systemName: "clock").imageScale(.small)
                    Text(caption)
                    if let item {
                        Menu {
                            if item.canEdit {
                                Button("Edit") {
                                    composerFocused = false
                                    error = nil
                                    queueDraft = item.text
                                    queueEdit = item
                                }
                            }
                            if item.placement == .queued && snapshot?.running == true {
                                Button("Send right away") { changeQueue(item, action: .steer) }
                            }
                            Button("Remove from queue", role: .destructive) { changeQueue(item, action: .remove) }
                        } label: {
                            Image(systemName: "ellipsis").frame(width: 36, height: 28)
                        }
                        .accessibilityLabel("Queued message options")
                        .disabled(queueBusy || connectionLost)
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hub.chat.pending")
    }

    func changeQueue(_ item: HubQueuedChatMessage, action: HubChatQueueAction) {
        guard !queueBusy, !connectionLost, queuedMessages?.contains(item) == true else { return }
        queueBusy = true
        error = nil
        Task {
            defer { queueBusy = false }
            do {
                try await api.updateChatQueue(sessionID: chat.sessionId, item: item, action: action)
                queueEdit = nil
            } catch {
                self.error = "Could not confirm the queue change. Check whether the message is still waiting."
            }
        }
    }

    var hasDraft: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !fileDrafts.isEmpty }

    /// Also while a reply is running: the message then waits or steers it, as set in Settings.
    var canSubmit: Bool {
        snapshot != nil && !sending && !attachmentBusy && awaitingAfter == nil && stopRequest == nil && !deliveryUncertain && !connectionLost && hasDraft
    }

    func loadFileDrafts() async {
        // Shared and pasted things go to the chat that is open.
        HubAttachmentTools.shared.receive = { items, words in
            guard !sending, !attachmentBusy, attachments() != nil else { return false }
            if !words.isEmpty { draft = HubDictationTranscript.join(draft, words) }
            guard !items.isEmpty else { return !words.isEmpty }
            return await stagePicked(items)
        }
        guard let context = attachments() else { return }
        do {
            let values = try await context.store.recovery().drafts
            guard !Task.isCancelled else { return }
            fileDrafts = values.filter {
                $0.origin == context.server.origin.absoluteString && $0.sessionID == chat.sessionId && $0.callID == "text-composer"
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        } catch {
            if !Task.isCancelled { self.error = "Could not read files saved for this conversation." }
        }
    }

    func stageFiles(_ urls: [URL]) async {
        await stagePicked(urls.map { .file($0) })
    }

    /// One file from Files, another app or the clipboard. Pictures the
    /// assistant cannot see as they are (HEIC, very large ones) become JPEG.
    private func stageFile(_ url: URL, context: HubChatAttachmentContext) async -> String? {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        // Copies made for a paste are not needed afterwards.
        let folder = url.deletingLastPathComponent()
        defer { if ["Pasted-", "Text-"].contains(where: folder.lastPathComponent.hasPrefix) { try? FileManager.default.removeItem(at: folder) } }
        let name = url.lastPathComponent, type = UTType(filenameExtension: url.pathExtension)
        do {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            if type?.conforms(to: .movie) == true, size > HubAttachmentStore.maximumBytes {
                let (video, shortened) = try await HubChatPhotoPicker.compressVideo(url, name: name)
                defer { try? FileManager.default.removeItem(at: video.deletingLastPathComponent()) }
                await keep(try await context.store.stage(source: video, server: context.server,
                                                         sessionID: chat.sessionId, callID: "text-composer"), context: context)
                return shortened ? "\(name) is very long: only its beginning fits (200 MB)." : nil
            }
            let seen = ["image/png", "image/jpeg", "image/webp", "image/gif"].contains(type?.preferredMIMEType ?? "")
            if type?.conforms(to: .image) == true, !seen || size > 8_000_000,
               let data = await Task.detached(operation: { HubChatPhotoPicker.jpeg(contentsOf: url) }).value {
                await keep(try await context.store.stage(data: data, name: (name as NSString).deletingPathExtension + ".jpg", server: context.server,
                                                         sessionID: chat.sessionId, callID: "text-composer"), context: context)
            } else {
                await keep(try await context.store.stage(source: url, server: context.server,
                                                         sessionID: chat.sessionId, callID: "text-composer"), context: context)
            }
            return nil
        } catch HubAttachmentError.tooLarge {
            return "\(name) is empty or larger than 200 MB."
        } catch HubAttachmentError.full {
            return "Too many files are waiting in other chats. Send or remove some first."
        } catch {
            return "Could not add \(name)."
        }
    }

    /// Shows a new copy and starts sending it; the same file twice stays one.
    private func keep(_ file: HubAttachmentDraft, context: HubChatAttachmentContext) async {
        if fileDrafts.contains(where: { $0.sha256 == file.sha256 }) { try? await context.store.discard(file) } else { fileDrafts.append(file) }
    }

    func removeFile(_ file: HubAttachmentDraft) async {
        guard !sending, let context = attachments() else { return }
        HubUploadQueue.shared.forget(file.id)
        do {
            try await context.store.discard(file)
            fileDrafts.removeAll { $0.id == file.id }
        } catch {
            self.error = "Could not remove the local copy."
        }
    }

    /// Adds everything picked at once, in order, up to the 8-file draft limit.
    /// Returns whether something was added.
    @discardableResult
    func stagePicked(_ items: [HubChatPhotoPicker.Picked]) async -> Bool {
        let room = max(0, 8 - fileDrafts.count)
        for item in items.dropFirst(room) { item.discard() }
        guard !attachmentBusy, !sending, let context = attachments() else {
            for item in items { item.discard() }
            return false
        }
        attachmentBusy = true
        defer { attachmentBusy = false }
        error = nil
        var problems: [String] = []
        for item in items.prefix(room) {
            let problem: String?
            switch item {
            case .photo(let data, let name): problem = await stagePhoto(data, name: name, context: context)
            case .video(let url, let name): problem = await stageVideo(url, name: name, context: context)
            case .file(let url): problem = await stageFile(url, context: context)
            }
            if let problem { problems.append(problem) }
        }
        if items.count > room { problems.append("A message holds up to 8 files; the first \(room) were added.") }
        if !problems.isEmpty { error = problems.prefix(3).joined(separator: "\n") }
        return problems.count < items.count
    }

    /// A video from Photos, made small enough to send (the assistant watches it on the PC).
    private func stageVideo(_ source: URL, name: String, context: HubChatAttachmentContext) async -> String? {
        defer { try? FileManager.default.removeItem(at: source) }
        do {
            let (video, shortened) = try await HubChatPhotoPicker.compressVideo(source, name: name)
            defer { try? FileManager.default.removeItem(at: video.deletingLastPathComponent()) }
            await keep(try await context.store.stage(source: video, server: context.server,
                                                     sessionID: chat.sessionId, callID: "text-composer"), context: context)
            return shortened ? "\(name) is very long: only its beginning fits (200 MB)." : nil
        } catch {
            return "Could not prepare \(name)."
        }
    }

    private func stagePhoto(_ data: Data, name: String, context: HubChatAttachmentContext) async -> String? {
        do {
            await keep(try await context.store.stage(data: data, name: name, server: context.server,
                                                     sessionID: chat.sessionId, callID: "text-composer"), context: context)
            return nil
        } catch {
            return "Could not add \(name)."
        }
    }

    func prepareFiles(_ files: [HubAttachmentDraft], context: HubChatAttachmentContext) async throws -> ([String], [HubChatPhoto]) {
        var references: [String] = []
        var photos: [HubChatPhoto] = []
        // Files are usually on HUB by now; Send waits only for the rest. A
        // command takes its pictures along itself.
        var remaining = files
        if HubChatCommand.leadingName(in: draft) == nil {
            remaining = []
            for file in files {
                switch await HubUploadQueue.shared.finish(file, context: context) {
                case .stored: references.append(HubSentFiles.marker(file.id))
                case .failed(let reason): throw HubSendFailure(reason: "\(file.name): \(reason). Your message is still here.")
                default: remaining.append(file)
                }
            }
        }
        for file in remaining {
            let data = try await context.store.bytes(file, server: context.server, sessionID: chat.sessionId, callID: "text-composer")
            let fileType = UTType(filenameExtension: (file.name as NSString).pathExtension)
            let type = fileType?.preferredMIMEType
            if let type, ["image/png", "image/jpeg", "image/webp", "image/gif"].contains(type) {
                photos.append(HubChatPhoto(name: file.name, mediaType: type, data: data))
            } else if fileType?.conforms(to: .image) == true {
                throw HubAttachmentError.invalidFile
            } else {
                references.append(try await context.upload.prepareChatFile(file, bytes: data))
            }
        }
        return (references, photos)
    }
}
