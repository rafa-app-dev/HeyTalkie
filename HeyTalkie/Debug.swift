//
//  Debug.swift
//  HeyTalkie
//
//  Created by Rafael Correa on 4/15/26.
//

import SwiftUI
import CloudKit
 
struct DebugView: View {
    @ObservedObject var cloud: CloudService
    @EnvironmentObject var settings: UserSettings
 
    @State private var targetRecipientID = ""
    @State private var senderName        = "Test Sender"
    @State private var statusLog: [String] = []
 
    var body: some View {
        NavigationView {
            Form {
 
                // MARK: Your Profile
                Section(header: Text("Your Profile")) {
                    LabeledValue(label: "Display Name", value: settings.displayName)
                    LabeledValue(label: "My ID",        value: settings.myID)
                    Button("Reset Profile") { settings.reset() }
                        .foregroundColor(.red)
                }
 
                // MARK: Seed Test Messages
                Section(header: Text("Seed a Test Message")) {
                    TextField("RecipientID (phone or email)", text: $targetRecipientID)
                        .autocapitalization(.none)
                        .keyboardType(.emailAddress)
                    TextField("Sender Name", text: $senderName)
 
                    Button(action: seedSilentMessage) {
                        Label("Send 1 Silent Message", systemImage: "paperplane.fill")
                    }
                    .disabled(targetRecipientID.isEmpty)
 
                    Button(action: seedMultipleMessages) {
                        Label("Seed 3 Messages", systemImage: "tray.and.arrow.down.fill")
                    }
                    .disabled(targetRecipientID.isEmpty)
                }
 
                // MARK: Conversation In Memory
                Section(header: Text("Conversation In Memory (\(cloud.conversationMessages.count))")) {
                    if cloud.conversationMessages.isEmpty {
                        Text("No messages loaded yet.")
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(cloud.conversationMessages, id: \.id) { msg in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(msg.senderName).font(.subheadline).bold()
                                    Spacer()
                                    Text(msg.durationString.isEmpty ? "no audio" : msg.durationString)
                                        .font(.caption2).foregroundColor(.secondary)
                                }
                                Text("SenderID: \(msg.senderID)")
                                    .font(.caption2).foregroundColor(.secondary)
                                Text("To: \(msg.recipientID)")
                                    .font(.caption2).foregroundColor(.secondary)
                                Text(msg.timestamp, style: .relative)
                                    .font(.caption2).foregroundColor(.secondary)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
 
                // MARK: Refresh
                Section(header: Text("Manual Fetch")) {
                    TextField("Other person's ID", text: $targetRecipientID)
                        .autocapitalization(.none)
                    Button(action: refreshConversation) {
                        if cloud.isFetching {
                            HStack { ProgressView(); Text("Fetching…") }
                        } else {
                            Label("Fetch Conversation", systemImage: "arrow.down.circle.fill")
                        }
                    }
                    .disabled(targetRecipientID.isEmpty || cloud.isFetching)
                }
 
                // MARK: Log
                if !statusLog.isEmpty {
                    Section(header: HStack {
                        Text("Log")
                        Spacer()
                        Button("Clear") { statusLog.removeAll() }.font(.caption)
                    }) {
                        ForEach(statusLog.reversed(), id: \.self) { entry in
                            Text(entry).font(.caption2).foregroundColor(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("🛠 Debug Panel")
            .navigationBarTitleDisplayMode(.inline)
        }
        .onAppear {
            if targetRecipientID.isEmpty { targetRecipientID = settings.myID }
        }
    }
 
    // MARK: - Actions
 
    private func seedSilentMessage() {
        log("Seeding to \(targetRecipientID)…")
        let record = CKRecord(recordType: "WalkieMessage")
        record["SenderName"]  = senderName        as CKRecordValue
        record["SenderID"]    = settings.myID     as CKRecordValue
        record["RecipientID"] = targetRecipientID as CKRecordValue
 
        let container = CKContainer(identifier: "iCloud.comrafaelcorrea.HeyTalkie")
        container.publicCloudDatabase.save(record) { _, error in
            DispatchQueue.main.async {
                if let error = error {
                    log("❌ \(error.localizedDescription)")
                } else {
                    log("✅ Seeded 1 message from \(senderName)")
                    refreshConversation()
                }
            }
        }
    }
 
    private func seedMultipleMessages() {
        let names = ["Alice", "Bob", "Charlie"]
        let container = CKContainer(identifier: "iCloud.comrafaelcorrea.HeyTalkie")
        for (index, name) in names.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(index) * 0.6) {
                let record = CKRecord(recordType: "WalkieMessage")
                record["SenderName"]  = name              as CKRecordValue
                record["SenderID"]    = settings.myID     as CKRecordValue
                record["RecipientID"] = targetRecipientID as CKRecordValue
                container.publicCloudDatabase.save(record) { _, error in
                    DispatchQueue.main.async {
                        if let error = error {
                            log("❌ \(name): \(error.localizedDescription)")
                        } else {
                            log("✅ Seeded \(name)")
                            if name == names.last { refreshConversation() }
                        }
                    }
                }
            }
        }
    }
 
    private func refreshConversation() {
        guard !targetRecipientID.isEmpty, !settings.myID.isEmpty else {
            log("⚠️ Set both My ID (profile) and a RecipientID first.")
            return
        }
        log("Fetching: me=\(settings.myID) other=\(targetRecipientID)")
        cloud.fetchConversation(myID: settings.myID, otherID: targetRecipientID)
    }
 
    private func log(_ message: String) {
        let ts = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
        statusLog.append("[\(ts)] \(message)")
    }
}
 
// MARK: - Helper
 
private struct LabeledValue: View {
    let label: String
    let value: String
 
    var body: some View {
        HStack {
            Text(label).foregroundColor(.secondary)
            Spacer()
            Text(value.isEmpty ? "Not set" : value)
                .fontWeight(value.isEmpty ? .regular : .medium)
                .foregroundColor(value.isEmpty ? .secondary : .primary)
        }
    }
}
 
#Preview {
    DebugView(cloud: CloudService()).environmentObject(UserSettings())
}
 
