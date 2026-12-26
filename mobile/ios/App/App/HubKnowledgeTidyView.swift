import SwiftUI
import HubNative

/// Finds facts HUB saved about the owner more than once, shows what would go,
/// and removes the repeats only when asked. Every tidy-up can be undone.
@MainActor
struct HubKnowledgeTidyView: View {
    let api: HubConversationAPI
    @State private var preview: HubProfileTidyPreview?
    @State private var last: HubProfileTidy?
    @State private var working: String?
    @State private var problem: String?

    var body: some View {
        HubList {
            if let working {
                HStack(spacing: 12) { ProgressView(); Text(working) }
            } else {
                if let problem { Text(problem).foregroundStyle(.secondary) }
                if let preview { found(preview) } else { start }
            }
            if let last { previous(last) }
        }
        .disabled(working != nil)
        .navigationTitle("Tidy up")
        .navigationBarTitleDisplayMode(.inline)
        .task { await refresh() }
    }

    private var start: some View {
        Section {
            HubActionButton("Look for repeats") { Task { await look() } }
        } footer: {
            Text("HUB may have saved the same fact about you more than once. Your Knowledge AI model reads the saved facts once to find repeats. Nothing changes until you agree.")
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func found(_ preview: HubProfileTidyPreview) -> some View {
        if preview.remove == 0 {
            Section {
                Text("No repeats among \(preview.facts) facts.")
                HubActionButton("Look again") { Task { await look() } }
            }
        } else {
            Section {
                Button { Task { await apply(preview) } } label: {
                    Text(preview.remove == 1 ? "Remove 1 repeat" : "Remove \(preview.remove) repeats")
                        .font(.body.weight(.semibold)).foregroundStyle(HubTint.down)
                }
                    .accessibilityIdentifier("hub.tidy.apply")
            } footer: {
                Text("\(preview.facts) saved facts, \(preview.facts - preview.remove) after this. The facts that stay are not reworded.")
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(preview.groups.enumerated()), id: \.offset) { _, group in
                Section {
                    fact(group.keep, label: "Stays", symbol: "checkmark.circle", stays: true)
                    ForEach(Array(group.drop.enumerated()), id: \.offset) { _, repeated in
                        fact(repeated, label: "Goes", symbol: "minus.circle", stays: false)
                    }
                }
            }
        }
    }

    private func fact(_ fact: HubProfileTidyPreview.Fact, label: String, symbol: String, stays: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: symbol).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 4) {
                Text(fact.text).foregroundStyle(stays ? .primary : .secondary)
                Text(fact.date.isEmpty ? label : "\(label) · \(fact.date)").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func previous(_ tidy: HubProfileTidy) -> some View {
        Section("Last tidy-up") {
            Text("\(Date(timeIntervalSince1970: tidy.at / 1_000).formatted(date: .abbreviated, time: .shortened)) · \(tidy.removed) removed")
            if tidy.canUndo {
                HubActionButton("Undo") { Task { await undo(tidy) } }.accessibilityIdentifier("hub.tidy.undo")
            } else {
                Text("Undone. The facts are back.").foregroundStyle(.secondary)
            }
        }
    }

    private func refresh() async {
        if let tidies = try? await api.profileTidies() { last = tidies.first }
    }

    private func run(_ title: String, failure: String, _ work: () async throws -> Void) async {
        guard working == nil else { return }
        working = title
        problem = nil
        defer { working = nil }
        do { try await work() }
        catch HubAttachmentError.signInRequired { problem = "Sign in to HUB again." }
        catch { if !Task.isCancelled { problem = failure } }
    }

    private func look() async {
        await run("Reading what HUB knows about you…", failure: "HUB could not look for repeats. Nothing changed. Try again.") {
            preview = nil
            preview = try await api.previewProfileTidy()
        }
    }

    private func apply(_ shown: HubProfileTidyPreview) async {
        await run("Removing repeats…", failure: "HUB could not confirm this. What it knows may have changed; look again.") {
            // Whatever happens, this list is used up.
            preview = nil
            last = try await api.applyProfileTidy(shown)
        }
        if problem != nil { await refresh() }
    }

    private func undo(_ tidy: HubProfileTidy) async {
        await run("Putting the facts back…", failure: "HUB could not confirm the undo. Try again.") {
            last = try await api.undoProfileTidy(tidy)
            preview = nil
        }
        if problem != nil { await refresh() }
    }
}

/// The switch that lets saved photos leave the computer. Off until the owner turns it on.
struct HubPhotoConsentSection: View {
    @Binding var isOn: Bool
    let automatic: Bool
    let provider: String
    private let turkish = HubPhotoConsent.prefersTurkish()

    var body: some View {
        Section {
            Toggle(HubPhotoConsent.title(turkish: turkish), isOn: $isOn).accessibilityIdentifier("hub.knowledge.photos")
        } footer: {
            Text(HubPhotoConsent.note(provider: provider, automatic: automatic, turkish: turkish)).foregroundStyle(.secondary)
        }
    }
}

#if DEBUG && targetEnvironment(simulator)
/// Invented facts, so the tidy-up can be used in simulator pictures.
enum HubKnowledgeTidyFixture {
    private static var status: String?
    private static let id = "22222222-2222-4222-8222-222222222222"
    private static var merge: String { #"{"id":"\#(id)","at":1794678300000,"status":"\#(status ?? "applied")","removed":3}"# }

    static func data(for request: URLRequest) -> Data? {
        guard let url = request.url, url.path == "/api/hub/memory", request.value(forHTTPHeaderField: "x-hub-memory") == "1" else { return nil }
        if request.httpMethod == "GET" {
            return url.query == "view=profile-merges" ? Data(#"{"merges":[\#(status == nil ? "" : merge)]}"#.utf8) : nil
        }
        switch command(request) {
        case "profile-merge-preview": return Data(preview.utf8)
        case "profile-merge": status = "applied"; return Data(merge.utf8)
        case "profile-merge-undo": status = "undone"; return Data(merge.utf8)
        default: return nil
        }
    }

    private static func command(_ request: URLRequest) -> String? {
        var body = request.httpBody ?? Data()
        if body.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4_096)
            while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { body.append(contentsOf: buffer.prefix(count)) }
        }
        return (try? JSONSerialization.jsonObject(with: body) as? [String: Any])?["action"] as? String
    }

    private static let preview = #"""
    {"previewHash":"\#(String(repeating: "b", count: 64))","facts":24,"remove":3,"beforeBytes":2100,"afterBytes":1840,"groups":[
      {"keep":{"date":"2026-11-02","text":"Studies in the mornings, usually from 8 to 11, at the desk by the window."},
       "drop":[{"date":"2026-10-12","text":"Likes to study in the morning."},{"date":"2026-10-20","text":"Sabahları ders çalışıyor."}]},
      {"keep":{"date":"2026-10-28","text":"Builds small wooden furniture as a hobby."},
       "drop":[{"date":"2026-09-30","text":"Hobby: woodworking, small furniture."}]}]}
    """#
}
#endif
