import SwiftUI

struct ParentHomeView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var demo: DemoStore
    @State private var tab = 0

    var body: some View {
        TabView(selection: $tab) {
            SleepReportView()
                .tabItem { Label("Morning", systemImage: "sunrise") }
                .tag(0)
            TonightParentView()
                .tabItem { Label("Tonight", systemImage: "moon.stars") }
                .tag(1)
            CurfewSettingsView()
                .tabItem { Label("Curfew", systemImage: "clock") }
                .tag(2)
            WakeUpSetupView()
                .tabItem { Label("Wake-up", systemImage: "phone") }
                .tag(3)
            NavigationStack { SettingsView() }
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(4)
        }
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
                        .foregroundStyle(Theme.primaryText)
                    Text("If everyone made curfew, the night stayed quiet. This is the morning check-in.")
                        .foregroundStyle(Theme.secondaryText)

                    ForEach(rows) { row in
                        PorchCard {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(row.teenName)
                                    .font(.headline)
                                    .foregroundStyle(Theme.primaryText)
                                Text(arrivalText(row))
                                    .foregroundStyle(Theme.secondaryText)
                                Text("On-time streak: \(row.streak) night\(row.streak == 1 ? "" : "s")")
                                    .foregroundStyle(Theme.accentSoft)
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

    private func arrivalText(_ row: SleepReportRow) -> String {
        if let arrived = row.arrivedAt {
            return "\(row.status.label) · \(DemoStore.timeString(arrived))"
        }
        return row.status.label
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
                                        .foregroundStyle(Theme.primaryText)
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
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
                .padding(20)
            }
            .background(PorchBackground())
            .navigationTitle("Tonight")
        }
    }

    private var statusCard: some View {
        PorchCard {
            VStack(alignment: .leading, spacing: 8) {
                Text(demo.currentTeen.displayName)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Theme.primaryText)
                Text(demo.isHome ? "Home" : "Away")
                    .foregroundStyle(demo.isHome ? Theme.success : Theme.info)
                Text(demo.night.status.label)
                    .foregroundStyle(Theme.secondaryText)
                if let meters = demo.distanceMeters {
                    Text(String(format: "%.1f miles from home", meters / 1609.344))
                        .foregroundStyle(Theme.mutedText)
                }
                Text("Battery \(demo.heartbeat.batteryPercent ?? 0)%")
                    .foregroundStyle(Theme.mutedText)
            }
        }
    }
}
