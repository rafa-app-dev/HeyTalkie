//
//  PTTManager.swift
//  HeyTalkie
//
//  Created by Rafael Correa on 4/14/26.
//

import PushToTalk
import AVFoundation

class PTTManager: NSObject, PTChannelManagerDelegate, PTChannelRestorationDelegate {
    static let shared = PTTManager()
    var channelManager: PTChannelManager?
    var channelUUID    = UUID()

    private var isChannelActive = false

    // MARK: - Setup
    // Call once when ConversationView appears. Idempotent — safe to call multiple times.
    // Does NOT join the channel or open the microphone indicator.

    func setupChannel() async {
        guard channelManager == nil else { return }

        let status = AVAudioSession.sharedInstance().recordPermission
        guard status == .granted else {
            print("PTT: Microphone permission not granted — skipping setup")
            return
        }

        do {
            channelManager = try await PTChannelManager.channelManager(
                delegate: self,
                restorationDelegate: self
            )
            print("PTT: Channel manager ready")
        } catch {
            print("PTT: Failed to setup channel manager: \(error)")
        }
    }

    // MARK: - Transmission (scoped to button press only)
    //
    // The microphone indicator in the iOS status bar is shown for the lifetime
    // of an active PTT channel. To keep it scoped to recording only:
    //   • Join the channel when the button goes DOWN (beginTransmission)
    //   • Leave the channel when the button comes UP (endTransmission)
    //
    // Do NOT call joinChannel on view appear — that is what caused the
    // indicator to stay active after leaving the conversation screen.

    func beginTransmission() {
        guard !isChannelActive else { return }
        let descriptor = PTChannelDescriptor(name: "HeyTalkie", image: nil)
        channelManager?.requestJoinChannel(channelUUID: channelUUID, descriptor: descriptor)
        print("PTT: Requested join for transmission")
    }

    func endTransmission() {
        guard isChannelActive else {
            print("PTT: Skipping leave — channel not active")
            return
        }
        channelManager?.leaveChannel(channelUUID: channelUUID)
        print("PTT: Requested leave after transmission")
    }

    // MARK: - Emergency leave (navigation away mid-press)
    // Only call this from onDisappear when isTalking is still true.

    func leaveIfActive() {
        guard isChannelActive else { return }
        channelManager?.leaveChannel(channelUUID: channelUUID)
        print("PTT: Emergency leave (navigated away mid-press)")
    }

    // MARK: - PTChannelManagerDelegate

    func channelManager(_ channelManager: PTChannelManager,
                        didActivate audioSession: AVAudioSession) {
        print("PTT: Audio session activated")
        // Set category here where PTT framework owns the audio session
        try? audioSession.setCategory(.playAndRecord, mode: .default,
                                      options: [.defaultToSpeaker, .allowBluetoothA2DP])
        try? audioSession.setActive(true)
    }

    func channelManager(_ channelManager: PTChannelManager,
                        didDeactivate audioSession: AVAudioSession) {
        print("PTT: Audio session deactivated")
        isChannelActive = false
        // Reset to playback so AudioPlayer can use the speaker immediately after
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [])
        try? session.setActive(true)
    }

    func channelManager(_ channelManager: PTChannelManager,
                        channelUUID: UUID,
                        didBeginTransmittingFrom source: PTChannelTransmitRequestSource) {
        print("PTT: Began transmitting")
    }

    func channelManager(_ channelManager: PTChannelManager,
                        channelUUID: UUID,
                        didEndTransmittingFrom source: PTChannelTransmitRequestSource) {
        print("PTT: Ended transmitting")
    }

    func channelManager(_ channelManager: PTChannelManager,
                        didJoinChannel channelUUID: UUID,
                        reason: PTChannelJoinReason) {
        print("PTT: Did join channel: \(channelUUID)")
        isChannelActive = true
    }

    func channelManager(_ channelManager: PTChannelManager,
                        didLeaveChannel channelUUID: UUID,
                        reason: PTChannelLeaveReason) {
        print("PTT: Did leave channel: \(channelUUID)")
        isChannelActive = false
    }

    func channelManager(_ channelManager: PTChannelManager,
                        receivedEphemeralPushToken pushToken: Data) {
        print("PTT: Received push token: \(pushToken.count) bytes")
    }

    func incomingPushResult(channelManager: PTChannelManager,
                            channelUUID: UUID,
                            pushPayload: [String: Any]) -> PTPushResult {
        let participant = PTParticipant(name: "Incoming Talker", image: nil)
        return .activeRemoteParticipant(participant)
    }

    // MARK: - PTChannelRestorationDelegate

    // iOS calls this on app launch if a PTT channel was active when the app
    // was last suspended. Returning a descriptor here tells iOS to restore
    // the channel — keeping the mic indicator in the status bar indefinitely.
    //
    // For a push-to-talk-only app (not always-on), we must immediately leave
    // any restored channel. We return a descriptor first (the protocol requires
    // a non-optional return), then schedule an immediate leave so the indicator
    // clears within milliseconds of launch without the user seeing it.
    func channelDescriptor(restoredChannelUUID channelUUID: UUID) -> PTChannelDescriptor {
        // Schedule leave on next run loop tick — we can't call leaveChannel
        // synchronously here because channelManager may not be fully ready yet.
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.isChannelActive = true   // mark active so leaveIfActive() works
            self.leaveIfActive()
            print("PTT: Left restored channel on launch (not an always-on app)")
        }
        return PTChannelDescriptor(name: "HeyTalkie", image: nil)
    }
}
