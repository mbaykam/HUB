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
    /// Main only: Home folded into one line (next event and to-dos).
    var strip: String?
    /// Main only: back to Home (the strip, the Home button, pulling past the end).
    var home: (() -> Void)?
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
    /// How far past Home's top a pull must go to show Main's conversation.
    static let pullToThread: CGFloat = 86

    @Published var snapshot: HubProjectsSnapshot?
    @Published var listOpen = false
    @Published var toolsOpen = false
    @Published var info: HubChannelRef?
    /// Info opened from the channel list sits on top of the list.
    @Published var listInfo: HubChannelRef?
    @Published var opening: String?
    @Published var error: String?
    /// Main came down from the top (a pull on Home), so it goes back up.
    @Published var mainFromTop = false
    /// Old chats opened from a channel's info page: read-only.
    var oldChats: Set<String> = []
    /// Main's thread as the last send from Home reported it.
    var mainThreadID: String?
    var lastTouch = Date()
    var backgroundedAt: Date?
    /// Screen areas that swipe sideways on their own, where Home's swipe to
    /// the channels does not start. Not published: Home reads it on a touch.
    var noSwipeAreas: [String: CGRect] = [:]
    /// Set while Home's swipe to the channels is under way.
    var swipingSince: Date?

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

/// The channel list: Main on top, then each channel with its sub-channels
/// under it. Opens from Home with a swipe to the left.
struct HubChannelsView<Info: View>: View {
    @ObservedObject var channels: HubChannelsModel
    var pushed: Bool
    let open: (HubChannelRef) -> Void
    let reload: () async -> Void
    let create: (String, HubChannelRef?) async -> Bool
    let remove: (HubProject) async -> Void
    @ViewBuilder let info: (HubChannelRef) -> Info
    @State private var naming: HubChannelNaming?
    @State private var removing: HubProject?

    var body: some View {
        HubNavigation(pushed: pushed) {
            HubList {
                Section {
                    row(.main, depth: 0, detail: "Everything outside a channel")
                }
                Section {
                    if let snapshot = channels.snapshot {
                        ForEach(snapshot.channelTree) { item in
                            row(HubChannelRef(item.channel), depth: item.depth, project: item.channel)
                        }
                        if snapshot.projects.isEmpty {
                            Text("Make a channel for each part of your life or work. Each one keeps its own thread, files and notes.")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    } else if let error = channels.error {
                        Button("Retry loading channels") { Task { await reload() } }
                        Text(error).font(.footnote).foregroundStyle(.secondary)
                    } else {
                        ProgressView().frame(maxWidth: .infinity).accessibilityLabel("Loading channels")
                    }
                } header: { Text("Channels") }
            }
            .refreshable { await reload() }
            .navigationTitle("Channels")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { naming = HubChannelNaming(parent: nil) } label: { Image(systemName: "plus") }
                    .accessibilityLabel("New channel")
                }
                if !pushed {
                    ToolbarItem(placement: .cancellationAction) { Button("Done") { channels.listOpen = false } }
                }
            }
        }
        .task { await reload() }
        .hubPage(item: $channels.listInfo) { channel, _ in info(channel) }
        .hubChannelNaming($naming, create: create)
        .alert("Remove channel?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
               presenting: removing) { project in
            Button("Remove", role: .destructive) { Task { await remove(project) } }
            Button("Cancel", role: .cancel) {}
        } message: { project in
            Text("\(project.name) leaves the list. Its sub-channels move up a level, and its folder, files and note stay on your PC.")
        }
    }

    func row(_ channel: HubChannelRef, depth: Int, project: HubProject? = nil, detail: String? = nil) -> some View {
        HStack(spacing: 4) {
            Button { open(channel) } label: {
                HStack(spacing: 12) {
                    Image(systemName: channel.isMain ? "house" : depth > 0 ? "arrow.turn.down.right" : "number")
                        .font(.body.weight(.medium))
                        .foregroundStyle(channel.isMain ? HubWorkspacePalette.accent : .secondary)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(channel.name).font(.body.weight(channel.isMain ? .semibold : .regular)).lineLimit(1)
                        if let detail { Text(detail).font(.footnote).foregroundStyle(.secondary).lineLimit(1) }
                    }
                    Spacer(minLength: 4)
                    if channels.opening == channel.id { ProgressView() }
                }
                .padding(.leading, CGFloat(depth) * 20)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.primary)
            .disabled(channels.opening != nil)
            .accessibilityIdentifier("hub.channel.\(channel.id)")
            .contextMenu {
                if let project {
                    Button { naming = HubChannelNaming(parent: channel) } label: { Label("New sub-channel", systemImage: "plus") }
                    Button { channels.listInfo = channel } label: { Label("Channel info", systemImage: "info.circle") }
                    Button(role: .destructive) { removing = project } label: { Label("Remove channel", systemImage: "trash") }
                }
            }
            // The whole 44-point square answers a tap, not just the glyph.
            Button { channels.listInfo = channel } label: {
                Image(systemName: "info.circle")
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .accessibilityLabel("\(channel.name) info")
            .accessibilityIdentifier("hub.channelInfo.\(channel.id)")
        }
    }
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
        content.alert(naming?.parent == nil ? "New channel" : "New sub-channel",
                      isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
            TextField("Channel name", text: $name)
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
