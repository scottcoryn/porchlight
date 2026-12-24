import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var demo: DemoStore
    @State private var showPaywall = false
    @State private var showWakeUpSetup = false
    @State private var morningEnabled = true
    @State private var morningTime = MorningReportClock.defaultTime
    @State private var morningPrefsReady = false

    var body: some View {
        Group {
            if model.activeRole == .parent {
                parentSettings
            } else {
                teenSettings
            }
        }
        .sheet(isPresented: $showPaywall) { PaywallView() }
        .sheet(isPresented: $showWakeUpSetup) { WakeUpSetupView() }
        .onAppear {
            morningPrefsReady = false
            loadMorningPrefs()
            model.liveActivity.refreshState()
            DispatchQueue.main.async { morningPrefsReady = true }
        }
    }

    private var parentSettings: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GlassSection(title: "Preview") {
                    if model.demoMode {
                        Button("Exit Demo Mode") {
                            model.switchToLiveMode()
                        }
                        .buttonStyle(PorchButtonStyle())
                    } else {
                        Button("Try Demo Mode") {
                            model.signInDemo(role: .parent)
                        }
                        .buttonStyle(PorchButtonStyle(filled: false))
                    }
                }

                GlassSection(title: "Morning report") {
                    Toggle("Morning Report Notification", isOn: $morningEnabled)
                        .tint(Theme.accentAmber)
                    if morningEnabled {
                        Picker("Delivery time", selection: $morningTime) {
                            ForEach(MorningReportClock.slots, id: \.self) { slot in
                                Text(MorningReportClock.display(slot)).tag(slot)
                            }
                        }
                        .pickerStyle(.menu)
                        .tint(Theme.accentAmber)
                    }
                    Text("Optional morning push with last night's arrival summary. Default is 7:00 AM.")
                        .font(Theme.captionFont)
                        .foregroundStyle(Theme.textSecondary)
                    if model.demoMode {
                        Button("Send Test Morning Notification") {
                            Task { await model.sendDemoMorningReportNotification() }
                        }
                        .buttonStyle(PorchButtonStyle(filled: false))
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

                GlassSection(title: "Wake-up phone") {
                    labeled("Current number", model.phoneE164.isEmpty ? "Not set" : model.phoneE164)
                    Text(WakeUpPhoneHydration.destinationCaption(model.phoneE164))
                        .font(Theme.captionFont)
                        .foregroundStyle(Theme.textSecondary)
                    Button("Wake-up call setup") {
                        showWakeUpSetup = true
                    }
                    .font(Theme.buttonFont)
                    .foregroundStyle(Theme.accentAmber)
                }

                GlassSection(title: "Live Activity") {
                    Text("Lock Screen and Dynamic Island start automatically during tonight's curfew window.")
                        .font(Theme.captionFont)
                        .foregroundStyle(Theme.textSecondary)
                    Button(model.liveActivity.isActive ? "Stop Live Activity" : "Start Live Activity") {
                        Task {
                            if model.liveActivity.isActive {
                                await model.stopLiveActivityFromSettings()
                            } else {
                                await model.startLiveActivityFromSettings()
                            }
                        }
                    }
                    .buttonStyle(PorchButtonStyle(filled: !model.liveActivity.isActive))
                    if model.parentTeens.isEmpty {
                        Text(LiveActivityFeedback.noTeen)
                            .font(Theme.captionFont)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    if let feedback = model.liveActivityFeedback ?? model.liveActivity.lastError {
                        Text(feedback)
                            .font(Theme.captionFont)
                            .foregroundStyle(feedback == LiveActivityFeedback.started || feedback == LiveActivityFeedback.stopped ? Theme.statusSafe : Theme.statusAlert)
                    }
                }

                GlassSection(title: "Caregiver Routing") {
                    ForEach(model.parentTeens) { teen in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(teen.displayName)
                                .font(Theme.labelFont)
                                .foregroundStyle(Theme.textPrimary)
                            Text(routeLine(for: teen, homeId: nil, homeLabel: "Primary Home"))
                                .font(Theme.captionFont)
                                .foregroundStyle(Theme.textSecondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                            if let moms = model.activeFamily?.homeLocations.first(where: { $0.label == "Mom's House" }) {
                                Text(routeLine(for: teen, homeId: moms.id, homeLabel: moms.label))
                                    .font(Theme.captionFont)
                                    .foregroundStyle(Theme.textSecondary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                            }
                        }
                    }
                    Text("Open a teen from Tonight to change Parent 1 and Parent 2 for each home.")
                        .font(Theme.captionFont)
                        .foregroundStyle(Theme.textSecondary)
                }

                GlassSection(title: "Family") {
                    if let family = model.activeFamily {
                        labeled("Invite code", family.inviteCode)
                        labeled("Role", model.activeRole.title)
                        labeled("Teens", "\(model.parentTeens.count)")
                        labeled("Time zone", family.timezone)
                        if model.activeRole == .parent, family.timezone != TimeZone.current.identifier {
                            Button("Use this iPhone’s time zone") {
                                Task { await model.saveFamilyTimezone(TimeZone.current.identifier) }
                            }
                            .font(Theme.buttonFont)
                            .foregroundStyle(Theme.accentAmber)
                            Text("Curfews use the family time zone. Update it if this family was created in a different zone or has moved.")
                                .font(Theme.captionFont)
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                }

                GlassSection(title: "Subscription") {
                    Button("Porchlight Family plans") { showPaywall = true }
                        .font(Theme.buttonFont)
                        .foregroundStyle(Theme.accentAmber)
                    Text("$4.99/month or $39.99/year after a 14-day free trial.")
                        .font(Theme.captionFont)
                        .foregroundStyle(Theme.textSecondary)
                        .monospacedDigit()
                }

                Button("Sign out", role: .destructive) { model.signOut() }
                    .buttonStyle(PorchButtonStyle(filled: false))
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 104)
        }
        .background(TwilightBackground())
        .navigationTitle("Settings")
        .preferredColorScheme(.dark)
    }

    private var teenSettings: some View {
        Form {
            Section("Preview") {
                if model.demoMode {
                    Button("Exit Demo Mode") {
                        model.switchToLiveMode()
                    }
                    .font(Theme.buttonFont)
                } else {
                    Button("Try Demo Mode") {
                        model.signInDemo(role: .teen)
                    }
                    .font(Theme.buttonFont)
                }
            }
            Section {
                Button("Sign out", role: .destructive) { model.signOut() }
                    .font(Theme.buttonFont)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color(hex: 0xF9F7F3).ignoresSafeArea())
        .navigationTitle("Settings")
    }

    private func labeled(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
                .foregroundStyle(Theme.textSecondary)
            Spacer()
            Text(value)
                .foregroundStyle(Theme.textPrimary)
        }
        .font(Theme.labelFont)
        .monospacedDigit()
    }

    private func routeLine(for teen: TeenProfile, homeId: UUID?, homeLabel: String) -> String {
        let route = model.activeFamily?.caregiverRoutes.first { $0.teenId == teen.id && $0.homeLocationId == homeId }
            ?? model.activeFamily?.caregiverRoutes.first { $0.teenId == teen.id && $0.homeLocationId == nil }
        let caregivers = model.activeFamily?.caregivers ?? []
        let p1 = caregivers.first { $0.id == route?.parent1CaregiverId }?.displayName ?? "Parent 1"
        let p2 = caregivers.first { $0.id == route?.parent2CaregiverId }?.displayName ?? "Parent 2"
        return "At \(homeLabel): Parent 1 → \(p1), Parent 2 → \(p2)"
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
