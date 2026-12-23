import SwiftUI

struct ParentHomeView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var demo: DemoStore
    @State private var tab = 0

    var body: some View {
        TabView(selection: $tab) {
            SleepReportView()
                .preferredColorScheme(.light)
                .tabItem { Label("Morning", systemImage: "sunrise") }
                .tag(0)
            TonightParentView()
                .preferredColorScheme(.dark)
                .tabItem { Label("Tonight", systemImage: "moon.stars") }
                .tag(1)
            CurfewSettingsView()
                .preferredColorScheme(.dark)
                .tabItem { Label("Curfew", systemImage: "clock") }
                .tag(2)
            WakeUpSetupView()
                .preferredColorScheme(.dark)
                .tabItem { Label("Wake-up", systemImage: "phone") }
                .tag(3)
            NavigationStack { SettingsView() }
                .preferredColorScheme(.dark)
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(4)
        }
        .tint(Theme.accentAmber)
        .onAppear {
            if model.demoMode { demo.evaluate() }
        }
    }
}

struct SleepReportView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var demo: DemoStore

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Sleep Report")
                        .font(Theme.headlineFont)
                        .foregroundStyle(Theme.textPrimary)
                    Text("If everyone made curfew, the night stayed quiet. This is the morning check-in.")
                        .font(Theme.bodyFont)
                        .foregroundStyle(Theme.textSecondary)

                    ForEach(rows) { row in
                        PorchCard {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(row.teenName)
                                    .font(Theme.headlineFont)
                                    .foregroundStyle(Theme.textPrimary)
                                arrivalLine(row)
                                Text("On-time streak: \(row.streak) night\(row.streak == 1 ? "" : "s")")
                                    .font(Theme.labelFont)
                                    .foregroundStyle(Theme.statusSafe)
                                    .monospacedDigit()
                            }
                        }
                    }
                }
                .padding(20)
            }
            .background(PorchBackground())
            .navigationTitle("Good morning")
        }
    }

    private var rows: [SleepReportRow] {
        if model.demoMode { return demo.sleepReport() }
        return (model.family?.teens ?? []).map {
            SleepReportRow(id: $0.id, teenName: $0.displayName, arrivedAt: nil, status: .pending, streak: $0.onTimeStreak)
        }
    }

    @ViewBuilder
    private func arrivalLine(_ row: SleepReportRow) -> some View {
        if let arrived = row.arrivedAt {
            HStack(spacing: 6) {
                Text(row.status.label)
                Text("·")
                Text(DemoStore.timeString(arrived))
                    .monospacedDigit()
            }
            .font(Theme.bodyFont)
            .foregroundStyle(statusColor(row.status))
        } else {
            Text(row.status.label)
                .font(Theme.bodyFont)
                .foregroundStyle(statusColor(row.status))
        }
    }

    private func statusColor(_ status: NightStatus) -> Color {
        switch status {
        case .arrivedOnTime, .arrivedDuringGrace:
            return Theme.statusSafe
        case .graceHold, .nudgeSent:
            return Theme.statusGrace
        case .missed, .escalating, .arrivedLate:
            return Theme.statusAlert
        default:
            return Theme.textSecondary
        }
    }
}

struct TonightParentView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var demo: DemoStore

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if model.demoMode {
                        statusCard
                        if let request = demo.pendingExtension, request.status == "pending" {
                            PorchCard {
                                VStack(alignment: .leading, spacing: 12) {
                                    Text("\(request.teenName) asked for +15 min")
                                        .font(Theme.bodyFont)
                                        .foregroundStyle(Theme.textPrimary)
                                    HStack {
                                        Button("Approve") { demo.respondToExtension(approve: true) }
                                            .buttonStyle(PorchButtonStyle())
                                        Button("Decline") { demo.respondToExtension(approve: false) }
                                            .buttonStyle(PorchButtonStyle(filled: false))
                                    }
                                }
                            }
                        }
                        if demo.night.status == .escalating {
                            Button("I'm Awake / Acknowledge") { demo.acknowledge() }
                                .buttonStyle(PorchButtonStyle())
                        }
                        DemoControlsView()
                    } else {
                        Text("Live tonight status appears here after the family is paired and the teen app is reporting heartbeats.")
                            .font(Theme.bodyFont)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                .padding(20)
            }
            .background(PorchBackground(nightstandGlow: true))
            .navigationTitle("Tonight")
        }
    }

    private var statusCard: some View {
        PorchCard {
            VStack(alignment: .leading, spacing: 10) {
                Text(demo.currentTeen.displayName)
                    .font(Theme.headlineFont)
                    .foregroundStyle(Theme.textPrimary)
                StatusPill(
                    text: demo.isHome ? "Home" : "Away",
                    color: demo.isHome ? Theme.statusSafe : Theme.textSecondary
                )
                Text(demo.night.status.label)
                    .font(Theme.bodyFont)
                    .foregroundStyle(tonightStatusColor)
                Text(DemoStore.timeString(demo.night.effectiveCurfew))
                    .font(Theme.clockFont)
                    .foregroundStyle(Theme.textPrimary)
                    .monospacedDigit()
                if let meters = demo.distanceMeters {
                    Text(String(format: "%.1f miles from home", meters / 1609.344))
                        .font(Theme.captionFont)
                        .foregroundStyle(Theme.textSecondary)
                        .monospacedDigit()
                }
                Text("Battery \(demo.heartbeat.batteryPercent ?? 0)%")
                    .font(Theme.captionFont)
                    .foregroundStyle((demo.heartbeat.batteryPercent ?? 100) < 10 ? Theme.statusGrace : Theme.textSecondary)
                    .monospacedDigit()
            }
        }
    }

    private var tonightStatusColor: Color {
        switch demo.night.status {
        case .arrivedOnTime, .arrivedDuringGrace:
            return Theme.statusSafe
        case .graceHold, .nudgeSent:
            return Theme.statusGrace
        case .missed, .escalating, .arrivedLate:
            return Theme.statusAlert
        default:
            return Theme.textSecondary
        }
    }
}
