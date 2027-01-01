import SwiftUI
import HubNative

/// What the rows of projects and chats can do. Home fills it in once; the
/// panel and a project's page use the same.
@MainActor
struct HubProjectActions {
    var openThread: (HubConversationChoice) -> Void
    var openMain: () -> Void
    /// The main chat of a project.
    var openProject: (HubChannelRef) -> Void
    /// Everything about it: tasks, results, files.
    var showProject: (HubChannelRef) -> Void
    /// Its main chat, ready to type or in a call.
    var ask: (HubChannelRef, HubLeadStart) -> Void
    /// A new thread in a project, or a quick chat (nil).
    var newThread: (String?) -> Void
    var edit: (HubProject) -> Void
    var create: (String, HubChannelRef?) async -> Bool
    var change: (HubProjectChange) async throws -> HubProjectsSnapshot?
    var remove: (HubProject) -> Void

    /// Archives a project with a way back, or pins it.
    func apply(_ change: HubProjectChange, name: String = "") {
        Task {
            do {
                guard try await self.change(change) != nil else { throw URLError(.notConnectedToInternet) }
                if case .archive(let id, true) = change {
                    HubThreadsModel.shared.offerUndo(name) { _ = try? await self.change(.archive(id: id, false)) }
                }
            } catch { HubThreadsModel.shared.notice = String(localized: "That did not work. Check the connection and try again.") }
        }
    }
}

/// A quiet word about what a chat is doing; nothing when it does nothing.
enum HubThreadWords {
    static func state(_ state: HubThread.State) -> (text: LocalizedStringKey, color: Color)? {
        switch state {
        case .idle: return nil
        case .working: return ("Working", .secondary)
        case .waiting: return ("Waiting for you", HubTint.warm)
        case .failed: return ("Did not finish", HubTint.down)
        }
    }

    /// How a piece of work stands, in full words.
    static func standing(_ state: HubThread.State, doing: String?, resolved: Bool) -> String {
        switch state {
        case .working: return doing.map(HubToolWords.doing) ?? String(localized: "Working")
        case .waiting: return String(localized: "Waiting for you")
        case .failed: return String(localized: "Did not finish")
        case .idle: return resolved ? String(localized: "Done") : String(localized: "Finished")
        }
    }

    static func time(_ updatedAt: Double, underItsDay: Bool = false) -> String {
        let date = Date(timeIntervalSince1970: updatedAt / 1_000)
        if Calendar.current.isDateInToday(date) || (underItsDay && Calendar.current.isDateInYesterday(date)) { return date.formatted(date: .omitted, time: .shortened) }
        if Calendar.current.isDateInYesterday(date) { return String(localized: "Yesterday") }
        return date.formatted(.dateTime.day().month(.abbreviated))
    }
}

/// One chat in a list. A tap opens it, a swipe pins or archives it, holding it
/// shows the rest.
@MainActor
struct HubThreadRow: View {
    let thread: HubThread
    let shelf: HubThreadShelf
    /// Names the project under the title, where chats of several are mixed.
    var namesProject = false
    /// Its day is written above it already.
    var underItsDay = false
    /// A task of a project: how it stands is shown in front.
    var status = false
    /// What was searched for: marked in the name and in the words around it.
    var match = ""
    @ObservedObject var model: HubThreadsModel
    let snapshot: HubProjectsSnapshot?
    let open: (HubConversationChoice) -> Void
    @State private var renaming = false
    @State private var name = ""
    @Environment(\.dynamicTypeSize) private var textSize

    private var title: String { thread.title.isEmpty ? String(localized: "New chat") : thread.title }

