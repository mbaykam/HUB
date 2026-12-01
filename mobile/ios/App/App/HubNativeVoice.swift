import UIKit
import AVFAudio
@preconcurrency import WebRTC
import HubNative

/// Audio-only SmallWebRTC/RTVI client. Signaling stays in HubVoiceAPI, so session
/// cookies cannot escape through an SDK's redirect-following shared URLSession.
/// No provider key or extra speech service is introduced on the phone.
@MainActor
final class HubNativeVoice: NSObject, RTCPeerConnectionDelegate, RTCDataChannelDelegate {
    var changed: (() -> Void)?
    var lifecycleChanged: (() -> Void)?
    private(set) var status = "Ready"
    private(set) var transcript = ""
    /// What the user is saying right now, live as speech recognition hears
    /// it; cleared once HUB starts answering or a little after they stop.
    private(set) var hearing = ""
    private var hearingClear: DispatchWorkItem?
    private(set) var isActive = false
    private(set) var muted = false
    private let api: HubVoiceAPI
    private let server: HubServer
    private let deviceState: HubDeviceState
    private let resume: HubVoiceCheckpoint?
    private let resumeOnlyIfActive: Bool
    private let pendingAdmission: HubVoiceAdmission?
    private static let sharedFactory: RTCPeerConnectionFactory = {
        RTCInitializeSSL()
        // WebRTC sets the audio session up again when audio starts. Without
        // this it picks phone-call audio: the quiet earpiece. Calls play out
        // loud through the speaker like a video call instead; headphones and
        // Bluetooth still take over when connected.
        let audio = RTCAudioSessionConfiguration.webRTC()
        audio.category = AVAudioSession.Category.playAndRecord.rawValue
        audio.mode = AVAudioSession.Mode.videoChat.rawValue
        audio.categoryOptions = [.defaultToSpeaker, .allowBluetoothHFP, .allowBluetoothA2DP]
        RTCAudioSessionConfiguration.setWebRTC(audio)
        // WebRTC starts its microphone only when HUB enables it: while a call
        // connects, the microphone belongs to the first-words capture.
        RTCAudioSession.sharedInstance().useManualAudio = true
        return RTCPeerConnectionFactory()
    }()
    /// Words said between the tap and the call being ready.
    private var early: HubCallEarlyWords?
    /// When the user tapped, for the step notes.
    private var tappedAt = Date()
    private func step(_ name: String) {
        HubDiagnostics.note("voice", "t-" + name, String(Int(Date().timeIntervalSince(tappedAt) * 1000)) + " ms")
    }
    private let factory = HubNativeVoice.sharedFactory
    private var peer: RTCPeerConnection?
    private var channel: RTCDataChannel?
    private var input: RTCAudioTrack?
    private var lease: HubVoiceLease?
    private var peerID: String?
    private var starting: Task<Void, Never>?
    private var ending = false
    private var observers: [NSObjectProtocol] = []
    private var readyTimeout: Task<Void, Never>?
    private var ready = false
    private var ownsAudio = false
    private(set) var listeningInBackground = false
    private(set) var changingAttention = false
    private var attentionMonitor: Task<Void, Never>?
    private var attentionChange: Task<HubVoiceAttention, Error>?
    private var attentionRevision = 0
    private var inputPaused = false
    private var wakePhrase = "your wake phrase"
    var canChangeAttention: Bool { isActive && ready && !ending && !changingAttention }
    /// The conversation this call speaks into, once the assistant is listening.
    var connectedSessionID: String? { isActive && ready && !ending ? lease?.sessionId : nil }
    var activeSessionID: String? { isActive ? lease?.sessionId : nil }
    var hasOwnedActiveCall: Bool { isActive && lease != nil && !ending }
    private var listeningStatus: String { changingAttention ? "Changing listening mode…" : listeningInBackground ? "Background listening · say “\(wakePhrase)”" : inputPaused ? "Resuming listening…" : "Listening" }

