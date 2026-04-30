//
//  ContactPicker.swift
//  HeyTalkie
//

import SwiftUI
import ContactsUI
 
struct ContactPicker: UIViewControllerRepresentable {
    /// Callback: (displayName, normalizedID)
    var onSelect: (String, String) -> Void
 
    func makeUIViewController(context: Context) -> CNContactPickerViewController {
        let picker = CNContactPickerViewController()
        picker.delegate = context.coordinator
        picker.displayedPropertyKeys = [CNContactPhoneNumbersKey, CNContactEmailAddressesKey]
        return picker
    }
 
    func updateUIViewController(_ uiViewController: CNContactPickerViewController, context: Context) {}
 
    func makeCoordinator() -> Coordinator { Coordinator(self) }
 
    class Coordinator: NSObject, CNContactPickerDelegate {
        var parent: ContactPicker
 
        init(_ parent: ContactPicker) { self.parent = parent }
 
        func contactPicker(_ picker: CNContactPickerViewController, didSelect contact: CNContact) {
            let fullName    = "\(contact.givenName) \(contact.familyName)".trimmingCharacters(in: .whitespaces)
            let displayName = fullName.isEmpty ? "Unknown" : fullName
 
            var selectedID = displayName
            if let phone = contact.phoneNumbers.first?.value.stringValue {
                // Normalize to digits only: "+1 (555) 867-5309" → "15558675309"
                selectedID = phone.components(separatedBy: CharacterSet.decimalDigits.inverted).joined()
            } else if let email = contact.emailAddresses.first?.value as String? {
                selectedID = email
            }
 
            parent.onSelect(displayName, selectedID)
        }
    }
}
 
