import SwiftUI
import UIKit
import HubNative
import UniformTypeIdentifiers
import PhotosUI
import AVFoundation
import ImageIO

// The chat header, model visuals and the trajectory view.
extension HubLiveChatView {
    func openComposerAction(_ action: HubNativeChatRequest.ComposerAction?) {
        switch action {
        case .type:
            // Asked for too early, while the page is still coming in, focus is dropped.
            Task {
                for _ in 0..<8 where !composerFocused {
                    composerFocused = true
                    try? await Task.sleep(nanoseconds: 120_000_000)
                }
            }
        case .commands: commandsOpen = true
        case .files: filePickerOpen = true
        case .photos: photoPickerOpen = true
        case .research: researchMode = .new
        case .researchTasks: researchMode = .jobs
        case .instructions: instructionsOpen = true
        case nil: break
        }
    }

    /// The answering model for the usage ring: the chat's own selection, or
    /// else the route of the character answering it ("provider / model").
    var usageRoute: (provider: String?, model: String?) {
        if let selection = selectedModel ?? snapshot?.model { return (selection.provider, selection.model) }
        guard let slots = modelSlots,
              let route = slots.characters.first(where: { $0.id == (slots.currentId ?? slots.selectedId) })?.model else { return (nil, nil) }
        let parts = route.components(separatedBy: " / ")
        return (parts.first, parts.count > 1 ? parts[1] : nil)
    }
    var chatHeader: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button { composerFocused = false; back(deliveryUncertain || sending ? "" : draft) } label: {
                    Image(systemName: "chevron.left").font(.body.weight(.semibold))
                        .frame(width: 40, height: 40)
                        .hubGlassCircle()
                }
                .accessibilityLabel("Back")
                .accessibilityIdentifier("hub.chat.home")
                // The name opens the project's page, or the files of the ongoing conversation.
                Button { composerFocused = false; thread?.info?() } label: {
                if let thread, thread.isLead, tab == .chat {
                    HubLeadTitle(api: api, projectID: thread.channelID, sessionID: chat.sessionId, name: thread.name, answering: snapshot?.running == true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                VStack(alignment: .leading, spacing: 1) {
                    Text(thread?.isMain == true ? HubAssistantName.current : renamedTitle ?? snapshot?.title ?? chat.title)
                        .font(.subheadline.weight(.semibold)).lineLimit(1)
                    if tab == .trajectory {
                        Text("Every step").font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                    } else if let thread, !thread.isMain {
                        let name = thread.name
                        Text(name).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
                }
                }
                .disabled(thread?.info == nil)
                .accessibilityHint(thread?.info == nil ? "" : thread?.isMain == true ? "Shows its files." : "Opens the project.")
                .accessibilityIdentifier("hub.chat.channelInfo")
                // While you type, the limit steps aside for the keyboard button.
                if !composerFocused { HubUsageGauge(api: api, provider: usageRoute.provider, model: usageRoute.model) }
                // One tap: Smart, Fast or Unrestricted for this chat.
                if let modelSlots, modelSlots.mainId != nil {
                    let current = modelSlots.mode
                    Menu {
                        ForEach(HubChatCharacterPicker.Mode.allCases) { mode in
                            if modelSlots.characterID(for: mode) != nil {
                                Button {
                                    composerFocused = false
                                    Task { await setMode(mode) }
                                } label: {
                                    Label(Self.modeTitle(mode), systemImage: mode == current ? "checkmark" : Self.modeIcon(mode))
                                }
                            }
                        }
                    } label: {
                        Image(systemName: Self.modeIcon(current))
                            .font(.body.weight(.semibold))
                            .foregroundColor(current == .unrestricted ? HubTint.warm : nil)
                            .frame(width: 40, height: 40)
                            .hubGlass(Circle(), interactive: true, tint: current == .unrestricted ? HubTint.warm.opacity(0.2) : nil)
                            .contentShape(HubTouchArea())
                    }
                    .disabled(slotBusy || !modelSlots.canSelect || snapshot?.running == true)
                    .accessibilityLabel("Model: \(Self.modeTitle(current))")
                    .accessibilityHint("Choose Smart, Fast or Unrestricted for this chat.")
                    .accessibilityIdentifier("hub.chat.mode")
                }
                // Steps opens from the menu; this leads back.
                if tab == .trajectory {
                    Button { withAnimation(.easeInOut(duration: 0.2)) { tab = .chat } } label: {
                        Image(systemName: "text.bubble").font(.body.weight(.semibold))
                            .frame(width: 40, height: 40)
                            .hubGlassCircle()
                    }
                    .accessibilityLabel("Back to chat")
                }
                if composerFocused {
                    Button { composerFocused = false } label: {
                        Image(systemName: "keyboard.chevron.compact.down").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Hide keyboard")
                }
                Menu {
                    if tab == .chat {
                        Button {
                            composerFocused = false
                            withAnimation(.easeInOut(duration: 0.2)) { tab = .trajectory }
                        } label: { Label("Steps", systemImage: "list.bullet.indent") }
                        .accessibilityIdentifier("hub.chat.trajectory")
                    }
                    if tab == .chat, requestedVisual == nil, let latestVisual {
                        Button { composerFocused = false; showVisual(latestVisual) } label: {
                            Label("Open canvas", systemImage: "rectangle.on.rectangle")
                        }
                    }
                    Button {
                        composerFocused = false
                        withAnimation(.easeOut(duration: 0.2)) { screenOpen.toggle() }
                    } label: { Label(screenOpen ? "Hide PC screen" : "Watch PC screen", systemImage: "display") }
                    .disabled(connectionLost)
                    Button {
                        composerFocused = false
                        speedOpen = true
                    } label: { Label("Model speed", systemImage: "speedometer") }
                    Button {
                        composerFocused = false
                        openHelper = nil
                        helpersOpen = true
                    } label: { Label("Helpers", systemImage: "person.2") }
                    // One entry: the page holds the switch and the status.
                    Button {
                        composerFocused = false
                        quotaResumeOpen = true
                    } label: {
                        Label(quotaResumeUnavailable ? "Continue after limit · unavailable"
                              : "Continue after limit · \(quotaResume?.enabled == true ? "On" : "Off")",
                              systemImage: "clock.arrow.circlepath")
                    }
                    .accessibilityIdentifier("hub.chat.quotaResume")
                    Button {
                        composerFocused = false
                        renameDraft = renamedTitle ?? snapshot?.title ?? chat.title
                        renameOpen = true
                    } label: { Label("Rename chat", systemImage: "pencil") }
                    .disabled(connectionLost || renaming)
                } label: {
                    Image(systemName: "ellipsis").font(.body.weight(.semibold))
                        .frame(width: 40, height: 40)
                        .hubGlassCircle()
                }
                .accessibilityLabel("Chat options")
            }
            .buttonStyle(.hub)
            .padding(.horizontal, 12)
            .padding(.bottom, 6)
            if let quotaResume, [.waiting, .waitingUnknown, .dispatching, .needsReview].contains(quotaResume.state) {
                HStack {
                    Button {
                        composerFocused = false
                        quotaResumeOpen = true
                    } label: {
                        Label(quotaResume.state == .needsReview ? "Continuation needs review" : quotaResume.state == .dispatching ? "Subscription continuation · submitting" : "Subscription continuation · waiting", systemImage: "clock")
                            .font(.caption).lineLimit(2)
                    }
                    Spacer()
                    if quotaResume.state == .waiting || quotaResume.state == .waitingUnknown {
                        Button("Cancel continuation") { Task { await cancelQuotaResume() } }
                            .font(.caption).disabled(quotaResumeBusy).frame(minHeight: 44)
                    } else if quotaResume.state == .needsReview {
                        // HUB will not resend on its own; one tap continues as an ordinary message.
                        Button("Continue now") {
                            composerFocused = false
                            draft = "Continue where you stopped."
                            send()
                        }
                        .font(.caption.weight(.semibold)).disabled(sending || connectionLost).frame(minHeight: 44)
                    }
                }.padding(.horizontal, 12)
            }
            if let quotaResumeError {
                Text(quotaResumeError).font(.footnote).foregroundStyle(HubTint.down).padding(.horizontal, 12)
            }
            let running = helpers.filter { $0.state == .running }.count
            // Finished ones stay in the menu.
            if running > 0 {
                Button { composerFocused = false; openHelper = nil; helpersOpen = true } label: {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text(running == 1 ? "1 helper working" : "\(running) helpers working")
                    }
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 12)
                    .frame(minHeight: 32)
                    .background(HubWorkspacePalette.border.opacity(0.09), in: Capsule())
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.hub)
                .padding(.bottom, 6)
                .accessibilityIdentifier("hub.chat.helpers")
            }
            if connectionLost && !(reconnecting && quietCheck) {
                HStack {
                    Text("Not connected. Trying again.").font(.subheadline).foregroundStyle(.secondary)
                    Spacer()
                    Button("Try now", action: reconnect).font(.subheadline.weight(.semibold)).disabled(reconnecting)
                        .frame(minHeight: 44)
                }
                .padding(.horizontal, 16)
            }
        }
    }

    func visualCard(_ requested: HubChatPresentation) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text(loadedVisual?.summary.title ?? requested.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer()
                Menu {
                    Toggle("Live updates", isOn: $followVisuals)
                    if let latestVisual, latestVisual.id != requested.id {
                        Button("Show latest") { showVisual(latestVisual) }
                    }
                    if loadedVisual != nil {
                        Button("Reset visual") { visualReset = UUID() }
                    }
                } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44) }
                .accessibilityLabel("Canvas options")
                Button {
                    composerFocused = false
                    visualExpanded.toggle()
                } label: {
                    Image(systemName: visualExpanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(visualExpanded ? "Back to chat" : "Expand canvas")
                Button {
                    visualExpanded = false
                    requestedVisual = nil
                    loadedVisual = nil
                } label: { Image(systemName: "xmark").frame(width: 44, height: 44) }
                .accessibilityLabel("Hide canvas")
            }
            .padding(.leading, 12)
            if visualLoadFailed {
                Button("Couldn’t open visual. Retry") {
                    visualLoadFailed = false
                    visualRetry += 1
                }
                .font(.footnote)
                .padding(.bottom, 8)
            }
            if let loadedVisual {
                HubContainedDocumentView(document: loadedVisual.document)
                    .id(visualReset)
                    .accessibilityLabel(loadedVisual.summary.title)
                    .frame(height: visualExpanded ? nil : 230)
                    .frame(maxHeight: visualExpanded ? .infinity : nil)
            } else if !visualLoadFailed {
                ProgressView().padding(16)
                    .frame(maxHeight: visualExpanded ? .infinity : nil)
            } else if visualExpanded {
                Spacer()
            }
        }
        .background(panel, in: RoundedRectangle(cornerRadius: 16))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .padding(.horizontal, visualExpanded ? 6 : 16)
        .padding(.vertical, 4)
    }

    /// A closed visual stays one tap away in the conversation.
    func visualReopenCard(_ visual: HubChatPresentation) -> some View {
        Button { composerFocused = false; showVisual(visual) } label: {
            HStack(spacing: 12) {
                Image(systemName: visual.kind == .vega ? "chart.xyaxis.line" : visual.kind == .app ? "square.grid.2x2" : "doc.richtext")
                    .font(.title3)
                    .foregroundStyle(accent)
                    .frame(width: 42, height: 42)
                    .background(accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(visual.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(visual.kind == .app ? "Interactive app · Tap to open" : "Visual · Tap to open")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Image(systemName: "arrow.up.left.and.arrow.down.right").foregroundStyle(.secondary)
            }
            .padding(10)
            .background(panel, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(accent.opacity(0.18)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.hub)
        .accessibilityLabel("Open \(visual.title)")
        .accessibilityIdentifier("hub.chat.visual.reopen")
    }

    func showVisual(_ visual: HubChatPresentation) {
        seenVisualID = visual.id
        visualLoadFailed = false
        requestedVisual = visual
    }

    func loadVisual(_ visual: HubChatPresentation) async {
        do {
            let document = try await api.chatPresentationDocument(sessionID: chat.sessionId, id: visual.id)
            guard !Task.isCancelled, requestedVisual?.id == visual.id else { return }
            loadedVisual = LoadedVisual(summary: visual, document: document)
            visualReset = UUID()
        } catch {
            if !Task.isCancelled && requestedVisual?.id == visual.id { visualLoadFailed = true }
        }
    }

    func followPresentations() async {
        var delay: UInt64 = 2_000_000_000
        while !Task.isCancelled {
            do {
                let value = try await api.chatPresentation(sessionID: chat.sessionId)
                guard !Task.isCancelled else { return }
                latestVisual = value
                if let value {
                    if let requestedVisual {
                        if followVisuals && value.id != requestedVisual.id { showVisual(value) }
                    } else if value.id != seenVisualID && !composerFocused {
                        showVisual(value)
                    }
                }
                delay = snapshot?.running == true ? 2_000_000_000 : 5_000_000_000
            } catch {
                delay = 10_000_000_000
            }
            do { try await Task.sleep(nanoseconds: delay) }
            catch { return }
        }
    }

    var trajectory: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                if history.hasMore {
                    Button(historyError ? "Retry loading earlier activity" : "Load earlier activity") {
                        historyRequest += 1
                    }
                    .disabled(historyLoading || connectionLost)
                }
                let entries = olderActivity + (snapshot?.activity ?? [])
                let turns = HubTrajectory.turns(messages: olderMessages + (snapshot?.messages ?? []), activity: entries,
                                                usage: olderUsage.merging(snapshot?.usageByTurn ?? [:]) { $0.combining($1) })
                if entries.isEmpty && turns.isEmpty { Text("No recorded activity").foregroundStyle(.secondary) }
                if !turns.isEmpty { HubTrajectorySummary(turns: turns, model: (selectedModel ?? snapshot?.model)?.model) }
                ForEach(turns) { turn in
                    HubTrajectoryTurnCard(turn: turn, running: snapshot?.running == true && turn.id == turns.last?.id,
                                          picture: { photo in try await api.chatPhoto(sessionID: chat.sessionId, photo: photo) })
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
    }

    func activityRow(_ item: HubTrajectory.Step) -> some View {
        let title = Text(item.title).foregroundStyle(item.failed ? HubTint.down : Color.primary)
        // Why it failed first, else what it worked on.
        let detail = (item.failed ? item.result : nil) ?? item.detail ?? item.result
        return Group {
            if let detail, !detail.isEmpty, detail != "Done" {
                DisclosureGroup {
                    Text(detail).font(.footnote.monospaced()).textSelection(.enabled)
                } label: { title }
            } else {
                title
            }
        }
    }

    @ViewBuilder
    func transcriptActivity(_ entries: [HubChatActivity]) -> some View {
        let steps = HubTrajectory.steps(entries)
        if steps.isEmpty {
            EmptyView()
        } else if preferences.transcript == .compact {
            DisclosureGroup("Steps · \(steps.count)") {
                ForEach(steps) { activityRow($0) }
            }
            .font(.footnote)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(steps) { activityRow($0) }
            }
            .font(.footnote)
        }
    }
}
