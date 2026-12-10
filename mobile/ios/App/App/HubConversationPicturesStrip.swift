import SwiftUI
import UIKit
import HubNative
import UniformTypeIdentifiers

/// The pictures that belong with a Knowledge record: photos shared in its
/// chats and screenshots HUB took there, side by side. Each opens full size.
struct HubConversationPicturesStrip: View {
    let api: HubConversationAPI
    let sessionIDs: [String]
    private struct Picture: Identifiable {
        enum Source { case photo(HubChatMessage.Photo), screenshot(HubChatScreenshot), web(URL) }
        let id: String
        let session: String
        let source: Source
    }
    @State private var pictures: [Picture] = []

    var body: some View {
        Group {
            if !pictures.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Pictures · \(pictures.count)").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(pictures) { picture in
                                Group {
                                    switch picture.source {
                                    case .photo(let photo):
                                        HubChatImageView(name: photo.name ?? "Photo", canSave: true) {
                                            try await api.chatPhoto(sessionID: picture.session, photo: photo)
                                        }
                                    case .screenshot(let shot):
                                        HubChatImageView(name: shot.name, canSave: true) {
                                            try await api.chatScreenshot(sessionID: picture.session, id: shot.id)
                                        }
                                    case .web(let url):
                                        AsyncImage(url: url) { phase in
                                            if let image = phase.image { image.resizable().scaledToFill() }
                                            else if phase.error != nil { Image(systemName: "photo").foregroundStyle(.secondary) }
                                            else { ProgressView() }
                                        }
                                        .background(HubWorkspacePalette.panel)
                                    }
                                }
                                .frame(width: 220, height: 165)
                                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            }
                        }
                    }
                }
                .accessibilityIdentifier("hub.knowledge.pictures")
            }
        }
        .task(id: sessionIDs) {
            var found: [Picture] = []
            for session in sessionIDs.prefix(5) {
                guard let artifacts = try? await api.chatArtifacts(sessionID: session), !Task.isCancelled else { continue }
                found += (artifacts.photos ?? []).map { Picture(id: session + "/" + $0.attachmentId, session: session, source: .photo($0)) }
                found += artifacts.screenshots.map { Picture(id: session + "/" + $0.id, session: session, source: .screenshot($0)) }
                found += (artifacts.imageLinks ?? []).compactMap { link in URL(string: link.url).map { Picture(id: session + "/" + link.url, session: session, source: .web($0)) } }
            }
            if !Task.isCancelled { pictures = Array(found.prefix(30)) }
        }
    }
}
