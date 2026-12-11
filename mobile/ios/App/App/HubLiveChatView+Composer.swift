import SwiftUI
import UIKit
import HubNative
import UniformTypeIdentifiers
import PhotosUI
import AVFoundation
import ImageIO

// The message box, choices, queue and attachments.
extension HubLiveChatView {
    /// An old chat can be read, not answered: new messages go in its channel's thread.
    @ViewBuilder var composer: some View {
        if let thread, thread.readOnly {
            HStack(spacing: 12) {
                Text("This chat is from before threads.").font(.subheadline).foregroundStyle(.secondary)
                Spacer(minLength: 8)
                if let open = thread.openThread {
                    Button("Continue in \(thread.name)", action: open)
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .accessibilityIdentifier("hub.chat.readOnly")
        } else {
            composerBar
        }
    }

    var composerBar: some View {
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
                // so it can be brought back while Vera keeps working.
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
                Label("Turn stopped", systemImage: "stop.circle").font(.footnote).foregroundStyle(.secondary)
            }
            if !queueAvailable && !connectionLost {
                Button("Refresh message queue") { attempt += 1 }.font(.footnote)
            }
            if !fileDrafts.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(fileDrafts, id: \.id) { file in
                            HStack(spacing: 4) {
                                Label(file.name, systemImage: "paperclip").lineLimit(1)
                                Button {
                                    Task { await removeFile(file) }
                                } label: {
                                    Image(systemName: "xmark").frame(width: 34, height: 44)
                                }
                                .accessibilityLabel("Remove \(file.name)")
                                .disabled(sending || attachmentBusy || deliveryUncertain)
                            }
                            .font(.caption)
                            .padding(.leading, 8)
                            .background(panel, in: Capsule())
                        }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                HubComposerField(text: $draft, focus: $composerFocused, identifier: "hub.chat.draft", live: dictation.isActive) {
                    send(fromKeyboard: true)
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
                            .disabled(sending || connectionLost || attachmentBusy || deliveryUncertain)
                            Button {
                                composerFocused = false
                                photoPickerOpen = true
                            } label: { Label("Photos", systemImage: "photo") }
                            .disabled(sending || connectionLost || attachmentBusy || deliveryUncertain)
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
                        .accessibilityLabel("Voice")
                        .accessibilityIdentifier("hub.chat.voice")
                    }
                    if snapshot?.running == true || awaitingAfter != nil {
                        Button(action: stop) {
                            Image(systemName: "stop.fill")
                                .foregroundColor(HubWorkspacePalette.onAccent)
                                .frame(width: 40, height: 40)
                                .background(Circle().fill(accent))
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                                .accessibilityElement(children: .ignore)
                        }
                        .accessibilityLabel("Stop")
                        .accessibilityIdentifier("hub.chat.stop")
                        .disabled(stopRequest != nil)
                    } else {
                        Button { send() } label: {
                            Image(systemName: "arrow.up")
                                .font(.body.weight(.bold))
                                .foregroundColor(canSend ? HubWorkspacePalette.onAccent : HubWorkspacePalette.muted)
                                .frame(width: 40, height: 40)
                                .background(Circle().fill(canSend ? accent : accent.opacity(0.10)))
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                                .accessibilityElement(children: .ignore)
                                .animation(.easeOut(duration: 0.15), value: canSend)
                        }
                        .accessibilityLabel("Send")
                        .accessibilityIdentifier("hub.chat.send")
                        .disabled(!canSend)
                    }
                }
            }
            .buttonStyle(.plain)
            .padding(5)
            .hubGlass(RoundedRectangle(cornerRadius: 26, style: .continuous))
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
                                Button("Send to current turn") { changeQueue(item, action: .steer) }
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

    var canSend: Bool {
        canSubmit && snapshot?.running == false
    }

    var canSubmit: Bool {
        snapshot != nil && !sending && !attachmentBusy && awaitingAfter == nil && stopRequest == nil && !deliveryUncertain && !connectionLost &&
            (!draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !fileDrafts.isEmpty)
    }

    func loadFileDrafts() async {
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
        guard !attachmentBusy, !sending, let context = attachments() else { return }
        attachmentBusy = true
        error = nil
        defer { attachmentBusy = false }
        for url in urls.prefix(max(0, 8 - fileDrafts.count)) {
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            do {
                let file = try await context.store.stage(source: url, server: context.server,
                                                         sessionID: chat.sessionId, callID: "text-composer")
                fileDrafts.append(file)
            } catch {
                self.error = "Could not add \(url.lastPathComponent). Choose a nonempty file up to 25 MB."
            }
        }
    }

    func removeFile(_ file: HubAttachmentDraft) async {
        guard !sending, !attachmentBusy, let context = attachments() else { return }
        attachmentBusy = true
        defer { attachmentBusy = false }
        do {
            try await context.store.discard(file)
            fileDrafts.removeAll { $0.id == file.id }
        } catch {
            self.error = "Could not remove the local copy."
        }
    }

    /// A video from Photos, made small enough to send (the assistant watches it on the PC).
    /// Adds everything picked at once, in order, up to the 8-file draft limit.
    func stagePicked(_ items: [HubChatPhotoPicker.Picked]) async {
        let room = max(0, 8 - fileDrafts.count)
        for item in items.dropFirst(room) { if case .video(let url) = item { try? FileManager.default.removeItem(at: url) } }
        guard !attachmentBusy, !sending, let context = attachments() else {
            for item in items { if case .video(let url) = item { try? FileManager.default.removeItem(at: url) } }
            return
        }
        attachmentBusy = true
        defer { attachmentBusy = false }
        error = nil
        var failed = 0
        for item in items.prefix(room) {
            switch item {
            case .photo(let data): if !(await stagePhoto(data, context: context)) { failed += 1 }
            case .video(let url): await stageVideo(url, context: context)
            }
        }
        if items.count > room { error = "A message holds up to 8 files; the first \(room) were added." }
        else if failed > 0 { error = failed == 1 ? "One photo could not be added." : "\(failed) photos could not be added." }
    }

    func stageVideo(_ source: URL, context: HubChatAttachmentContext) async {
        defer { try? FileManager.default.removeItem(at: source) }
        do {
            let (video, shortened) = try await HubChatPhotoPicker.compressVideo(source)
            defer { try? FileManager.default.removeItem(at: video) }
            let file = try await context.store.stage(source: video, server: context.server,
                                                     sessionID: chat.sessionId, callID: "text-composer")
            fileDrafts.append(file)
            error = shortened ? "This video is long, so only its beginning fits (25 MB). Send a shorter clip for the rest." : nil
        } catch {
            self.error = "Could not prepare this video. Try a shorter clip."
        }
    }

    func stagePhoto(_ data: Data, context: HubChatAttachmentContext) async -> Bool {
        do {
            let file = try await context.store.stage(data: data, name: "Photo.jpg", server: context.server,
                                                     sessionID: chat.sessionId, callID: "text-composer")
            fileDrafts.append(file)
            return true
        } catch {
            return false
        }
    }

    func prepareFiles(_ files: [HubAttachmentDraft], context: HubChatAttachmentContext) async throws -> ([String], [HubChatPhoto]) {
        var references: [String] = []
        var photos: [HubChatPhoto] = []
        for file in files {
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
