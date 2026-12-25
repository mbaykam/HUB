import SwiftUI
import HubNative

/// One build: the solid on top, its sizes, parts and steps below, and a line
/// to ask for changes.
@MainActor
struct HubBuildView: View {
    let title: String
    var pushed = false
    @StateObject private var page: HubBuildPage
    @Environment(\.dismiss) private var dismiss
    @State private var apart = 0.0
    @State private var showsSizes = false
    @State private var resets = 0
    @State private var selected: String?
    @State private var words = ""
    @State private var sending = false
    @State private var versions = false
    @State private var renaming = false
    @State private var removing = false
    @State private var name = ""
    @State private var exporting = false
    @State private var shared: HubBuildFiles?
    @FocusState private var typing: Bool

    init(api: HubConversationAPI, id: String, title: String, pushed: Bool = false) {
        self.title = title
        self.pushed = pushed
        _page = StateObject(wrappedValue: HubBuildPage(api: api, id: id))
    }

    private var current: Int { page.build?.current ?? 0 }

    var body: some View {
        HubNavigation(pushed: pushed) {
            GeometryReader { space in
                VStack(spacing: 0) {
                    viewer.frame(height: max(180, space.size.height * 0.52))
                    ScrollView { HubBuildPanels(page: page, apart: $apart, selected: $selected).padding(16).padding(.bottom, 16) }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { composer }
            .hubBackdrop()
            .navigationTitle(page.build?.title ?? title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .primaryAction) { menu }
                ToolbarItem(placement: .cancellationAction) { if !pushed { Button("Done") { dismiss() } } }
            }
        }
        .task { await page.follow() }
        .onChange(of: page.report?.parts) { parts in
            if let picked = selected, parts?.contains(where: { $0.name == picked }) != true { selected = nil }
        }
        .sheet(isPresented: $versions) { HubBuildVersions(page: page) }
        // "Preparing file…" stays until the sheet is there.
        .sheet(item: $shared, onDismiss: { exporting = false }) { files in HubBuildShareSheet(files: files).onAppear { exporting = false } }
        .alert("Rename build", isPresented: $renaming) {
            TextField("Name", text: $name)
            Button("Rename") { page.rename(name) }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Delete build?", isPresented: $removing) {
            Button("Delete", role: .destructive) { Task { if await page.remove() { dismiss() } } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("This build and all its versions will be deleted. This cannot be undone.") }
    }

    // MARK: The solid

    private var viewer: some View {
        ZStack {
            if let model = page.model, let report = page.report {
                HubBuildScene(model: model, parts: report.parts, apart: apart, showsSizes: showsSizes, resets: resets, selected: $selected)
                    .accessibilityIdentifier("hub.build.model")
            } else if page.working {
                VStack(spacing: 14) {
                    ProgressView().controlSize(.large)
                    Text(page.status).font(.headline)
                    Text("This often takes a few minutes. You can leave this page.").font(.subheadline).foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center).padding(24)
            } else if (page.build == nil && page.problem == nil) || (current > 0 && page.problem == nil) {
                ProgressView().accessibilityLabel("Loading the model")
            } else {
                Image(systemName: "cube.transparent").font(.system(size: 56, weight: .light)).foregroundStyle(.secondary).accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .top) { if page.model != nil { pill } }
        .overlay(alignment: .bottomTrailing) { if page.model != nil { controls } }
        .overlay(alignment: .bottomLeading) { if page.model != nil { history } }
    }

    /// What goes on, over the model so the old version stays in view.
    @ViewBuilder private var pill: some View {
        if let doing {
            HStack(spacing: 8) {
                ProgressView()
                Text(doing).font(.subheadline.weight(.medium)).lineLimit(1)
            }
            .padding(.horizontal, 14).frame(minHeight: 36).hubGlass(Capsule()).padding(.top, 8)
            .accessibilityElement(children: .combine)
        }
    }

    private var doing: String? {
        if page.working { return page.status }
        if exporting { return String(localized: "Preparing file…") }
        if page.rebuilding { return String(localized: "Rebuilding") }
        return page.busy ? String(localized: "Checking and saving") : nil
    }

    private var controls: some View {
        VStack(spacing: 10) {
            Button { showsSizes.toggle() } label: { HubRoundIcon(systemName: showsSizes ? "ruler.fill" : "ruler") }
                .accessibilityLabel(showsSizes ? Text("Hide sizes") : Text("Show sizes"))
                .accessibilityIdentifier("hub.build.sizes")
            Button { resets += 1; selected = nil } label: { HubRoundIcon(systemName: "viewfinder") }
                .accessibilityLabel("Show the whole build")
        }
        .buttonStyle(.plain).padding(12)
    }

    private var history: some View {
        HStack(spacing: 10) {
            if let undo = page.build?.undoVersion {
                Button { page.use(undo) } label: { HubRoundIcon(systemName: "arrow.uturn.backward") }.accessibilityLabel("Undo the last change")
            }
            if let redo = page.build?.redoVersion {
                Button { page.use(redo) } label: { HubRoundIcon(systemName: "arrow.uturn.forward") }.accessibilityLabel("Redo")
            }
        }
        .buttonStyle(.plain).disabled(page.busy || page.working).padding(12)
    }

    private var menu: some View {
        Menu {
            Section("Export") {
                ForEach(HubBuildFormat.allCases) { format in
                    Button { export(format) } label: { Label(LocalizedStringKey(format.title), systemImage: format == .step ? "ruler" : "printer") }
                }
            }
            .disabled(current == 0 || exporting || page.trial != nil)
            Button { versions = true } label: { Label("Versions", systemImage: "clock.arrow.circlepath") }.disabled(current == 0)
            Button { name = page.build?.title ?? title; renaming = true } label: { Label("Rename", systemImage: "pencil") }
            HubDeleteAction(title: "Delete") { removing = true }
        } label: { Image(systemName: "ellipsis.circle") }
            .accessibilityLabel("Build options")
            .accessibilityIdentifier("hub.build.options")
    }

    // MARK: Asking for a change

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let picked = selected {
                Button { selected = nil } label: {
                    HStack(spacing: 6) {
                        Text(picked).lineLimit(1)
                        Image(systemName: "xmark").font(.caption.weight(.bold))
                    }
                    .font(.subheadline.weight(.medium)).padding(.horizontal, 12).frame(minHeight: 44)
                    .background(Capsule().fill(HubWorkspacePalette.accent.opacity(0.22)))
                }
                .buttonStyle(.plain).accessibilityLabel("The change is about \(picked). Tap to clear.")
            }
            HStack(spacing: 8) {
                TextField("Ask for a change", text: $words)
                    .focused($typing).submitLabel(.send).onSubmit(send)
                    .padding(.horizontal, 16).frame(minHeight: 46).hubGlass(Capsule(), interactive: true)
                    .accessibilityIdentifier("hub.build.change")
                if page.working && words.isEmpty {
                    Button { page.stop() } label: { HubRoundIcon(systemName: "stop.fill") }.buttonStyle(.plain).accessibilityLabel("Stop")
                } else {
                    Button(action: send) {
                        if sending { ProgressView().frame(width: 44, height: 44) } else { HubRoundIcon(systemName: "arrow.up") }
                    }
                    .buttonStyle(.plain).disabled(sending || words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).accessibilityLabel("Send")
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        // Solid, so nothing of the panels shows through the words.
        .background(Color(uiColor: HubWorkspacePalette.background).ignoresSafeArea(edges: .bottom))
    }

    private func send() {
        let text = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !sending else { return }
        sending = true
        Task {
            defer { sending = false }
            if await page.ask(text, part: selected) {
                words = ""
                selected = nil
                typing = false
            }
        }
    }

    private func export(_ format: HubBuildFormat) {
        guard current > 0, !exporting else { return }
        let version = current
        exporting = true
        page.problem = nil
        Task {
            do {
                let files = try await page.api.exportBuild(page.id, version: version, format: format)
                guard let ready = HubBuildFiles(files, title: page.build?.title ?? title) else { throw HubAttachmentError.unavailable }
                shared = ready
            } catch {
                exporting = false
                page.problem = HubBuildsView.words(error)
            }
        }
    }
}
