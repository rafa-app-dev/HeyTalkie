//
//  AudioPlayer.swift
//  HeyTalkie
//
//  Created by Rafael Correa on 4/14/26.
//

import AVFoundation
import CloudKit

class AudioPlayer: NSObject, AVAudioPlayerDelegate {
    private var player: AVAudioPlayer?

    // MARK: - Primary playback entry point

    /// Play a message. Checks for in-memory plaintext audio first (set for
    /// messages we just sent, so the user can play them back immediately without
    /// waiting for a CloudKit round-trip or trying to read the deleted encrypted file),
    /// then falls back to downloading and decrypting the CloudKit asset.
    func playMessage(from asset: CKAsset?,
                     localAudioData: Data?,
                     senderID: String,
                     recipientID: String,
                     isEncrypted: Bool) {

        // Fast path: we have the plaintext audio in memory.
        // This is set immediately after a successful send. The data is held in
        // RAM only — it was never written to disk unencrypted — and is released
        // automatically when the conversation view clears its message list.
        if let data = localAudioData {
            playFromData(data)
            return
        }

        // Normal path: read the asset CloudKit downloaded for us.
        guard let url = asset?.fileURL else {
            print("🔊 Playback failed: No audio available.")
            return
        }

        do {
            let session = AVAudioSession.sharedInstance()
            // .playback category — do NOT add .defaultToSpeaker here,
            // that option is only valid with .playAndRecord (causes OSStatus -50).
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setActive(true)

            if isEncrypted {
                guard let decryptedData = AudioEncryption.decrypt(
                    fileURL:     url,
                    senderID:    senderID,
                    recipientID: recipientID
                ) else {
                    print("❌ Decryption failed.")
                    return
                }
                player = try AVAudioPlayer(data: decryptedData)
            } else {
                // Legacy unencrypted record
                player = try AVAudioPlayer(contentsOf: url)
            }

            player?.delegate = self
            player?.volume   = 1.0
            if player?.prepareToPlay() == true {
                player?.play()
                print("🔊 Playback started.")
            }
        } catch {
            print("❌ Playback failed: \(error.localizedDescription)")
        }
    }

    // MARK: - Private helpers

    private func playFromData(_ data: Data) {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setActive(true)
            player = try AVAudioPlayer(data: data)
            player?.delegate = self
            player?.volume   = 1.0
            if player?.prepareToPlay() == true {
                player?.play()
                print("🔊 Playback started (in-memory).")
            }
        } catch {
            print("❌ Playback failed: \(error.localizedDescription)")
        }
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        print("🔊 Playback finished.")
        try? AVAudioSession.sharedInstance().setActive(false,
                                                        options: .notifyOthersOnDeactivation)
    }
}
