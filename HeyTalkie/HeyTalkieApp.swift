//
//  HeyTalkieApp.swift
//  HeyTalkie
//
//  Created by Rafael Correa on 4/5/26.
//
import SwiftUI
 
@main
struct HeyTalkieApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var settings = UserSettings()
    @StateObject private var cloud    = CloudService()
 
    var body: some Scene {
        WindowGroup {
            ContentView(cloud: cloud)
                .environmentObject(settings)
                .onAppear {
                    appDelegate.cloudService = cloud
                    if !settings.myID.isEmpty {
                        cloud.subscribeToNewMessages(myID: settings.myID)
                    }
                }
        }
    }
}
 
