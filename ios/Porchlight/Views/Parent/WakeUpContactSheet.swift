import Contacts
import ContactsUI
import SwiftUI
import UIKit

struct WakeUpContactSheet: UIViewControllerRepresentable {
    let alertNumber: String
    var onComplete: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onComplete: onComplete)
    }

    func makeUIViewController(context: Context) -> UINavigationController {
        let contact = WakeUpContactPrefill.mutableContact(alertNumber: alertNumber)
        let controller = CNContactViewController(forNewContact: contact)
        controller.delegate = context.coordinator
        controller.contactStore = context.coordinator.store
        controller.allowsActions = false
        controller.message = "Save this contact, then turn on Emergency Bypass for Ringtone."
        return UINavigationController(rootViewController: controller)
    }

    func updateUIViewController(_ uiViewController: UINavigationController, context: Context) {
        context.coordinator.onComplete = onComplete
    }

    final class Coordinator: NSObject, CNContactViewControllerDelegate {
        let store = CNContactStore()
        var onComplete: (Bool) -> Void

        init(onComplete: @escaping (Bool) -> Void) {
            self.onComplete = onComplete
        }

        func contactViewController(_ viewController: CNContactViewController, didCompleteWith contact: CNContact?) {
            onComplete(WakeUpContactPrefill.marksContactSaved(completedWithContact: contact != nil))
        }
    }
}
