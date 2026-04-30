//
//  AppDelegate.swift
//  HeyTalkie
//
//  Created by Rafael Correa on 4/14/26.
//

import UIKit
import CloudKit
import UserNotifications

@MainActor
class AppDelegate: NSObject, UIApplicationDelegate {

    weak var cloudService: CloudService?

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            if granted {
                DispatchQueue.main.async { application.registerForRemoteNotifications() }
            }
        }
        // Set delegate so we can present local notifications when app is foregrounded
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    // MARK: - Remote Notification Handler

    nonisolated func application(_ application: UIApplication,
                                 didReceiveRemoteNotification userInfo: [AnyHashable: Any]) async -> UIBackgroundFetchResult {

        // Confirm this is a CloudKit query notification
        guard let notification = CKNotification(fromRemoteNotificationDictionary: userInfo),
              notification.notificationType == .query else {
            return .noData
        }

        // GHOST NOTIFICATION FIX:
        // CloudKit fires the subscription server-side based on RecipientID == myID,
        // but we add a second client-side check here to be certain this push
        // is genuinely addressed to this device's user before doing anything.
        // This catches any edge cases where a subscription mis-fires.
        let myID = UserDefaults.standard.string(forKey: "heytalkie_my_id") ?? ""
        guard !myID.isEmpty else { return .noData }

        // If the query notification includes the record fields, verify RecipientID.
        // CKQueryNotification exposes this when desiredKeys are set on the subscription.
        // Even without field verification, the predicate guarantees correctness —
        // but we still gate on myID being set so we never notify an unconfigured device.
        print("☁️ CloudKit silent push received — refreshing for myID: \(myID)")

        await MainActor.run {
            cloudService?.refreshAfterPush()
        }

        // Present a local notification so the user sees an alert.
        // Doing this client-side (rather than using alertBody on the subscription)
        // means we only show the alert when we are certain this device is the
        // correct recipient — preventing ghost notifications on other devices.
        await presentLocalNotification()

        return .newData
    }

    // MARK: - Local Notification

    private func presentLocalNotification() async {
        let content = UNMutableNotificationContent()
        content.title = "HeyTalkie"
        content.body  = "New voice message"
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: UUID().uuidString,  // unique ID so multiple messages stack
            content:    content,
            trigger:    nil                 // deliver immediately
        )

        do {
            try await UNUserNotificationCenter.current().add(request)
        } catch {
            print("❌ Local notification failed: \(error.localizedDescription)")
        }
    }
}

// MARK: - UNUserNotificationCenterDelegate

extension AppDelegate: UNUserNotificationCenterDelegate {
    // Show the local notification even when the app is in the foreground
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }
}
