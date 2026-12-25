import SwiftUI
import HubNative

/// Below the model: what the assistant said, sizes, parts, steps and lists.
@MainActor
struct HubBuildPanels: View {
    @ObservedObject var page: HubBuildPage
    @Binding var apart: Double
    @Binding var selected: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let problem = page.problem {
                Label(problem, systemImage: "exclamationmark.triangle").font(.subheadline)
                    .frame(maxWidth: .infinity, alignment: .leading).hubTile()
            }
            said
            if let report = page.report {
                if report.parts.count > 1 { takeApart }
                if !report.sizes.isEmpty { sizes(page.build?.report?.sizes ?? report.sizes) }
                parts(report)
                checks(report)
                if !report.steps.isEmpty { steps(report.steps) }
                if !report.buy.isEmpty || !report.cut.isEmpty { lists(report) }
            }
        }
    }

    /// The assistant's last words: a question, or what it made and assumed.
    @ViewBuilder private var said: some View {
        if !page.working, let build = page.build {
            if !build.status.text.isEmpty {
                tile(build.status.state == .waiting ? "Your answer is needed" : "About this version", "bubble.left") {
                    Text(build.status.text).font(.body).textSelection(.enabled)
                }
            } else if build.status.state == .empty {
                tile("Not finished", "cube.transparent") {
                    Text("The work on this build stopped before a version was ready. Say below how to go on.").foregroundStyle(.secondary)
                }
            }
        }
    }

    private var takeApart: some View {
        tile("Take apart", "square.stack.3d.up") {
            Slider(value: $apart, in: 0...1).accessibilityLabel("Take apart")
                .accessibilityValue(Text("\(Int((apart * 100).rounded())) percent"))
        }
    }

    // MARK: Sizes

    private func sizes(_ sizes: [HubBuildReport.Size]) -> some View {
        tile("Sizes", "slider.horizontal.3") {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(sizes) { size in slider(size) }
                if !page.values.isEmpty {
                    HStack(spacing: 10) {
                        Button { page.keep() } label: { Text("Keep these sizes").foregroundStyle(HubWorkspacePalette.onAccent) }.hubGlassButton(prominent: true)
                            .disabled(page.trial == nil || page.rebuilding)
                        Button("Reset") { page.resetValues() }.hubGlassButton()
                    }
                }
            }
            .disabled(page.working || page.busy)
        }
    }

    private func slider(_ size: HubBuildReport.Size) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(size.name).font(.body)
                Spacer()
                Text(HubBuildText.number(page.value(size)) + " mm").font(.body.monospacedDigit().weight(.semibold))
            }
            Slider(value: Binding(get: { page.value(size) }, set: { page.set(size, $0) }), in: size.min...max(size.max, size.min + 0.001),
                   onEditingChanged: { moving in if !moving { page.tryValues() } })
                .accessibilityLabel(Text(size.name))
                .accessibilityValue(Text(HubBuildText.number(page.value(size)) + " mm"))
            if !size.note.isEmpty { Text(size.note).font(.footnote).foregroundStyle(.secondary) }
        }
    }

    // MARK: Parts and checks

    private func parts(_ report: HubBuildReport) -> some View {
        tile("Parts", "cube") {
            VStack(spacing: 0) {
                ForEach(report.parts) { part in
                    Button { selected = selected == part.name ? nil : part.name } label: { row(part) }
                        .buttonStyle(.plain)
                        .accessibilityHint("Picks this part, so a change is about it.")
                        .accessibilityAddTraits(selected == part.name ? .isSelected : [])
                }
            }
        }
    }

    private func row(_ part: HubBuildReport.Part) -> some View {
        HStack(spacing: 12) {
            Circle().fill(Color(hex: part.color).map { Color(uiColor: HubBuildLook.soft(UIColor($0))) } ?? HubWorkspacePalette.accent).frame(width: 14, height: 14).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(part.name)
                Text(HubBuildText.size(part.size)).font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if selected == part.name { Image(systemName: "checkmark").foregroundStyle(HubWorkspacePalette.accent) }
        }
        .frame(minHeight: 48).contentShape(Rectangle())
    }

    private func checks(_ report: HubBuildReport) -> some View {
        tile("Checks", "checkmark.shield") {
            VStack(alignment: .leading, spacing: 8) {
                if page.trial != nil {
                    line(String(localized: "This is a quick look. Keep these sizes to run all checks."), "clock")
                } else {
                    if report.problems.isEmpty {
                        line(report.parts.count > 1 ? String(localized: "Closed, valid solids that do not run into each other.") : String(localized: "A closed, valid solid."), "checkmark.circle")
                    }
                    ForEach(Array(report.measures.enumerated()), id: \.offset) { _, measure in
                        line("\(measure.label): \(HubBuildText.number(measure.value)) mm", measure.ok ? "checkmark.circle" : "exclamationmark.triangle")
                    }
                    ForEach(Array((report.problems + report.warnings).enumerated()), id: \.offset) { _, text in line(text, "exclamationmark.triangle") }
                }
                ForEach(Array(report.guesses.enumerated()), id: \.offset) { _, text in line(text, "questionmark.circle") }
                Text("Strength was not calculated. Test it before you rely on it.").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func line(_ text: String, _ icon: String) -> some View {
        Label { Text(text) } icon: { Image(systemName: icon) }.font(.subheadline)
    }

    // MARK: Building it

    private func steps(_ steps: [String]) -> some View {
        tile("Build steps", "list.number") {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text("\(index + 1)").font(.subheadline.weight(.bold).monospacedDigit()).foregroundStyle(HubWorkspacePalette.accent).frame(minWidth: 18)
                        Text(step)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func lists(_ report: HubBuildReport) -> some View {
        tile("What you need", "bag") {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(report.cut.enumerated()), id: \.offset) { _, cut in
                    amount(cut.count, cut.names.joined(separator: ", "), [HubBuildText.size(cut.size), cut.material].filter { !$0.isEmpty }.joined(separator: ", "))
                }
                ForEach(Array(report.buy.enumerated()), id: \.offset) { _, item in amount(item.count, item.name, item.note) }
            }
        }
    }

    private func amount(_ count: Int, _ name: String, _ note: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(count) ×").font(.body.monospacedDigit().weight(.semibold))
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                if !note.isEmpty { Text(note).font(.footnote).foregroundStyle(.secondary) }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func tile<Content: View>(_ title: LocalizedStringKey, _ icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HubTileLabel(title: title, icon: icon)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .hubTile()
    }
}

/// Every version, newest first; choosing one brings it back.
@MainActor
struct HubBuildVersions: View {
    @ObservedObject var page: HubBuildPage
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        HubNavigation {
            HubList {
                ForEach(Array((page.build?.versions ?? []).reversed())) { version in
                    Button { page.use(version.n); dismiss() } label: { row(version) }
                        .buttonStyle(.plain)
                        .disabled(page.busy || page.working)
                }
            }
            .navigationTitle("Versions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .hubPanelSize()
    }

    private func row(_ version: HubBuild.Version) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(version.title)
                if !version.reason.isEmpty { Text(version.reason).font(.subheadline).foregroundStyle(.secondary) }
                Text(version.date.formatted(date: .abbreviated, time: .shortened)).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer()
            if version.n == page.build?.current { Image(systemName: "checkmark").foregroundStyle(HubWorkspacePalette.accent).accessibilityLabel("In use") }
        }
        .contentShape(Rectangle())
    }
}

/// Exported files in a temporary folder that goes away with the share sheet.
final class HubBuildFiles: Identifiable {
    let id = UUID()
    let urls: [URL]
    private let folder: URL

    /// Files carry the build's name, so they can be told apart later.
    init?(_ files: [(name: String, data: Data)], title: String) {
        guard !files.isEmpty else { return nil }
        let place = FileManager.default.temporaryDirectory.appendingPathComponent("hub-build-" + UUID().uuidString, isDirectory: true)
        let safe = title.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: "-")
        var made: [URL] = []
        do {
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
            for file in files {
                let name = file.name as NSString, base = name.deletingPathExtension
                let label = [safe, ["print", "model"].contains(base) ? "" : base].filter { !$0.isEmpty }.joined(separator: "-")
                let url = place.appendingPathComponent((label.isEmpty ? "Build" : label) + "." + name.pathExtension)
                try file.data.write(to: url, options: .completeFileProtection)
                made.append(url)
            }
        } catch {
            try? FileManager.default.removeItem(at: place)
            return nil
        }
        folder = place
        urls = made
    }

    deinit { try? FileManager.default.removeItem(at: folder) }
}

struct HubBuildShareSheet: UIViewControllerRepresentable {
    let files: HubBuildFiles
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: files.urls, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in dismiss() }
        return controller
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