    var body: some View {
        Button { open(HubConversationChoice(sessionId: thread.sessionId, title: title, updatedAt: thread.updatedAt)) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                if status { HubThreadStateIcon(state: thread.state).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 6 } }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if thread.unread {
                            Circle().fill(HubWorkspacePalette.accent).frame(width: 8, height: 8).accessibilityLabel("Unread")
                        }
                        if thread.pinned {
                            Image(systemName: "pin.fill").font(.caption).foregroundStyle(.secondary).accessibilityLabel("Pinned")
                                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                        }
                        Self.marked(HubSearchMatch.pieces(title, query: match))
                            .font(.body.weight(thread.unread ? .semibold : .regular)).lineLimit(large ? 2 : 1).multilineTextAlignment(.leading)
                    }
                    detail.font(.subheadline).lineLimit(!match.isEmpty && thread.snippet != nil ? 2 : 1).multilineTextAlignment(.leading)
                    if large { time }
                }
                Spacer(minLength: 0)
                if !large { time }
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.hub)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("hub.chat.\(thread.sessionId)")
        .swipeActions(edge: .trailing) { archive.tint(Color(uiColor: .systemGray)) }
        .swipeActions(edge: .leading) { if !thread.archived { pin.tint(HubWorkspacePalette.accent) } }
        .contextMenu { menu }
        .alert("Rename", isPresented: $renaming) {
            TextField("Name", text: $name)
            Button("Save") {
                let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty { change(.rename(thread.sessionId, value)) }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    /// Very large text: the date moves below, so the name keeps the width.
    private var large: Bool { textSize.isAccessibilitySize }

    @ViewBuilder private var time: some View {
        if thread.updatedAt > 0 {
            Text(HubThreadWords.time(thread.updatedAt, underItsDay: underItsDay)).font(.subheadline).foregroundStyle(.secondary).fixedSize()
        }
    }

    private static func marked(_ pieces: [HubSearchMatch.Piece]) -> Text {
        pieces.reduce(Text(verbatim: "")) { text, piece in
            text + (piece.hit ? Text(verbatim: piece.text).bold().foregroundColor(HubWorkspacePalette.accent) : Text(verbatim: piece.text))
        }
    }

    @ViewBuilder private var detail: some View {
        if !match.isEmpty, let found = thread.snippet, !found.isEmpty {
            // The words around what was found come before anything else.
            let place = shelf.project(of: thread).map { Text(verbatim: $0.name + " · ") } ?? Text(verbatim: "")
            (place + Self.marked(HubSearchMatch.excerpt(found, query: match))).foregroundColor(.secondary)
        } else if thread.state == .working, let doing = thread.doing {
            Text(HubToolWords.doing(doing)).foregroundStyle(.secondary)
        } else if let state = HubThreadWords.state(thread.state) {
            Text(state.text).foregroundStyle(state.color)
        } else if namesProject, let project = shelf.project(of: thread), project.name != title {
            Text(thread.snippet.map { "\(project.name) · \($0)" } ?? project.name).foregroundStyle(.secondary)
        } else if let words = thread.snippet ?? thread.line, !words.isEmpty {
            Text(words).foregroundStyle(.secondary)
        }
    }

    private func change(_ change: HubThreadChange) {
        Task { await model.change(change, projects: snapshot) }
    }

    private var archive: some View {
        Button { change(.archive(thread.sessionId, !thread.archived)) } label: {
            Label(thread.archived ? "Bring back" : "Archive", systemImage: thread.archived ? "tray.and.arrow.up" : "archivebox")
        }
    }

    private var pin: some View {
        Button { change(.pin(thread.sessionId, !thread.pinned)) } label: {
            Label(thread.pinned ? "Unpin" : "Pin", systemImage: thread.pinned ? "pin.slash" : "pin")
        }
    }

    @ViewBuilder private var menu: some View {
        if thread.archived { archive } else {
            Button { name = title; renaming = true } label: { Label("Rename", systemImage: "pencil") }
            pin
            if model.complete {
                Button { change(.unread(thread.sessionId, !thread.unread)) } label: {
                    Label(thread.unread ? "Mark as read" : "Mark as unread", systemImage: thread.unread ? "envelope.open" : "envelope.badge")
                }
                Button {
                    Task {
                        guard let id = await model.change(.copy(thread.sessionId), projects: snapshot) else { return }
                        let copy = model.threads?.first { $0.sessionId == id }
                        open(HubConversationChoice(sessionId: id, title: copy?.title ?? title, updatedAt: 0))
                    }
                } label: { Label("Continue in a copy", systemImage: "arrow.triangle.branch") }
            }
            if status, model.complete, thread.state != .working {
                Button { change(.resolve(thread.sessionId, !thread.resolved)) } label: {
                    Label(thread.resolved ? "Reopen" : "Mark as done", systemImage: thread.resolved ? "arrow.uturn.backward" : "checkmark.circle")
                }
            }
            move
            if thread.state == .working {
                Button { change(.stop(thread.sessionId)) } label: { Label("Stop", systemImage: "stop.circle") }
            }
            Divider()
            archive
        }
    }

    @ViewBuilder private var move: some View {
        let places = shelf.places.filter { $0.project.id != thread.projectId }
        if !places.isEmpty || shelf.project(of: thread) != nil {
            Menu {
                if shelf.project(of: thread) != nil {
                    Button("Quick chats") { change(.move(thread.sessionId, nil)) }
                }
                ForEach(places, id: \.project.id) { place in
                    Button(place.name) { change(.move(thread.sessionId, place.project.id)) }
                }
            } label: { Label("Move to project", systemImage: "folder") }
        }
    }
}

/// One project in a list: its name, what it is about and what its threads do.
@MainActor
struct HubProjectRow: View {
    let project: HubProject
    let shelf: HubThreadShelf
    /// Says which project it is inside, where that is not clear already.
    var namesParent = false
    /// How deep it sits under another project, where those are shown below each other.
    var depth = 0
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let summary = shelf.summary(of: project.id)
        HStack(spacing: 12) {
            if depth > 0 {
                HubNestLine().stroke(HubWorkspacePalette.border.opacity(0.22), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                    .frame(width: 14)
                    .padding(.leading, 18 + CGFloat(depth - 1) * 26)
                    .accessibilityHidden(true)
            }
            HubProjectIcon(id: project.id, name: project.name, size: depth > 0 ? 30 : 36)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    if project.pinned == true {
                        Image(systemName: "pin.fill").font(.caption).foregroundStyle(.secondary).accessibilityLabel("Pinned")
                            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                    }
                    Text(project.name).font(.body.weight(.medium)).lineLimit(textSize.isAccessibilitySize ? 2 : 1).multilineTextAlignment(.leading)
                }
                if summary.state == .failed, let title = summary.failed {
                    Text("“\(title)” did not finish").font(.subheadline).foregroundStyle(HubTint.down).lineLimit(1)
                } else if let state = HubThreadWords.state(summary.state) {
                    Text(state.text).font(.subheadline).foregroundStyle(state.color).lineLimit(1)
                } else if !namesParent || shelf.parent(of: project) == nil, let latest = shelf.latest(in: project.id), !latest.title.isEmpty {
                    Text(verbatim: "\(latest.title) · \(HubThreadWords.time(latest.updatedAt))").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                } else if !detail.isEmpty {
                    Text(detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .hubLineStartsHere()
            Spacer(minLength: 8)
            if summary.unread > 0 {
                Text("\(summary.unread)").font(.subheadline.weight(.semibold)).foregroundStyle(HubWorkspacePalette.accent)
                    .accessibilityLabel("\(summary.unread) unread")
            }
        }
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        .contentShape(Rectangle())
    }

    /// Where it sits, or the first line of its note.
    private var detail: String {
        if namesParent, let parent = shelf.parent(of: project) { return String(localized: "In \(parent.name)") }
        return project.note.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty && !$0.hasPrefix("#") } ?? ""
    }
}

/// From the project above, down and over to one inside it.
struct HubNestLine: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY - 8))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.midY - 8))
        path.addQuadCurve(to: CGPoint(x: rect.minX + 8, y: rect.midY), control: CGPoint(x: rect.minX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return path
    }
}

