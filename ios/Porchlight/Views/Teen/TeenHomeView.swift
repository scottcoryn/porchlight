import SwiftUI

struct TeenHomeView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var demo: DemoStore
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("Tonight")
                        .font(Theme.titleFont)
                        .foregroundStyle(Color(hex: 0x162033))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text("Porchlight only checks whether you made it home. No live map for parents.")
                        .font(Theme.bodyFont)
                        .foregroundStyle(Color(hex: 0x5A657A))

                    if privacyBadgeVisible {
                        Text(privacyBadgeText)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Color(hex: 0x162033))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(Color.white, in: Capsule())
                    }

                    if let destination = previewTeenId.flatMap({ model.destination(for: $0) }) {
                        Text("Tonight: \(destination.label)")
                            .font(Theme.labelFont)
                            .foregroundStyle(Color(hex: 0x5A657A))
                            .lineLimit(1)
                    }

                    if model.demoMode, demo.teens.count > 1 {
                        Picker("Preview teen", selection: Binding(
                            get: { demo.previewTeenId },
                            set: { demo.selectPreviewTeen($0) }
                        )) {
                            ForEach(demo.teens) { teen in
                                Text(teen.displayName).tag(teen.id)
                            }
                        }
                        .pickerStyle(.segmented)
                    }

                    PorchCard {
                        VStack(alignment: .leading, spacing: 14) {
                            HStack(spacing: 14) {
                                StatusEmblem(name: teenEmblemName, label: teenEmblemLabel, size: 72)
                                VStack(alignment: .leading, spacing: 8) {
                                    StatusPill(
                                        text: isHome ? "You're home" : teenEmblemLabel,
                                        color: isHome ? Theme.statusSafe : Theme.textSecondary,
                                        compact: true
                                    )
                                    Text(curfewClock)
                                        .font(Theme.clockFont)
                                        .foregroundStyle(Color(hex: 0x162033))
                                        .monospacedDigit()
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.7)
                                }
                            }
                            Text("Curfew in \(countdown)")
                                .font(Theme.headlineFont)
                                .foregroundStyle(Color(hex: 0xD98218))
                                .monospacedDigit()
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                            Text("On-time streak: \(streak)")
                                .font(Theme.labelFont)
                                .foregroundStyle(Theme.statusSafe)
                                .monospacedDigit()
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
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
                                Button(extensionButtonTitle) { requestExtension() }
                                    .buttonStyle(PorchButtonStyle(filled: false))
                                    .disabled(!canRequestExtension)
                            }
                        }
                    } else {
                        Button(extensionButtonTitle) { requestExtension() }
                            .buttonStyle(PorchButtonStyle(filled: false))
                            .disabled(!canRequestExtension)
                    }

                    if let extensionStatus {
                        Text(extensionStatus)
                            .font(Theme.bodyFont)
                            .foregroundStyle(model.extensionRequestFailed ? Theme.statusAlert : Color(hex: 0x5A657A))
                    }

                    if model.demoMode {
                        Button("Switch to Live Mode") {
                            model.switchToLiveMode()
                        }
                        .buttonStyle(PorchButtonStyle())
                        DemoControlsView(teenId: demo.previewTeenId)
                        Button("Switch to Parent Mode") {
                            model.signInDemo(role: .parent)
                        }
                        .buttonStyle(PorchButtonStyle(filled: false))
                    }
                }
                .padding(20)
            }
            .background(Color(hex: 0xF9F7F3).ignoresSafeArea())
            .refreshable {
                await model.refreshFamilyIfNeeded(force: true)
            }
            .onAppear {
                Task { await model.refreshFamilyIfNeeded() }
            }
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active else { return }
                Task { await model.refreshFamilyIfNeeded() }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink("Settings") { SettingsView() }
                }
            }
        }
        .preferredColorScheme(.light)
        .tint(Theme.accentAmber)
    }

    private var previewTeenId: UUID? {
        if model.demoMode { return demo.previewTeenId }
        return SessionStore.userId.flatMap(UUID.init(uuidString:)) ?? model.parentTeens.first?.id
    }

    private var previewState: TeenNightState? {
        guard let previewTeenId else { return nil }
        return model.teenState(for: previewTeenId)
    }

    private var isHome: Bool {
        if let previewTeenId { return model.isTeenHome(previewTeenId) }
        return false
    }

    private var previewTeenProfile: TeenProfile? {
        if model.demoMode { return demo.previewTeen }
        return model.parentTeens.first { $0.id == previewTeenId } ?? model.activeFamily?.teens.first
    }

    private var privacyBadgeVisible: Bool {
        previewTeenProfile?.trackingMode == .curfewWindow
    }

    private var privacyBadgeText: String {
        let minutes = previewTeenProfile?.privacyWindowMinutes ?? 30
        return "Privacy Mode · Location checked only \(minutes) min before curfew"
    }

    private var countdown: String {
        guard let curfew = previewState?.night.effectiveCurfew else { return "—" }
        let now = model.demoMode ? demo.now : Date()
        return CurfewEngine.countdownText(until: curfew, now: now)
    }

    private var curfewClock: String {
        guard let curfew = previewState?.night.effectiveCurfew else { return "Curfew" }
        return DemoStore.timeString(curfew, timeZoneIdentifier: model.familyTimeZoneIdentifier)
    }

    private var streak: Int {
        if model.demoMode { return demo.previewTeen.onTimeStreak }
        return model.parentTeens.first { $0.id == previewTeenId }?.onTimeStreak ?? 0
    }

    private var teenEmblemName: String {
        if isHome { return "StatusHomeSafe" }
        return previewState?.night.status.emblemName ?? "StatusOutTonight"
    }

    private var teenEmblemLabel: String {
        if isHome { return "Home safe" }
        return previewState?.night.status.emblemLabel ?? "Out tonight"
    }

    private var showNudge: Bool {
        model.demoMode && previewState?.night.nudgeSentAt != nil && !isHome
    }

    private var hasPendingExtension: Bool {
        previewState?.pendingExtension?.status == "pending"
    }

    private var canRequestExtension: Bool {
        ExtensionRequestFeedback.canRequest(
            isSending: model.extensionRequestSending,
            hasPending: hasPendingExtension
        )
    }

    private var extensionButtonTitle: String {
        ExtensionRequestFeedback.buttonTitle(
            isSending: model.extensionRequestSending,
            hasPending: hasPendingExtension
        )
    }

    private var extensionStatus: String? {
        ExtensionRequestFeedback.statusMessage(
            isSending: model.extensionRequestSending,
            hasPending: hasPendingExtension,
            error: model.extensionRequestFailed ? model.extensionRequestMessage : nil
        ) ?? (hasPendingExtension ? ExtensionRequestFeedback.pendingMessage : model.extensionRequestMessage)
    }

    private func requestExtension() {
        Task { await model.requestExtension() }
    }

    private func markOnMyWay() {
        if model.demoMode {
            demo.events.insert("\(demo.previewTeen.displayName) tapped On my way.", at: 0)
        }
    }
}
