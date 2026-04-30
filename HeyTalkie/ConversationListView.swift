//
//  ConversationListView.swift
//  HeyTalkie
//
//  Created by Rafael Correa on 4/22/26.
//

import SwiftUI

struct ConversationListView: View {
    @EnvironmentObject var settings: UserSettings
    @ObservedObject var cloud: CloudService

    @State private var showingPicker      = false
    @State private var showingProfile     = false
    @State private var showingDebug       = false
    @State private var newRecipientName   = ""
    @State private var newRecipientID     = ""

    // Path-based navigation for iOS 16+ stability
    @State private var navigationPath = NavigationPath()

    var body: some View {
        NavigationStack(path: $navigationPath) {
            ZStack {
                if cloud.recentConversations.isEmpty && !cloud.isFetching {
                    emptyState
                } else {
                    conversationList
                }
            }
            .navigationTitle("HeyTalkie")
            .navigationBarTitleDisplayMode(.large)
            .toolbar { toolbarItems }
            .navigationDestination(for: ConversationSummary.self) { summary in
                ConversationView(
                    cloud:         cloud,
                    recipientID:   summary.otherID,
                    recipientName: summary.otherName,
                    onMessageSent: { refresh() }
                )
            }
            .sheet(isPresented: $showingPicker) {
                ContactPicker { name, id in
                    showingPicker    = false
                    newRecipientName = name
                    newRecipientID   = id
                    // Persist the contact name so the list shows it correctly
                    // after a relaunch, even before they reply with their profile name.
                    cloud.cacheContactName(name, for: id)
                    // If this contact was previously dismissed, re-surface them
                    // since the user is explicitly choosing to talk to them again.
                    cloud.undismissConversation(otherID: id)
                    let newChat = ConversationSummary(
                        otherID:     id,
                        otherName:   name,
                        lastMessage: nil
                    )
                    navigationPath.append(newChat)
                }
            }
            .sheet(isPresented: $showingProfile) {
                ProfileSetupView(isOnboarding: false).environmentObject(settings)
            }
            .sheet(isPresented: $showingDebug) {
                DebugView(cloud: cloud).environmentObject(settings)
            }
        }
        .fullScreenCover(isPresented: .constant(settings.isFirstLaunch)) {
            ProfileSetupView(isOnboarding: true).environmentObject(settings)
        }
        .onAppear { refresh() }
        .onChange(of: settings.myID) { newID in
            refresh()
            if !newID.isEmpty { cloud.subscribeToNewMessages(myID: newID) }
        }
    }

    // MARK: - Subviews

    private var conversationList: some View {
        List {
            if cloud.isFetching {
                HStack {
                    Spacer()
                    ProgressView("Loading…")
                    Spacer()
                }
                .listRowBackground(Color.clear)
            }

            ForEach(cloud.recentConversations) { summary in
                NavigationLink(value: summary) {
                    ConversationRow(summary: summary)
                }
            }
            .onDelete { indexSet in
                // Persist the dismissal so these conversations don't reappear
                // on relaunch. dismissConversation() also removes from the live
                // list, so we don't need a separate local remove call.
                for idx in indexSet {
                    let otherID = cloud.recentConversations[idx].otherID
                    cloud.dismissConversation(otherID: otherID)
                }
            }
        }
        .listStyle(.insetGrouped)
        .refreshable { refresh() }
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "bubble.left.and.bubble.right")
                .font(.system(size: 60))
                .foregroundColor(.blue.opacity(0.4))
            Text("No conversations yet")
                .font(.title3).bold()
            Text("Tap the compose button to start\na new conversation.")
                .multilineTextAlignment(.center)
                .foregroundColor(.secondary)
            Button(action: { showingPicker = true }) {
                Label("New Conversation", systemImage: "square.and.pencil")
                    .padding(.horizontal, 24).padding(.vertical, 10)
                    .background(Color.blue)
                    .foregroundColor(.white)
                    .cornerRadius(20)
            }
            .padding(.top, 8)
            Spacer()
        }
        .padding()
    }

    @ToolbarContentBuilder
    private var toolbarItems: some ToolbarContent {
        ToolbarItem(placement: .navigationBarLeading) {
            Button(action: { showingProfile = true }) {
                HStack(spacing: 4) {
                    Image(systemName: "person.circle.fill")
                        .foregroundColor(.blue)
                    Text(settings.displayName.isEmpty ? "Set up profile" : settings.displayName)
                        .font(.subheadline)
                        .foregroundColor(settings.displayName.isEmpty ? .orange : .primary)
                }
            }
        }
        ToolbarItem(placement: .navigationBarTrailing) {
            HStack(spacing: 16) {
                Button(action: { showingDebug = true }) {
                    Image(systemName: "wrench.and.screwdriver")
                        .foregroundColor(.secondary)
                }
                Button(action: { showingPicker = true }) {
                    Image(systemName: "square.and.pencil")
                        .foregroundColor(.blue)
                }
            }
        }
    }

    private func refresh() {
        guard !settings.myID.isEmpty else { return }
        cloud.fetchRecentConversations(myID: settings.myID, myName: settings.displayName)
    }
}

// MARK: - Conversation Row

private struct ConversationRow: View {
    @EnvironmentObject var settings: UserSettings
    let summary: ConversationSummary

    private var timeString: String {
        guard let msg = summary.lastMessage else { return "" }
        if Calendar.current.isDateInToday(msg.timestamp) {
            let f = DateFormatter(); f.timeStyle = .short
            return f.string(from: msg.timestamp)
        } else {
            let f = DateFormatter(); f.dateStyle = .short
            return f.string(from: msg.timestamp)
        }
    }

    private var subtitle: String {
        guard let msg = summary.lastMessage else { return "New conversation" }
        let dur    = msg.durationString
        let prefix = (msg.senderID == settings.myID) ? "Sent" : "Received"
        if dur.isEmpty { return "\(prefix) voice message" }
        return "🎙 \(prefix) • \(dur)"
    }

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(Color.blue.opacity(0.15))
                    .frame(width: 48, height: 48)
                Text(String(summary.otherName.prefix(1)).uppercased())
                    .font(.title3).bold()
                    .foregroundColor(.blue)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(summary.otherName)
                    .font(.headline)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            if summary.lastMessage != nil {
                Text(timeString)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}
