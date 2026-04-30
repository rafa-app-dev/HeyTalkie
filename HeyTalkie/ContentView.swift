//
//  ContentView.swift
//  HeyTalkie
//
//  Created by Rafael Correa on 4/5/26.
//

import SwiftUI

/// Thin shell — owns no state. CloudService is injected from HeyTalkieApp
/// so AppDelegate can hold a weak reference to the same instance.
struct ContentView: View {
    @EnvironmentObject var settings: UserSettings
    @ObservedObject var cloud: CloudService

    var body: some View {
        ConversationListView(cloud: cloud)
            .onAppear {
                // Purge only runs if myID is set (needed to scope the queries)
                // and is rate-limited to once per 24 hours inside CloudService.
                if !settings.myID.isEmpty {
                    cloud.purgeExpiredMessages()
                }
            }
            // Also trigger purge when the user completes profile setup for the first time
            .onChange(of: settings.myID) { newID in
                if !newID.isEmpty {
                    cloud.purgeExpiredMessages()
                }
            }
    }
}
