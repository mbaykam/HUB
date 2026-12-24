import SwiftUI
import UIKit
import HubNative
import UniformTypeIdentifiers
import PhotosUI
import AVFoundation
import ImageIO

/// An email the assistant wrote. Opening it hands it to the user's mail app,
/// where only the user's own tap sends it.
struct HubMailDraftCard: View {
    let draft: HubMailState.Draft
    let dismiss: () -> Void
    @Environment(\.openURL) private var openURL
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Email draft · not sent", systemImage: "envelope")
                .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            if let from = draft.from { Text("From: \(from) · choose it in your mail app").font(.footnote).foregroundStyle(.secondary) }
            Text("To: \(draft.to)").font(.footnote)
            if !draft.cc.isEmpty { Text("Cc: \(draft.cc)").font(.footnote) }
            Text(draft.subject).font(.subheadline.weight(.semibold))
            Text(draft.body).font(.footnote).lineLimit(expanded ? nil : 4)
                .onTapGesture { withAnimation { expanded.toggle() } }
            HStack {
                Button {
                    if let url = URL(string: draft.mailto) { openURL(url) }
                } label: {
                    Label("Open in Mail", systemImage: "paperplane").frame(minHeight: 36)
                }
                .hubGlassButton(prominent: true)
                .accessibilityHint("Opens the email in your mail app. It is sent only if you tap Send there.")
                Spacer()
                Button("Dismiss", action: dismiss).font(.footnote).frame(minHeight: 36)
            }
        }
        .padding(12)
        .background(HubWorkspacePalette.border.opacity(0.07), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityIdentifier("hub.chat.mailDraft.\(draft.id)")
    }
}

/// Each model's speed as measured on this phone: how long until the first
/// words arrive, and how fast it writes after that.
struct HubModelSpeedView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var speed = HubModelSpeed.load()
    var pushed = false

    var body: some View {
        HubNavigation(pushed: pushed) {
            HubList {
                let summaries = speed.summaries
                if summaries.isEmpty {
                    Text("Send a few messages and each model's speed appears here.").foregroundStyle(.secondary)
                }
                ForEach(summaries) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(item.model).font(.headline)
                        HStack(spacing: 18) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(String(format: "%.1f s", item.firstToken)).font(.title3.weight(.semibold)).monospacedDigit()
                                Text("First words").font(.caption).foregroundStyle(.secondary)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.tokensPerSecond.map { String(format: "%.0f", $0) } ?? "–").font(.title3.weight(.semibold)).monospacedDigit()
                                Text("Tokens / second").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("\(item.count) replies").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
                Section {
                } footer: {
                    Text("Measured on this phone from the last 20 replies of each model: the wait includes the network and any tools the model used before writing. Typical values, not a benchmark.").foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Model speed")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { if !pushed { Button("Done") { dismiss() } } } }
        }
    }
}

/// HUB asked to see the user's screen or camera. iOS lets only the user start
/// a share, so the card starts the call and says where to tap.
struct HubShareRequestCard: View {
    let camera: Bool
    let reason: String
    let start: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(camera ? "HUB asks to see your camera" : "HUB asks to see your screen",
                  systemImage: camera ? "camera" : "rectangle.on.rectangle")
                .font(.subheadline.weight(.semibold))
            if !reason.isEmpty { Text(reason).font(.subheadline).foregroundStyle(.secondary) }
            Button(action: start) {
                Label(camera ? "Share camera" : "Share screen", systemImage: camera ? "camera.fill" : "rectangle.on.rectangle")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 40)
            }
            .hubGlassButton(prominent: true)
            Text("Starts a call in this chat and opens sharing.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(14)
        .background(HubWorkspacePalette.panel, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hub.chat.shareRequest")
    }
}

