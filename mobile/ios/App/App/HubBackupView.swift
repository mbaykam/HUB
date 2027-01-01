import SwiftUI
import UIKit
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
                    if let test = status.test {
                        VStack(alignment: .leading, spacing: 2) {
                            Label(test.ok ? "Put back as a test: it works" : "Put back as a test: it failed", systemImage: test.ok ? "checkmark.seal" : "exclamationmark.triangle")
                                .foregroundStyle(test.ok ? Color.white : HubTint.warm)
                            Text(test.problem ?? String(localized: "\(test.date.formatted(date: .abbreviated, time: .omitted)) · \(test.files) files, once a month")).font(.footnote).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("hub.backup.test")
                    }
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
                if let away = status.away { HubBackupAwaySection(api: api, away: away, busy: busy, act: act) }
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

/// The locked copy in iCloud: on or off, how it is doing, and the code that
/// opens it on another PC.
@MainActor
struct HubBackupAwaySection: View {
    let api: HubConversationAPI
    let away: HubBackupStatus.Away
    let busy: Bool
    let act: (@escaping () async throws -> HubBackupStatus) -> Void
    @State private var code: String?
    @State private var codeFailed = false
    @State private var copied = false
    @State private var asking = false
    @State private var typed = ""

    var body: some View {
        Section {
            Toggle("Locked copy in iCloud", isOn: Binding(get: { away.on }, set: { on in act { try await api.keepAway(on) } }))
                .disabled(busy || (!away.found && !away.on))
                .accessibilityIdentifier("hub.backup.away")
            if !away.found {
                Text("iCloud is not set up on the PC yet. Install iCloud there, sign in and turn on iCloud Drive.").font(.subheadline).foregroundStyle(.secondary)
            }
            if away.on { state; codeRow }
            if away.found { HubActionButton("Get it back from iCloud") { typed = ""; asking = true }.disabled(busy) }
        } header: { Text("iCloud") } footer: {
            Text("Locked on the PC before iCloud gets it. Only your recovery code opens it, so keep the code somewhere other than the PC, for example in the Passwords app. Nobody can make a new one for you.")
                .foregroundStyle(.secondary)
        }
        .alert("Get it back from iCloud", isPresented: $asking) {
            TextField("Recovery code", text: $typed).textInputAutocapitalization(.characters).autocorrectionDisabled()
            Button("Open") { act { try await api.openAway(code: typed) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("It goes in a new folder on the PC. What HUB uses now stays as it is. On the PC that made the copy you can leave the code empty.")
        }
    }

    @ViewBuilder private var state: some View {
        if let error = away.error {
            Text(verbatim: error).font(.subheadline).foregroundStyle(HubTint.warm)
        } else if away.running {
            HStack { Text("Locking the copy"); Spacer(); ProgressView() }
        } else if let date = away.date {
            Text("Given to iCloud \(date.formatted(date: .abbreviated, time: .shortened)) · \(ByteCountFormatter.string(fromByteCount: Int64(away.bytes), countStyle: .file))")
                .font(.subheadline).foregroundStyle(.secondary)
        } else {
            Text("Starts after the next backup.").font(.subheadline).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var codeRow: some View {
        if let code {
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: code).font(.body.monospaced()).textSelection(.enabled).privacySensitive()
                    .accessibilityIdentifier("hub.backup.code")
                HubActionButton(copied ? "Copied" : "Copy code") {
                    // Gone from the clipboard after two minutes, and never on other devices.
                    UIPasteboard.general.setItems([["public.utf8-plain-text": code]], options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
                    copied = true
                }
                .buttonStyle(.borderless)
            }
        } else {
            HubActionButton("Show recovery code") {
                Task {
                    do { code = try await api.awayCode(); codeFailed = false } catch { codeFailed = true }
                }
            }
            .accessibilityIdentifier("hub.backup.showCode")
            if codeFailed { Text("The PC did not answer. Try again.").font(.footnote).foregroundStyle(HubTint.warm) }
        }
    }
}
