//
//  CloudService.swift
//  HeyTalkie
//
//  Created by Rafael Correa on 4/15/26.
//

import CloudKit
import UIKit
import Combine

class CloudService: ObservableObject {
    private let container: CKContainer
    private let database:  CKDatabase

    @Published var conversationMessages: [WalkieMessage] = []
    @Published var recentConversations:  [ConversationSummary] = []
    @Published var isFetching = false

    private let messageLifetimeDays: Double = 7
    private var lastKnownMyID:   String = ""
    private var lastKnownMyName: String = ""

    // Prevents concurrent fetches for the same conversation
    var currentConversationKey: String = ""
    var isFetchingConversation: Bool   = false

    // Timestamp of the last successful send. fetchRecentConversations skips
    // the server round-trip for a short window after a send so the locally
    // upserted entry (which has the correct timestamp) isn't overwritten by
    // a stale CloudKit response before the new record finishes indexing.
    private var lastSendDate: Date = .distantPast
    private let postSendQuietWindow: TimeInterval = 6  // seconds

    // Debounce rapid fetch requests (e.g. SwiftUI re-renders)
    private var fetchDebounceTimer:    Timer?
    private let fetchDebounceInterval: TimeInterval = 0.5

    // MARK: - Local contact name cache
    // Persists the human-readable name for each contact ID across launches.
    // Keyed by their phone/email ID, value is their display name.
    // Only populated when the user explicitly picks a contact (via ContactPicker)
    // or when we receive a message from someone who has set up their profile
    // (their SenderName comes from their own device and is trustworthy).
    private let contactCacheKey      = "heytalkie_contact_name_cache"
    private let dismissedCacheKey    = "heytalkie_dismissed_conversations"

    // MARK: - Dismissed Conversations

    /// The set of otherIDs the user has swiped-to-delete from the list.
    /// Persisted across launches so dismissed conversations don't reappear.
    /// Only cleared when the user explicitly "unarchives" a conversation
    /// (currently by starting a new one with the same contact).
    private func dismissedConversationIDs() -> Set<String> {
        let arr = UserDefaults.standard.stringArray(forKey: dismissedCacheKey) ?? []
        return Set(arr)
    }

    func dismissConversation(otherID: String) {
        var dismissed = dismissedConversationIDs()
        dismissed.insert(otherID)
        UserDefaults.standard.set(Array(dismissed), forKey: dismissedCacheKey)
        // Remove from the live list immediately
        DispatchQueue.main.async {
            self.recentConversations.removeAll { $0.otherID == otherID }
        }
    }

    /// Removes a contact from the dismissed list — called when the user
    /// starts a new conversation with someone they previously dismissed,
    /// or when they receive a new message from that person.
    func undismissConversation(otherID: String) {
        var dismissed = dismissedConversationIDs()
        dismissed.remove(otherID)
        UserDefaults.standard.set(Array(dismissed), forKey: dismissedCacheKey)
    }

    /// Returns the best display name for a given contact ID.
    /// Priority: received SenderName (they set up profile) > local cache > raw ID.
    func resolvedName(for contactID: String, receivedSenderName: String? = nil) -> String {
        // If we received a real name from this person (they have a profile),
        // update the cache and return it.
        if let name = receivedSenderName,
           !name.isEmpty,
           name != "Unknown",
           name != contactID {
            cacheContactName(name, for: contactID)
            return name
        }
        // Fall back to the locally cached name from contact picker
        return cachedName(for: contactID) ?? contactID
    }

    /// Saves a contact name to the persistent cache.
    func cacheContactName(_ name: String, for contactID: String) {
        guard !name.isEmpty, name != contactID else { return }
        var cache = cachedContacts()
        cache[contactID] = name
        UserDefaults.standard.set(cache, forKey: contactCacheKey)
    }

    /// Returns the full cached contacts dictionary.
    private func cachedContacts() -> [String: String] {
        UserDefaults.standard.dictionary(forKey: contactCacheKey) as? [String: String] ?? [:]
    }

