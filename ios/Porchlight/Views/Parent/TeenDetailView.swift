import SwiftUI

struct TeenDetailView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var demo: DemoStore
    @Environment(\.dismiss) private var dismiss

    let teenId: UUID
    @State private var trackingMode: TrackingMode = .alwaysOn
    @State private var privacyMinutes = 30
    @State private var leaveAlert = true
    @State private var defaultHomeId: UUID?
    @State private var parent1Id: UUID?
    @State private var parent2Id: UUID?
    @State private var routeHomeId: UUID?

    var body: some View {
        NavigationStack {
            Form {
                if let teen {
                    Section("Tonight") {
                        LabeledContent("Destination", value: destinationLabel)
                        LabeledContent("Status", value: model.teenState(for: teen.id)?.night.status.label ?? "Evening underway")
                        LabeledContent("On-time streak", value: "\(teen.onTimeStreak) night\(teen.onTimeStreak == 1 ? "" : "s")")
                    }
                    Section("Default home") {
                        Picker("Home", selection: $defaultHomeId) {
                            Text("Primary Home").tag(Optional<UUID>.none)
                            ForEach(homes.filter { !$0.isPrimary }) { home in
                                Text(home.label).tag(Optional(home.id))
                            }
                        }
                        Button("Save default home") {
                            Task { await model.saveDefaultHome(teenId: teen.id, homeId: defaultHomeId) }
                        }
                    }
                    Section("Privacy Mode") {
                        Toggle("Privacy Mode (Curfew Window Only)", isOn: Binding(
                            get: { trackingMode == .curfewWindow },
                            set: { trackingMode = $0 ? .curfewWindow : .alwaysOn }
                        ))
                        if trackingMode == .curfewWindow {
                            Stepper("Check location \(privacyMinutes) min before curfew", value: $privacyMinutes, in: 10...120, step: 5)
                        }
                        Toggle("Wake me if they leave after arriving", isOn: $leaveAlert)
                        Button("Save privacy settings") {
                            Task {
                                await model.saveTeenSafety(
                                    teenId: teen.id,
                                    trackingMode: trackingMode,
                                    privacyWindowMinutes: privacyMinutes,
                                    alertOnLeaveAfterArrival: leaveAlert
                                )
                            }
                        }
                    }
                    Section("Caregiver Routing") {
                        Picker("At", selection: $routeHomeId) {
                            Text("Primary Home").tag(Optional<UUID>.none)
                            ForEach(homes.filter { !$0.isPrimary }) { home in
                                Text(home.label).tag(Optional(home.id))
                            }
                        }
                        .onChange(of: routeHomeId) { _, _ in loadRoute() }
                        Picker("Parent 1", selection: $parent1Id) {
                            ForEach(caregivers) { caregiver in
                                Text("\(caregiver.displayName) · \(caregiver.role)").tag(Optional(caregiver.id))
                            }
                        }
                        Picker("Parent 2", selection: $parent2Id) {
                            ForEach(caregivers) { caregiver in
                                Text("\(caregiver.displayName) · \(caregiver.role)").tag(Optional(caregiver.id))
                            }
                        }
                        Button("Save routing") {
                            Task {
                                await model.saveCaregiverRoute(
                                    teenId: teen.id,
                                    homeLocationId: routeHomeId,
                                    parent1: parent1Id,
                                    parent2: parent2Id
                                )
                            }
                        }
                        Text(routeSummary)
                            .font(Theme.captionFont)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(TwilightCanvas())
            .navigationTitle(teen?.displayName ?? "Teen")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .onAppear(perform: load)
        }
        .preferredColorScheme(.dark)
    }

    private var teen: TeenProfile? {
        model.parentTeens.first { $0.id == teenId }
    }

    private var homes: [HomeLocation] {
        model.activeFamily?.homeLocations ?? []
    }

    private var caregivers: [Caregiver] {
        model.activeFamily?.caregivers ?? []
    }

    private var destinationLabel: String {
        model.destination(for: teenId)?.label ?? "Home"
    }

    private var routeSummary: String {
        let home = homes.first { $0.id == routeHomeId }?.label ?? "Primary Home"
        let p1 = caregivers.first { $0.id == parent1Id }?.displayName ?? "Parent 1"
        let p2 = caregivers.first { $0.id == parent2Id }?.displayName ?? "Parent 2"
        return "At \(home): Parent 1 → \(p1), Parent 2 → \(p2)"
    }

    private func load() {
        trackingMode = teen?.trackingMode ?? .alwaysOn
        privacyMinutes = teen?.privacyWindowMinutes ?? 30
        leaveAlert = teen?.alertOnLeaveAfterArrival ?? true
        defaultHomeId = teen?.defaultHomeLocationId
        routeHomeId = teen?.defaultHomeLocationId
        loadRoute()
    }

    private func loadRoute() {
        let route = model.activeFamily?.caregiverRoutes.first {
            $0.teenId == teenId && $0.homeLocationId == routeHomeId
        } ?? model.activeFamily?.caregiverRoutes.first {
            $0.teenId == teenId && $0.homeLocationId == nil
        }
        parent1Id = route?.parent1CaregiverId ?? caregivers.first?.id
        parent2Id = route?.parent2CaregiverId ?? caregivers.dropFirst().first?.id
    }
}
