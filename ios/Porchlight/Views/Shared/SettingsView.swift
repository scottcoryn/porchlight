import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var demo: DemoStore
    @State private var showPaywall = false
    @State private var morningEnabled = true
    @State private var morningTime = MorningReportClock.defaultTime
    @State private var morningPrefsReady = false

    var body: some View {
        Form {
            Section("Preview") {
                Toggle("Demo / Preview Mode", isOn: Binding(
                    get: { model.demoMode },
                    set: { model.setDemoMode($0) }
                ))
            }
            if model.activeRole == .parent {
                Section("Morning report") {
                    Toggle("Morning Report Notification", isOn: $morningEnabled)
                    if morningEnabled {
                        Picker("Delivery time", selection: $morningTime) {
                            ForEach(MorningReportClock.slots, id: \.self) { slot in
                                Text(MorningReportClock.display(slot)).tag(slot)
                            }
                        }
                    }
                    Text("Optional morning push with last night's arrival summary. Default is 7:00 AM.")
                        .font(Theme.captionFont)
                        .foregroundStyle(Theme.textSecondary)
                    if model.demoMode {
                        Button("Send Test Morning Notification") {
                            Task { await model.sendDemoMorningReportNotification() }
                        }
                        .font(Theme.buttonFont)
                    }
                }
                .onChange(of: morningEnabled) { _, enabled in
                    guard morningPrefsReady else { return }
                    Task { await model.saveMorningReportPrefs(enabled: enabled, time: morningTime) }
                }
                .onChange(of: morningTime) { _, time in
                    guard morningPrefsReady else { return }
                    Task { await model.saveMorningReportPrefs(enabled: morningEnabled, time: time) }
                }
            }
            Section("Family") {
                if let family = model.activeFamily {
                    LabeledContent("Invite code", value: family.inviteCode)
                    LabeledContent("Role", value: model.activeRole.title)
                    LabeledContent("Teens", value: "\(model.parentTeens.count)")
                }
            }
            .monospacedDigit()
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
        .background {
            if model.activeRole == .parent {
                TwilightCanvas()
            } else {
                Color(hex: 0xF9F7F3).ignoresSafeArea()
            }
        }
        .navigationTitle("Settings")
        .sheet(isPresented: $showPaywall) { PaywallView() }
        .onAppear {
            morningPrefsReady = false
            loadMorningPrefs()
            DispatchQueue.main.async { morningPrefsReady = true }
        }
    }

    private func loadMorningPrefs() {
        if model.demoMode {
            morningEnabled = demo.morningReportPushEnabled
            morningTime = demo.morningReportTime
        } else {
            morningEnabled = model.morningReportPushEnabled
            morningTime = model.morningReportTime
        }
    }
}