/// What a swipe on a project and holding it offer.
@MainActor
struct HubProjectOptions: ViewModifier {
    let project: HubProject
    let actions: HubProjectActions
    /// The full menu; a project inside another keeps to the short one.
    var full = true
    var order: (() -> Void)?
    var addInside: (() -> Void)?

    func body(content: Content) -> some View {
        content
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("hub.channel.\(project.id)")
            .swipeActions(edge: .trailing) { menu.archive.tint(Color(uiColor: .systemGray)) }
            .swipeActions(edge: .leading) { if project.archived != true { menu.pin.tint(HubWorkspacePalette.accent) } }
            .contextMenu { menu }
    }

    private var menu: HubProjectMenu {
        HubProjectMenu(project: project, actions: actions, newThread: true, edit: full, remove: full ? { actions.remove(project) } : nil,
                       order: full ? order : nil, addInside: full ? addInside : nil)
    }
}

/// Everything that can be done with a project, for its row and its page.
@MainActor
struct HubProjectMenu: View {
    let project: HubProject
    let actions: HubProjectActions
    /// The page has its own button and row for these two.
    var newThread = false
    var edit = false
    var remove: (() -> Void)?
    var order: (() -> Void)?
    var addInside: (() -> Void)?

    static func removalWords(_ project: HubProject) -> String {
        String(localized: "\(project.name) leaves the list and its threads become quick chats. Projects inside it move up a level, and its folder, files and note stay on your PC.")
    }

