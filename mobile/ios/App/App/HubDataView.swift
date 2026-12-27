import SwiftUI
import HubNative

/// What the Data tab holds, each in its own part.
enum HubDataSection: String, CaseIterable {
    case notes, apps, models, files

    static let key = "hub.data.section"
    var title: LocalizedStringKey {
        switch self {
        case .notes: return "Notes"
        case .apps: return "Apps"
        case .models: return "3D"
        case .files: return "Files"
        }
    }
}

extension HubHomeView {
    /// Opens the Data tab on its notes.
    func openNotes() {
        UserDefaults.standard.set(HubDataSection.notes.rawValue, forKey: HubDataSection.key)
        tab = .data
    }

    var dataTab: some View {
        HubDataView { section, current in
            let visible = tab == .data && uncovered && current, api = connectedAPI == nil ? nil : chatAPI()
            switch section {
            case .notes: HubNotesView(model: notesModel, visible: visible, searching: $todoFocused) { noteOpen = $0 }
            case .apps: appsPage(visible: visible)
            case .models:
                if let api { HubBuildsView(api: api, embedded: true, visible: visible) } else { waiting("3D models") }
            case .files:
                if let api { HubSavedFilesView(api: api, visible: visible, typing: $todoFocused, openChat: openChat, ask: { file in
                        HubAttachmentTools.shared.bring(file)
                        newChat()
                    }) } else { waiting("Files") }
            }
        }
    }

    private func waiting(_ title: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            HubTabTitle(title: Text(title)) { EmptyView() }
            connectionRow
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
    }
}

/// The parts of Data on top, the chosen one below: tap a name or swipe
/// sideways. It remembers the last one.
struct HubDataView<Content: View>: View {
    /// The second value is true for the part that is open; its neighbours wait beside it.
    @ViewBuilder let content: (HubDataSection, Bool) -> Content
    @AppStorage(HubDataSection.key) private var section = HubDataSection.notes
    @Namespace private var selection

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(HubDataSection.allCases, id: \.self) { value in item(value) }
            }
            .padding(4)
            .background(HubWorkspacePalette.border.opacity(0.07), in: Capsule())
            .padding(.horizontal, 16)
            .padding(.top, 8)
            TabView(selection: $section) {
                ForEach(HubDataSection.allCases, id: \.self) { value in
                    content(value, value == section).frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityHidden(value != section)
                        .tag(value)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.82), value: section)
    }

    private func item(_ value: HubDataSection) -> some View {
        let selected = section == value
        return Button {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) { section = value }
        } label: {
            Text(value.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                .foregroundStyle(selected ? Color.primary : Color.secondary)
                .frame(maxWidth: .infinity, minHeight: 40)
                .background {
                    if selected { Capsule().fill(HubWorkspacePalette.border.opacity(0.15)).matchedGeometryEffect(id: "section", in: selection) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.hub)
        .accessibilityIdentifier("hub.data.\(value.rawValue)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
