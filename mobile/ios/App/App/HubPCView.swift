import SwiftUI
import UIKit
import UniformTypeIdentifiers
import HubNative

extension HubHomeView {
    var pcTab: some View {
        HubPCView(api: connectedAPI == nil ? nil : chatAPI(), visible: tab == .pc && uncovered, connection: AnyView(connectionRow))
    }
}

/// The PC tab: its screen live, files both ways and the clipboard.
@MainActor
struct HubPCView: View {
    /// Nil until HUB is connected.
    let api: HubConversationAPI?
    let visible: Bool
    let connection: AnyView
    @AppStorage("hub.pc.screen") private var screenOpen = true
    @ObservedObject private var transfers = HubPCTransfers.shared
    @State private var overview: HubPCOverview?
    @State private var problem: String?
    @State private var notice: String?
    @State private var folder: HubPCOverview.Place?
    @State private var photos = false
    @State private var files = false
    @State private var copying = false

    private struct Load: Equatable { let api: ObjectIdentifier?; let visible: Bool; let landed: Int }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 20) {
                HubTabTitle(title: Text("PC"), subtitle: room.map { Text($0) }) { EmptyView() }
                connection
                if let api {
                    HubScreenLiveCard(api: api, open: $screenOpen, visible: visible && folder == nil)
                    actions(api)
                    if let notice {
                        Label(notice, systemImage: "info.circle").font(.subheadline)
                            .frame(maxWidth: .infinity, alignment: .leading).hubTile()
                            .accessibilityIdentifier("hub.pc.notice")
                    }
                    HubPCTransferList()
                    if let overview { places(overview); recent(overview, api: api) }
                    else if let problem {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(problem).foregroundStyle(.secondary)
                            Button("Try again") { Task { await load() } }.hubGlassButton()
                        }
                    } else { ProgressView().accessibilityLabel("Loading your files").frame(maxWidth: .infinity).padding(.vertical, 32) }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
            .animation(.easeInOut(duration: 0.2), value: notice)
            .erased()
        }
        .refreshable { await load() }
        .task(id: Load(api: api.map { ObjectIdentifier($0) }, visible: visible, landed: transfers.landed)) { if visible { await load() } }
        .onChange(of: visible) { shown in
            // What arrived while this page was away waits in the list.
            transfers.arrived = nil
            if !shown { notice = nil }
        }
        .hubPage(item: $folder) { place, pushed in
            if let api { HubPCFolderView(api: api, path: place.path, title: place.name, pushed: pushed) }
        }
        .sheet(isPresented: $photos) { HubPCPhotoPicker { send($0, temporary: true) } }
        .fileImporter(isPresented: $files, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { send(urls, temporary: false) }
        }
        .sheet(item: Binding(get: { visible && folder == nil ? transfers.arrived : nil }, set: { transfers.arrived = $0 })) { HubPCFileViewer(url: $0.url) }
    }

    private var room: String? {
        guard let free = overview?.status.diskFree else { return nil }
        return String(localized: "\(ByteCountFormatter.string(fromByteCount: Int64(free), countStyle: .file)) free")
    }

    // MARK: Quick actions

    private func actions(_ api: HubConversationAPI) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 20), GridItem(.flexible(), spacing: 20)], spacing: 0) {
            action("Send photos", "photo.on.rectangle", id: "photos") { photos = true }.disabled(overview?.arrivals == nil)
            action("Send files", "doc", id: "files") { files = true }.disabled(overview?.arrivals == nil)
            action("Paste to PC", "arrow.up.doc.on.clipboard", id: "paste") { copyToPC(api) }.disabled(copying)
            action("Copy from PC", "doc.on.clipboard", id: "copy") { copyFromPC(api) }.disabled(copying)
        }
    }

    private func action(_ title: LocalizedStringKey, _ symbol: String, id: String, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.body.weight(.medium)).foregroundStyle(HubWorkspacePalette.icon).frame(width: 26)
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 28)
            .hubTile(padding: 14)
        }
        .buttonStyle(HubTilePress())
        .accessibilityIdentifier("hub.pc.\(id)")
    }

    private func send(_ urls: [URL], temporary: Bool) {
        guard let api, let place = overview?.arrivals, !urls.isEmpty else { return }
        HubPCTransfers.shared.send(urls, to: place.path, place: place.name, api: api, temporary: temporary)
    }

    private func copyToPC(_ api: HubConversationAPI) {
        guard let text = UIPasteboard.general.string, !text.isEmpty else {
            notice = String(localized: "There is no text on your iPhone's clipboard. Copy something first.")
            return
        }
        clipboard { try await api.setPCClipboard(text); return String(localized: "On your PC's clipboard. Paste it there with Ctrl+V.") }
    }

    private func copyFromPC(_ api: HubConversationAPI) {
        clipboard {
            let value = try await api.pcClipboard()
            guard !value.text.isEmpty else { return String(localized: "There is no text on your PC's clipboard.") }
            UIPasteboard.general.string = value.text
            return value.cut ? String(localized: "Copied the first part; the rest is too long.") : String(localized: "Copied. Paste it anywhere on your iPhone.")
        }
    }

    private func clipboard(_ work: @escaping () async throws -> String) {
        copying = true
        Task {
            defer { copying = false }
            do { notice = try await work() } catch { notice = HubPCTransfers.words(error) }
        }
    }

    // MARK: Files

    private func places(_ overview: HubPCOverview) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Folders").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                ForEach(overview.places) { place in
                    Button { folder = place } label: {
                        HubPCPlaceRow(place: place)
                    }
                    .buttonStyle(.hub)
                    .accessibilityIdentifier("hub.pc.folder.\(place.name)")
                }
            }
            .hubTile(padding: 0)
        }
    }

    @ViewBuilder private func recent(_ overview: HubPCOverview, api: HubConversationAPI) -> some View {
        if !overview.recent.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Newest files").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                VStack(spacing: 0) {
                    ForEach(overview.recent) { entry in
                        Button { HubPCTransfers.shared.fetch(entry, api: api) } label: { HubPCRow(entry: entry, api: api) }
                            .buttonStyle(.hub)
                    }
                }
                .hubTile(padding: 0)
            }
        }
    }

    private func load() async {
        guard let api else { return }
        do { overview = try await api.pcOverview(); problem = nil }
        catch { if !Task.isCancelled, overview == nil { problem = HubPCTransfers.words(error) } }
    }
}
