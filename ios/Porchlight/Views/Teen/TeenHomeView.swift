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
                        .foregroundStyle(Theme.primaryText)
                    Text("Porchlight only checks whether you made it home. No live map for parents.")
                        .foregroundStyle(Theme.secondaryText)

                    PorchCard {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(isHome ? "You're home" : "You're away")
                                .font(.title2.weight(.semibold))
                                .foregroundStyle(isHome ? Theme.success : Theme.info)
                            Text("Curfew in \(countdown)")
                                .font(.title3)
                                .foregroundStyle(Theme.accentSoft)
                            Text("On-time streak: \(streak)")
                                .foregroundStyle(Theme.secondaryText)
                            if let miles = milesAway, !isHome {
                                Text(String(format: "%.1f miles from home", miles))
                                    .foregroundStyle(Theme.mutedText)
                            }
                        }
                    }

                    if showNudge {
                        PorchCard {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("15 min until curfew")
                                    .font(.headline)
                                    .foregroundStyle(Theme.warning)
                                Text("Head home or request a 15-min extension.")
                                    .foregroundStyle(Theme.secondaryText)
                                Button("Request +15 min") { requestExtension() }
                                    .buttonStyle(PorchButtonStyle())
                            }
                        }
                    } else {
                        Button("Request +15 min") { requestExtension() }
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
}
