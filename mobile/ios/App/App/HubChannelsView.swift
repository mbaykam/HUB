import SwiftUI
import UIKit
import HubNative

/// Where the open chat belongs: the ongoing conversation (Main) or a project.
/// Read by the chat's header.
struct HubThreadContext {
    var channelID: String
    var name: String
    var isMain: Bool
    /// The main chat of a project, which hands out its work.
    var isLead = false
    var info: (() -> Void)?
    /// From a finished thread to the tasks of its project.
    var list: (() -> Void)?
}

private struct HubThreadContextKey: EnvironmentKey { static let defaultValue: HubThreadContext? = nil }

extension EnvironmentValues {
    var hubThread: HubThreadContext? {
        get { self[HubThreadContextKey.self] }
        set { self[HubThreadContextKey.self] = newValue }
    }
}

/// The three lists of the panel.
enum HubDrawerPage: String, CaseIterable {
    case projects, chats, archived

    var title: String {
        switch self {
        case .projects: return String(localized: "Projects")
        case .chats: return String(localized: "Chats")
        case .archived: return String(localized: "Archived")
        }
    }
}

/// How the main chat of a project is opened from its page.
enum HubLeadStart { case type, talk }

/// Channels, their threads and the pages that list them. Kept apart from
/// Home's own state so Home does not grow.
@MainActor
final class HubChannelsModel: ObservableObject {
    @Published var snapshot: HubProjectsSnapshot?
    @Published var info: HubChannelRef?
    /// Projects and earlier chats, up over the tabs.
    @Published var drawerOpen = false
    let drawer = HubDrawerMotion()
    @Published var query = ""
    @Published var drawerPage = HubDrawerPage.projects
    @Published var opening: String?
    @Published var error: String?
    /// The page to drag projects into another order.
    @Published var ordering = false
    /// The list of everything that waits for the user.
    @Published var needsOpen = false
    /// Main's thread as the last send from Home reported it.
    var mainThreadID: String?

    /// The main chat to go back to from a thread that was opened from it.
    var behind: HubConversationChoice?

    func leadID(of projectID: String) -> String? { snapshot?.projects.first { $0.id == projectID }?.threadSessionId }

    /// The main chat that `id` was opened from, when it is a thread of the same project.
    func lead(behind id: String, now: String?) -> HubConversationChoice? {
        guard let channel = channel(for: id), !channel.isMain, let lead = leadID(of: channel.id), lead != id,
              now == lead || behind?.sessionId == lead else { return nil }
        return HubConversationChoice(sessionId: lead, title: channel.name, updatedAt: 0)
    }

    var mainID: String? { snapshot?.main?.threadSessionId ?? mainThreadID }

    /// The project a chat belongs to, or Main; nil for a quick chat.
    func channel(for sessionID: String) -> HubChannelRef? {
        if sessionID == mainID { return .main }
        let threads = HubThreadsModel.shared.threads, row = threads?.first { $0.sessionId == sessionID }
        if let row { return snapshot?.projects.first { $0.id == row.projectId }.map(HubChannelRef.init) }
        let waiting = HubNewChats.shared.projectID(of: sessionID)
        return snapshot?.projects.first { $0.id == waiting || $0.threadSessionId == sessionID || $0.sessionIds.contains(sessionID) }.map(HubChannelRef.init)
    }
}

struct HubChannelRef: Identifiable, Hashable {
    let id: String
    let name: String
    static let main = HubChannelRef(id: HubConversationAPI.mainChannelID, name: "Main")
    var isMain: Bool { id == HubConversationAPI.mainChannelID }
    init(id: String, name: String) { self.id = id; self.name = name }
    init(_ project: HubProject) { id = project.id; name = project.name }
}

/// Naming a new channel, or a sub-channel of `parent`.
struct HubChannelNaming: Identifiable {
    let id = UUID()
    let parent: HubChannelRef?
}

private struct HubChannelNamingAlert: ViewModifier {
    @Binding var naming: HubChannelNaming?
    let create: (String, HubChannelRef?) async -> Bool
    @State private var name = ""

    func body(content: Content) -> some View {
        content.alert(naming?.parent == nil ? "New project" : "New project inside",
                      isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
            TextField("Project name", text: $name)
            Button("Create") {
                let value = name, parent = naming?.parent
                name = ""
                Task { _ = await create(value, parent) }
            }
            .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Cancel", role: .cancel) { name = "" }
        } message: {
            Text(naming?.parent.map { "Inside \($0.name). It gets its own threads and folder, and \($0.name) sees its files." }
                 ?? "It gets its own threads, a folder on your PC and a note HUB keeps up to date.")
        }
    }
}

extension View {
    func hubChannelNaming(_ naming: Binding<HubChannelNaming?>, create: @escaping (String, HubChannelRef?) async -> Bool) -> some View {
        modifier(HubChannelNamingAlert(naming: naming, create: create))
    }
}

/// Day dividers for a thread: the messages that start a new day.
enum HubDayDivider {
    static func starts(_ messages: [HubChatMessage]) -> [String: Date] {
        var out: [String: Date] = [:]
        var last: DateComponents?
        let calendar = Calendar.current
        for message in messages {
            guard let date = message.date else { continue }
            let day = calendar.dateComponents([.year, .month, .day], from: date)
            if day != last { out[message.id] = date; last = day }
        }
        return out
    }

    static func title(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return String(localized: "Today") }
        if calendar.isDateInYesterday(date) { return String(localized: "Yesterday") }
        let thisYear = calendar.isDate(date, equalTo: Date(), toGranularity: .year)
        return date.formatted(thisYear ? .dateTime.weekday(.wide).day().month(.wide) : .dateTime.day().month(.wide).year())
    }
}

struct HubDayDividerRow: View {
    let date: Date
    var body: some View {
        Text(HubDayDivider.title(date)).font(.footnote).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .accessibilityAddTraits(.isHeader)
    }
}
