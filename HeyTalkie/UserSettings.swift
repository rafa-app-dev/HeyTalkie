//
//  UserSettings.swift
//  HeyTalkie
//
//  Created by Rafael Correa on 4/15/26.
//

import Foundation
import Combine
 
/// Persists the user's display name and ID across launches using UserDefaults.
/// Inject this as a @StateObject at the app root and pass it down via @EnvironmentObject.
class UserSettings: ObservableObject {
 
    // The name shown to recipients (e.g. "Rafael")
    @Published var displayName: String {
        didSet { UserDefaults.standard.set(displayName, forKey: Keys.displayName) }
    }
 
    // The unique ID others address messages to — normalized phone or email.
    @Published var myID: String {
        didSet { UserDefaults.standard.set(myID, forKey: Keys.myID) }
    }
 
    /// True when the user has never completed profile setup
    var isFirstLaunch: Bool {
        displayName.isEmpty || myID.isEmpty
    }
 
    private enum Keys {
        static let displayName = "heytalkie_display_name"
        static let myID        = "heytalkie_my_id"
    }
 
    init() {
        self.displayName = UserDefaults.standard.string(forKey: Keys.displayName) ?? ""
        self.myID        = UserDefaults.standard.string(forKey: Keys.myID)        ?? ""
    }
 
    /// Clears saved profile — useful for testing / debug panel
    func reset() {
        displayName = ""
        myID        = ""
    }
}
 
