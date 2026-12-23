import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var showPaywall = false

    var body: some View {
        Form {
            Section("Preview") {
                Toggle("Demo / Preview Mode", isOn: Binding(
                    get: { model.demoMode },
                    set: { model.setDemoMode($0) }
                ))
            }
            Section("Family") {
                if let family = model.activeFamily {
                    LabeledContent("Invite code", value: family.inviteCode)
                    LabeledContent("Role", value: model.activeRole.title)
                }
            }
            Section("Subscription") {
                Button("Porchlight Family plans") { showPaywall = true }
                    .font(Theme.buttonFont)
                Text("$4.99/month or $39.99/year after a 14-day free trial.")
                    .font(Theme.captionFont)
                    .foregroundStyle(Theme.textSecondary)
                    .monospacedDigit()
            }
            Section {
                Button("Sign out", role: .destructive) { model.signOut() }
                    .font(Theme.buttonFont)
            }
        }
        .scrollContentBackground(.hidden)
        .background(PorchBackground())
        .navigationTitle("Settings")
        .sheet(isPresented: $showPaywall) { PaywallView() }
    }
}
