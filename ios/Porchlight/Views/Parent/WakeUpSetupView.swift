import SwiftUI
import UIKit

struct WakeUpSetupView: View {
    @EnvironmentObject private var model: AppModel
    @State private var testMessage: String?
    @State private var contactMessage: String?
    @State private var showContactSheet = false
    @State private var phoneDraft = ""
    @State private var savingPhone = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Wake-up call setup")
                        .font(Theme.headlineFont)
                        .foregroundStyle(Theme.textPrimary)
                    Text("Porchlight calls this number only if a teen misses curfew and the first push is not acknowledged. Save the Porchlight contact, then turn on Emergency Bypass so the call can break through Silent Mode and Sleep Focus.")
                        .font(Theme.bodyFont)
                        .foregroundStyle(Theme.textSecondary)
                    Text("iOS does not let apps read whether Emergency Bypass is on, so Porchlight waits for you to confirm it.")
                        .font(Theme.captionFont)
                        .foregroundStyle(Theme.textSecondary)

                    PorchCard {
                        VStack(alignment: .leading, spacing: 10) {
                            labeled("1", "Save the prefilled Porchlight contact.")
                            labeled("2", "Open that contact, tap Edit, then Ringtone, and turn on Emergency Bypass.")
                            labeled("3", "Place a test call and confirm it rings on silent.")
                        }
                    }

                    Button("Save Porchlight contact") {
                        contactMessage = nil
                        if alertNumber.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            contactMessage = "Porchlight does not have an alert number to save yet."
                        } else {
                            showContactSheet = true
                        }
                    }
                    .buttonStyle(PorchButtonStyle())

                    if let contactMessage {
                        Text(contactMessage)
                            .font(Theme.captionFont)
                            .foregroundStyle(Theme.statusAlert)
                    }

                    if model.contactExported {
                        Text("Contact saved. Open Porchlight Wake-Up in Contacts, tap Edit, then Ringtone, and turn on Emergency Bypass.")
                            .font(Theme.captionFont)
                            .foregroundStyle(Theme.statusSafe)
                    } else {
                        Text("The contact is saved only after you tap Save or Done. Cancel leaves this step unfinished.")
                            .font(Theme.captionFont)
                            .foregroundStyle(Theme.textSecondary)
                    }

                    Toggle("I saved the contact and turned on Emergency Bypass", isOn: Binding(
                        get: { model.emergencyBypassConfirmed },
                        set: { model.setEmergencyBypassConfirmed($0) }
                    ))
                    .tint(Theme.accentAmber)
                    .foregroundStyle(Theme.textPrimary)

                    wakeUpPhoneCard

                    Text(WakeUpPhoneHydration.destinationCaption(model.phoneE164))
                        .font(Theme.bodyFont)
                        .foregroundStyle(model.phoneE164.isEmpty ? Theme.statusAlert : Theme.textPrimary)
                        .monospacedDigit()

                    Button("Send Test Wake-Up Call") {
                        Task { await sendTest() }
                    }
                    .buttonStyle(PorchButtonStyle(filled: false))
                    .disabled(model.phoneE164.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .opacity(model.phoneE164.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.55 : 1)

                    if model.phoneE164.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text("Save a wake-up phone before sending a test call.")
                            .font(Theme.captionFont)
                            .foregroundStyle(Theme.textSecondary)
                    }

                    if let testMessage {
                        Text(testMessage)
                            .font(Theme.bodyFont)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                .padding(20)
            }
            .background(TwilightCanvas())
            .navigationTitle("Emergency Bypass")
            .sheet(isPresented: $showContactSheet) {
                WakeUpContactSheet(alertNumber: alertNumber) { saved in
                    if saved {
                        model.markContactExported()
                    }
                    showContactSheet = false
                }
            }
            .onAppear {
                if phoneDraft.isEmpty {
                    phoneDraft = model.phoneE164
                }
            }
            .onChange(of: model.phoneE164) { _, newValue in
                if phoneDraft.isEmpty {
                    phoneDraft = newValue
                }
            }
        }
    }

    private var wakeUpPhoneCard: some View {
        PorchCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Your wake-up phone")
                    .font(Theme.headlineFont)
                    .foregroundStyle(Theme.textPrimary)
                Text("Porchlight dials this number for missed-curfew wake-up calls and the test call.")
                    .font(Theme.captionFont)
                    .foregroundStyle(Theme.textSecondary)
                TextField("10-digit phone", text: $phoneDraft)
                    .keyboardType(.phonePad)
                    .textContentType(.telephoneNumber)
                    .twilightGlassField()
                Button(savingPhone ? "Saving…" : "Save wake-up phone") {
                    Task { await savePhone() }
                }
                .buttonStyle(PorchButtonStyle())
                .disabled(savingPhone)
                if let message = model.wakeUpPhoneSaveMessage {
                    Text(message)
                        .font(Theme.captionFont)
                        .foregroundStyle(model.wakeUpPhoneSaveFailed ? Theme.statusAlert : Theme.statusSafe)
                }
            }
        }
    }

    private func savePhone() async {
        savingPhone = true
        defer { savingPhone = false }
        let saved = await model.saveWakeUpPhone(phoneDraft)
        if saved {
            phoneDraft = model.phoneE164
        }
    }

    private var alertNumber: String {
        model.activeFamily?.twilioAlertNumber ?? AppConfig.twilioAlertNumber
    }

    private func labeled(_ number: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(number)
                .font(Theme.headlineFont)
                .foregroundStyle(Theme.accentAmber)
                .frame(width: 18)
                .monospacedDigit()
            Text(text)
                .font(Theme.bodyFont)
                .foregroundStyle(Theme.textPrimary)
        }
    }

    private func sendTest() async {
        if model.demoMode {
            testMessage = WakeUpPhoneHydration.demoTestCallMessage(
                destination: model.phoneE164,
                alertNumber: alertNumber
            )
            return
        }
        do {
            let result = try await APIClient.shared.invoke("test-wake-call")
            testMessage = result["message"] as? String ?? "Test call requested."
        } catch {
            testMessage = error.localizedDescription
        }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    var items: [Any]
    var onComplete: ((Bool) -> Void)? = nil

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, completed, _, _ in
            onComplete?(completed)
        }
        return controller
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
