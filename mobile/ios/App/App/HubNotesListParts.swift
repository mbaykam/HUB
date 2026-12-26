import SwiftUI
import HubNative

/// The folders beside each other, so another one is a single tap away.
struct HubNoteFolderNames: View {
    let folders: [String]
    @Binding var selected: HubNotesFolder

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 20) {
                name(.all, String(localized: "All"))
                ForEach(folders, id: \.self) { name(.folder($0), $0) }
            }
        }
    }

    private func name(_ folder: HubNotesFolder, _ title: String) -> some View {
        Button { selected = folder } label: {
            Text(verbatim: title).font(.body.weight(selected == folder ? .semibold : .regular)).lineLimit(1)
                .foregroundStyle(selected == folder ? Color.white : HubWorkspacePalette.muted)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.hub)
        .accessibilityAddTraits(selected == folder ? .isSelected : [])
    }
}

extension HubNotesGroup {
    var title: String {
        switch id {
        case .today: return String(localized: "Today")
        case .yesterday: return String(localized: "Yesterday")
        case .week: return String(localized: "Previous 7 Days")
        case .thirtyDays: return String(localized: "Previous 30 Days")
        case .month(let month):
            let names = Calendar.current.standaloneMonthSymbols
            return names.indices.contains(month - 1) ? names[month - 1] : ""
        case .year(let year): return String(year)
        }
    }
}

/// The first picture of a note, small, at the end of its row.
@MainActor
struct HubNoteThumbnail: View {
    let summary: HubNoteSummary
    let library: HubNotesLibrary?
    let api: () -> HubConversationAPI?
    @State private var picture: UIImage?

    var body: some View {
        Group {
            if let picture {
                Image(uiImage: picture).resizable().scaledToFill().frame(width: 52, height: 52)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .accessibilityHidden(true)
            }
        }
        .task(id: summary.version) {
            guard let body = await library?.cachedNote(summary.id)?.body,
                  let path = HubNoteMarkdown.parse(body).compactMap({ $0.object.flatMap(HubNoteMarkdown.image) }).first?.path,
                  let data = await library?.attachment(path, api: api()) else { return }
            picture = await Task.detached(priority: .utility) { HubNotePreviewCard.thumbnail(data) }.value
        }
    }
}
