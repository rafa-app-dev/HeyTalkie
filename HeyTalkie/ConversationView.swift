//
//  ConversationView.swift
//  HeyTalkie
//
//  Created by Rafael Correa on 4/15/26.
//

import SwiftUI
import AVFoundation

struct ConversationView: View {
    @EnvironmentObject var settings: UserSettings
    @ObservedObject var cloud: CloudService

    let recipientID:   String
    let recipientName: String
    var onMessageSent: (() -> Void)? = nil

    @State private var isTalking    = false
    @State private var uploadStatus: UploadStatus = .idle
    @StateObject private var recorder = AudioRecorder()
    let ptt = PTTManager.shared

    var body: some View {
        VStack(spacing: 0) {
            conversationArea
                .background(Color(.systemBackground))

            Divider()

            // MARK: - PTT Button
            VStack(spacing: 6) {
                ZStack {
                    Circle()
                        .fill(pttColor)
                        .frame(width: 110, height: 110)
                        .shadow(radius: isTalking ? 14 : 3)
                        .scaleEffect(isTalking ? 1.08 : 1.0)
                        .animation(.easeInOut(duration: 0.15), value: isTalking)

                    VStack(spacing: 4) {
                        Image(systemName: isTalking ? "waveform" : "mic.fill")
                            .font(.largeTitle)
                            .foregroundColor(.white)
                        Text(isTalking ? "RELEASE" : "HOLD")
                            .font(.caption).bold()
                            .foregroundColor(.white)
                    }
                }
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in
                            guard !isTalking, !settings.myID.isEmpty else { return }
                            isTalking    = true
                            uploadStatus = .idle
                            // Only start recording — PTT channel is NOT joined here.
                            // The channel was already set up in onAppear (setupChannel
                            // only, no join). Joining on every button press and leaving
                            // on release is what left the microphone indicator stuck.
                            recorder.startRecording()
                        }
                        .onEnded { _ in
                            guard isTalking else { return }
                            isTalking = false

                            let result = recorder.stopRecording()

                            guard let audioResult = result else { return }
                            uploadStatus = .uploading

                            cloud.sendAudio(
                                fileURL:       audioResult.url,
                                to:            recipientID,
                                senderID:      settings.myID,
                                duration:      audioResult.duration,
                                senderName:    settings.displayName,
                                // Pass the human-readable name so the list row shows
                                // the contact's name instead of their phone number
                                recipientName: recipientName
                            ) { error in
                                withAnimation {
                                    uploadStatus = error == nil ? .success : .failure
                                }
                                if error == nil { onMessageSent?() }
                                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                                    withAnimation { uploadStatus = .idle }
                                }
                            }
                        }
                )

                statusView.frame(height: 16)
            }
            .padding(.vertical, 14)
            .padding(.bottom, 4)
            .background(Color(.secondarySystemBackground).opacity(0.5))
        }
        .navigationTitle(recipientName)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            // Set up the PTT channel manager on device so it is ready when the
            // button is pressed. We deliberately do NOT join the channel here —
            // joining opens the microphone indicator in the status bar and keeps
            // it active even after the user leaves the screen.
            // The channel is joined only for the duration of a button press
            // inside PTTManager.beginTransmission() / endTransmission().
            #if !targetEnvironment(simulator)
            Task { await ptt.setupChannel() }
            #endif

            // Only fetch if conversation is empty or is for a different contact
            let alreadyLoaded = !cloud.conversationMessages.isEmpty &&
                cloud.conversationMessages.contains { $0.senderID == recipientID || $0.recipientID == recipientID }
            if !alreadyLoaded {
                cloud.fetchConversation(myID: settings.myID, otherID: recipientID)
            }
        }
        .onDisappear {
            // Safety net: if the user somehow navigates away mid-press
            // (e.g. notification tap), stop recording and leave the channel.
            if isTalking {
                isTalking = false
                _ = recorder.stopRecording()
                #if !targetEnvironment(simulator)
                ptt.leaveIfActive()
                #endif
            }
            // Clear messages and reset fetch state so the next conversation opens fresh
            cloud.conversationMessages   = []
            cloud.currentConversationKey = ""
            cloud.isFetchingConversation = false
            // localAudioData is held in RAM on WalkieMessage structs —
            // released when conversationMessages is cleared above.
        }
    }

    // MARK: - Status Label

    @ViewBuilder
    private var statusView: some View {
        if uploadStatus != .idle {
            Text(uploadStatus.message)
                .font(.caption)
                .foregroundColor(uploadStatus.color)
        } else if settings.myID.isEmpty {
            Text("Complete profile to talk")
                .font(.caption)
                .foregroundColor(.orange)
        }
    }

    // MARK: - Conversation Area

    @ViewBuilder
    private var conversationArea: some View {
        if cloud.conversationMessages.isEmpty && !cloud.isFetching {
            VStack {
                Spacer()
                Text("No messages yet.\nHold the button below to talk!")
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                    .foregroundColor(.secondary)
                Spacer()
            }
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    if cloud.isFetching { ProgressView().padding() }
                    LazyVStack(spacing: 12) {
                        ForEach(cloud.conversationMessages, id: \.id) { message in
                            let isMine = message.senderID == settings.myID
                            MessageBubble(message: message, isMine: isMine)
                                .id(message.id)
                                .swipeActions(edge: .trailing) {
                                    Button(role: .destructive) {
                                        deleteMessage(message)
                                    } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                }
                        }
                    }
                    .padding()
                }
                .onChange(of: cloud.conversationMessages.count) { _ in
                    if let last = cloud.conversationMessages.last {
                        withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                }
            }
        }
    }

    // MARK: - Delete

    private func deleteMessage(_ message: WalkieMessage) {
        withAnimation { cloud.conversationMessages.removeAll { $0.id == message.id } }
        cloud.deleteMessage(recordID: message.id) { _ in }
    }

    // MARK: - PTT Button Color

    private var pttColor: Color {
        isTalking ? .red : (settings.myID.isEmpty ? .gray : .blue)
    }
}

// MARK: - Message Bubble

private struct MessageBubble: View {
    let message: WalkieMessage
    let isMine:  Bool
    // Each bubble gets its own player instance so simultaneous playback works
    private let player = AudioPlayer()

    var body: some View {
        HStack {
            if isMine { Spacer(minLength: 48) }
            VStack(alignment: isMine ? .trailing : .leading, spacing: 4) {
                if !isMine {
                    Text(message.senderName)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
                HStack(spacing: 10) {
                    Button {
                        player.playMessage(
                            from:           message.audioAsset,
                            localAudioData: message.localAudioData,
                            senderID:       message.senderID,
                            recipientID:    message.recipientID,
                            isEncrypted:    message.isEncrypted
                        )
                    } label: {
                        Image(systemName: "play.circle.fill")
                            .font(.system(size: 32))
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(message.durationString)
                            .font(.footnote).bold()
                        Text(message.timestamp, style: .time)
                            .font(.system(size: 10))
                            .opacity(0.8)
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(isMine ? Color.blue : Color(.tertiarySystemBackground))
                .foregroundColor(isMine ? .white : .primary)
                .cornerRadius(16)
            }
            if !isMine { Spacer(minLength: 48) }
        }
    }
}

// MARK: - Upload Status

private enum UploadStatus: Equatable {
    case idle, uploading, success, failure

    var message: String {
        switch self {
        case .uploading: return "Sending…"
        case .success:   return "Sent ✓"
        case .failure:   return "Failed — check connection"
        case .idle:      return ""
        }
    }

    var color: Color {
        switch self {
        case .failure:  return .red
        case .success:  return .green
        default:        return .secondary
        }
    }
}
