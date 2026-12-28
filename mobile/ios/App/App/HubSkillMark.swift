import SwiftUI
import HubNative

/// Shows above a reply which skills it was made with. A tap opens the skill.
struct HubSkillMarks: View {
    let skills: [HubUsedSkill]
    var running = false
    let open: (HubUsedSkill) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) { ForEach(skills) { mark($0) } }.padding(.horizontal, 1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func mark(_ skill: HubUsedSkill) -> some View {
        Button { open(skill) } label: {
            HStack(spacing: 8) {
                Image(systemName: "wand.and.stars").foregroundStyle(HubWorkspacePalette.accent).accessibilityHidden(true)
                Text(running ? "Using \(skill.title)" : "Used \(skill.title)").lineLimit(1)
                Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(HubWorkspacePalette.muted).accessibilityHidden(true)
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(Color.primary)
            .padding(.horizontal, 12)
            .frame(minHeight: 34)
            .background(HubWorkspacePalette.accent.opacity(0.1), in: Capsule())
            .overlay(Capsule().strokeBorder(HubWorkspacePalette.accent.opacity(0.35)))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.hub)
        .accessibilityHint("Opens this skill")
        .accessibilityIdentifier("hub.chat.skill.\(skill.name)")
    }
}

// The skills of a chat: the marks, the page a mark opens and the page behind the plus.
extension HubLiveChatView {
    /// The marks of one turn; nothing when it used no skill.
    @ViewBuilder func skillMarks(_ entries: [HubChatActivity]?, running: Bool) -> some View {
        let skills = HubUsedSkill.used(in: entries ?? [])
        if !skills.isEmpty {
            HubSkillMarks(skills: skills, running: running) { skill in
                composerFocused = false
                openedSkill = skill
            }
        }
    }

    func skillPage(_ skill: HubUsedSkill, pushed: Bool) -> some View {
        HubSkillFromChat(api: api, skill: skill, pushed: pushed) { words in
            writeFirst(words)
            composerFocused = true
        }
    }

    var skillsSheet: some View {
        HubSkillsView(api: api, chat: HubSkillsChat(sessionID: chat.sessionId, write: { words in
            focusAfterCommandPick = true
            writeFirst(words)
        }, command: { name in
            focusAfterCommandPick = true
            let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
            // Another command takes the place of one that was only picked.
            if text.hasPrefix("/") && !text.contains(where: \.isWhitespace) { draft = "/\(name) " } else { writeFirst("/\(name)") }
        }))
    }

    /// What was typed already stays, after the new words.
    private func writeFirst(_ words: String) {
        draft = words + " " + draft.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
