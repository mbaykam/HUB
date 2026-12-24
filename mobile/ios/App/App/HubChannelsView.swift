import SwiftUI
import UIKit
import HubNative

/// What the open chat is: a channel's thread (Main's included) or an old chat
/// kept in a channel. Read by the chat's header, message box and scrolling.
struct HubThreadContext {
    var channelID: String
    var name: String
    var isMain: Bool
    /// An old chat from before threads: it can be read, not answered.
    var readOnly = false
    var info: (() -> Void)?
    /// An old chat: open its channel's thread to carry on there.
    var openThread: (() -> Void)?
}

private struct HubThreadContextKey: EnvironmentKey { static let defaultValue: HubThreadContext? = nil }

extension EnvironmentValues {
    var hubThread: HubThreadContext? {
        get { self[HubThreadContextKey.self] }
        set { self[HubThreadContextKey.self] = newValue }
    }
}

/// Channels, their threads and the pages that list them. Kept apart from
/// Home's own state so Home does not grow.
@MainActor
final class HubChannelsModel: ObservableObject {
    /// How long Main may sit quiet after a chat before Home opens up again.
    static let quietBeforeHome: TimeInterval = 120

    @Published var snapshot: HubProjectsSnapshot?
    @Published var info: HubChannelRef?
    /// Projects and earlier chats, up over the tabs.
    @Published var drawerOpen = false
    @Published var opening: String?
    @Published var error: String?
    /// Old chats opened from a channel's info page: read-only.
    var oldChats: Set<String> = []
    /// Main's thread as the last send from Home reported it.
    var mainThreadID: String?
    var lastTouch = Date()
    var backgroundedAt: Date?

    var mainID: String? { snapshot?.main?.threadSessionId ?? mainThreadID }

    func channel(forThread sessionID: String) -> HubChannelRef? {
        if sessionID == mainID { return .main }
        return snapshot?.projects.first { $0.threadSessionId == sessionID }.map(HubChannelRef.init)
    }

    /// The channel an old chat is filed in: its project's, else Main.
    func channel(forOldChat sessionID: String) -> HubChannelRef {
        snapshot?.projects.first { $0.sessionIds.contains(sessionID) }.map(HubChannelRef.init) ?? .main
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
            Text(naming?.parent.map { "Inside \($0.name). It gets its own thread and folder, and \($0.name) sees its files." }
                 ?? "It gets its own thread, a folder on your PC and a note HUB keeps up to date.")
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
        HStack(spacing: 10) {
            Rectangle().fill(HubWorkspacePalette.border.opacity(0.18)).frame(height: 1)
            Text(HubDayDivider.title(date)).font(.footnote.weight(.semibold)).foregroundStyle(.secondary).fixedSize()
            Rectangle().fill(HubWorkspacePalette.border.opacity(0.18)).frame(height: 1)
        }
        .padding(.vertical, 4)
        .accessibilityAddTraits(.isHeader)
    }
}
