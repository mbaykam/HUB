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
        case .commands: commandsOpen = true
        case .files: filePickerOpen = true
        case .photos: photoPickerOpen = true
        case .characters: characterPickerOpen = true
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
                    // Main's round Home button: Home opens up again below the thread.
                    Image(systemName: thread?.isMain == true ? "house" : "chevron.left").font(.body.weight(.semibold))
                        .frame(width: 40, height: 40)
                        .hubGlassCircle()
                }
                .accessibilityLabel("Home")
                .accessibilityIdentifier("hub.chat.home")
                if let strip = thread?.strip, let home = thread?.home {
                    // Home, folded into one line above Main's conversation.
                    Button(action: home) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Main").font(.subheadline.weight(.semibold))
                            Text(strip).font(.caption).foregroundStyle(.secondary)
                        }
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Shows Home")
                    .accessibilityIdentifier("hub.chat.homeStrip")
                } else {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(thread.map { $0.readOnly ? renamedTitle ?? snapshot?.title ?? chat.title : $0.name }
                             ?? renamedTitle ?? snapshot?.title ?? chat.title)
                            .font(.subheadline.weight(.semibold)).lineLimit(1)
                        let subtitle = [thread?.readOnly == true ? thread?.name : nil, character, (selectedModel ?? snapshot?.model)?.model]
                            .compactMap { $0 }.joined(separator: " · ")
                        if !subtitle.isEmpty {
                            Text(subtitle).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    if let info = thread?.info {
                        Button(action: info) {
                            Image(systemName: "info.circle").font(.body).frame(width: 36, height: 44)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Channel info")
                        .accessibilityIdentifier("hub.chat.channelInfo")
                    }
                }
                Spacer(minLength: 4)
                HubUsageGauge(api: api, provider: usageRoute.provider, model: usageRoute.model)
                // Unlock: the whole chat answers with the unrestricted model
                // until it is locked again.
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
                            .foregroundColor(current == .unrestricted ? .orange : nil)
                            .frame(width: 40, height: 40)
                            .hubGlass(Circle(), interactive: true, tint: current == .unrestricted ? Color.orange.opacity(0.35) : nil)
                    }
                    .disabled(slotBusy || !modelSlots.canSelect || snapshot?.running == true)
                    .accessibilityLabel("Model: \(Self.modeTitle(current))")
                    .accessibilityHint("Choose Smart, Fast or Unrestricted for this chat.")
                    .accessibilityIdentifier("hub.chat.mode")
                }
                // The step-by-step view of the turn, one tap away instead of a
                // second screen with its own tab bar.
                Button {
                    composerFocused = false
                    withAnimation(.easeInOut(duration: 0.2)) { tab = tab == .chat ? .trajectory : .chat }
                } label: {
                    Image(systemName: tab == .trajectory ? "text.bubble.fill" : "point.3.connected.trianglepath.dotted")
                        .font(.body.weight(.semibold))
                        .frame(width: 40, height: 40)
                        .hubGlass(Circle(), interactive: true, tint: tab == .trajectory ? HubWorkspacePalette.accent.opacity(0.5) : nil)
                }
                .accessibilityLabel(tab == .trajectory ? "Back to chat" : "Trajectory")
                .accessibilityHint(tab == .trajectory ? "Shows the conversation." : "Shows each step HUB took, with tools and timings.")
                .accessibilityIdentifier("hub.chat.trajectory")
                if tab == .chat, requestedVisual == nil, let latestVisual {
                    Button { composerFocused = false; showVisual(latestVisual) } label: {
                        Image(systemName: "rectangle.on.rectangle").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Open canvas")
                }
                if composerFocused {
                    Button { composerFocused = false } label: {
                        Image(systemName: "keyboard.chevron.compact.down").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Hide keyboard")
                }
                Menu {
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
            .buttonStyle(.plain)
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
                Text(quotaResumeError).font(.caption).foregroundStyle(.orange).padding(.horizontal, 12)
            }
            if !helpers.isEmpty {
                let running = helpers.filter { $0.state == .running }.count
                Button { composerFocused = false; openHelper = nil; helpersOpen = true } label: {
                    HStack(spacing: 6) {
                        if running > 0 { ProgressView().controlSize(.mini) } else { Image(systemName: "person.2") }
                        Text(running > 0 ? "Helpers · \(running) running" : "Helpers · \(helpers.count)")
                    }
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 12)
                    .frame(minHeight: 30)
                    .background(HubWorkspacePalette.border.opacity(0.09), in: Capsule())
                }
                .buttonStyle(.plain)
                .padding(.bottom, 6)
                .accessibilityIdentifier("hub.chat.helpers")
            }
            if tab == .trajectory {
                Text("Trajectory · each step of this chat")
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.bottom, 4)
            }
            Divider()
            if connectionLost && !(reconnecting && quietCheck) {
                HStack {
                    Text(reconnecting ? "Checking conversation connection…" : "Connection interrupted").font(.footnote)
                    Spacer()
                    Button("Retry", action: reconnect).disabled(reconnecting)
                }
                .padding(12)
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
                ProgressView("Opening visual…").padding(16)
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
        .buttonStyle(.plain)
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
                    HubTrajectoryTurnCard(turn: turn, running: snapshot?.running == true && turn.id == turns.last?.id)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
    }

    func activityRow(_ item: HubChatActivity) -> some View {
        let title = Text(item.title).foregroundStyle(item.failed ? Color.red : Color.primary)
        return Group {
            if let detail = item.detail, !detail.isEmpty {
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
        if preferences.transcript == .compact {
            DisclosureGroup("Activity · \(entries.count)") {
                ForEach(entries) { activityRow($0) }
            }
            .font(.footnote)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(entries) { activityRow($0) }
            }
            .font(.footnote)
        }
    }
}
