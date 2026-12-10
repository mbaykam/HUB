import SwiftUI
import UIKit
import HubNative
import UniformTypeIdentifiers

// Home's message box.
extension HubHomeView {
    var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let error = model.sendError {
                Text(error).font(.footnote).foregroundStyle(.secondary)
            }
            if let notice = dictation.notice {
                Text(notice).font(.footnote).foregroundStyle(.secondary)
                    .accessibilityIdentifier("hub.home.dictation.notice")
            }
            if let id = model.uncertainChat {
                Button("Open conversation to check") { dismissKeyboard { openChat(id) } }
                    .font(.footnote)
                    .disabled(model.connection != .connected)
            }
            HStack(alignment: .bottom, spacing: 3) {
                HubComposerField(text: $model.draft, focus: $composerFocused, identifier: "hub.home.draft", live: dictation.isActive) {
                    if canSend {
                        dictation.cancel()
                        dismissKeyboard(then: send)
                    }
                }
                .submitLabel(.send)
                .disabled(model.sending || creatingChat)
                .padding(.leading, 12)
                // While voice typing only the microphone (to stop) and Send stay.
                if !dictation.isActive {
                Menu {
                    startChatAction("Commands & skills", icon: "terminal", action: .commands)
                    startChatAction("Files", icon: "paperclip", action: .files)
                    startChatAction("Photos", icon: "photo", action: .photos)
                    startChatAction("Research…", icon: "magnifyingglass", action: .research)
                    startChatAction("Research tasks", icon: "list.bullet.rectangle", action: .researchTasks)
                    startChatAction("Instructions", icon: "doc.text", action: .instructions)
                } label: {
                    Image(systemName: "plus").frame(width: 44, height: 44)
                }
                .accessibilityLabel("More actions")
                .disabled(model.connection != .connected || model.sending || creatingChat || model.uncertainChat != nil)
                }
                HubDictationButton(dictation: dictation, identifier: "hub.home.dictate") {
                    if !dictation.isActive { dictationBase = model.draft }
                    dictation.toggle(api: chatAPI())
                }
                .disabled(!dictation.isActive && (model.sending || creatingChat || model.hasActiveVoice))
                if !dictation.isActive {
                    Button {
                        dictation.cancel()
                        dismissKeyboard(then: voice)
                    } label: {
                        Image(systemName: "waveform").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(model.hasActiveVoice ? "Open voice controls" : "Speak")
                }
                Button {
                    dictation.cancel()
                    dismissKeyboard(then: send)
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.body.weight(.bold))
                        .foregroundColor(canSend ? HubWorkspacePalette.onAccent : HubWorkspacePalette.muted)
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(canSend ? accent : accent.opacity(0.10)))
                        .frame(width: 44, height: 44)
                        .animation(.easeOut(duration: 0.15), value: canSend)
                }
                .accessibilityLabel("Send")
                .accessibilityIdentifier("hub.home.send")
                .disabled(!canSend)
            }
            .buttonStyle(.plain)
            .padding(5)
            .hubGlass(RoundedRectangle(cornerRadius: 26, style: .continuous))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .onReceive(dictation.$text) { spoken in
            if dictation.isActive { model.draft = HubDictationTranscript.join(dictationBase, spoken) }
        }
        .onDisappear { dictation.cancel() }
    }

    func startChatAction(_ title: LocalizedStringKey, icon: String, action: HubNativeChatRequest.ComposerAction) -> some View {
        Button {
            hideKeyboard()
            Task { await newChat(action: action) }
        } label: { Label(title, systemImage: icon) }
    }

    var canSend: Bool {
        model.connection == .connected && !model.sending && !creatingChat && model.uncertainChat == nil
            && !model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var canEditPlanner: Bool {
        model.connection == .connected && !model.plannerSaving
    }
}