    var archive: some View {
        Button { actions.apply(.archive(id: project.id, project.archived != true), name: project.name) } label: {
            Label(project.archived == true ? "Bring back" : "Archive", systemImage: project.archived == true ? "tray.and.arrow.up" : "archivebox")
        }
    }

    var pin: some View {
        Button { actions.apply(.pin(id: project.id, project.pinned != true)) } label: {
            Label(project.pinned == true ? "Unpin" : "Pin", systemImage: project.pinned == true ? "pin.slash" : "pin")
        }
    }

    @ViewBuilder var body: some View {
        if project.archived == true { archive } else {
            if edit { Button { actions.showProject(HubChannelRef(project)) } label: { Label("Tasks, results and files", systemImage: "checklist") } }
            if newThread { Button { actions.newThread(project.id) } label: { Label("New thread", systemImage: "square.and.pencil") } }
            pin
            if edit { Button { actions.edit(project) } label: { Label("Name, instructions and note", systemImage: "pencil") } }
            if let addInside { Button(action: addInside) { Label("New project inside", systemImage: "plus") } }
            if let order { Button(action: order) { Label("Change the order", systemImage: "arrow.up.arrow.down") } }
            Divider()
            archive
            if let remove { HubDeleteAction(title: "Remove project", action: remove) }
        }
    }
}

/// "Archived … Undo" and what went wrong, above the bottom of a list.
@MainActor
struct HubThreadNotices: View {
    @ObservedObject var model: HubThreadsModel

    var body: some View {
        VStack(spacing: 8) {
            if let notice = model.notice {
                HStack(spacing: 12) {
                    Text(notice).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button { model.notice = nil } label: { Image(systemName: "xmark").frame(width: 44, height: 44).contentShape(Rectangle()) }
                        .buttonStyle(.hub).accessibilityLabel("Close")
                }
                .padding(.leading, 16)
                .background(HubWorkspacePalette.panel, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            if let undo = model.undo {
                HStack(spacing: 12) {
                    Text(undo.text).font(.subheadline).lineLimit(1)
                    Spacer(minLength: 0)
                    Button("Undo") { model.takeUndo() }
                        .font(.subheadline.weight(.semibold)).foregroundStyle(HubWorkspacePalette.accent)
                        .frame(minWidth: 44, minHeight: 48)
                        .buttonStyle(.hub)
                        .accessibilityIdentifier("hub.threads.undo")
                }
                .padding(.horizontal, 16)
                .background(HubWorkspacePalette.panel, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(HubWorkspacePalette.border.opacity(0.18)))
                .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, model.notice == nil && model.undo == nil ? 0 : 8)
    }
}
