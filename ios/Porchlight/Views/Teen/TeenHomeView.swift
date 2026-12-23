import SwiftUI

struct TeenHomeView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var demo: DemoStore

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Tonight")
                        .font(Theme.titleFont)
                        .foregroundStyle(Theme.textPrimary)
                    Text("Porchlight only checks whether you made it home. No live map for parents.")
                        .font(Theme.bodyFont)
                        .foregroundStyle(Theme.textSecondary)

                    PorchCard {
                        VStack(alignment: .leading, spacing: 12) {
                            StatusPill(
                                text: isHome ? "You're home" : "You're away",
                                color: isHome ? Theme.statusSafe : Theme.textSecondary
                            )
                            Text(curfewClock)
                                .font(Theme.clockFont)
                                .foregroundStyle(Theme.textPrimary)
                                .monospacedDigit()
                            Text("Curfew in \(countdown)")
                                .font(Theme.headlineFont)
                                .foregroundStyle(Theme.accentAmber)
                                .monospacedDigit()
                            Text("On-time streak: \(streak)")
                                .font(Theme.labelFont)
                                .foregroundStyle(Theme.statusSafe)
                                .monospacedDigit()
                            if let miles = milesAway, !isHome {
                                Text(String(format: "%.1f miles from home", miles))
                                    .font(Theme.captionFont)
                                    .foregroundStyle(Theme.textSecondary)
                                    .monospacedDigit()
                            }
                        }
                    }

                    if showNudge {
                        PorchCard {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("15 min until curfew")
                                    .font(Theme.headlineFont)
                                    .foregroundStyle(Theme.statusGrace)
                                Text("Head home or ask for 15 more minutes.")
                                    .font(Theme.bodyFont)
                                    .foregroundStyle(Theme.textSecondary)
                                Button("On my way") { markOnMyWay() }
                                    .buttonStyle(PorchButtonStyle())
                                Button("Ask for 15 min") { requestExtension() }
                                    .buttonStyle(PorchButtonStyle(filled: false))
                            }
                        }
                    } else {
                        Button("Ask for 15 min") { requestExtension() }
                            .buttonStyle(PorchButtonStyle(filled: false))
                    }

                    if model.demoMode {
                        DemoControlsView()
                        Button("Switch to Parent Mode") {
                            model.signInDemo(role: .parent)
                        }
                        .buttonStyle(PorchButtonStyle(filled: false))
                    }
                }
                .padding(20)
            }
            .background(PorchBackground())
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink("Settings") { SettingsView() }
                }
            }
        }
        .preferredColorScheme(.light)
        .tint(Theme.accentAmber)
    }

    private var isHome: Bool {
        if model.demoMode { return demo.isHome }
        return model.location.lastSample.flatMap {
            guard let family = model.family else { return false }
            return CurfewEngine.isHome(sample: $0, home: family.home, radius: family.geofenceRadiusM)
        } ?? false
    }

    private var countdown: String {
        if model.demoMode {
            return CurfewEngine.countdownText(until: demo.night.effectiveCurfew, now: demo.now)
        }
        return "—"
    }

    private var curfewClock: String {
        if model.demoMode {
            return DemoStore.timeString(demo.night.effectiveCurfew)
        }
        return "Curfew"
    }

    private var streak: Int {
        model.demoMode ? demo.currentTeen.onTimeStreak : (model.family?.teens.first?.onTimeStreak ?? 0)
    }

    private var milesAway: Double? {
        if model.demoMode, let meters = demo.distanceMeters { return meters / 1609.344 }
        if let meters = model.location.distanceToHome { return meters / 1609.344 }
        return nil
    }

    private var showNudge: Bool {
        model.demoMode && demo.night.nudgeSentAt != nil && !demo.isHome
    }

    private func requestExtension() {
        if model.demoMode {
            demo.requestExtension()
            return
        }
        Task { _ = try? await APIClient.shared.invoke("request-extension") }
    }

    private func markOnMyWay() {
        if model.demoMode {
            demo.events.insert("Maya tapped On my way.", at: 0)
        }
    }
}
