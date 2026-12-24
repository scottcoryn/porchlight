import Contacts
import Foundation

enum WakeUpContactPrefill {
    static let givenName = "Porchlight"
    static let familyName = "Wake-Up"
    static let organizationName = "Porchlight"
    static let displayName = "Porchlight Wake-Up"
    static let note = "Porchlight overnight wake-up calls. Open Ringtone and turn on Emergency Bypass so this contact can ring through Silent Mode and Sleep Focus."

    static func phoneNumber(_ alertNumber: String) -> String {
        alertNumber.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Save or Done returns a contact. Cancel returns nil and must not mark the contact saved.
    static func marksContactSaved(completedWithContact: Bool) -> Bool {
        completedWithContact
    }

    static func mutableContact(alertNumber: String) -> CNMutableContact {
        let contact = CNMutableContact()
        contact.givenName = givenName
        contact.familyName = familyName
        contact.organizationName = organizationName
        let phone = phoneNumber(alertNumber)
        if !phone.isEmpty {
            contact.phoneNumbers = [
                CNLabeledValue(
                    label: CNLabelPhoneNumberMobile,
                    value: CNPhoneNumber(stringValue: phone)
                )
            ]
        }
        contact.note = note
        return contact
    }
}