    /// Returns a single cached name, or nil if not found.
    private func cachedName(for contactID: String) -> String? {
        cachedContacts()[contactID]
    }

    // MARK: - UserDefaults keys (must match UserSettings.swift exactly)
    // BUG FIX: Previous code used "heyecho_display_name" — the correct key
    // is "heytalkie_display_name". The mismatch caused the senderName filter
    // to always return "" which made ALL received messages show in every chat.
    private enum UDKeys {
        static let displayName = "heytalkie_display_name"
        static let myID        = "heytalkie_my_id"
    }

    init() {
        self.container = CKContainer(identifier: "iCloud.comrafaelcorrea.HeyTalkie")
        self.database  = container.publicCloudDatabase
        setupForegroundRefresh()
    }

    // MARK: - Foreground & Push Refresh

    func refreshAfterPush() {
        guard !lastKnownMyID.isEmpty else { return }
        fetchRecentConversations(myID: lastKnownMyID, myName: lastKnownMyName)
    }

    private func setupForegroundRefresh() {
        NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object:  nil,
            queue:   .main
        ) { [weak self] _ in self?.refreshAfterPush() }
    }

    // MARK: - Send Audio

    func sendAudio(fileURL: URL,
                   to recipientID: String,
                   senderID: String,
                   duration: TimeInterval,
                   senderName: String,
                   // BUG FIX: Pass the human-readable contact name separately.
                   // The caller (ConversationView) knows recipientName; CloudService doesn't.
                   recipientName: String = "",
                   completion: ((Error?) -> Void)? = nil) {

        #if targetEnvironment(simulator)
        print("🧪 Simulator: injecting local mock message (no CloudKit write)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self = self else { return }
            let fakeRecord = CKRecord(recordType: "WalkieMessage")
            fakeRecord["SenderName"]  = senderName  as CKRecordValue
            fakeRecord["SenderID"]    = senderID    as CKRecordValue
            fakeRecord["RecipientID"] = recipientID as CKRecordValue
            fakeRecord["Duration"]    = duration    as CKRecordValue
            let fakeMessage = WalkieMessage(record: fakeRecord)

            self.conversationMessages.append(fakeMessage)
            self.conversationMessages.sort { $0.timestamp < $1.timestamp }

            // BUG FIX: Use recipientName (human readable) not recipientID (phone number)
            let displayName = recipientName.isEmpty ? recipientID : recipientName
            self.upsertRecentConversation(message: fakeMessage,
                                          myID:    senderID,
                                          otherID: recipientID,
                                          otherName: displayName)
            completion?(nil)
        }
        #else
        container.fetchUserRecordID { [weak self] userRecordID, authError in
            guard let self = self else { return }
            if let authError = authError {
                let friendlyError = NSError(
                    domain: "HeyTalkie", code: -1,
                    userInfo: [NSLocalizedDescriptionKey: "iCloud sign-in required."]
                )
                print("❌ iCloud auth failed: \(authError.localizedDescription)")
                DispatchQueue.main.async { completion?(friendlyError) }
                return
            }
            print("✅ iCloud authenticated: \(userRecordID?.recordName ?? "unknown")")
            self.performEncryptAndUpload(
                fileURL:       fileURL,
                recipientID:   recipientID,
                senderID:      senderID,
                duration:      duration,
                senderName:    senderName,
                recipientName: recipientName.isEmpty ? recipientID : recipientName,
                completion:    completion
            )
        }
        #endif
    }

    // MARK: - Upsert Recent Conversation (local, immediate, no re-fetch needed)

    /// Inserts or updates a conversation row in the list without a round-trip to CloudKit.
    /// Call this immediately after a successful send so the list reflects the new message.
    private func upsertRecentConversation(message: WalkieMessage,
                                          myID: String,
                                          otherID: String,
                                          otherName: String) {
        // Persist the name so it survives a relaunch.
        cacheContactName(otherName, for: otherID)

        // If this conversation was previously dismissed, re-surface it only
        // when WE are the sender (i.e. the user deliberately opened it again).
        // Received messages from dismissed contacts do NOT re-surface the row —
        // the user will see the notification but the list stays clean.
        let isSentByMe = (message.senderID == myID)
        if isSentByMe {
            undismissConversation(otherID: otherID)
        } else {
            // Don't show dismissed conversations in the list even on new receive
            if dismissedConversationIDs().contains(otherID) { return }
        }

        DispatchQueue.main.async {
            if let idx = self.recentConversations.firstIndex(where: { $0.otherID == otherID }) {
                self.recentConversations[idx] = ConversationSummary(
                    otherID:     otherID,
                    otherName:   otherName,
                    lastMessage: message
                )
            } else {
                self.recentConversations.insert(
                    ConversationSummary(otherID: otherID, otherName: otherName, lastMessage: message),
                    at: 0
                )
            }
        }
    }

    // MARK: - Encrypt & Upload

    private func performEncryptAndUpload(fileURL: URL,
                                         recipientID: String,
                                         senderID: String,
                                         duration: TimeInterval,
                                         senderName: String,
                                         recipientName: String,
                                         completion: ((Error?) -> Void)?) {
        print("📤 Starting upload: senderID=\(senderID) recipientID=\(recipientID)")
        print("   Source file exists: \(FileManager.default.fileExists(atPath: fileURL.path))")
        if let size = try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? Int {
            print("   Source file size: \(size) bytes")
        }

        // Read the plaintext audio into memory BEFORE encrypting.
        // This Data is attached to the locally-injected WalkieMessage so the
        // user can play back what they just sent immediately, without needing
        // to read the encrypted file (which is deleted after upload) or wait
        // for a CloudKit round-trip. It is held in RAM only — never written
        // to disk a second time — and released when conversationMessages clears.
        let plaintextAudioData = try? Data(contentsOf: fileURL)

        let encryptedURL: URL
        do {
            encryptedURL = try AudioEncryption.encrypt(
                fileURL:     fileURL,
                senderID:    senderID,
                recipientID: recipientID
            )
            print("✅ Audio encrypted: \(encryptedURL.lastPathComponent) (\((try? FileManager.default.attributesOfItem(atPath: encryptedURL.path)[.size] as? Int) ?? 0) bytes)")
        } catch {
            print("❌ Encryption failed: \(error.localizedDescription)")
            DispatchQueue.main.async { completion?(error) }
            return
        }

        let record = CKRecord(recordType: "WalkieMessage")
        record["SenderName"]   = senderName                     as CKRecordValue
        record["SenderID"]     = senderID                       as CKRecordValue
        record["RecipientID"]  = recipientID                    as CKRecordValue
        record["Duration"]     = duration                       as CKRecordValue
        record["AudioVersion"] = AudioEncryption.currentVersion as CKRecordValue
        record["Audio"]        = CKAsset(fileURL: encryptedURL)

        let op = CKModifyRecordsOperation(recordsToSave: [record], recordIDsToDelete: nil)
        op.savePolicy       = .allKeys
        op.qualityOfService = .userInitiated

        var completionCalled = false

        op.perRecordSaveBlock = { [weak self] _, result in
            guard let self = self else { return }
            switch result {
            case .success:
                try? FileManager.default.removeItem(at: encryptedURL)
                print("✅ Sent to \(recipientID) (\(String(format: "%.1f", duration))s)")
                self.lastSendDate = Date()

                // Build the local message and attach the in-memory plaintext audio
                // so the user can play it back immediately without decryption
                // and without any file being kept on disk.
                var newMessage = WalkieMessage(record: record)
                newMessage.localAudioData = plaintextAudioData

                DispatchQueue.main.async {
                    // 1. Append to current conversation if open
                    if !self.conversationMessages.contains(where: { $0.id == newMessage.id }) {
                        self.conversationMessages.append(newMessage)
                        self.conversationMessages.sort { $0.timestamp < $1.timestamp }
                    }

                    // 2. BUG FIX: Pin the sent conversation to the list with the real name.
                    // Previously this was called with otherName: recipientID (the phone number)
                    // which caused the row to show the raw number instead of the contact name.
                    self.upsertRecentConversation(
                        message:   newMessage,
                        myID:      senderID,
                        otherID:   recipientID,
                        otherName: recipientName
                    )

                    guard !completionCalled else { return }
                    completionCalled = true
                    completion?(nil)
                }

            case .failure(let error):
                try? FileManager.default.removeItem(at: encryptedURL)
                print("❌ Record save failed: \(error.localizedDescription)")
                guard !completionCalled else { return }
                completionCalled = true
                DispatchQueue.main.async { completion?(error) }
            }
        }

        op.modifyRecordsResultBlock = { result in
            if case .failure(let error) = result {
                try? FileManager.default.removeItem(at: encryptedURL)
                print("❌ Operation failed: \(error.localizedDescription)")
                guard !completionCalled else { return }
                completionCalled = true
                DispatchQueue.main.async { completion?(error) }
            }
        }

        database.add(op)
    }

    // MARK: - Fetch Conversation (detail view)

    func fetchConversation(myID: String, otherID: String) {
        guard !myID.isEmpty, !otherID.isEmpty else { return }

        fetchDebounceTimer?.invalidate()
        fetchDebounceTimer = Timer.scheduledTimer(
            withTimeInterval: fetchDebounceInterval,
            repeats: false
        ) { [weak self] _ in
            self?.performFetchConversation(myID: myID, otherID: otherID)
        }
    }

    private func performFetchConversation(myID: String, otherID: String) {
        let key = "\(myID)-\(otherID)"
        guard !isFetchingConversation || currentConversationKey != key else {
            print("⏭ Skipping duplicate fetch for \(key)")
            return
        }

        currentConversationKey = key
        isFetchingConversation = true
        isFetching             = true
        conversationMessages   = []

        // BUG FIX: Split into two separate queries instead of one OR query.
        //
        // CloudKit's public database does NOT support compound AND/OR predicates
        // across different fields in a single query (it only indexes one field
        // per query). Using NSPredicate with "(SenderID == A AND RecipientID == B)
        // OR (SenderID == B AND RecipientID == A)" silently returns wrong results —
        // it fetches any record where SenderID matches OR RecipientID matches,
        // not the conjunction — so messages from unrelated conversations bleed in.
        //
        // The correct approach is two separate RecipientID queries merged client-side:
        //   Query 1: RecipientID == otherID  (messages I sent to them)
        //   Query 2: RecipientID == myID     (messages sent to me)
        //            filtered client-side to only those from otherID (by SenderID)
        //
        // This is reliable, uses the Queryable RecipientID index, and produces
        // correct results without compound predicates.

        var sent:     [WalkieMessage] = []
        var received: [WalkieMessage] = []
        let group = DispatchGroup()

        // Query 1 — messages I sent to them (RecipientID == otherID)
        group.enter()
        fetch(recipientID: otherID) { messages in
            // Extra client-side filter: only keep messages where I am the sender.
            // This prevents messages from a 3rd party to otherID from appearing.
            sent = messages.filter { $0.senderID == myID }
            group.leave()
        }

        // Query 2 — messages they sent to me (RecipientID == myID)
        group.enter()
        fetch(recipientID: myID) { messages in
            // BUG FIX: Filter by senderID == otherID, not by senderName.
            // senderName filtering broke because:
            //   a) It used the wrong UserDefaults key ("heyecho_display_name"
            //      vs the correct "heytalkie_display_name"), so myName was
            //      always "", and all messages passed the filter.
            //   b) Even with the right key, senderName is mutable and not a
            //      reliable identity field. senderID is stable.
            received = messages.filter { $0.senderID == otherID }
            group.leave()
        }

        group.notify(queue: .main) { [weak self] in
            guard let self = self else { return }
            self.conversationMessages  = (sent + received).sorted { $0.timestamp < $1.timestamp }
            self.isFetching            = false
            self.isFetchingConversation = false
        }
    }

    // MARK: - Fetch All Recent Conversations (list view)

    func fetchRecentConversations(myID: String, myName: String) {
        guard !myID.isEmpty else { return }
        lastKnownMyID   = myID
        lastKnownMyName = myName

        // Skip the server round-trip if we just sent a message.
        // CloudKit takes a few seconds to index new records, so fetching
        // immediately after a send returns stale data that overwrites the
        // locally-upserted entry (which already has the correct timestamp).
        // The upsert keeps the list accurate during this window.
        if Date().timeIntervalSince(lastSendDate) < postSendQuietWindow {
            print("⏳ Skipping fetchRecentConversations — within post-send quiet window")
            return
        }

        isFetching = true

        // BUG FIX: Use two targeted RecipientID queries instead of fetching ALL
        // records and filtering by senderName client-side. The old approach:
        //   a) Downloaded the entire public DB (up to 200 records)
        //   b) Filtered by senderName which was unreliable (see above)
        // The new approach uses the Queryable SenderID index for sent messages
        // and the RecipientID index for received messages, then merges them.

        var sent:     [WalkieMessage] = []
        var received: [WalkieMessage] = []
        let group = DispatchGroup()

        // Messages I sent: SenderID == myID
        group.enter()
        fetchBySender(senderID: myID) { sent = $0; group.leave() }

        // Messages sent to me: RecipientID == myID
        group.enter()
        fetch(recipientID: myID) { received = $0; group.leave() }

        group.notify(queue: .main) { [weak self] in
            guard let self = self else { return }
            let all = (sent + received).sorted { $0.timestamp > $1.timestamp }

            var seen      = Set<String>()
            var summaries = [ConversationSummary]()

            let dismissed = self.dismissedConversationIDs()

            for msg in all {
                // otherID is the person who isn't me in this exchange
                let otherID = (msg.senderID == myID) ? msg.recipientID : msg.senderID
                guard !otherID.isEmpty, otherID != myID else { continue }
                // Skip conversations the user has dismissed — they chose to hide this
                guard !dismissed.contains(otherID) else { continue }

                if !seen.contains(otherID) {
                    seen.insert(otherID)

                    // Resolve the best display name using this priority:
                    //
                    // 1. If this is a RECEIVED message, use msg.senderName —
                    //    the other person typed it themselves when setting up
                    //    their profile. Update the cache so it persists across
                    //    relaunches even if they never send again.
                    //
                    // 2. If this is a SENT message, we don't have their name
                    //    in the record (CloudKit only stores what we put in).
                    //    Look it up from the local contacts cache, which was
                    //    populated when the user picked the contact.
                    //
                    // 3. Fall back to the raw ID (phone number) only if we
                    //    have no other information.
                    let receivedName: String? = (msg.senderID != myID) ? msg.senderName : nil
                    let displayName = self.resolvedName(for: otherID,
                                                        receivedSenderName: receivedName)

                    summaries.append(ConversationSummary(
                        otherID:     otherID,
                        otherName:   displayName,
                        lastMessage: msg
                    ))
                }
            }

            self.recentConversations = summaries
            self.isFetching = false
        }
    }

    // MARK: - Private Fetch Helpers

    private func fetch(recipientID: String, completion: @escaping ([WalkieMessage]) -> Void) {
        let predicate = NSPredicate(format: "RecipientID == %@", recipientID)
        runQuery(predicate: predicate, completion: completion)
    }

    private func fetchBySender(senderID: String, completion: @escaping ([WalkieMessage]) -> Void) {
        // NOTE: SenderID must have a Queryable index in CloudKit Dashboard.
        // If this query fails with "Field 'SenderID' is not marked queryable",
        // add the index in Dashboard → Schema → WalkieMessage → Indexes → Add Index.
        let predicate = NSPredicate(format: "SenderID == %@", senderID)
        runQuery(predicate: predicate, completion: completion)
    }

    private func runQuery(predicate: NSPredicate,
                          limit: Int = 100,
                          completion: @escaping ([WalkieMessage]) -> Void) {
        let query = CKQuery(recordType: "WalkieMessage", predicate: predicate)
        query.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]

        let op = CKQueryOperation(query: query)
        op.resultsLimit = limit
        var results: [WalkieMessage] = []

        op.recordMatchedBlock = { _, result in
            if case .success(let record) = result {
                results.append(WalkieMessage(record: record))
            }
        }
        op.queryResultBlock = { result in
            DispatchQueue.main.async {
                if case .failure(let e) = result { print("Query error: \(e)") }
                completion(results)
            }
        }
        database.add(op)
    }

    // MARK: - Delete & Purge

    func deleteMessage(recordID: CKRecord.ID, completion: ((Error?) -> Void)? = nil) {
        database.delete(withRecordID: recordID) { _, error in
            DispatchQueue.main.async {
                if error == nil {
                    self.conversationMessages.removeAll { $0.id == recordID }
                }
                completion?(error)
            }
        }
    }

    func purgeExpiredMessages() {
        // IMPORTANT: CloudKit's public database does not have a Queryable index
        // on creationDate by default — it is only Sortable. Querying with
        // NSPredicate(format: "creationDate < %@", ...) returns a "field not
        // queryable" error that is swallowed silently, so the purge does nothing.
        //
        // The correct approach: fetch records belonging to this user via the
        // Queryable SenderID and RecipientID indexes, then filter by creationDate
        // client-side before deleting. This only purges records the current user
        // is party to — which is the correct scope for a public database anyway
        // (we should never delete other people's records).
        //
        // Rate-limit: only run once per day using UserDefaults timestamp.
        let lastPurgeKey = "heytalkie_last_purge_date"
        let lastPurge    = UserDefaults.standard.object(forKey: lastPurgeKey) as? Date ?? .distantPast
        guard Date().timeIntervalSince(lastPurge) > 86_400 else {
            print("🧹 Purge skipped — already ran within the last 24 hours")
            return
        }
        UserDefaults.standard.set(Date(), forKey: lastPurgeKey)

        guard !lastKnownMyID.isEmpty else {
            print("🧹 Purge skipped — myID not set yet")
            return
        }

        let cutoff = Date().addingTimeInterval(-messageLifetimeDays * 24 * 60 * 60)
        print("🧹 Starting purge of messages older than \(Int(messageLifetimeDays)) days (before \(cutoff))…")

        var expiredIDs: [CKRecord.ID] = []
        let group = DispatchGroup()

        // Fetch messages I sent (SenderID == myID) and filter by age client-side
        group.enter()
        fetchBySender(senderID: lastKnownMyID) { messages in
            let old = messages.filter { $0.timestamp < cutoff }.map { $0.id }
            expiredIDs.append(contentsOf: old)
            print("🧹 Found \(old.count) expired sent message(s)")
            group.leave()
        }

        // Fetch messages sent to me (RecipientID == myID) and filter by age client-side
        group.enter()
        fetch(recipientID: lastKnownMyID) { messages in
            let old = messages.filter { $0.timestamp < cutoff }.map { $0.id }
            expiredIDs.append(contentsOf: old)
            print("🧹 Found \(old.count) expired received message(s)")
            group.leave()
        }

        group.notify(queue: .main) { [weak self] in
            guard let self = self else { return }
            guard !expiredIDs.isEmpty else {
                print("🧹 Purge complete — no expired records found")
                return
            }
            // Deduplicate in case a message appears in both queries.
            // CKRecord.ID is not reliably Hashable, so deduplicate via recordName string.
            var seen      = Set<String>()
            let uniqueIDs = expiredIDs.filter { seen.insert($0.recordName).inserted }
            print("🧹 Deleting \(uniqueIDs.count) expired record(s) from CloudKit…")
            self.batchDelete(recordIDs: uniqueIDs)
        }
    }

    private func batchDelete(recordIDs: [CKRecord.ID]) {
        stride(from: 0, to: recordIDs.count, by: 400).forEach { start in
            let chunk = Array(recordIDs[start..<min(start + 400, recordIDs.count)])
            let op    = CKModifyRecordsOperation(recordsToSave: nil, recordIDsToDelete: chunk)
            op.modifyRecordsResultBlock = { result in
                DispatchQueue.main.async {
                    if case .success = result {
                        self.conversationMessages.removeAll { chunk.contains($0.id) }
                    }
                }
            }
            database.add(op)
        }
    }

    // MARK: - Subscribe

    func subscribeToNewMessages(myID: String) {
        guard !myID.isEmpty else { return }

        // GHOST NOTIFICATION FIX:
        //
        // The previous code used a fixed subscriptionID "personal_messages_subscription"
        // for ALL users in the PUBLIC database. CloudKit subscriptionIDs in a public
        // database are shared across all users of the container — they are NOT scoped
        // per iCloud account. This meant:
        //
        //   1. Device B calling subscribeToNewMessages() OVERWROTE Device A's
        //      subscription with its own predicate. Device A stopped receiving
        //      notifications entirely.
        //
        //   2. The static alertBody "New HeyTalkie message!" fired for every
        //      matching record across all subscribers, with no user-level filtering.
        //
        // THE FIX — two changes:
        //
        //   a) Use a user-scoped subscriptionID: "msg_sub_<myID>". Each user now
        //      owns exactly one subscription keyed to their ID. No other user can
        //      accidentally overwrite it, and cleanup is deterministic.
        //
        //   b) Use silent pushes only (shouldSendContentAvailable = true,
        //      no alertBody). The app wakes in the background, fetches new messages,
        //      and presents a local notification only after confirming the message
        //      is actually addressed to this user. This prevents any server-side
        //      mis-fire from reaching the user as a visible alert.
        //
        //      The predicate (RecipientID == myID) is still correct and does the
        //      server-side filtering — the silent push approach just adds a second
        //      client-side verification layer for safety.

        // Clean up old fixed-ID subscriptions from previous builds
        let legacyIDs = ["new_messages_subscription", "personal_messages_subscription"]
        for legacyID in legacyIDs {
            database.delete(withSubscriptionID: legacyID) { _, _ in }
        }

        // User-scoped subscription ID — unique per recipient
        let subscriptionID = "msg_sub_\(myID)"

        // Delete and recreate to ensure the predicate is always current
        database.delete(withSubscriptionID: subscriptionID) { [weak self] _, _ in
            guard let self = self else { return }

            let predicate = NSPredicate(format: "RecipientID == %@", myID)
            let sub = CKQuerySubscription(
                recordType:     "WalkieMessage",
                predicate:      predicate,
                subscriptionID: subscriptionID,
                options:        .firesOnRecordCreation
            )

            let info = CKSubscription.NotificationInfo()
            // Silent push only — the app verifies the message client-side
            // before showing any visible notification to the user.
            info.shouldSendContentAvailable = true
            // No alertBody here — the AppDelegate handles presenting a local
            // notification after confirming RecipientID == myID on device.
            sub.notificationInfo = info

            self.database.save(sub) { _, error in
                if let error = error {
                    print("❌ Subscription save failed: \(error.localizedDescription)")
                } else {
                    print("✅ Subscription active for recipientID: \(myID) (ID: \(subscriptionID))")
                }
            }
        }
    }
}

// MARK: - Models

struct ConversationSummary: Identifiable, Hashable {
    let id        = UUID()
    let otherID:  String
    let otherName: String
    let lastMessage: WalkieMessage?

    func hash(into hasher: inout Hasher) { hasher.combine(otherID) }
    static func == (lhs: ConversationSummary, rhs: ConversationSummary) -> Bool {
        lhs.otherID == rhs.otherID
    }
}
