import SwiftUI
import HubNative

/// How the voice talks: speed, rests and another voice for Turkish.
struct HubVoiceTuning: Equatable {
    /// The engine's own speed.
    static let usual = 1.05

    var speed = usual
    var pauses = 1.0
    var turkishVoice: String?

    init() {}
    init(_ saved: HubCharacterSettings.Character.Speech.Engine) {
        guard saved.engine == "supertonic" else { return }
        speed = saved.speed ?? Self.usual
        pauses = saved.pauses ?? 1
        turkishVoice = saved.turkishVoice
    }
}

/// Change it and hear it at once, before saving.
@MainActor
struct HubVoiceTuningSection: View {
    @Binding var tuning: HubVoiceTuning
    let voice: String
    /// The language a sample is being made in right now.
    let making: String?
    let hear: (String) async -> Void

    private static let voices = (1...5).map { "F\($0)" } + (1...5).map { "M\($0)" }

    var body: some View {
        Section {
            slider("Speed", value: $tuning.speed, in: 0.8...1.4, step: 0.05, low: "tortoise", high: "hare",
                   words: tuning.speed.formatted(.number.precision(.fractionLength(0...2))) + "×")
                .accessibilityIdentifier("hub.speech.speed")
            slider("Pauses", value: $tuning.pauses, in: 0.5...2, step: 0.1, low: "arrow.right.and.line.vertical.and.arrow.left", high: "arrow.left.and.line.vertical.and.arrow.right",
                   words: tuning.pauses.formatted(.percent.precision(.fractionLength(0))))
                .accessibilityIdentifier("hub.speech.pauses")
            Picker("Turkish voice", selection: $tuning.turkishVoice) {
                Text("Same voice").tag(String?.none)
                ForEach(Self.voices.filter { $0 != voice || $0 == tuning.turkishVoice }, id: \.self) { id in
                    Text(HubVoicePickerView.name(id, engine: "supertonic").title).tag(String?.some(id))
                }
            }
            HStack(spacing: 10) {
                sample("English", "en")
                sample("Türkçe", "tr")
                Spacer(minLength: 0)
                if tuning.speed != HubVoiceTuning.usual || tuning.pauses != 1 {
                    Button("Reset") { tuning.speed = HubVoiceTuning.usual; tuning.pauses = 1 }.buttonStyle(.borderless)
                }
            }
        } header: {
            Text("How it talks")
        } footer: {
            Text("Hear it with these settings before you save. The first time takes a few seconds.").foregroundStyle(.secondary)
        }
    }

    private func slider(_ title: LocalizedStringKey, value: Binding<Double>, in range: ClosedRange<Double>, step: Double,
                        low: String, high: String, words: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                Spacer()
                Text(words).foregroundStyle(.secondary).monospacedDigit()
            }
            .accessibilityHidden(true)
            Slider(value: Binding(get: { value.wrappedValue }, set: { value.wrappedValue = ($0 * 100).rounded() / 100 }), in: range, step: step) {
                Text(title)
            } minimumValueLabel: {
                Image(systemName: low).font(.footnote).foregroundStyle(.secondary)
            } maximumValueLabel: {
                Image(systemName: high).font(.footnote).foregroundStyle(.secondary)
            }
            .accessibilityValue(words)
        }
        .padding(.vertical, 4)
    }

    private func sample(_ title: String, _ language: String) -> some View {
        Button { Task { await hear(language) } } label: {
            HStack(spacing: 6) {
                if making == language { ProgressView().controlSize(.small) } else { Image(systemName: "play.fill") }
                Text(title)
            }
            .font(.subheadline)
        }
        .buttonStyle(.bordered)
        .disabled(making != nil)
        .accessibilityLabel("Hear it in \(title)")
        .accessibilityIdentifier("hub.speech.hear.\(language)")
    }
}
