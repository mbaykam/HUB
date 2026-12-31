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
        var controls: [String: String] = [:]
        for entry in HubModelSwitch.tidy(entries) {
            if let seen = entry.controls { controls = seen }
            if let change = entry.switched {
                steps.append(Step(id: entry.sequence, kind: .retry, title: "\(change.to) took over", rawName: nil,
                                  detail: [change.reason() + ".", entry.detail].compactMap { $0 }.joined(separator: "\n"), result: nil, failed: false))
                continue
            }
            switch entry.title {
            case "Neither model answered":
                steps.append(Step(id: entry.sequence, kind: .retry, title: "The second model did not answer either", rawName: nil, detail: entry.detail, result: nil, failed: false))
            case "Tool result", "Tool failed":
                // Several tools can run at once, so the result goes to the call it names.
                let open = { (step: Step) in step.kind == .tool && step.result == nil }
                let named = entry.callID.flatMap { id in steps.lastIndex { open($0) && $0.callID == id } }
                if let index = named ?? steps.lastIndex(where: { open($0) && ($0.callID == nil || entry.callID == nil) }) {
                    let call = steps[index]
                    // A computer step says itself what it did, in plain words.
                    let onPC = HubComputerWords.isStep(call.rawName)
                    steps[index] = Step(id: call.id, kind: .tool, title: onPC && !entry.failed ? entry.detail.map(HubComputerWords.done) ?? call.title : call.title,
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
                let doing = HubComputerWords.doing(entry.title, arguments: entry.detail, controls: controls)
                steps.append(Step(id: entry.sequence, kind: .tool, title: doing ?? HubLiveSteps.describe(tool: entry.title), rawName: entry.title,
                                  detail: doing == nil ? entry.detail : nil, result: nil, failed: entry.failed, callID: entry.callID))
            }
        }
        // Context refreshes are noise once there are real steps.
        return steps.count > 3 ? steps.filter { $0.kind != .context } : steps
    }
}

/// Which model did this and what it used, in one quiet line.
struct HubTrajectorySummary: View {
    let turns: [HubTrajectory.Turn]
    let model: String?

    var body: some View {
        let tokens = turns.reduce(0) { $0 + ($1.usage.map { $0.input + $0.output } ?? 0) }
        let line = [model, tokens > 0 ? HubChatModels.tokens(tokens) + " tokens" : nil].compactMap { $0 }.joined(separator: " · ")
        if !line.isEmpty { Text(line).font(.footnote).foregroundStyle(.secondary).lineLimit(1) }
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
        .hubTile(padding: 14)
    }

    private func icon(_ step: HubTrajectory.Step) -> (String, Color) {
        if step.failed { return ("exclamationmark.circle.fill", HubTint.warm) }
        switch step.kind {
        case .tool: return (step.result == nil && running ? "circle.dotted" : "checkmark.circle.fill", HubWorkspacePalette.accent)
        case .thinking: return ("brain", .secondary)
        case .instructions: return ("doc.text", .secondary)
        case .context: return ("arrow.triangle.2.circlepath", .secondary)
        case .retry: return ("arrow.clockwise", HubTint.warm)
        case .command: return ("terminal", .secondary)
        case .failure: return ("xmark.octagon.fill", HubTint.down)
        }
    }

    private func stepRow(_ step: HubTrajectory.Step, last: Bool) -> some View {
        let open = expanded.contains(step.id)
        let (symbol, tint) = icon(step)
        // Why it failed is always in sight; it is not worth a tap.
        let reason = step.failed ? step.kind == .tool ? step.result : step.detail : nil
        let result = step.failed || step.result == "Done" ? nil : step.result
        let detail = step.failed && step.kind != .tool ? nil : step.detail
        let hasDetail = detail?.isEmpty == false || result?.isEmpty == false
        return HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 0) {
                Group {
                    if step.kind == .tool, !step.failed, step.result == nil, running { ProgressView().controlSize(.small).tint(tint) }
                    else { Image(systemName: symbol).font(.footnote).foregroundStyle(tint) }
                }
                .frame(width: 18, height: 18)
                if !last { Rectangle().fill(HubWorkspacePalette.border.opacity(0.12)).frame(width: 1.5).frame(maxHeight: .infinity) }
            }
            VStack(alignment: .leading, spacing: 3) {
                Button {
                    guard hasDetail else { return }
                    if open { expanded.remove(step.id) } else { expanded.insert(step.id) }
                } label: {
                    HStack(spacing: 6) {
                        Text(step.failed && step.kind == .tool ? String(localized: "\(step.title): did not work") : step.title)
                            .font(.footnote.weight(step.kind == .tool ? .semibold : .regular))
                            .foregroundStyle(Color.primary).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        if hasDetail { Image(systemName: open ? "chevron.up" : "chevron.down").font(.caption2).foregroundStyle(.secondary) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.hub)
                if let reason, !reason.isEmpty, reason != "Failed" {
                    Text(reason).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
                if let photo = step.photo, let picture {
                    HubChatImageView(name: step.title) { try await picture(photo) }
                }
                if open {
                    if let detail, !detail.isEmpty {
                        Text(detail.count > 4000 ? String(detail.prefix(4000)) + "…" : detail)
                            .font(.caption.monospaced()).textSelection(.enabled)
                            .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                            .background(HubWorkspacePalette.border.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                    }
                    if let result, !result.isEmpty {
                        Text(result).font(.caption.monospaced()).foregroundStyle(Color.secondary).textSelection(.enabled)
                    }
                }
            }
            .padding(.bottom, last ? 0 : 10)
        }
    }
}