/// A question HUB asked with tap-to-answer options, shown above the message
/// box. A tap sends the option as the user's message; Other opens the
/// keyboard for a different answer.
struct HubChoiceBar: View {
    let choice: HubChatChoice
    var writing = false
    let answer: (String) -> Void
    let other: () -> Void
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "questionmark.bubble.fill").foregroundStyle(HubWorkspacePalette.accent)
                Text(choice.question).font(.subheadline.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button(action: dismiss) {
                    Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                        .frame(width: 32, height: 32)
                }
                .accessibilityLabel("Hide question")
            }
            let details = choice.options.compactMap { option in option.detail.map { "\(option.label): \($0)" } }
            if !details.isEmpty {
                Text(details.joined(separator: "\n")).font(.caption).foregroundStyle(.secondary)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(choice.options.enumerated()), id: \.offset) { index, option in
                        Button { answer(option.label) } label: {
                            Text(option.label).font(.subheadline.weight(.semibold)).lineLimit(1)
                                .padding(.horizontal, 16).frame(minHeight: 40)
                        }
                        .hubGlassButton(prominent: index == 0)
                        .accessibilityIdentifier("hub.chat.choice.\(index)")
                    }
                    if choice.other {
                        Button(action: other) {
                            Label("Other", systemImage: "keyboard").font(.subheadline).lineLimit(1)
                                .padding(.horizontal, 14).frame(minHeight: 40)
                        }
                        .hubGlassButton(prominent: writing)
                        .accessibilityIdentifier("hub.chat.choice.other")
                    }
                }
            }
            if writing {
                Text("Type your answer below and send it.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(HubWorkspacePalette.panel, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(HubWorkspacePalette.accent.opacity(0.25)))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hub.chat.choice")
    }
}

/// HUB found the earlier chat the user was talking about.
struct HubEarlierChatCard: View {
    let title: String
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                Image(systemName: "arrow.uturn.backward.circle.fill").font(.title2).foregroundStyle(HubWorkspacePalette.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Continue in the earlier chat").font(.caption).foregroundStyle(.secondary)
                    Text(title).font(.subheadline.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(.secondary)
            }
            .padding(14)
            .background(HubWorkspacePalette.panel, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("hub.chat.earlierChat")
    }
}

/// The web pages behind a reply: which sites were read, how long it took and
/// roughly what it cost. Tap to see every page with its link and the searches.
struct HubWebSourcesView: View {
    let web: HubWebSources
    @State private var open = false
    @Environment(\.openURL) private var openURL

    private var sites: [String] {
        var seen: Set<String> = []
        return web.sources.map(\.site).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { withAnimation(.easeInOut(duration: 0.2)) { open.toggle() } } label: {
                HStack(spacing: 8) {
                    HStack(spacing: -6) {
                        ForEach(Array(sites.prefix(4)), id: \.self) { site in
                            Text(String(site.prefix(1)).uppercased())
                                .font(.caption2.weight(.bold))
                                .frame(width: 20, height: 20)
                                .background(Circle().fill(HubWorkspacePalette.accent.opacity(0.22)))
                                .overlay(Circle().strokeBorder(Color(.systemBackground), lineWidth: 1.5))
                        }
                    }
                    Text(headline).font(.footnote.weight(.medium)).lineLimit(1)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
                        .rotationEffect(.degrees(open ? 180 : 0))
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(Capsule().fill(Color.secondary.opacity(0.1)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Sources: \(web.summary)")
            .accessibilityIdentifier("hub.chat.sources")
            if open {
                VStack(alignment: .leading, spacing: 10) {
                    Text(web.summary).font(.caption).foregroundStyle(.secondary)
                    ForEach(web.sources) { source in
                        Button {
                            if let url = URL(string: source.url) { openURL(url) }
                        } label: {
                            HStack(alignment: .top, spacing: 8) {
                                Text("\(source.n)").font(.caption.monospacedDigit().weight(.semibold))
                                    .frame(width: 18, alignment: .trailing).foregroundStyle(.secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(source.title.isEmpty ? source.site : source.title).font(.subheadline).lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                    Text(source.site).font(.caption).foregroundStyle(HubWorkspacePalette.accent)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(.tertiary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    if !web.queries.isEmpty {
                        Text("Searched: " + web.queries.map { "\u{201C}\($0)\u{201D}" }.joined(separator: ", "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.secondary.opacity(0.07)))
                .transition(.opacity)
            }
        }
    }

    private var headline: String {
        var parts = [web.search == true ? "\(web.sources.count) results" : "\(sites.count) \(sites.count == 1 ? "site" : "sites")"]
        if web.elapsedMs > 0 { parts.append(HubWebSources.seconds(web.elapsedMs)) }
        if web.tokens > 0 { parts.append("~\(HubWebSources.tokenCount(web.tokens)) tokens") }
        return parts.joined(separator: " · ")
    }
}
