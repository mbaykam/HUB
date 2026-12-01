import AppIntents
import HubNative

@available(iOS 18.0, *)
struct StartHUBVoiceIntent: AudioRecordingIntent {
    static var title: LocalizedStringResource = "Talk to HUB"
    static var description = IntentDescription("Start the configured voice assistant. Connect and allow the microphone in HUB first.")
    static var openAppWhenRun = false
    static var authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed
    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        do {
            try await HubAssistantCoordinator.shared.startFromSystem()
            return .result(dialog: "Your HUB voice assistant is connecting. You can continue speaking when it is ready.")
        } catch HubAssistantCoordinator.ActionError.microphone {
            return .result(dialog: "Open HUB and start Voice once to allow microphone access, then try again.")
        } catch HubAssistantCoordinator.ActionError.signIn {
            return .result(dialog: "Unlock your iPhone, open HUB and connect before trying again.")
        } catch HubVoiceActivity.ActivityError.disabled {
            return .result(dialog: "Enable Live Activities for HUB in iPhone Settings to start voice through Siri.")
        } catch {
            return .result(dialog: "HUB could not start voice. Open the app to check the connection or recover interrupted startup.")
        }
    }
}

@available(iOS 18.0, *)
struct EndHUBVoiceIntent: AudioRecordingIntent {
    static var title: LocalizedStringResource = "End HUB voice"
    static var openAppWhenRun = false
    static var authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed
    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        do {
            if try await HubAssistantCoordinator.shared.endFromSystem() {
                return .result(dialog: "HUB is stopping this iPhone’s voice conversation.")
            }
            return .result(dialog: "There is no active HUB voice conversation owned by this iPhone.")
        } catch {
            return .result(dialog: "Open HUB to check the voice conversation. Another device’s call has not been changed.")
        }
    }
}

/// Holds a message spoken to Siri until HUB is connected and can send it.
@MainActor
final class HubSiriInbox {
    static let shared = HubSiriInbox()
    static let arrived = Notification.Name("HubSiriInboxArrived")
    private(set) var pending: String?

    func submit(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        pending = String(trimmed.prefix(4_000))
        NotificationCenter.default.post(name: Self.arrived, object: nil)
    }

    func take() -> String? {
        defer { pending = nil }
        return pending
    }

    private var voice = false
    private var chat: String?

    /// Siri understood that the user wants to talk: open the voice call.
    func requestVoice() { voice = true; NotificationCenter.default.post(name: Self.arrived, object: nil) }
    /// Siri started a chat the user wants to see.
    func open(chat id: String) { chat = id; NotificationCenter.default.post(name: Self.arrived, object: nil) }
    func takeVoice() -> Bool { defer { voice = false }; return voice }
    func takeChat() -> String? { defer { chat = nil }; return chat }
}

/// "Ask HUB" (or "Ask Vera"): whatever the user says, understood on the PC in
/// plain language. A question or research runs in a new chat and ends with a
/// notification; a note is saved; a chat opens; "let's talk" starts a call.
@available(iOS 18.0, *)
struct AskHUBIntent: AppIntent, ForegroundContinuableIntent {
    static var title: LocalizedStringResource = "Ask HUB"
    static var description = IntentDescription("Ask or research something and get a notification with the answer, take a note, start a chat (Smart, Fast or Unrestricted) or talk, in your own words.")
    static var openAppWhenRun = false
    @Parameter(title: "Request", requestValueDialog: "What should I tell HUB?")
    var message: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let name = HubAssistantName.current
        let api: HubConversationAPI
        do { api = try HubAssistantCoordinator.shared.conversationAPI() } catch {
            return .result(dialog: "Unlock your iPhone, open HUB and connect first.")
        }
        let route: HubSiriRoute
        do { route = try await api.routeSiri(message) } catch {
            // The PC is out of reach: keep the request for when HUB connects.
            HubSiriInbox.shared.submit(message)
            throw needsToContinueInForegroundError("HUB is not reachable from here. I'll send it when HUB connects.")
        }
        do {
            switch route.kind {
            case "call":
                throw needsToContinueInForegroundError("Opening a voice call with \(name).") {
                    HubSiriInbox.shared.requestVoice()
                }
            case "note":
                guard let library = HubNotesLibrary.standard() else { return .result(dialog: "HUB could not open your notes.") }
                await library.write(id: UUID().uuidString.lowercased(), folder: "", body: route.request, pinned: false)
                await library.sync(api)
                return .result(dialog: "Saved to your notes.")
            case "chat":
                let id = try await HubSiriChat.start(api, route: route, send: route.request != message.trimmingCharacters(in: .whitespacesAndNewlines))
                throw needsToContinueInForegroundError("Opening a new chat.") { HubSiriInbox.shared.open(chat: id) }
            default:
                _ = try await HubSiriChat.start(api, route: route, send: true, watch: true)
                return .result(dialog: route.depth == "deep"
                    ? "\(name) is researching that. You'll get a notification when it's ready."
                    : "\(name) is on it. You'll get a notification with the answer.")
            }
        } catch is HubChatSendError {
            return .result(dialog: "HUB could not start that. Open HUB to check the connection.")
        }
    }
}

/// A chat started by Siri: its model (Smart, Fast or Unrestricted when named),
/// the notification promise and the first message.
@MainActor
enum HubSiriChat {
    static func start(_ api: HubConversationAPI, route: HubSiriRoute, send: Bool, watch: Bool = false) async throws -> String {
        let id = try await api.createChat()
        if watch { try await api.watchSiriChat(sessionID: id, depth: route.depth) }
        if let name = route.mode, let mode = HubChatCharacterPicker.Mode(rawValue: name),
           let slots = try? await api.chatCharacters(sessionID: id), let target = slots.characterID(for: mode), !slots.isAnswering(target) {
            _ = try? await api.selectChatCharacter(sessionID: id, id: target, revision: slots.revision)
        }
        let text = route.request.trimmingCharacters(in: .whitespacesAndNewlines)
        if send, !text.isEmpty { try await api.sendChat(text, sessionID: id) }
        return id
    }
}
@available(iOS 18.0, *)
struct HUBVoiceShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartHUBVoiceIntent(), phrases: ["Talk to \(.applicationName)", "Start voice in \(.applicationName)"], shortTitle: "Talk to HUB", systemImageName: "waveform")
        AppShortcut(intent: AskHUBIntent(), phrases: [
            "Ask \(.applicationName)", "Message \(.applicationName)", "Send a message to \(.applicationName)",
            "Tell \(.applicationName)", "Talk with \(.applicationName)", "\(.applicationName) research",
            "Have \(.applicationName) research", "Note with \(.applicationName)", "Start a chat in \(.applicationName)",
            "\(.applicationName) question",
        ], shortTitle: "Ask HUB", systemImageName: "bubble.left.and.text.bubble.right")
        AppShortcut(intent: EndHUBVoiceIntent(), phrases: ["End voice in \(.applicationName)"], shortTitle: "End HUB voice", systemImageName: "stop.circle")
        AppShortcut(intent: HubNewNoteIntent(), phrases: ["New note in \(.applicationName)", "Take a note in \(.applicationName)"], shortTitle: "New Note", systemImageName: "square.and.pencil")
        AppShortcut(intent: HubOpenNotesIntent(), phrases: ["Open my notes in \(.applicationName)", "Show notes in \(.applicationName)"], shortTitle: "Notes", systemImageName: "note.text")
    }
}
