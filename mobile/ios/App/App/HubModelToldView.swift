import SwiftUI
import HubNative

/// What the assistant is told before a chat, part by part, with its size.
struct HubModelToldView: View {
    let told: HubModelTold

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("About \(told.instructionTokens.formatted()) tokens of instructions and \(told.toolTokens.formatted()) for \(told.toolCount) tools.")
                .font(.subheadline).foregroundStyle(.secondary)
            ForEach(told.parts) { part in
                DisclosureGroup {
                    Text(part.text).font(.footnote).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 6)
                } label: {
                    HStack {
                        Text(part.title.isEmpty ? String(localized: "Start") : part.title).font(.subheadline.weight(.medium))
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 8)
                        Text("\(HubModelTold.tokens(part.text.count).formatted())").font(.footnote).foregroundStyle(.secondary).monospacedDigit()
                            .accessibilityLabel("\(HubModelTold.tokens(part.text.count)) tokens")
                    }
                    .frame(minHeight: 36)
                }
                .padding(.horizontal, 14).padding(.vertical, 6)
                .background(HubWorkspacePalette.panel, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
        .accessibilityIdentifier("hub.model.told")
    }
}
