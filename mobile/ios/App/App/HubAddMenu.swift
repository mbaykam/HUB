import SwiftUI
import HubNative

/// What the plus in the message box offers.
enum HubAddChoice: String {
    case camera, photos, files, paste, commands, research, researchTasks, instructions, outputs
}

/// The plus menu: what goes into the message on top, everything else below.
struct HubAddMenu: View {
    let canAttach: Bool
    let connected: Bool
    /// Research starts from words only.
    let canResearch: Bool
    let choose: (HubAddChoice) -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                HStack(spacing: 10) {
                    if HubCameraPicker.available { big(.camera, "Camera", "camera.fill", HubTint.warm, id: "hub.chat.camera") }
                    big(.photos, "Photos", "photo.fill.on.rectangle.fill", HubTint.lilac, id: "hub.chat.photos")
                    big(.files, "Files", "folder.fill", HubTint.blue, id: "hub.chat.files")
                }
                VStack(spacing: 0) {
                    row(.paste, "Paste", "doc.on.clipboard", id: "hub.chat.paste").disabled(!canAttach)
                    row(.commands, "Commands & skills", "terminal").disabled(!connected)
                    row(.research, "Research…", "magnifyingglass").disabled(!canResearch)
                    row(.researchTasks, "Research tasks", "list.bullet.rectangle")
                    row(.instructions, "Instructions", "text.alignleft")
                    row(.outputs, "Conversation outputs", "tray.full")
                }
                .background(HubWorkspacePalette.border.opacity(0.06), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
            .padding(.horizontal, 16)
            .padding(.top, 28)
            .padding(.bottom, 16)
        }
        .background(Color(uiColor: HubWorkspacePalette.background).ignoresSafeArea())
        .foregroundStyle(.primary)
        .preferredColorScheme(.dark)
        .hubPanelSize()
    }

    private func big(_ choice: HubAddChoice, _ title: LocalizedStringKey, _ symbol: String, _ tint: Color, id: String) -> some View {
        Button { choose(choice) } label: {
            VStack(spacing: 10) {
                Image(systemName: symbol).font(.title2).foregroundStyle(tint).frame(height: 28)
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 92)
            .background(tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.hub)
        .disabled(!canAttach)
        .accessibilityIdentifier(id)
    }

    private func row(_ choice: HubAddChoice, _ title: LocalizedStringKey, _ symbol: String, id: String? = nil) -> some View {
        Button { choose(choice) } label: {
            HStack(spacing: 14) {
                Image(systemName: symbol).foregroundStyle(HubWorkspacePalette.accent).frame(width: 26).accessibilityHidden(true)
                Text(title)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 50)
        }
        .buttonStyle(.hub)
        .accessibilityIdentifier(id ?? "hub.chat.add.\(choice.rawValue)")
    }
}

extension HubLiveChatView {
    var addButton: some View {
        Button {
            composerFocused = false
            addMenuOpen = true
        } label: {
            Image(systemName: "plus")
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                .accessibilityElement(children: .ignore)
        }
        .accessibilityLabel("More actions")
        .accessibilityIdentifier("hub.chat.more")
        .sheet(isPresented: $addMenuOpen, onDismiss: {
            // The next page can only come up once this one is gone.
            guard let choice = addChoice else { return }
            addChoice = nil
            run(choice)
        }) {
            HubAddMenu(canAttach: !sending && !attachmentBusy && !deliveryUncertain, connected: !connectionLost, canResearch: fileDrafts.isEmpty) { choice in
                addChoice = choice
                addMenuOpen = false
            }
        }
    }

    private func run(_ choice: HubAddChoice) {
        switch choice {
        case .camera: HubAttachmentTools.shared.cameraOpen = true
        case .photos: photoPickerOpen = true
        case .files: filePickerOpen = true
        case .paste: HubAttachmentTools.shared.paste()
        case .commands: commandsOpen = true
        case .research: researchMode = .new
        case .researchTasks: researchMode = .jobs
        case .instructions: instructionsOpen = true
        case .outputs: appsOpen = true
        }
    }
}