    /// The chat a new call speaks into; nil starts a new conversation.
    private let targetSessionID: String?

    init(api: HubVoiceAPI, server: HubServer, deviceState: HubDeviceState, resume: HubVoiceCheckpoint? = nil, pendingAdmission: HubVoiceAdmission? = nil, resumeOnlyIfActive: Bool = false, sessionID: String? = nil) {
        self.api = api; self.server = server; self.deviceState = deviceState; self.resume = resume
        self.targetSessionID = sessionID
        self.pendingAdmission = pendingAdmission
        self.resumeOnlyIfActive = resumeOnlyIfActive
        super.init()
    }
    deinit { observers.forEach(NotificationCenter.default.removeObserver) }
    private func notify() { changed?(); lifecycleChanged?() }

    /// Shows the user's words as they are recognised. A finished sentence stays
    /// a few seconds so it can be read, unless HUB answers first.
    private func hear(_ text: String, final: Bool = false) {
        hearingClear?.cancel()
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard words != hearing else { return }
        hearing = String(words.suffix(160))
        if final, !words.isEmpty {
            let clear = DispatchWorkItem { [weak self] in self?.hear("") }
            hearingClear = clear
            DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: clear)
        }
        notify()
    }
    private func update(_ value: String) { status = value; notify() }
    func waitForStartup() async -> Bool { await starting?.value; return isActive && lease != nil && peer != nil }
    func conversationDestination() -> HubNotificationDestination? {
        // A pending new admission must not navigate into an older conversation.
        let saved = !isActive ? (try? deviceState.voice())?.lease.sessionId : nil
        guard let id = lease?.sessionId ?? saved else { return nil }
        let payload: [String: Any] = ["version": 1, "kind": "session", "origin": server.origin.absoluteString, "sessionId": id]
        guard let data = try? JSONSerialization.data(withJSONObject: payload) else { return nil }
        return try? HubNotificationDestination(data: data)
    }
    func conversationAPI() -> HubConversationAPI {
        HubConversationAPI(server: server) { [deviceState] in (try? deviceState.cookies()) ?? [] }
    }

    func attachmentContext() -> HubVoiceAttachmentContext? {
        guard hasOwnedActiveCall, let owned = lease else { return nil }
        return HubVoiceAttachmentContext(server: server, sessionID: owned.sessionId, callID: owned.callId, voiceAPI: api,
            uploadAPI: HubAttachmentAPI(server: server) { [deviceState] in (try? deviceState.cookies()) ?? [] },
            stillOwned: { [weak self] in self?.hasOwnedActiveCall == true && self?.lease?.callId == owned.callId && self?.lease?.sessionId == owned.sessionId })
    }

    func start() {
        guard !isActive, starting == nil, lease == nil else { return }
        ending = false; isActive = true; transcript = ""; hearing = ""; muted = false
        tappedAt = Date()
        RTCAudioSession.sharedInstance().isAudioEnabled = false
        update("Connecting…")
        starting = Task {
            defer { starting = nil }
            do {
                let state = try await api.status()
                step("status")
                guard !ending else { return }
                guard state.enabled else { throw HubVoiceAPIError.serviceUnavailable }
                let resume = self.resume?.forExplicitStart(status: state, resumeEndedConversation: !resumeOnlyIfActive)
                let recovery = resume?.recovery(status: state)
                if let pendingAdmission {
                    update("Recovering interrupted startup…")
                    do {
                        let owned = try await api.recover(pendingAdmission)
                        lease = owned
                        try deviceState.rememberVoice(HubVoiceCheckpoint(server: server, lease: owned, peerID: nil))
                        try deviceState.clearAdmission()
                    } catch {
                        if error as? HubVoiceAPIError == .admissionExpired || error as? HubVoiceAPIError == .callUnavailable {
                            try deviceState.clearAdmission()
                            isActive = false
                            update("The previous startup ended. Close this screen to start or resume a conversation.")
                            return
                        }
                        throw error
                    }
                }
                if pendingAdmission == nil && (recovery == .anotherCall || (resume == nil && state.busy)) { throw HubVoiceAPIError.busy }
                if pendingAdmission == nil, recovery == .missingPeer, let resume {
                    lease = resume.lease
                    update("The interrupted call needs cleanup. Tap End, then resume the conversation.")
                    return
                }
                update("Allow microphone access to start")
                let permitted = await withCheckedContinuation { continuation in
                    AVAudioSession.sharedInstance().requestRecordPermission { continuation.resume(returning: $0) }
                }
                guard !ending else { return }
                guard permitted else { update("Microphone access is off. Enable it in iPhone Settings."); await finish(); return }
                // Listen from the tap: what the user says while the call
                // connects is written down and becomes the first turn.
                if beginEarlyWords() { update("Listening…") } else { update("Connecting audio…") }
                let permissionDone = Date()
                // Don't cancel this admission on End: recover the owned lease,
                // then close it even if the user ended during server startup.
                let admitted: HubVoiceLease
                var recoveredPeer: String?
                if pendingAdmission != nil, let recovered = lease { admitted = recovered }
                else if let resume {
                    switch resume.recovery(status: state) {
                    case .anotherCall: throw HubVoiceAPIError.busy
                    case .missingPeer:
                        lease = resume.lease
                        update("The interrupted call needs cleanup. Tap End, then resume the conversation.")
                        return
                    case .rejoinOwnedCall: admitted = resume.lease; recoveredPeer = resume.peerID
                    case .resumeEndedConversation: admitted = try await admitTracked(sessionID: resume.lease.sessionId)
                    }
                } else {
                    guard !state.busy else { throw HubVoiceAPIError.busy }
                    // The status read at the tap is fresh unless the permission
                    // prompt was shown; skip a second round trip to HUB.
                    let fresh = Date().timeIntervalSince(permissionDone) < 1 && Date().timeIntervalSince(tappedAt) < 3
                    admitted = try await admitTracked(sessionID: targetSessionID, status: fresh ? state : nil)
                }
                step("admitted")
                lease = admitted
                try deviceState.rememberVoice(HubVoiceCheckpoint(server: server, lease: admitted, peerID: recoveredPeer))
                guard !ending else { return }
                try configureAudio()
                try await connect(admitted, restart: false, recoveredPeer: recoveredPeer)
                installAudioObservers()
            } catch {
                guard !ending else { return }
                update(error as? HubVoiceAPIError == .busy ? "Another voice conversation is active. End it before starting here." : "Voice could not connect. End and try again after checking HUB.")
                await finish()
            }
        }
    }

    private func admitTracked(sessionID: String? = nil, status fresh: HubVoiceStatus? = nil) async throws -> HubVoiceLease {
        // Refresh the clock AFTER a potentially long microphone permission prompt.
        let current: HubVoiceStatus
        if let fresh { current = fresh } else { current = try await api.status() }
        guard !ending else { throw CancellationError() }
        guard current.enabled, !current.busy else { throw HubVoiceAPIError.busy }
        let receipt = HubVoiceAdmission(server: server, requestedAt: current.serverTime, sessionID: sessionID)
        try deviceState.rememberAdmission(receipt)
        let admitted = try await api.recover(receipt)
        lease = admitted
        try deviceState.rememberVoice(HubVoiceCheckpoint(server: server, lease: admitted, peerID: nil))
        try deviceState.clearAdmission()
        return admitted
    }

    private func configureAudio() throws {
        let audio = AVAudioSession.sharedInstance()
        try audio.setCategory(.playAndRecord, mode: .videoChat, options: [.defaultToSpeaker, .allowBluetoothHFP, .allowBluetoothA2DP])
        try audio.setActive(true)
        ownsAudio = true
        Self.preferSpeaker()
    }

    /// Never the earpiece: if audio lands there, move it to the speaker.
    private static func preferSpeaker() {
        let audio = AVAudioSession.sharedInstance()
        guard audio.currentRoute.outputs.contains(where: { $0.portType == .builtInReceiver }) else { return }
        try? audio.overrideOutputAudioPort(.speaker)
    }

    private func connect(_ admitted: HubVoiceLease, restart: Bool, recoveredPeer: String? = nil) async throws {
        readyTimeout?.cancel()
        let next: RTCPeerConnection
        if restart {
            // Closing the existing peer first would tell Pipecat to cancel its
            // worker. Renegotiate ICE on this same owned connection instead.
            guard let existing = peer, peerID != nil else { throw HubVoiceAPIError.callUnavailable }
            next = existing
        } else {
            ready = false
            let config = RTCConfiguration()
            config.sdpSemantics = .unifiedPlan
            config.iceServers = (admitted.iceServers ?? []).map { RTCIceServer(urlStrings: $0.urls, username: $0.username, credential: $0.credential) }
            let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: ["DtlsSrtpKeyAgreement": "true"])
            guard let created = factory.peerConnection(with: config, constraints: constraints, delegate: self) else { throw HubVoiceAPIError.serviceUnavailable }
            next = created; peer = created
            let source = factory.audioSource(with: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil))
            let track = factory.audioTrack(with: source, trackId: "hub-microphone")
            track.isEnabled = !muted; input = track
            next.add(track, streamIds: ["hub-native"])
            channel = next.dataChannel(forLabel: "rtvi-events", configuration: RTCDataChannelConfiguration())
            channel?.delegate = self
        }
        var offerConstraints = ["OfferToReceiveAudio": "true"]
        if restart { offerConstraints["IceRestart"] = "true" }
        let offer: RTCSessionDescription = try await withCheckedThrowingContinuation { continuation in
            next.offer(for: RTCMediaConstraints(mandatoryConstraints: offerConstraints, optionalConstraints: nil)) { value, error in
                if let value { continuation.resume(returning: value) } else { continuation.resume(throwing: error ?? HubVoiceAPIError.invalidResponse) }
            }
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            next.setLocalDescription(offer) { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
        }
        // Send the offer once it holds a candidate that reaches HUB from
        // anywhere: a relay one when HUB gave relay servers, else a public
        // one. Waiting for every server to finish gathering took seconds; the
        // later candidates are redundant. Without either, wait as before.
        let relays = (admitted.iceServers ?? []).contains { $0.urls.contains { $0.hasPrefix("turn") } }
        let wanted = relays ? " typ relay" : " typ srflx"
        let started = Date(), deadline = started.addingTimeInterval(12)
        var usableAt: Date?
        while next.iceGatheringState != .complete {
            guard !ending, peer === next else { throw CancellationError() }
            guard Date() < deadline else { throw URLError(.timedOut) }
            if usableAt == nil, next.localDescription?.sdp.contains(wanted) == true { usableAt = Date() }
            // A short grace lets the other relay transports arrive too.
            if let usableAt, Date().timeIntervalSince(usableAt) >= 0.25 { break }
            if (admitted.iceServers ?? []).isEmpty, Date().timeIntervalSince(started) >= 1 { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        step("gathered")
        guard !ending, let description = next.localDescription else { throw CancellationError() }
        var payload: [String: Any] = ["sdp": description.sdp, "type": "offer"]
        if restart, let peerID { payload["pc_id"] = peerID }
        if let recoveredPeer { payload["pc_id"] = recoveredPeer; payload["restart_pc"] = true }
        let answer = try await api.offer(callId: admitted.callId, payload: payload)
        step("answered")
        // Hand the microphone to the call: stop the first-words capture, then
        // let WebRTC start its audio before the connection forms.
        early?.stopListening()
        RTCAudioSession.sharedInstance().isAudioEnabled = true
        guard !ending, peer === next,
              let object = try JSONSerialization.jsonObject(with: answer) as? [String: Any],
              object["type"] as? String == "answer", let sdp = object["sdp"] as? String else { throw HubVoiceAPIError.invalidResponse }
        peerID = object["pc_id"] as? String
        try deviceState.rememberVoice(HubVoiceCheckpoint(server: server, lease: admitted, peerID: peerID))
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            next.setRemoteDescription(RTCSessionDescription(type: .answer, sdp: sdp)) { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
        }
        if !ready { update(early != nil ? "Listening…" : "Connecting audio…") }
        readyTimeout = Task { [weak self, weak next] in
            do { try await Task.sleep(nanoseconds: 15_000_000_000) } catch { return }
            guard let self, let next, self.peer === next, !self.ready, !self.ending else { return }
            self.update("Voice did not become ready. Choose Reconnect or End.")
        }
    }

    func end() {
        guard isActive, !ending else { return }
        early?.cancel(); early = nil
        ending = true; attentionMonitor?.cancel(); attentionMonitor = nil; attentionRevision += 1
        input?.isEnabled = false; channel?.close(); peer?.close()
        update("Ending…")
        let pending = starting
        Task { await pending?.value; await finish() }
    }
    /// Starts the first-words capture. False when it is not available (no
    /// Soniox connection, microphone busy); the call then connects as before.
    private func beginEarlyWords() -> Bool {
        early?.cancel(); early = nil
        let words = HubCallEarlyWords(api: conversationAPI()) { [weak self] text in
            guard let self, !self.ready else { return }
            self.hear(text)
        }
        words.unavailable = { [weak self, weak words] in
            guard let self, let words, self.early === words else { return }
            words.cancel(); self.early = nil
            if !self.ready, self.status == "Listening…" { self.update("Connecting audio…") }
        }
        guard words.start() else { return false }
        early = words
        return true
    }

    /// Once HUB listens, what was said while connecting is its first turn.
    private func deliverEarlyWords() {
        guard let words = early else { return }
        Task { @MainActor [weak self] in
            let text = await words.finalText()
            guard let self, self.early === words else { return }
            self.early = nil
            self.step(text.isEmpty ? "early-words-none" : "early-words")
            guard !text.isEmpty, self.ready, !self.ending, let channel = self.channel, channel.readyState == .open,
                  let data = try? HubRTVI.sendText(text) else { self.hear(""); return }
            if channel.sendData(RTCDataBuffer(data: data, isBinary: true)) {
                self.hear("")
                self.transcript += "You: \(text)\n\n"; self.notify()
            }
        }
    }

    private func finish() async {
        early?.cancel(); early = nil
        RTCAudioSession.sharedInstance().isAudioEnabled = true
        attentionMonitor?.cancel(); attentionMonitor = nil; attentionRevision += 1
        changingAttention = false; attentionChange = nil
        readyTimeout?.cancel()
        input?.isEnabled = false; channel?.close(); peer?.close()
        channel = nil; peer = nil; input = nil; peerID = nil
        observers.forEach(NotificationCenter.default.removeObserver); observers.removeAll()
        if let owned = lease {
            do { try await api.close(callId: owned.callId); lease = nil }
            catch {
                if error as? HubVoiceAPIError == .callUnavailable { lease = nil }
                else { update("Audio stopped. Tap End to retry server cleanup before starting again.") }
            }
        }
        if ownsAudio {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            ownsAudio = false
        }
        isActive = lease != nil
        ending = false
        if status == "Ending…" {
            update((try? deviceState.admission()) != nil ? "Audio stopped. Reopen Voice to recover the interrupted startup." : "Conversation ended")
        } else { notify() }
    }
    func toggleMute() { muted.toggle(); input?.isEnabled = !muted; notify() }
    func toggleAttention() {
        guard canChangeAttention else { return }
        Task { do { try await changeAttention(background: !listeningInBackground) } catch { update("Listening mode was not confirmed. Use Resume or reconnect.") } }
    }
    func resumeForSystem() async throws {
        guard await waitForStartup() else { throw HubVoiceAPIError.callUnavailable }
        try await changeAttention(background: false)
    }
    private func changeAttention(background: Bool) async throws {
        guard let owned = lease, isActive, !ending else { throw HubVoiceAPIError.callUnavailable }
        let previous = attentionChange
        attentionRevision += 1; let revision = attentionRevision
        changingAttention = true; update(listeningStatus)
        let task = Task { @MainActor [weak self] () throws -> HubVoiceAttention in
            if let previous { _ = try? await previous.value }
            guard let self, self.isActive, !self.ending, self.lease?.callId == owned.callId else { throw HubVoiceAPIError.callUnavailable }
            return try await self.api.attention(callId: owned.callId, background: background)
        }
        attentionChange = task
        defer { if attentionRevision == revision { changingAttention = false; attentionChange = nil; notify() } }
        let result = try await task.value
        guard attentionRevision == revision, lease?.callId == owned.callId, !ending else { return }
        listeningInBackground = result.mode == .background; wakePhrase = result.wakePhrases[0]; inputPaused = false; changingAttention = false
        update(listeningStatus)
    }
    private func monitorAttention() {
        guard attentionMonitor == nil else { return }
        attentionMonitor = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, self.isActive, !self.ending, let owned = self.lease else { return }
                let revision = self.attentionRevision
                do {
                    let health = try await self.api.ownedHealth(callId: owned.callId, sessionId: owned.sessionId)
                    guard !Task.isCancelled, self.lease?.callId == owned.callId else { return }
                    if !self.changingAttention, revision == self.attentionRevision {
                        let previous = self.listeningStatus
                        if let attention = health.attention { self.listeningInBackground = attention.mode == .background; self.wakePhrase = attention.wakePhrases[0] }
                        self.inputPaused = health.inputPaused == true
                        if self.status == previous { self.update(self.listeningStatus) }
                    }
                } catch {
                    if error as? HubVoiceAPIError == .callUnavailable { self.end(); return }
                    // A transient health failure must not end audio or replay work.
                }
                do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { return }
            }
        }
    }
    func interrupt() {
        guard let lease, !ending else { return }
        Task { do { try await api.interrupt(callId: lease.callId) } catch { update("Could not interrupt. Check the connection.") } }
    }
    func reconnect() {
        guard let lease, isActive, !ending, starting == nil else { return }
        update("Reconnecting audio…")
        starting = Task {
            defer { starting = nil }
            do { try configureAudio(); try await connect(lease, restart: true) }
            catch { if !ending { update("Reconnect failed. End the conversation or try again.") } }
        }
    }

    private func installAudioObservers() {
        observers.append(NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let options = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            Task { @MainActor [weak self] in self?.handleInterruption(raw: raw, options: options) }
        })
        observers.append(NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in HubNativeVoice.preferSpeaker() }
        })
    }
    private func handleInterruption(raw: UInt?, options: UInt) {
        guard let raw, let type = AVAudioSession.InterruptionType(rawValue: raw), isActive, !ending else { return }
        if type == .began { input?.isEnabled = false; update("Audio interrupted") }
        else {
            if AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume) {
                do { try configureAudio(); input?.isEnabled = !muted; update(listeningStatus) }
                catch { update("Audio paused. Choose Reconnect to continue.") }
            } else { update("Audio paused. Choose Reconnect to continue.") }
        }
    }

    // WebRTC delegates arrive on its own queues. UI and call ownership stay main-thread.
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    nonisolated func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.peer === peerConnection, !self.ending else { return }
            if newState == .failed || newState == .disconnected { self.update("Audio disconnected. Choose Reconnect to resume this conversation.") }
            else if self.ready && (newState == .connected || newState == .completed) { self.update(self.listeningStatus) }
        }
    }
    nonisolated func dataChannelDidChangeState(_ dataChannel: RTCDataChannel) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.channel === dataChannel, !self.ending else { return }
            if dataChannel.readyState == .open, let data = try? HubRTVI.ready() {
                if !dataChannel.sendData(RTCDataBuffer(data: data, isBinary: true)) { self.update("Could not finish connecting. Choose Reconnect.") }
            }
        }
    }
    nonisolated func dataChannel(_ dataChannel: RTCDataChannel, didReceiveMessageWith buffer: RTCDataBuffer) {
        guard let event = HubRTVI.event(buffer.data) else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.channel === dataChannel, !self.ending else { return }
            switch event.type {
            case "bot-ready":
                self.ready = true; self.readyTimeout?.cancel(); self.update(self.listeningStatus); self.monitorAttention()
                self.step("ready"); self.deliverEarlyWords()
            case "bot-stopped-speaking": self.update(self.listeningStatus)
            case "bot-started-speaking": self.hear(""); self.update("Speaking")
            case "bot-llm-started": self.update("Thinking…")
            case "error":
                self.update(event.fatal == false
                    ? "Part of the reply had a problem. You can keep talking; check HUB before repeating a task."
                    : "Voice service interrupted. End or reconnect; check HUB before repeating a task.")
            case "user-transcription", "bot-tts-text":
                if event.type == "user-transcription", let text = event.text {
                    self.hear(text, final: event.final)
                }
                if let text = event.text, event.final {
                    self.transcript += "\(event.type == "user-transcription" ? "You" : "Assistant"): \(text)\n\n"
                    self.transcript = String(self.transcript.suffix(24_000)); self.notify()
                    if event.type == "user-transcription", HubRTVI.requestsEnd(text) { self.end() }
                }
            default: break
            }
        }
    }
}

