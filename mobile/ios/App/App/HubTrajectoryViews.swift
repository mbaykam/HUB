import SwiftUI
import UIKit
import HubNative
import UniformTypeIdentifiers
import PhotosUI
import AVFoundation
import ImageIO

/// The Trajectory tab: what happened in each turn, in order.
enum HubTrajectory {
    struct Step: Identifiable {
        enum Kind { case tool, thinking, instructions, context, retry, command, failure }
        let id: Int
        let kind: Kind
        let title: String
        let rawName: String?
        let detail: String?
        let result: String?
        let failed: Bool
        var callID: String? = nil
        /// What the model saw after this step.
        var photo: HubChatMessage.Photo? = nil
    }

    struct Turn: Identifiable {
        let id: Int
        let number: Int
        let prompt: String?
        let reply: String?
        let steps: [Step]
        let usage: HubChatTurnUsage?
        var toolCount: Int { steps.filter { $0.kind == .tool }.count }
        var failures: Int { steps.filter(\.failed).count }
    }

    static func turns(messages: [HubChatMessage], activity: [HubChatActivity], usage: [Int: HubChatTurnUsage]) -> [Turn] {
        let asks = messages.compactMap { message -> (seq: Int, message: HubChatMessage)? in
            guard message.role == "user", let seq = Int(message.id) else { return nil }
            return (seq, message)
        }.sorted { $0.seq < $1.seq }
        guard !asks.isEmpty || !activity.isEmpty else { return [] }
        let starts = asks.map(\.seq)
        func owner(_ sequence: Int) -> Int { starts.last { $0 < sequence } ?? 0 }
        let grouped = Dictionary(grouping: activity.sorted { $0.sequence < $1.sequence }) { owner($0.sequence) }
        let keys = Set(starts).union(grouped.keys).sorted()
        return keys.enumerated().map { index, key in
            let ask = asks.first { $0.seq == key }?.message
            let next = starts.first { $0 > key } ?? Int.max
            let reply = messages.last {
                $0.role == "assistant" && (Int($0.id).map { $0 > key && $0 < next } ?? ($0.turn != nil && $0.turn == ask?.turn))
            }?.text
            return Turn(id: key, number: index + 1, prompt: ask?.text, reply: reply, steps: steps(grouped[key] ?? []),
                        usage: ask?.turn.flatMap { usage[$0] })
        }
    }

    /// Pairs each tool call with its result and names it in plain words.
    static func steps(_ entries: [HubChatActivity]) -> [Step] {
        var steps: [Step] = []
        for entry in entries {
            switch entry.title {
            case "Tool result", "Tool failed":
                // Several tools can run at once, so the result goes to the call it names.
                let open = { (step: Step) in step.kind == .tool && step.result == nil }
                let named = entry.callID.flatMap { id in steps.lastIndex { open($0) && $0.callID == id } }
                if let index = named ?? steps.lastIndex(where: { open($0) && ($0.callID == nil || entry.callID == nil) }) {
                    let call = steps[index]
                    // A computer step says itself what it did, in plain words.
                    let onPC = call.rawName?.hasPrefix("hub_desktop_") == true
                    steps[index] = Step(id: call.id, kind: .tool, title: onPC && !entry.failed ? entry.detail ?? call.title : call.title,
                                        rawName: call.rawName, detail: call.detail,
                                        result: (onPC && !entry.failed ? nil : entry.detail) ?? (entry.title == "Tool failed" ? "Failed" : "Done"),
                                        failed: entry.title == "Tool failed" || entry.failed, callID: call.callID, photo: entry.photo)
                }
            case "System prompt":
                steps.append(Step(id: entry.sequence, kind: .instructions, title: "Instructions sent to the model", rawName: nil, detail: entry.detail, result: nil, failed: false))
            case "Context updated":
                steps.append(Step(id: entry.sequence, kind: .context, title: "Context refreshed", rawName: nil, detail: nil, result: nil, failed: false))
            case "Waiting to retry model request", "Retrying model request":
                steps.append(Step(id: entry.sequence, kind: .retry, title: entry.title == "Retrying model request" ? "Retried the model" : "Model busy; waiting to retry", rawName: nil, detail: entry.detail, result: nil, failed: false))
            case "Command started", "Command finished", "Command failed":
                steps.append(Step(id: entry.sequence, kind: .command, title: entry.title, rawName: nil, detail: entry.detail, result: nil, failed: entry.failed))
            case HubChatActivity.thinkingTitle:
                steps.append(Step(id: entry.sequence, kind: .thinking, title: "Thought it through", rawName: nil, detail: entry.detail, result: nil, failed: false))
            case "This turn failed":
                steps.append(Step(id: entry.sequence, kind: .failure, title: "This one failed", rawName: nil, detail: entry.detail, result: nil, failed: true))
            default:
                let title = entry.title == "hub_desktop_look" ? "Looking at the PC screen" : entry.title == "hub_desktop_act" ? "Using the PC" : HubLiveSteps.describe(tool: entry.title)
                steps.append(Step(id: entry.sequence, kind: .tool, title: title, rawName: entry.title, detail: entry.detail, result: nil, failed: entry.failed, callID: entry.callID))
            }
        }
        // Context refreshes are noise once there are real steps.
        return steps.count > 3 ? steps.filter { $0.kind != .context } : steps
    }
}

