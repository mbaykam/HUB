import SwiftUI
import HubNative

/// Everything the assistant can do, in plain words. Read only.
@MainActor
struct HubToolsView: View {
    let api: HubConversationAPI
    @State private var catalog: HubToolCatalog?
    @State private var search = ""
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        HubList {
            if let catalog {
                let list = HubToolList(catalog, search: search)
                if list.sections.isEmpty { Text(search.isEmpty ? "No tools" : "Nothing found").foregroundStyle(.secondary) }
                ForEach(list.sections) { section in
                    Section {
                        ForEach(section.tools) { row($0) }
                    } header: { Label(LocalizedStringKey(section.area.rawValue), systemImage: section.area.icon) }
                }
            } else if failed {
                Text("Could not load the tools. Check that HUB is online.").foregroundStyle(.secondary)
                HubActionButton("Try again") { attempt += 1 }
            } else {
                HStack { Spacer(); ProgressView(); Spacer() }
            }
        }
        .hubSearchBar("Find a tool", text: $search)
        .navigationTitle("Tools")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: attempt) { await load() }
        .refreshable { await load() }
    }

    private func row(_ tool: HubToolList.Tool) -> some View {
        DisclosureGroup {
            Text(tool.detail).font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(tool.title)
                if !tool.summary.isEmpty { Text(tool.summary).font(.subheadline).foregroundStyle(.secondary).lineLimit(2) }
            }
        }
        .accessibilityIdentifier("hub.tool.\(tool.name)")
    }

    private func load() async {
        if catalog == nil { catalog = api.saved(.tools) }
        do {
            let value = try await api.toolCatalog()
            if !Task.isCancelled { catalog = value; failed = false }
        } catch {
            if !Task.isCancelled { failed = catalog == nil }
        }
    }
}