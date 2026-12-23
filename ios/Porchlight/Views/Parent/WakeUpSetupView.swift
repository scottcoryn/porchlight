import SwiftUI
import UIKit

struct WakeUpSetupView: View {
    @EnvironmentObject private var model: AppModel
    @State private var shareURL: URL?
    @State private var testMessage: String?
    @State private var showShare = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Wake-up call setup")
                        .font(Theme.headlineFont)
                        .foregroundStyle(Theme.textPrimary)
                    Text("Porchlight calls this number only if a teen misses curfew and the first push is not acknowledged. Save the contact, then turn on Emergency Bypass so the call can break through Silent Mode and Sleep Focus.")
                        .font(Theme.bodyFont)
                        .foregroundStyle(Theme.textSecondary)

                    PorchCard {
                        VStack(alignment: .leading, spacing: 10) {
                            labeled("1", "Export the Porchlight contact card.")
                            labeled("2", "Open the card and tap Create New Contact.")
                            labeled("3", "Tap Edit, then Ringtone.")
                            labeled("4", "Turn on Emergency Bypass.")
                            labeled("5", "Repeat for Text Tone if you want SMS alerts later.")
                            labeled("6", "Place a test call and confirm it rings on silent.")
                        }
                    }

                    Button("Export Porchlight contact card") {
                        shareURL = try? ContactCardExporter.writeTemporaryCard(phoneNumber: alertNumber)
                        showShare = shareURL != nil
                        if shareURL != nil {
                            model.markWakeUpReady()
                        }
                    }
                    .buttonStyle(PorchButtonStyle())

                    Button("Send Test Wake-Up Call") {
                        Task { await sendTest() }
                    }
                    .buttonStyle(PorchButtonStyle(filled: false))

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
            .sheet(isPresented: $showShare) {
                if let shareURL {
                    ShareSheet(items: [shareURL])
                }
            }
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
            testMessage = "Demo Mode: a test wake-up call would ring \(alertNumber). On a real phone, confirm it breaks through Silent Mode."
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
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
