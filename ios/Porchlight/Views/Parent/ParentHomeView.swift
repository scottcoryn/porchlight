import SwiftUI

struct ParentHomeView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var demo: DemoStore

    var body: some View {
        ZStack(alignment: .bottom) {
            TwilightCanvas(ambientTint: parentAmbientTint)
            Group {
                switch model.parentTab {
                case 1:
                    SleepReportView()
                case 2:
                    CurfewSettingsView()
                case 3:
                    NavigationStack { SettingsView() }
                default:
                    TonightParentView(tab: $model.parentTab)
                }
            }
            .padding(.bottom, 78)
            TwilightTabBar(selection: $model.parentTab)
        }
        .preferredColorScheme(.dark)
        .tint(Theme.accentAmber)
        .onAppear {
            if model.demoMode { demo.evaluate() }
        }
    }

    private var parentAmbientTint: Color {
        if model.parentTab == 1 {
            let rows = model.sleepRows()
            if !rows.isEmpty && rows.allSatisfy({ $0.status == .arrivedOnTime || $0.status == .arrivedDuringGrace }) {
                return Color(hex: 0x4CD4A0)
            }
        }
        return Color(hex: 0xFFB84D)
    }
}

struct SleepReportView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var demo: DemoStore
    @State private var morningEnabled = true
    @State private var morningTime = MorningReportClock.defaultTime
    @State private var morningPrefsReady = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    Text(morningDateLabel)
                        .font(.system(.caption, weight: .semibold))
                        .tracking(1.4)
                        .foregroundStyle(Color(hex: 0xFFB84D))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text("Good morning")
                        .font(.system(.title, design: .rounded, weight: .bold))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)

                    StatusEmblem(name: morningEmblem, label: morningEmblemLabel, size: 132)
                        .shadow(color: heroColor.opacity(0.45), radius: 22)

                    Text(morningHeadline)
                        .font(.system(.title2, design: .rounded, weight: .bold))
                        .foregroundStyle(Theme.textPrimary)
                        .multilineTextAlignment(.center)
                    Text(morningDetail)
                        .font(Theme.bodyFont)
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                        .monospacedDigit()

                    overnightLog
                    bypassQuietCard
                    morningPrefsCard
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 24)
            }
            .background(
                TwilightCanvas(
                    ambientTint: hero.kind == .allSafe ? Color(hex: 0x4CD4A0) : Color(hex: 0xFFB84D)
                )
            )
            .toolbar(.hidden, for: .navigationBar)
        }
        .onAppear(perform: loadMorningPrefs)
    }

    private var rows: [SleepReportRow] {
        model.sleepRows()
    }

    private var hero: SleepHeroSummary {
        SleepHeroSummary.make(from: rows)
    }

    private var morningDateLabel: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEEE, MMMM d"
        formatter.timeZone = TimeZone(identifier: model.activeFamily?.timezone ?? "America/Los_Angeles")
        return formatter.string(from: model.demoMode ? demo.now.addingTimeInterval(10 * 3600) : Date()).uppercased()
    }

    private var morningEmblem: String {
        switch hero.kind {
        case .allSafe: return "StatusHomeSafe"
        case .summary: return "StatusOutTonight"
        case .inProgress: return "StatusHeadingHome"
        }
    }

    private var morningEmblemLabel: String {
        switch hero.kind {
        case .allSafe: return "Home safe"
        case .summary: return "Out tonight"
        case .inProgress: return "Heading home"
        }
    }

    private var heroColor: Color {
        switch hero.kind {
        case .allSafe: return Color(hex: 0x4CD4A0)
        case .summary: return Color(hex: 0xFF6B74)
        case .inProgress: return Color(hex: 0xFFB84D)
        }
    }

    private var morningHeadline: String {
        switch hero.kind {
        case .allSafe: return "Everyone home safe"
        case .summary(let title): return title
        case .inProgress: return hero.title
        }
    }

    private var morningDetail: String {
        if hero.kind == .allSafe, let last = rows.compactMap(\.arrivedAt).max() {
            return "Last arrival \(DemoStore.timeString(last)) · No calls needed"
        }
        return hero.detail
    }

    private var overnightLog: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text("Overnight log")
                    .font(.system(.headline, design: .rounded, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 8)
                Text(logCaption)
                    .font(Theme.captionFont)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            ForEach(rows) { row in
                HStack(spacing: 12) {
                    TeenAvatar(name: row.teenName, tint: statusColor(row.status))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(row.teenName)
                            .font(.system(.subheadline, weight: .semibold))
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                        Text("\(arrivalSubtitle(row)) · \(row.streak) night streak")
                            .font(Theme.captionFont)
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .layoutPriority(1)
                    Spacer(minLength: 8)
                    if let arrived = row.arrivedAt {
                        Text(DemoStore.timeString(arrived))
                            .font(.system(.subheadline, design: .rounded, weight: .semibold))
                            .foregroundStyle(Theme.textPrimary)
                            .monospacedDigit()
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    } else {
                        Text("—")
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                }
            }
        }
        .twilightGlassCard()
    }

    private var logCaption: String {
        let arrived = rows.filter { $0.arrivedAt != nil }.count
        if arrived == rows.count && !rows.isEmpty {
            return "Quiet · \(arrived) arrival\(arrived == 1 ? "" : "s")"
        }
        return "\(arrived) of \(rows.count) home"
    }

    private var bypassQuietCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "moon.fill")
                .foregroundStyle(Color(hex: 0xFFB84D))
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(hero.kind == .allSafe ? "Emergency Bypass stayed quiet" : "Emergency Bypass stayed ready")
                    .font(.system(.subheadline, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Text(streakCaption)
                    .font(Theme.captionFont)
                    .foregroundStyle(Theme.textSecondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            Spacer()
        }
        .twilightGlassCard()
    }

    private var streakCaption: String {
        let streak = model.parentTeens.count > 1 ? model.allHomeStreak : (rows.first?.streak ?? 0)
        if model.parentTeens.count > 1 {
            return "All-home streak · \(streak) night\(streak == 1 ? "" : "s")"
        }
        return "\(streak) night\(streak == 1 ? "" : "s") on time in a row"
    }

    private var morningPrefsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle("Morning Report Notification", isOn: $morningEnabled)
                .tint(Theme.accentAmber)
                .foregroundStyle(Theme.textPrimary)
            if morningEnabled {
                Picker("Delivery time", selection: $morningTime) {
                    ForEach(MorningReportClock.slots, id: \.self) { slot in
                        Text(MorningReportClock.display(slot)).tag(slot)
                    }
                }
                .pickerStyle(.menu)
                .tint(Theme.accentAmber)
            }
            if model.demoMode {
                Button("Send Test Morning Notification") {
                    Task { await model.sendDemoMorningReportNotification() }
                }
                .buttonStyle(PorchButtonStyle(filled: false))
            }
        }
        .twilightGlassCard()
        .onChange(of: morningEnabled) { _, enabled in
            guard morningPrefsReady else { return }
            Task { await model.saveMorningReportPrefs(enabled: enabled, time: morningTime) }
        }
        .onChange(of: morningTime) { _, time in
            guard morningPrefsReady else { return }
            Task { await model.saveMorningReportPrefs(enabled: morningEnabled, time: time) }
        }
    }

    private func loadMorningPrefs() {
        morningPrefsReady = false
        if model.demoMode {
            morningEnabled = demo.morningReportPushEnabled
            morningTime = demo.morningReportTime
        } else {
            morningEnabled = model.morningReportPushEnabled
            morningTime = model.morningReportTime
        }
        DispatchQueue.main.async { morningPrefsReady = true }
    }

    private func arrivalSubtitle(_ row: SleepReportRow) -> String {
        guard row.arrivedAt != nil else { return "No arrival logged yet" }
        switch row.status {
        case .arrivedOnTime: return "Arrived home · on time"
        case .arrivedDuringGrace: return "Arrived home · during grace"
        case .arrivedLate: return "Arrived after curfew"
        default: return row.status.label
        }
    }

    private func statusColor(_ status: NightStatus) -> Color {
        switch status {
        case .arrivedOnTime, .arrivedDuringGrace:
            return Color(hex: 0x4CD4A0)
        case .graceHold, .nudgeSent:
            return Color(hex: 0xFFB84D)
        case .missed, .escalating, .arrivedLate, .leftAfterArrival:
            return Color(hex: 0xFF6B74)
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
    @State private var showDemo = false
    @State private var showBypass = false
    @State private var detailTeenId: UUID?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    topBar
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("Tonight")
                            .font(.system(.largeTitle, design: .rounded, weight: .bold))
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Spacer(minLength: 8)
                        Text(tonightDateLabel)
                            .font(Theme.labelFont)
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }

                    PorchlightCountdownRing(
                        progress: ringProgress,
                        state: ringState,
                        eyebrow: ringEyebrow,
                        value: ringValue,
                        unit: ringUnit,
                        caption: ringCaption,
                        size: 192
                    )
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)

                    liveActivityCard
                    teenStatusCard
                    metricTiles

                    if model.parentTeens.contains(where: {
                        let status = model.teenState(for: $0.id)?.night.status
                        return status == .escalating || status == .leftAfterArrival
                    }) {
                        acknowledgeButtons
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .background(TwilightCanvas())
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showAddTeen) { AddTeenView() }
            .sheet(isPresented: Binding(
                get: { detailTeenId != nil },
                set: { if !$0 { detailTeenId = nil } }
            )) {
                if let detailTeenId {
                    TeenDetailView(teenId: detailTeenId)
                }
            }
            .sheet(isPresented: $showDemo) {
                NavigationStack {
                    ScrollView {
                        VStack(spacing: 16) {
                            Button("Switch to Live Mode") {
                                showDemo = false
                                model.switchToLiveMode()
                            }
                            .buttonStyle(PorchButtonStyle())
                            DemoControlsView()
                            Button("Add Teen") { showDemo = false; showAddTeen = true }
                                .buttonStyle(PorchButtonStyle(filled: false))
                        }
                        .padding(20)
                    }
                    .background(TwilightCanvas())
                    .navigationTitle("Demo")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Close") { showDemo = false }
                        }
                    }
                }
                .preferredColorScheme(.dark)
            }
            .sheet(isPresented: $showBypass) {
                WakeUpSetupView()
            }
        }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Image("PorchlightMark")
                .resizable()
                .scaledToFit()
                .frame(width: 24, height: 24)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            Text("Porchlight")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 8)
            Button { showBypass = true } label: {
                Text(model.wakeUpReady ? "Wake-up ready" : "Set up wake-up")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color(hex: 0xFFB84D))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color(hex: 0xFFB84D).opacity(0.14), in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    private var teenCardHeader: some View {
        HStack(spacing: 8) {
            Text("Teens")
                .font(.system(.headline, design: .rounded, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 8)
            if model.demoMode {
                Button("Demo") { showDemo = true }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color(hex: 0xFFB84D))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color(hex: 0xFFB84D).opacity(0.14), in: Capsule())
            }
            Button {
                showAddTeen = true
            } label: {
                Text("+ Add")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.08), in: Capsule())
            }
            .accessibilityLabel("Add Teen")
        }
    }

    private var tonightDateLabel: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEE, MMM d"
        formatter.timeZone = TimeZone(identifier: model.activeFamily?.timezone ?? "America/Los_Angeles")
        return formatter.string(from: model.demoMode ? demo.now : Date())
    }

    private var featuredTeen: TeenProfile? {
        let stillOut = model.parentTeens.filter { teen in
            let status = model.teenState(for: teen.id)?.night.status ?? .pending
            return status != .arrivedOnTime && status != .arrivedDuringGrace && status != .arrivedLate
        }
        return stillOut.min { lhs, rhs in
            let left = model.teenState(for: lhs.id)?.night.effectiveCurfew ?? .distantFuture
            let right = model.teenState(for: rhs.id)?.night.effectiveCurfew ?? .distantFuture
            return left < right
        } ?? model.parentTeens.first
    }

    private var ringState: PorchlightRingState {
        let statuses = model.parentTeens.map { model.teenState(for: $0.id)?.night.status ?? .pending }
        if statuses.contains(where: { $0 == .missed || $0 == .escalating || $0 == .arrivedLate || $0 == .leftAfterArrival }) {
            return .alert
        }
        if !model.parentTeens.isEmpty && model.parentTeens.allSatisfy({ model.isTeenHome($0.id) }) {
            return .safe
        }
        return .waiting
    }

    private var ringProgress: Double {
        if ringState == .safe { return 1 }
        guard let teen = featuredTeen, let curfew = model.teenState(for: teen.id)?.night.effectiveCurfew else { return 0.08 }
        let now = model.demoMode ? demo.now : Date()
        let window: TimeInterval = 4 * 3600
        let start = curfew.addingTimeInterval(-window)
        if now >= curfew { return 1 }
        if now <= start { return 0.08 }
        return now.timeIntervalSince(start) / window
    }

    private var ringEyebrow: String {
        switch ringState {
        case .safe: return "HOME SAFE"
        case .alert: return "CURFEW ALERT"
        case .waiting: return "CURFEW IN"
        }
    }

    private var ringValue: String {
        if ringState == .safe { return "Home" }
        guard let teen = featuredTeen, let curfew = model.teenState(for: teen.id)?.night.effectiveCurfew else { return "—" }
        let now = model.demoMode ? demo.now : Date()
        let remaining = max(0, curfew.timeIntervalSince(now))
        if remaining >= 3600 {
            return "\(Int(remaining) / 3600)h"
        }
        return "\(max(0, Int(remaining) / 60))"
    }

    private var ringUnit: String {
        if ringState == .safe { return "" }
        guard let teen = featuredTeen, let curfew = model.teenState(for: teen.id)?.night.effectiveCurfew else { return "" }
        let now = model.demoMode ? demo.now : Date()
        return curfew.timeIntervalSince(now) >= 3600 ? "" : "min"
    }

    private var ringCaption: String {
        if ringState == .safe { return "Everyone is home" }
        guard let teen = featuredTeen, let curfew = model.teenState(for: teen.id)?.night.effectiveCurfew else {
            return "Waiting on tonight's check-in"
        }
        return "\(DemoStore.timeString(curfew)) curfew"
    }

    private var teenStatusCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            teenCardHeader
            if model.parentTeens.isEmpty {
                Text("No teens are paired yet. Add a teen to start tonight's check-in.")
                    .font(Theme.bodyFont)
                    .foregroundStyle(Theme.textSecondary)
            } else {
                ForEach(model.parentTeens) { teen in
                    teenRow(teen)
                }
            }
        }
        .twilightGlassCard()
    }

    private func teenRow(_ teen: TeenProfile) -> some View {
        let state = model.teenState(for: teen.id)
        let night = state?.night
        let status = night?.status ?? .pending
        return VStack(alignment: .leading, spacing: 10) {
            Button {
                if model.demoMode { demo.selectTeen(teen.id) }
                model.selectedTeenId = teen.id
                detailTeenId = teen.id
            } label: {
                HStack(spacing: 12) {
                    TeenAvatar(name: teen.displayName, tint: statusColor(status))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(teen.displayName)
                            .font(.system(.headline, design: .rounded, weight: .semibold))
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                        Text(teenSubtitle(teen, night: night))
                            .font(.footnote)
                            .foregroundStyle(Theme.textSecondary)
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.9)
                    }
                    .layoutPriority(1)
                    Spacer(minLength: 8)
                    StatusPill(
                        text: pillText(status, home: model.isTeenHome(teen.id)),
                        color: statusColor(status),
                        compact: true
                    )
                }
            }
            .buttonStyle(.plain)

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
        }
    }

    private var metricTiles: some View {
        HStack(spacing: 12) {
            Button { showBypass = true } label: {
                metricTile(
                    eyebrow: "WAKE-UP CALL",
                    value: model.wakeUpReady ? "Ready" : "Set up",
                    detail: model.wakeUpReady ? "Rings through silent" : "Tap to set up",
                    valueColor: model.wakeUpReady ? Color(hex: 0x4CD4A0) : Color(hex: 0xFFB84D)
                )
            }
            .buttonStyle(.plain)
            metricTile(
                eyebrow: streakEyebrow,
                value: "\(displayedStreak) night\(displayedStreak == 1 ? "" : "s")",
                detail: streakDetail,
                valueColor: Theme.textPrimary
            )
        }
    }

    private func metricTile(eyebrow: String, value: String, detail: String, valueColor: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(eyebrow)
                .font(.system(.caption2, weight: .semibold))
                .tracking(0.8)
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(value)
                .font(.system(.title3, design: .rounded, weight: .semibold))
                .foregroundStyle(valueColor)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(detail)
                .font(Theme.captionFont)
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .twilightGlassCard(padding: 14)
    }

    private var displayedStreak: Int {
        if model.parentTeens.count == 1 {
            return model.parentTeens.first?.onTimeStreak ?? 0
        }
        return model.allHomeStreak
    }

    private var streakEyebrow: String {
        if model.parentTeens.count == 1, let name = model.parentTeens.first?.displayName {
            return "\(name)'s Streak"
        }
        return "ALL-HOME STREAK"
    }

    private var streakDetail: String {
        let count = model.parentTeens.count
        if count <= 1 { return "On time in a row" }
        return "All \(count) on time"
    }

    private var liveActivityCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Lock Screen Live Activity")
                .font(.system(.headline, design: .rounded, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
            Text("Show tonight's curfew, countdown, and home on the Lock Screen and Dynamic Island.")
                .font(Theme.captionFont)
                .foregroundStyle(Theme.textSecondary)
            Button(model.liveActivity.isActive ? "End Live Activity" : "Start Live Activity") {
                Task {
                    if model.liveActivity.isActive {
                        await model.endLiveActivity()
                    } else {
                        await model.startLiveActivity()
                    }
                }
            }
            .buttonStyle(PorchButtonStyle(filled: !model.liveActivity.isActive))
            if let error = model.liveActivity.lastError {
                Text(error)
                    .font(Theme.captionFont)
                    .foregroundStyle(Theme.statusAlert)
            }
        }
        .twilightGlassCard()
    }

    private var acknowledgeButtons: some View {
        VStack(spacing: 10) {
            ForEach(model.parentTeens.filter {
                let status = model.teenState(for: $0.id)?.night.status
                return status == .escalating || status == .leftAfterArrival
            }) { teen in
                let left = model.teenState(for: teen.id)?.night.status == .leftAfterArrival
                if left {
                    Text("\(teen.displayName) left home after arriving")
                        .font(Theme.bodyFont)
                        .foregroundStyle(Color(hex: 0xFF6B74))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                Button(left ? "Acknowledge / All Good · \(teen.displayName)" : "I'm Awake · \(teen.displayName)") {
                    if model.demoMode {
                        demo.acknowledge(teenId: teen.id)
                    } else if let nightId = model.teenState(for: teen.id)?.nightId {
                        Task { await model.acknowledge(nightId: nightId.uuidString) }
                    }
                    Task { await model.refreshLiveActivity() }
                }
                .buttonStyle(PorchButtonStyle())
            }
        }
    }

    private func teenSubtitle(_ teen: TeenProfile, night: NightRecord?) -> String {
        let status = night?.status ?? .pending
        if let destination = model.destination(for: teen.id), destination.source != "primary" {
            return destination.label
        }
        switch status {
        case .leftAfterArrival:
            return "Left home!"
        case .arrivedOnTime, .arrivedDuringGrace:
            if let arrived = night?.arrivedAt {
                return "Home \(DemoStore.timeString(arrived)) · on time"
            }
            return "Home safe"
        case .graceHold:
            if let curfew = night?.effectiveCurfew {
                return "Heading home · ~\(DemoStore.timeString(curfew))"
            }
            return "Heading home"
        case .arrivedLate:
            if let arrived = night?.arrivedAt {
                return "Arrived \(DemoStore.timeString(arrived))"
            }
            return "Arrived after curfew"
        default:
            if let curfew = night?.effectiveCurfew {
                return "Curfew \(DemoStore.timeString(curfew))"
            }
            return teen.weeknightCurfew
        }
    }

    private func pillText(_ status: NightStatus, home: Bool) -> String {
        switch status {
        case .arrivedOnTime, .arrivedDuringGrace:
            return "✓ Home safe"
        case .graceHold:
            return "Heading home"
        case .nudgeSent:
            return "Head home"
        case .missed, .escalating:
            return "Curfew alert"
        case .arrivedLate:
            return "Arrived late"
        case .leftAfterArrival:
            return "Left home!"
        default:
            return home ? "✓ Home safe" : "Out tonight"
        }
    }

    private func statusColor(_ status: NightStatus) -> Color {
        switch status {
        case .arrivedOnTime, .arrivedDuringGrace:
            return Color(hex: 0x4CD4A0)
        case .graceHold, .nudgeSent:
            return Color(hex: 0xFFB84D)
        case .missed, .escalating, .arrivedLate, .leftAfterArrival:
            return Color(hex: 0xFF6B74)
        default:
            return Theme.textSecondary
        }
    }
}
