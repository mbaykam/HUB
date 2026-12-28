import SwiftUI
import HubNative

/// The skills HUB keeps, shared by the list, a skill's page and its editor. A
/// switch moves at once and goes back when HUB could not be reached.
@MainActor
final class HubSkillsModel: ObservableObject {
    typealias Skill = HubKnowledgeSkillCatalog.Skill

    let api: HubConversationAPI
    @Published private(set) var catalog: HubKnowledgeSkillCatalog?
    @Published private(set) var failed = false
    @Published var notice: String?
    @Published private var wanted: [String: Bool] = [:]
    private var changes: Task<Void, Never>?

    init(api: HubConversationAPI) {
        self.api = api
        catalog = api.saved(.skills)
    }

    func skill(_ name: String) -> Skill? { catalog?.skills.first { $0.name == name } }
    func isOn(_ skill: Skill) -> Bool { wanted[skill.name] ?? skill.isOn }

    func load() async {
        do {
            let value = try await api.knowledgeSkills()
            guard !Task.isCancelled else { return }
            catalog = value
            failed = false
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }

    /// One change after the other, so the last tap is the one that counts.
    func set(_ skill: Skill, on: Bool) {
        let name = skill.name, before = changes
        wanted[name] = on
        notice = nil
        changes = Task {
            await before?.value
            guard wanted[name] == on else { return }
            do { catalog = try await api.setKnowledgeSkill(name, on: on) } catch {
                notice = String(localized: "\(skill.shownTitle) was not switched. Check that HUB is online and try again.")
            }
            if wanted[name] == on { wanted[name] = nil }
        }
    }

    /// After the switches that are still on their way.
    func settle() async { await changes?.value }

    func save(_ draft: HubKnowledgeSkillDraft) async throws {
        await settle()
        catalog = try await api.saveKnowledgeSkill(draft)
    }

    func reset(_ name: String) async throws {
        await settle()
        catalog = try await api.resetKnowledgeSkill(name)
    }
}
