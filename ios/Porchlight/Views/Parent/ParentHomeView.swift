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
    @State private var focusedTeenId: UUID?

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
                        subject: ringSubject,
                        size: 192
                    )
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)

                    teenStatusCard
                    liveActivityCard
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
            Color.clear
                .frame(width: 24, height: 24)
                .overlay {
                    Image("PorchlightMark")
                        .resizable()
                        .scaledToFit()
                }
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

    private var tonightNow: Date {
        model.demoMode ? demo.now : Date()
    }

    private var allTeensHome: Bool {
        !model.parentTeens.isEmpty && model.parentTeens.allSatisfy { teen in
            let status = model.teenState(for: teen.id)?.night.status ?? .pending
            return model.isTeenHome(teen.id) || status.isArrivedHome
        }
    }

    private var featuredTeen: TeenProfile? {
        if let focusedTeenId, let focused = model.parentTeens.first(where: { $0.id == focusedTeenId }) {
            return focused
        }
        let urgent = model.parentTeens.filter { teen in
            let status = model.teenState(for: teen.id)?.night.status ?? .pending
            return status == .leftAfterArrival || status == .escalating || status == .missed
        }
        if let nextUrgent = urgent.min(by: soonerCurfew) {
            return nextUrgent
        }
        let stillOut = model.parentTeens.filter { teen in
            let status = model.teenState(for: teen.id)?.night.status ?? .pending
            return !model.isTeenHome(teen.id) && !status.isArrivedHome
        }
        return stillOut.min(by: soonerCurfew) ?? model.parentTeens.first
    }

    private func soonerCurfew(_ lhs: TeenProfile, _ rhs: TeenProfile) -> Bool {
        let left = model.teenState(for: lhs.id)?.night.effectiveCurfew ?? .distantFuture
        let right = model.teenState(for: rhs.id)?.night.effectiveCurfew ?? .distantFuture
        return left < right
    }

    private var ringState: PorchlightRingState {
        if allTeensHome { return .safe }
        guard let teen = featuredTeen else { return .waiting }
        let status = model.teenState(for: teen.id)?.night.status ?? .pending
        if status == .missed || status == .escalating || status == .leftAfterArrival || status == .arrivedLate {
            return .alert
        }
        if model.isTeenHome(teen.id) || status.isArrivedHome { return .safe }
        if let curfew = model.teenState(for: teen.id)?.night.effectiveCurfew, tonightNow >= curfew {
            return .alert
        }
        return .waiting
    }

    private var ringProgress: Double {
        if ringState == .safe { return 1 }
        guard let teen = featuredTeen, let curfew = model.teenState(for: teen.id)?.night.effectiveCurfew else { return 0.08 }
        let window: TimeInterval = 4 * 3600
        let start = curfew.addingTimeInterval(-window)
        if tonightNow >= curfew { return 1 }
        if tonightNow <= start { return 0.08 }
        return tonightNow.timeIntervalSince(start) / window
    }

    private var highlightedTeenId: UUID? {
        if allTeensHome { return focusedTeenId }
        return featuredTeen?.id
    }

    private var ringSubject: String {
        if allTeensHome && focusedTeenId == nil {
            let count = model.parentTeens.count
            return count == 1 ? (model.parentTeens.first?.displayName.uppercased() ?? "HOME") : "ALL \(count) HOME"
        }
        return featuredTeen?.displayName.uppercased() ?? ""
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
        let remaining = curfew.timeIntervalSince(tonightNow)
        if remaining < 0 {
            return "\(max(1, Int((-remaining) / 60)))"
        }
        if remaining >= 3600 {
            return "\(Int(remaining) / 3600)h"
        }
        return "\(max(0, Int(remaining) / 60))"
    }

    private var ringUnit: String {
        if ringState == .safe { return "" }
        guard let teen = featuredTeen, let curfew = model.teenState(for: teen.id)?.night.effectiveCurfew else { return "" }
        let remaining = curfew.timeIntervalSince(tonightNow)
        if remaining < 0 { return "late" }
        return remaining >= 3600 ? "" : "min"
    }

    private var ringCaption: String {
        if allTeensHome { return "Everyone is home" }
        guard let teen = featuredTeen, let curfew = model.teenState(for: teen.id)?.night.effectiveCurfew else {
            return "Waiting on tonight's check-in"
        }
        if model.isTeenHome(teen.id) || (model.teenState(for: teen.id)?.night.status.isArrivedHome ?? false) {
            return "\(teen.displayName) is home"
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
        let focused = highlightedTeenId == teen.id
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    focusTeen(teen)
                } label: {
                    HStack(alignment: .center, spacing: 12) {
                        TeenAvatar(name: teen.displayName, tint: statusColor(status))
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .center, spacing: 8) {
                                Text(teen.displayName)
                                    .font(.system(.headline, design: .rounded, weight: .semibold))
                                    .foregroundStyle(Theme.textPrimary)
                                    .lineLimit(1)
                                Spacer(minLength: 6)
                                StatusPill(
                                    text: pillText(status, home: model.isTeenHome(teen.id)),
                                    color: statusColor(status),
                                    compact: true
                                )
                            }
                            Text(teenSubtitle(teen, night: night))
                                .font(.footnote)
                                .foregroundStyle(Theme.textSecondary)
                                .monospacedDigit()
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .layoutPriority(1)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(teen.displayName), \(teenSubtitle(teen, night: night))")
                .accessibilityHint(focused ? "Opens details" : "Shows this teen on the countdown ring")

                Button {
                    openTeenDetail(teen)
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(width: 28, height: 36)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(teen.displayName) details")
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(focused ? Color(hex: 0xFFB84D).opacity(0.08) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(focused ? Color(hex: 0xFFB84D).opacity(0.7) : Color.clear, lineWidth: 1.5)
            )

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
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Live Activity")
                        .font(.system(.subheadline, design: .rounded, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    Text("Lock Screen & Dynamic Island")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Button(model.liveActivity.isActive ? "Stop" : "Start") {
                    Task {
                        if model.liveActivity.isActive {
                            await model.endLiveActivity()
                        } else {
                            await model.startLiveActivity()
                        }
                    }
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.onAccent)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(Theme.accentAmber, in: Capsule())
                .buttonStyle(.plain)
                .accessibilityLabel(model.liveActivity.isActive ? "Stop Live Activity" : "Start Live Activity")
            }
            if let error = model.liveActivity.lastError {
                Text(error)
                    .font(Theme.captionFont)
                    .foregroundStyle(Theme.statusAlert)
            }
        }
        .twilightGlassCard(padding: 14)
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

    private func focusTeen(_ teen: TeenProfile) {
        if model.demoMode { demo.selectTeen(teen.id) }
        model.selectedTeenId = teen.id
        if highlightedTeenId == teen.id {
            detailTeenId = teen.id
        } else {
            focusedTeenId = teen.id
        }
    }

    private func openTeenDetail(_ teen: TeenProfile) {
        if model.demoMode { demo.selectTeen(teen.id) }
        model.selectedTeenId = teen.id
        focusedTeenId = teen.id
        detailTeenId = teen.id
    }

    private func teenSubtitle(_ teen: TeenProfile, night: NightRecord?) -> String {
        let status = night?.status ?? .pending
        if status == .leftAfterArrival { return "Left home!" }
        if status.isArrivedHome || model.isTeenHome(teen.id) {
            if let arrived = night?.arrivedAt {
                return "Arrived \(DemoStore.timeString(arrived))"
            }
            return "Home safe"
        }
        guard let curfew = night?.effectiveCurfew else { return teen.weeknightCurfew }
        let remaining = curfew.timeIntervalSince(tonightNow)
        if remaining < 0 {
            let past = max(1, Int((-remaining) / 60))
            if past >= 60 {
                let hours = past / 60
                let minutes = past % 60
                return minutes == 0 ? "\(hours)h past curfew" : "\(hours)h \(minutes)m past curfew"
            }
            return "\(past)m past curfew"
        }
        return "\(DemoStore.timeString(curfew)) · in \(shortCountdown(remaining))"
    }

    private func shortCountdown(_ remaining: TimeInterval) -> String {
        let total = max(0, Int(remaining))
        if total < 60 { return "1m" }
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        if hours > 0 && minutes == 0 { return "\(hours)h" }
        if hours > 0 { return "\(hours)h \(minutes)m" }
        return "\(minutes)m"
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
