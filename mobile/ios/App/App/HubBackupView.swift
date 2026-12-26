import SwiftUI
import HubNative

/// The daily copy of chats, notes, memory and settings: how it is doing, one
/// now, and an older one put beside what is in use.
@MainActor
struct HubBackupView: View {
    let api: HubConversationAPI
    @State private var status: HubBackupStatus?
    @State private var busy = false
    @State private var opening: HubBackupStatus.Copy?
    @State private var problem: String?

    var body: some View {
        HubForm {
            if let status {
                Section {
                    summary(status)
                    Button { act { try await api.backUpNow() } } label: { Text(status.running ? "Backing up…" : "Back up now")
                        .foregroundStyle(busy || status.running ? HubWorkspacePalette.muted : HubWorkspacePalette.accent) }
                        .disabled(busy || status.running)
                        .accessibilityIdentifier("hub.backup.now")
                } footer: {
                    Text("Once a day, by itself: chats, notes, memory, projects, pictures and settings. The copies are on the PC's own disk, so they undo mistakes but do not survive a broken disk.")
                        .foregroundStyle(.secondary)
                }
                if !status.items.isEmpty {
                    Section {
                        ForEach(status.items) { copy in
                            Button { opening = copy } label: { row(copy) }
                                .disabled(busy)
                                .accessibilityIdentifier("hub.backup.copy")
                        }
                    } header: { Text("Copies") } footer: {
                        Text("The last seven days, then one a week, then one a month. Tap one to get it back.").foregroundStyle(.secondary)
                    }
                }
                if let folder = status.restored {
                    Section {
                        Label("In Documents on the PC: \(folder)", systemImage: "folder")
                            .accessibilityIdentifier("hub.backup.restored")
                    }
                }
            } else if problem == nil {
                ProgressView()
            }
            if let problem {
                Text(problem).font(.footnote).foregroundStyle(HubTint.warm)
                if status == nil { HubActionButton("Try again") { act { try await api.backupStatus() } } }
            }
        }
        .navigationTitle("Backup")
        .task {
            await load { try await api.backupStatus() }
            // Follows a copy until it is done.
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if !Task.isCancelled, !busy, status?.running == true { await load { try await api.backupStatus() } }
            }
        }
        .confirmationDialog("Get this copy back?", isPresented: Binding(get: { opening != nil }, set: { if !$0 { opening = nil } }),
                            titleVisibility: .visible, presenting: opening) { copy in
            Button("Put it in Documents on the PC") { act { try await api.openBackup(copy.id) } }
        } message: { _ in
            Text("It goes in a new folder. What HUB uses now stays as it is. It holds your sign-ins too, so delete the folder when you are done.")
        }
    }

    @ViewBuilder private func summary(_ status: HubBackupStatus) -> some View {
        switch status.health() {
        case .running: HStack { Text("Backing up"); Spacer(); ProgressView() }
        case .none: Text("No backup yet. The first one starts by itself.")
        case .fine, .late:
            VStack(alignment: .leading, spacing: 2) {
                Text(status.health() == .late ? "The last backup is old" : "Backed up").font(.headline)
                    .foregroundStyle(status.health() == .late ? HubTint.warm : Color.white)
                if let last = status.last {
                    Text("\(last.date.formatted(date: .abbreviated, time: .shortened)) · \(size(last.bytes))")
                        .font(.subheadline).foregroundStyle(.secondary)
                    if last.skipped > 0 { Text("\(last.skipped) files could not be read.").font(.footnote).foregroundStyle(HubTint.warm) }
                }
            }
            .accessibilityElement(children: .combine)
        case .failed(let reason):
            VStack(alignment: .leading, spacing: 2) {
                Text("The last backup failed").font(.headline).foregroundStyle(HubTint.warm)
                Text(verbatim: reason).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private func row(_ copy: HubBackupStatus.Copy) -> some View {
        HStack {
            Text(copy.date.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.white)
            Spacer()
            Text(verbatim: size(copy.bytes)).foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
    }

    private func size(_ bytes: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file) }

    private func act(_ operation: @escaping () async throws -> HubBackupStatus) { Task { await load(operation) } }

    private func load(_ operation: () async throws -> HubBackupStatus) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do { status = try await operation(); problem = nil }
        catch let failure as HubPCFailure { problem = failure.message }
        catch { if !Task.isCancelled { problem = String(localized: "The PC did not answer. Backups need the newest HUB on the PC.") } }
    }
}
