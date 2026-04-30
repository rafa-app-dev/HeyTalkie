//
//  ProfileSetupView.swift
//  HeyTalkie
//
//  Created by Rafael Correa on 4/15/26.
//
import SwiftUI
import Contacts
 
/// Shown on first launch (as a full-screen cover) and accessible from the
/// profile button in the nav bar for subsequent edits.
struct ProfileSetupView: View {
    @EnvironmentObject var settings: UserSettings
 
    /// Pass true when shown as mandatory onboarding (hides the Cancel button)
    var isOnboarding: Bool = false
 
    @Environment(\.dismiss) private var dismiss
 
    @State private var nameInput:     String   = ""
    @State private var idInput:       String   = ""
    @State private var idSource:      IDSource = .manual
    @State private var errorMessage:  String   = ""
    @State private var isLoadingContacts       = false
 
    private enum IDSource: String, CaseIterable {
        case manual = "Type it in"
        case phone  = "My phone #"
        case email  = "My email"
    }
 
    private var canSave: Bool {
        !nameInput.trimmingCharacters(in: .whitespaces).isEmpty &&
        !idInput.trimmingCharacters(in: .whitespaces).isEmpty
    }
 
    var body: some View {
        NavigationView {
            Form {
                // MARK: About
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(isOnboarding ? "Welcome to HeyTalkie 👋" : "Your Profile")
                            .font(.title2).bold()
                        Text("Your display name is shown to people you message. Your ID is how others address messages to you — use your phone number or email.")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }
                    .padding(.vertical, 4)
                }
 
                // MARK: Display Name
                Section(header: Text("Display Name")) {
                    TextField("e.g. Raquel", text: $nameInput)
                        .autocapitalization(.words)
                        .disableAutocorrection(true)
                }
 
                // MARK: My ID
                Section(
                    header: Text("My ID"),
                    footer: Text("Must match what friends type when sending you a message. Phone numbers are stored as digits only (e.g. 15551234567).")
                ) {
                    Picker("Source", selection: $idSource) {
                        ForEach(IDSource.allCases, id: \.self) { Text($0.rawValue) }
                    }
                    .pickerStyle(.segmented)
                    .padding(.vertical, 4)
                    .onChange(of: idSource) { _ in
                        if idSource != .manual { idInput = ""; errorMessage = "" }
                    }
 
                    if idSource == .manual {
                        TextField("Phone number or email", text: $idInput)
                            .autocapitalization(.none)
                            .keyboardType(.emailAddress)
                    } else {
                        if isLoadingContacts {
                            HStack { ProgressView(); Text("Reading Contacts…").foregroundColor(.secondary) }
                        } else {
                            HStack {
                                Text(idInput.isEmpty ? "Tap to load from Contacts" : idInput)
                                    .foregroundColor(idInput.isEmpty ? .secondary : .primary)
                                Spacer()
                                Button("Load") { loadFromContacts() }.buttonStyle(.borderless)
                            }
                        }
                    }
 
                    if !errorMessage.isEmpty {
                        Text(errorMessage).font(.caption).foregroundColor(.red)
                    }
                }
 
                // MARK: Save
                Section {
                    Button(action: save) {
                        HStack {
                            Spacer()
                            Text(isOnboarding ? "Get Started" : "Save Profile").fontWeight(.semibold)
                            Spacer()
                        }
                    }
                    .disabled(!canSave)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !isOnboarding {
                    ToolbarItem(placement: .navigationBarLeading) {
                        Button("Cancel") { dismiss() }
                    }
                }
            }
            .onAppear {
                nameInput = settings.displayName
                idInput   = settings.myID
            }
        }
    }
 
    // MARK: - Save
 
    private func save() {
        let name = nameInput.trimmingCharacters(in: .whitespaces)
        let id   = idInput.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !id.isEmpty else {
            errorMessage = "Both fields are required."
            return
        }
        settings.displayName = name
        settings.myID        = id
        errorMessage         = ""
        dismiss()
    }
 
    // MARK: - Load from Contacts (iOS 16+ approach)
 
    private func loadFromContacts() {
        isLoadingContacts = true
        errorMessage      = ""
 
        DispatchQueue.global(qos: .userInitiated).async {
            let store = CNContactStore()
            store.requestAccess(for: .contacts) { granted, _ in
                guard granted else {
                    DispatchQueue.main.async {
                        isLoadingContacts = false
                        errorMessage = "Contacts access denied. Type your ID manually."
                    }
                    return
                }
 
                let keysToFetch: [CNKeyDescriptor] = [
                    CNContactPhoneNumbersKey  as CNKeyDescriptor,
                    CNContactEmailAddressesKey as CNKeyDescriptor
                ]
                let request       = CNContactFetchRequest(keysToFetch: keysToFetch)
                request.predicate = CNContact.predicateForContactsInContainer(
                    withIdentifier: store.defaultContainerIdentifier()
                )
 
                var meContact: CNContact?
                do {
                    try store.enumerateContacts(with: request) { contact, stop in
                        if contact.contactType == .person,
                           let isMe = contact.value(forKey: "isMe") as? Bool, isMe {
                            meContact = contact
                            stop.pointee = true
                        }
                    }
                } catch {
                    DispatchQueue.main.async {
                        isLoadingContacts = false
                        errorMessage = "Failed to read contacts: \(error.localizedDescription)"
                    }
                    return
                }
 
                DispatchQueue.main.async {
                    isLoadingContacts = false
                    guard let me = meContact else {
                        errorMessage = "No 'Me' card found. Go to Contacts → tap your name → set as My Card. Or type your ID manually."
                        return
                    }
                    switch idSource {
                    case .phone:
                        if let phone = me.phoneNumbers.first?.value.stringValue {
                            idInput = phone.components(
                                separatedBy: CharacterSet.decimalDigits.inverted
                            ).joined()
                        } else {
                            errorMessage = "No phone number on your contact card."
                        }
                    case .email:
                        if let email = me.emailAddresses.first?.value as String? {
                            idInput = email
                        } else {
                            errorMessage = "No email on your contact card."
                        }
                    case .manual:
                        break
                    }
                }
            }
        }
    }
}
 
#Preview {
    ProfileSetupView(isOnboarding: true).environmentObject(UserSettings())
}
 
