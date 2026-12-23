import SwiftUI

struct ParentHomeView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var demo: DemoStore

    var body: some View {
        TabView(selection: $model.parentTab) {
            SleepReportView()
                .preferredColorScheme(.light)
                .tabItem { Label("Morning", systemImage: "sunrise") }
                .tag(0)
            TonightParentView(tab: $model.parentTab)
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
                    heroBanner

                    Text("Each teen")
                        .font(Theme.headlineFont)
                        .foregroundStyle(Theme.textPrimary)

                    ForEach(rows) { row in
                        PorchCard {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(row.teenName)
                                        .font(Theme.headlineFont)
                                        .foregroundStyle(Theme.textPrimary)
                                    Spacer()
                                    StatusPill(text: row.status.label, color: statusColor(row.status))
                                }
                                arrivalLine(row)
                                Text("On-time streak: \(row.streak) night\(row.streak == 1 ? "" : "s")")
                                    .font(Theme.labelFont)
                                    .foregroundStyle(Theme.statusSafe)
                                    .monospacedDigit()
                            }
                        }
                    }

                    if model.demoMode {
                        Button("Send Test Morning Notification") {
                            Task { await model.sendDemoMorningReportNotification() }
                        }
                        .buttonStyle(PorchButtonStyle(filled: false))
                        Text("Schedules a local notification 2 seconds later. Tap it to reopen this Morning Sleep Report.")
                            .font(Theme.captionFont)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                .padding(20)
            }
            .background(PorchBackground(morningGlow: true))
            .navigationTitle("Good morning")
        }
    }

    private var rows: [SleepReportRow] {
        model.sleepRows()
    }

    private var hero: SleepHeroSummary {
        SleepHeroSummary.make(from: rows)
    }

    private var heroBanner: some View {
        PorchCard {
            HStack(alignment: .top, spacing: 14) {
                ZStack {
                    Circle()
                        .fill(heroColor.opacity(0.16))
                        .frame(width: 52, height: 52)
                    Image(systemName: heroIcon)
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(heroColor)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(hero.title)
                        .font(Theme.headlineFont)
                        .foregroundStyle(Theme.textPrimary)
                    Text(hero.detail)
                        .font(Theme.bodyFont)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
        }
    }

    private var heroColor: Color {
        switch hero.kind {
        case .allSafe: return Theme.statusSafe
        case .summary: return Theme.statusAlert
        case .inProgress: return Theme.accentAmber
        }
    }

    private var heroIcon: String {
        switch hero.kind {
        case .allSafe: return "checkmark.circle.fill"
        case .summary: return "moon.haze.fill"
        case .inProgress: return "sunrise.fill"
        }
    }

    @ViewBuilder
    private func arrivalLine(_ row: SleepReportRow) -> some View {
        if let arrived = row.arrivedAt {
            HStack(spacing: 6) {
                Text("Arrived")
                Text(DemoStore.timeString(arrived))
                    .monospacedDigit()
            }
            .font(Theme.bodyFont)
            .foregroundStyle(Theme.textSecondary)
        } else {
            Text("No arrival logged yet")
                .font(Theme.bodyFont)
                .foregroundStyle(Theme.textSecondary)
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
    @Binding var tab: Int
    @State private var showAddTeen = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Text("Tonight")
                            .font(Theme.headlineFont)
                            .foregroundStyle(Theme.textPrimary)
                        Spacer()
                        Button {
                            showAddTeen = true
                        } label: {
                            Label("Add Teen", systemImage: "plus")
                                .font(Theme.buttonFont)
                        }
                    }

                    if model.parentTeens.isEmpty {
                        Text("No teens are paired yet. Add a teen to start tonight's check-in.")
                            .font(Theme.bodyFont)
                            .foregroundStyle(Theme.textSecondary)
                    } else {
                        ForEach(model.parentTeens) { teen in
                            teenCard(teen)
                        }
                    }

                    if model.demoMode {
                        DemoControlsView()
                    }
                }
                .padding(20)
            }
            .background(PorchBackground(nightstandGlow: true))
            .navigationTitle("Tonight")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Add Teen") { showAddTeen = true }
                }
            }
            .sheet(isPresented: $showAddTeen) {
                AddTeenView()
            }
        }
    }

    private func teenCard(_ teen: TeenProfile) -> some View {
        let state = model.teenState(for: teen.id)
        let home = model.isTeenHome(teen.id)
        let night = state?.night
        return PorchCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(teen.displayName)
                        .font(Theme.headlineFont)
                        .foregroundStyle(Theme.textPrimary)
                    Spacer()
                    if model.activeSelectedTeenId == teen.id {
                        StatusPill(text: "Selected", color: Theme.accentAmber)
                    }
                }
                StatusPill(
                    text: home ? "Home" : "Away",
                    color: home ? Theme.statusSafe : Theme.textSecondary
                )
                Text(night?.status.label ?? "Evening underway")
                    .font(Theme.bodyFont)
                    .foregroundStyle(statusColor(night?.status ?? .pending))
                if let curfew = night?.effectiveCurfew {
                    Text(DemoStore.timeString(curfew))
                        .font(Theme.clockFont)
                        .foregroundStyle(Theme.textPrimary)
                        .monospacedDigit()
                    Text(countdownText(until: curfew, status: night?.status ?? .pending))
                        .font(Theme.labelFont)
                        .foregroundStyle(Theme.accentAmber)
                        .monospacedDigit()
                }
                if let meters = model.teenDistanceMeters(teen.id) {
                    Text(String(format: "%.1f miles from home", meters / 1609.344))
                        .font(Theme.captionFont)
                        .foregroundStyle(Theme.textSecondary)
                        .monospacedDigit()
                }
                Text("Battery \(state?.heartbeat.batteryPercent ?? 0)%")
                    .font(Theme.captionFont)
                    .foregroundStyle((state?.heartbeat.batteryPercent ?? 100) < 10 ? Theme.statusGrace : Theme.textSecondary)
                    .monospacedDigit()

                if let request = state?.pendingExtension, request.status == "pending" {
                    Text("\(request.teenName) asked for +15 min")
                        .font(Theme.bodyFont)
                        .foregroundStyle(Theme.textPrimary)
                    HStack {
                        Button("Approve") {
                            Task { await model.respondToExtension(requestId: request.id.uuidString, approve: true) }
                        }
                        .buttonStyle(PorchButtonStyle())
                        Button("Decline") {
                            Task { await model.respondToExtension(requestId: request.id.uuidString, approve: false) }
                        }
                        .buttonStyle(PorchButtonStyle(filled: false))
                    }
                }

                if night?.status == .escalating {
                    Button("I'm Awake / Acknowledge") {
                        if model.demoMode {
                            demo.acknowledge(teenId: teen.id)
                        } else if let nightId = state?.nightId {
                            Task { await model.acknowledge(nightId: nightId.uuidString) }
                        }
                    }
                    .buttonStyle(PorchButtonStyle())
                }

                Button("Edit \(teen.displayName)'s curfew") {
                    if model.demoMode { demo.selectTeen(teen.id) }
                    model.selectedTeenId = teen.id
                    tab = 2
                }
                .buttonStyle(PorchButtonStyle(filled: false))
            }
        }
        .onTapGesture {
            if model.demoMode { demo.selectTeen(teen.id) }
            model.selectedTeenId = teen.id
        }
    }

    private func countdownText(until curfew: Date, status: NightStatus) -> String {
        switch status {
        case .graceHold: return "Grace buffer"
        case .escalating, .missed: return "Curfew alert"
        case .arrivedOnTime, .arrivedDuringGrace, .arrivedLate: return "Arrived"
        default:
            let now = model.demoMode ? demo.now : Date()
            return "Curfew in \(CurfewEngine.countdownText(until: curfew, now: now))"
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
