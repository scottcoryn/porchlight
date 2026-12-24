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
    @State private var tonightCurfew = Date()
    @State private var hydrated = false
    @State private var showSaved = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let teen {
                        GlassSection(title: "Tonight") {
                            labeled("Destination", destinationLabel)
                            labeled("Status", model.teenState(for: teen.id)?.night.status.label ?? "Evening underway")
                            labeled("On-time streak", "\(teen.onTimeStreak) night\(teen.onTimeStreak == 1 ? "" : "s")")
                            labeled("Curfew", currentCurfewLabel)

                            HStack(spacing: 10) {
                                Button("+15 min") {
                                    Task {
                                        hydrated = false
                                        await model.extendTonightCurfew(teenId: teen.id)
                                        tonightCurfew = model.teenState(for: teen.id)?.night.effectiveCurfew ?? tonightCurfew
                                        DispatchQueue.main.async { hydrated = true }
                                        flashSaved()
                                    }
                                }
                                .buttonStyle(PorchButtonStyle())
                            }

                            DatePicker("Change tonight", selection: $tonightCurfew, displayedComponents: .hourAndMinute)
                                .tint(Theme.accentAmber)
                        }

                        GlassSection(title: "Default home") {
                            Picker("Home", selection: $defaultHomeId) {
                                Text("Primary Home").tag(Optional<UUID>.none)
                                ForEach(homes.filter { !$0.isPrimary }) { home in
                                    Text(home.label).tag(Optional(home.id))
                                }
                            }
                            .pickerStyle(.menu)
                            .tint(Theme.accentAmber)
                        }

                        GlassSection(title: "Privacy Mode") {
                            Toggle("Privacy Mode (Curfew Window Only)", isOn: Binding(
                                get: { trackingMode == .curfewWindow },
                                set: { trackingMode = $0 ? .curfewWindow : .alwaysOn }
                            ))
                            .tint(Theme.accentAmber)
                            if trackingMode == .curfewWindow {
                                Stepper("Check location \(privacyMinutes) min before curfew", value: $privacyMinutes, in: 10...120, step: 5)
                            }
                            Toggle("Wake me if they leave after arriving", isOn: $leaveAlert)
                                .tint(Theme.accentAmber)
                        }

                        GlassSection(title: "Caregiver Routing") {
                            Picker("At", selection: $routeHomeId) {
                                Text("Primary Home").tag(Optional<UUID>.none)
                                ForEach(homes.filter { !$0.isPrimary }) { home in
                                    Text(home.label).tag(Optional(home.id))
                                }
                            }
                            .pickerStyle(.menu)
                            .tint(Theme.accentAmber)
                            Picker("Parent 1", selection: $parent1Id) {
                                ForEach(caregivers) { caregiver in
                                    Text("\(caregiver.displayName) · \(caregiver.role)").tag(Optional(caregiver.id))
                                }
                            }
                            .pickerStyle(.menu)
                            .tint(Theme.accentAmber)
                            Picker("Parent 2", selection: $parent2Id) {
                                ForEach(caregivers) { caregiver in
                                    Text("\(caregiver.displayName) · \(caregiver.role)").tag(Optional(caregiver.id))
                                }
                            }
                            .pickerStyle(.menu)
                            .tint(Theme.accentAmber)
                            Text(routeSummary)
                                .font(Theme.captionFont)
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 28)
            }
            .background(TwilightBackground())
            .navigationTitle(teen?.displayName ?? "Teen")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .overlay(alignment: .top) {
                if showSaved {
                    SavedToast()
                        .padding(.top, 8)
                        .transition(.opacity)
                }
            }
            .onAppear(perform: load)
            .onChange(of: tonightCurfew) { _, newValue in
                guard hydrated else { return }
                Task {
                    await model.saveTonightOverride(teenId: teenId, clock: clock(newValue))
                    flashSaved()
                }
            }
            .onChange(of: defaultHomeId) { _, newValue in
                guard hydrated else { return }
                Task {
                    await model.saveDefaultHome(teenId: teenId, homeId: newValue)
                    flashSaved()
                }
            }
            .onChange(of: trackingMode) { _, _ in autosaveSafety() }
            .onChange(of: privacyMinutes) { _, _ in autosaveSafety() }
            .onChange(of: leaveAlert) { _, _ in autosaveSafety() }
            .onChange(of: routeHomeId) { _, _ in
                guard hydrated else { return }
                hydrated = false
                loadRoute()
                DispatchQueue.main.async { hydrated = true }
            }
            .onChange(of: parent1Id) { _, _ in autosaveRoute() }
            .onChange(of: parent2Id) { _, _ in autosaveRoute() }
        }
        .environment(\.timeZone, TimeZone(identifier: model.familyTimeZoneIdentifier) ?? .current)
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

    private var currentCurfewLabel: String {
        if let curfew = model.teenState(for: teenId)?.night.effectiveCurfew {
            return DemoStore.timeString(curfew, timeZoneIdentifier: model.familyTimeZoneIdentifier)
        }
        return "—"
    }

    private var routeSummary: String {
        let home = homes.first { $0.id == routeHomeId }?.label ?? "Primary Home"
        let p1 = caregivers.first { $0.id == parent1Id }?.displayName ?? "Parent 1"
        let p2 = caregivers.first { $0.id == parent2Id }?.displayName ?? "Parent 2"
        return "At \(home): Parent 1 → \(p1), Parent 2 → \(p2)"
    }

    private func labeled(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
                .foregroundStyle(Theme.textSecondary)
            Spacer()
            Text(value)
                .foregroundStyle(Theme.textPrimary)
                .multilineTextAlignment(.trailing)
        }
        .font(Theme.labelFont)
        .monospacedDigit()
    }

    private func load() {
        hydrated = false
        trackingMode = teen?.trackingMode ?? .alwaysOn
        privacyMinutes = teen?.privacyWindowMinutes ?? 30
        leaveAlert = teen?.alertOnLeaveAfterArrival ?? true
        defaultHomeId = teen?.defaultHomeLocationId
        routeHomeId = teen?.defaultHomeLocationId
        tonightCurfew = model.teenState(for: teenId)?.night.effectiveCurfew ?? Date()
        loadRoute()
        DispatchQueue.main.async { hydrated = true }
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

    private func autosaveSafety() {
        guard hydrated else { return }
        Task {
            await model.saveTeenSafety(
                teenId: teenId,
                trackingMode: trackingMode,
                privacyWindowMinutes: privacyMinutes,
                alertOnLeaveAfterArrival: leaveAlert
            )
            flashSaved()
        }
    }

    private func autosaveRoute() {
        guard hydrated else { return }
        Task {
            await model.saveCaregiverRoute(
                teenId: teenId,
                homeLocationId: routeHomeId,
                parent1: parent1Id,
                parent2: parent2Id
            )
            flashSaved()
        }
    }

    private func flashSaved() {
        withAnimation(.easeInOut(duration: 0.2)) { showSaved = true }
        Task {
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            withAnimation(.easeInOut(duration: 0.25)) { showSaved = false }
        }
    }

    private func clock(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm"
        formatter.timeZone = TimeZone(identifier: model.familyTimeZoneIdentifier) ?? .current
        return formatter.string(from: date)
    }
}