/// What the user says between tapping Call and the call being ready. It is
/// captured from the tap like voice typing (same Soniox connection), shown
/// live, and handed over as the first turn, so a call can be spoken to at
/// once instead of after the connection forms.
@MainActor
final class HubCallEarlyWords {
    private let api: HubConversationAPI
    private let shown: (String) -> Void
    private let stream = HubDictationStream(forCall: true)
    private var transcript = HubDictationTranscript()
    private var reader: Task<Void, Never>?
    private var connecting: Task<Void, Never>?
    private var failed = false
    private var listening = true
    /// Recognition could not start, so nothing said now would be kept.
    var unavailable: (() -> Void)?

    init(api: HubConversationAPI, shown: @escaping (String) -> Void) {
        self.api = api; self.shown = shown
    }

    func start() -> Bool {
        do { try stream.startCapture() } catch { HubDiagnostics.note("voice", "early-words-unavailable", String(describing: error)); return false }
        reader = Task { [weak self, stream] in
            for await event in stream.events {
                guard let self else { return }
                switch event {
                case .message(let data):
                    if (try? self.transcript.receive(data)) == nil { self.failed = true }
                    else { self.shown(self.transcript.text) }
                case .failed: self.failed = true
                }
            }
        }
        connecting = Task { [weak self, api, stream] in
            do { stream.connect(try await api.dictationSession()) }
            catch {
                guard let self, !Task.isCancelled else { return }
                self.failed = true
                HubDiagnostics.note("voice", "early-words-no-session", String(describing: error))
                self.unavailable?()
            }
        }
        return true
    }

    /// The microphone goes to the call; recognition finishes what it heard.
    func stopListening() {
        guard listening else { return }
        listening = false
        stream.endAudio()
    }

    /// The words, once recognition has confirmed them (at most 2 s more).
    func finalText() async -> String {
        stopListening()
        let deadline = Date().addingTimeInterval(2)
        while !transcript.finished, !failed, Date() < deadline {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        let text = transcript.text.trimmingCharacters(in: .whitespacesAndNewlines)
        cancel()
        return text
    }

    func cancel() {
        listening = false
        connecting?.cancel(); reader?.cancel()
        stream.close()
    }
}