struct HubTrajectorySummary: View {
    let turns: [HubTrajectory.Turn]
    let model: String?

    var body: some View {
        let tools = turns.reduce(0) { $0 + $1.toolCount }
        let failures = turns.reduce(0) { $0 + $1.failures }
        let tokens = turns.reduce(0) { $0 + ($1.usage.map { $0.input + $0.output } ?? 0) }
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                stat("\(turns.count)", turns.count == 1 ? "message" : "messages")
                stat("\(tools)", tools == 1 ? "step" : "steps")
                stat("\(failures)", "failed", warn: failures > 0)
                if tokens > 0 { stat(HubChatModels.tokens(tokens), "tokens") }
            }
            if let model { Text(model).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
        }
        .padding(.bottom, 4)
    }

    private func stat(_ value: String, _ label: String, warn: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.headline).foregroundStyle(warn ? Color.orange : Color.primary)
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HubWorkspacePalette.border.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

struct HubTrajectoryTurnCard: View {
    let turn: HubTrajectory.Turn
    let running: Bool
    /// Loads a step's picture. Without it, steps show their text only.
    var picture: ((HubChatMessage.Photo) async throws -> Data)? = nil
    @State private var expanded: Set<Int> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Message \(turn.number)").font(.caption.weight(.semibold)).foregroundStyle(HubWorkspacePalette.accent)
                Spacer()
                Group {
                    if running { Text("Working…") }
                    else {
                        Text([turn.toolCount > 0 ? turn.toolCount == 1 ? "1 step" : "\(turn.toolCount) steps" : nil,
                              turn.usage.map { HubChatModels.tokens($0.input + $0.output) + " tokens" }]
                            .compactMap { $0 }.joined(separator: " · "))
                    }
                }
                .font(.caption2).foregroundStyle(.secondary)
            }
            if let prompt = turn.prompt, !prompt.isEmpty {
                Text(prompt).font(.subheadline.weight(.medium)).lineLimit(3)
            }
            if !turn.steps.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(turn.steps.enumerated()), id: \.element.id) { index, step in
                        stepRow(step, last: index == turn.steps.count - 1)
                    }
                }
            }
            if let reply = turn.reply, !reply.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "text.bubble").font(.caption).foregroundStyle(.secondary)
                    Text(reply).font(.footnote).foregroundStyle(.secondary).lineLimit(3)
                }
            }
        }
        .padding(12)
        .background(HubWorkspacePalette.panel, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(HubWorkspacePalette.border.opacity(0.06)))
    }

    private func icon(_ step: HubTrajectory.Step) -> (String, Color) {
        if step.failed { return ("exclamationmark.circle.fill", .orange) }
        switch step.kind {
        case .tool: return (step.result == nil && running ? "circle.dotted" : "checkmark.circle.fill", HubWorkspacePalette.accent)
        case .thinking: return ("brain", .secondary)
        case .instructions: return ("doc.text", .secondary)
        case .context: return ("arrow.triangle.2.circlepath", .secondary)
        case .retry: return ("arrow.clockwise", .orange)
        case .command: return ("terminal", .secondary)
        case .failure: return ("xmark.octagon.fill", .red)
        }
    }

    private func stepRow(_ step: HubTrajectory.Step, last: Bool) -> some View {
        let open = expanded.contains(step.id)
        let (symbol, tint) = icon(step)
        let hasDetail = (step.detail?.isEmpty == false) || (step.result?.isEmpty == false)
        return HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 0) {
                Image(systemName: symbol).font(.footnote).foregroundStyle(tint).frame(width: 18, height: 18)
                if !last { Rectangle().fill(HubWorkspacePalette.border.opacity(0.12)).frame(width: 1.5).frame(maxHeight: .infinity) }
            }
            VStack(alignment: .leading, spacing: 3) {
                Button {
                    guard hasDetail else { return }
                    if open { expanded.remove(step.id) } else { expanded.insert(step.id) }
                } label: {
                    HStack(spacing: 6) {
                        Text(step.title).font(.footnote.weight(step.kind == .tool ? .semibold : .regular))
                            .foregroundStyle(step.failed ? Color.orange : Color.primary)
                        if let raw = step.rawName, raw != step.title {
                            Text(raw).font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        if hasDetail { Image(systemName: open ? "chevron.up" : "chevron.down").font(.caption2).foregroundStyle(.secondary) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if let photo = step.photo, let picture {
                    HubChatImageView(name: step.title) { try await picture(photo) }
                }
                if open {
                    if let detail = step.detail, !detail.isEmpty {
                        Text(detail.count > 4000 ? String(detail.prefix(4000)) + "…" : detail)
                            .font(.caption.monospaced()).textSelection(.enabled)
                            .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                            .background(HubWorkspacePalette.border.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                    }
                    if let result = step.result, !result.isEmpty, result != "Done" {
                        Text(result).font(.caption.monospaced()).foregroundStyle(step.failed ? Color.orange : Color.secondary).textSelection(.enabled)
                    }
                }
            }
            .padding(.bottom, last ? 0 : 10)
        }
    }
}
