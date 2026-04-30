//
//  AudioEncryption.swift
//  HeyTalkie
//
//  Created by Rafael Correa on 4/15/26.
//
import Foundation
import CryptoKit
 
/// Handles symmetric encryption of audio files before CloudKit upload
/// and decryption after download.
///
/// Key derivation: SHA256(sorted([senderID, recipientID]).joined(":"))
/// Sorting ensures both parties derive the same key independently.
///
/// Record versioning:
///   AudioVersion == 0 (or absent) = legacy unencrypted record.
///   AudioVersion >= 1             = encrypted with AES-GCM.
struct AudioEncryption {
 
    /// Version tag written to CKRecord["AudioVersion"] on every new upload.
    static let currentVersion: Int = 1
 
    // MARK: - Key Derivation
 
    static func sharedKey(userA: String, userB: String) -> SymmetricKey {
        let sorted = [userA, userB].sorted().joined(separator: ":")
        let digest = SHA256.hash(data: Data(sorted.utf8))
        return SymmetricKey(data: digest)
    }
 
    // MARK: - Encrypt
 
    /// Encrypts an audio file and writes the ciphertext to a staged Documents/ file.
    static func encrypt(fileURL: URL,
                        senderID: String,
                        recipientID: String) throws -> URL {
        let key       = sharedKey(userA: senderID, userB: recipientID)
        let plaintext = try Data(contentsOf: fileURL)
        let sealed    = try AES.GCM.seal(plaintext, using: key)
 
        guard let combined = sealed.combined else {
            throw EncryptionError.sealFailed
        }
 
        let encryptedURL = stagingURL()
        try combined.write(to: encryptedURL, options: .atomic)
        return encryptedURL
    }
 
    // MARK: - Decrypt
 
    /// Decrypts an encrypted asset. Returns nil on failure.
    static func decrypt(fileURL: URL,
                        senderID: String,
                        recipientID: String) -> Data? {
        guard let ciphertext = try? Data(contentsOf: fileURL) else {
            print("Decryption: could not read file at \(fileURL.lastPathComponent)")
            return nil
        }
        let key = sharedKey(userA: senderID, userB: recipientID)
        do {
            let box = try AES.GCM.SealedBox(combined: ciphertext)
            return try AES.GCM.open(box, using: key)
        } catch {
            return nil
        }
    }
 
    /// Attempts decryption first; if that fails, returns raw bytes (legacy record).
    static func decryptOrRaw(fileURL: URL,
                             senderID: String,
                             recipientID: String,
                             isEncrypted: Bool) -> Data? {
        if isEncrypted {
            return decrypt(fileURL: fileURL, senderID: senderID, recipientID: recipientID)
        } else {
            return try? Data(contentsOf: fileURL)
        }
    }
 
    // MARK: - Helpers
 
    private static func stagingURL() -> URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let ms   = Int(Date().timeIntervalSince1970 * 1000)
        return docs.appendingPathComponent("enc_\(ms).bin")
    }
 
    enum EncryptionError: Error {
        case sealFailed
    }
}
 
