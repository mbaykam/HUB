import SwiftUI
import UIKit
import HubNative

/// Copy what is selected on the PC to the iPhone, and type the iPhone's copied
/// text into the PC: one tap each, while in control.
@MainActor
struct HubLiveClipboardButtons: View {
    let link: HubLiveScreenLink
    let say: (String) -> Void
    @State private var busy = false

    var body: some View {
        HStack(spacing: 8) {
            Button { copy() } label: { Image(systemName: "doc.on.doc").font(.headline).frame(width: 44, height: 44) }
                .buttonStyle(.hub)
                .hubGlassCircle()
                .accessibilityLabel("Copy from the PC")
                .accessibilityHint("Copies what is selected there to your iPhone")
                .accessibilityIdentifier("hub.live.copy")
            pasteButton
        }
        .disabled(busy)
    }

    @ViewBuilder private var pasteButton: some View {
        if #available(iOS 16.0, *) {
            // The system's own button: iOS does not ask each time.
            PasteButton(payloadType: String.self) { texts in
                let text = texts.joined(separator: "\n")
                Task { @MainActor in paste(text) }
            }
            .labelStyle(.iconOnly)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .tint(Color(white: 0.2))
            .accessibilityLabel("Paste on the PC")
            .accessibilityIdentifier("hub.live.paste")
        } else {
            Button { paste(UIPasteboard.general.string ?? "") } label: { Image(systemName: "doc.on.clipboard").font(.headline).frame(width: 44, height: 44) }
                .buttonStyle(.hub)
                .hubGlassCircle()
                .accessibilityLabel("Paste on the PC")
                .accessibilityIdentifier("hub.live.paste")
        }
    }

    private func copy() {
        work { api in
            // Unlike Ctrl+C this never stops a program in a command window.
            link.send([.keys("ctrl+insert")])
            try await Task.sleep(nanoseconds: 400_000_000)
            let value = try await api.pcClipboard()
            guard !value.text.isEmpty else { return String(localized: "Nothing was copied. Select some text on the PC first.") }
            UIPasteboard.general.string = value.text
            return value.cut ? String(localized: "Copied the first part; the rest is too long.") : String(localized: "Copied to your iPhone: \(HubPCClipboard.glimpse(value.text))")
        }
    }

    private func paste(_ text: String) {
        guard !text.isEmpty else { say(String(localized: "There is no copied text on your iPhone.")); return }
        work { api in
            try await api.setPCClipboard(text)
            link.send([.keys("ctrl+v")])
            return String(localized: "Pasted: \(HubPCClipboard.glimpse(text))")
        }
    }

    private func work(_ job: @escaping (HubConversationAPI) async throws -> String) {
        guard !busy, let api = link.api else { return }
        busy = true
        Task {
            defer { busy = false }
            do { say(try await job(api)) } catch { say(HubPCTransfers.words(error)) }
        }
    }
}
