//
//  MessageRecord.swift
//  HeyTalkie
//
//  Created by Rafael Correa on 4/14/26.
//

import Foundation
import CloudKit

struct WalkieMessage: Identifiable, Hashable {
    static let recordType = "WalkieMessage"

    let id:           CKRecord.ID
    let senderName:   String
    let senderID:     String
    let recipientID:  String
    let audioAsset:   CKAsset?
    let duration:     TimeInterval
    let timestamp:    Date
    let audioVersion: Int        // 0 = legacy unencrypted, 1+ = encrypted

    init(record: CKRecord) {
        self.id           = record.recordID
        self.senderName   = record["SenderName"]   as? String       ?? "Unknown"
        self.senderID     = record["SenderID"]     as? String       ?? ""
        self.recipientID  = record["RecipientID"]  as? String       ?? ""
        self.audioAsset   = record["Audio"]        as? CKAsset
        self.duration     = record["Duration"]     as? TimeInterval ?? 0
        self.timestamp    = record.creationDate                      ?? Date()
        self.audioVersion = record["AudioVersion"] as? Int          ?? 0
    }

    /// In-memory plaintext audio data, set only for messages we just sent.
    /// Held in RAM only — never written to disk — so there is no window of
    /// unencrypted data sitting in the file system. Released automatically
    /// when conversationMessages is cleared on navigation away.
    var localAudioData: Data? = nil

    var hasAudio: Bool { audioAsset != nil || localAudioData != nil }
    var isEncrypted: Bool { audioVersion >= 1 }

    var durationString: String {
        guard duration > 0 else { return "" }
        let secs = Int(duration)
        return String(format: "%d:%02d", secs / 60, secs % 60)
    }

    // MARK: - Hashable
    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    static func == (lhs: WalkieMessage, rhs: WalkieMessage) -> Bool {
        lhs.id == rhs.id
    }
}
