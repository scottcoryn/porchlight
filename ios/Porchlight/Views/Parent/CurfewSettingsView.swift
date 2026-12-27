import SwiftUI

struct CurfewSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var demo: DemoStore
    @State private var selectedTeenId: UUID?
    @State private var weeknight = Date()
    @State private var weekend = Date()
    @State private var tonight = Date()
    @State private var overrideOn = false
    @State private var defaultHomeId: UUID?
    @State private var showAddHome = false
    @State private var showSleepover = false
    @State private var hydrated = false
    @State private var showSaved = false
    @State private var overrideSaveTask: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if !teens.isEmpty {
                        GlassSection(title: "Teen") {
                            Picker("Editing", selection: Binding(
                                get: { selectedTeenId ?? teens[0].id },
                                set: { newValue in
                                    selectedTeenId = newValue
                                    if model.demoMode { demo.selectTeen(newValue) }
                                    model.selectedTeenId = newValue
                                    load()
                                }
                            )) {
                                ForEach(teens) { teen in
                                    Text(teen.displayName).tag(teen.id)
                                }
                            }
                            .pickerStyle(.menu)
                            .tint(Theme.accentAmber)
                        }
                    }

                    GlassSection(title: "Default curfews") {
                        DatePicker("Weeknights", selection: $weeknight, displayedComponents: .hourAndMinute)
                            .tint(Theme.accentAmber)
                        DatePicker("Weekends (Fri & Sat)", selection: $weekend, displayedComponents: .hourAndMinute)
                            .tint(Theme.accentAmber)
                    }

                    GlassSection(title: "Default home") {
                        Picker("Home", selection: $defaultHomeId) {
                            ForEach(model.activeFamily?.homeLocations ?? []) { home in
                                Text(home.label).tag(Optional(home.id))
                            }
                        }
                        .pickerStyle(.menu)
                        .tint(Theme.accentAmber)
                        Text(defaultHomeCaption)
                            .font(Theme.captionFont)
                            .foregroundStyle(Theme.textSecondary)
                        if let errorMessage = model.errorMessage {
                            Text(errorMessage)
                                .font(Theme.captionFont)
                                .foregroundStyle(Theme.statusAlert)
                        }
                        Button("+ Add Home") { showAddHome = true }
                            .font(Theme.buttonFont)
                            .foregroundStyle(Theme.accentAmber)
                        Button("Tonight's Address") { showSleepover = true }
                            .font(Theme.buttonFont)
                            .foregroundStyle(Theme.accentAmber)
                        if let teenId = selectedTeenId ?? teens.first?.id,
                           let label = model.destination(for: teenId)?.label {
                            Text("Tonight: \(label)")
                                .font(Theme.captionFont)
                                .foregroundStyle(Theme.textSecondary)
                                .lineLimit(1)
                        }
                    }

                    GlassSection(title: "Tonight only") {
                        Toggle("Override tonight", isOn: $overrideOn)
                            .tint(Theme.accentAmber)
                        if overrideOn {
                            DatePicker("Tonight's curfew", selection: $tonight, displayedComponents: .hourAndMinute)
                                .tint(Theme.accentAmber)
                        }
                        Text("A tonight override applies only to the selected teen and falls away tomorrow.")
                            .font(Theme.captionFont)
                            .foregroundStyle(Theme.textSecondary)
                    }

                    if let family = model.activeFamily {
                        GlassSection(title: "Family") {
                            labeled("Invite code", family.inviteCode)
                            labeled("Home", family.homeAddress)
                            labeled("Geofence", "\(Int(family.geofenceRadiusM)) m")
                            labeled("Grace buffer", "\(family.graceMinutes) min")
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 104)
            }
            .background(TwilightBackground())
            .environment(\.timeZone, familyTimeZone)
            .navigationTitle("Curfew")
            .overlay(alignment: .top) {
                if showSaved {
                    SavedToast()
                        .padding(.top, 8)
                        .transition(.opacity)
                }
            }
            .onAppear {
                selectedTeenId = model.activeSelectedTeenId ?? teens.first?.id
                load()
            }
            .onChange(of: model.activeSelectedTeenId) { _, newValue in
                selectedTeenId = newValue ?? teens.first?.id
                load()
            }
            .onChange(of: weeknight) { _, _ in autosaveDefaults() }
            .onChange(of: weekend) { _, _ in autosaveDefaults() }
            .onChange(of: defaultHomeId) { _, newValue in
                guard hydrated else { return }
                Task {
                    let primaryId = model.activeFamily?.homeLocations.first(where: \.isPrimary)?.id
                    if teens.isEmpty {
                        await model.saveDefaultHome(teenId: nil, homeId: newValue)
                    } else if let teenId = selectedTeenId ?? teens.first?.id {
                        await model.saveDefaultHome(
                            teenId: teenId,
                            homeId: DefaultHomePersistence.teenDefaultToSave(selectedHomeId: newValue, primaryHomeId: primaryId)
                        )
                    }
                    if model.errorMessage == nil {
                        flashSaved()
                    } else {
                        load()
                    }
                }
            }
            .onChange(of: overrideOn) { _, _ in autosaveOverride() }
            .onChange(of: tonight) { _, _ in
                guard overrideOn else { return }
                autosaveOverride()
            }
            .sheet(isPresented: $showAddHome) { AddHomeView() }
            .sheet(isPresented: $showSleepover) {
                if let teenId = selectedTeenId ?? teens.first?.id {
                    SleepoverPinView(teenId: teenId)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var teens: [TeenProfile] {
        model.parentTeens
    }

    private var defaultHomeCaption: String {
        if teens.isEmpty {
            return "With no teens yet, this sets the family's primary home and stays saved after relaunch."
        }
        return "This default applies to the selected teen. Other teens keep their own default home."
    }

    private var selectedTeen: TeenProfile? {
        let id = selectedTeenId ?? teens.first?.id
        return teens.first { $0.id == id }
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
        weeknight = date(from: selectedTeen?.weeknightCurfew ?? "22:00")
        weekend = date(from: selectedTeen?.weekendCurfew ?? "23:30")
        let override = selectedTeen.flatMap { model.teenState(for: $0.id)?.overrideClock }
        overrideOn = override != nil
        tonight = date(from: override ?? selectedTeen?.weekendCurfew ?? "23:30")
        let primaryId = model.activeFamily?.homeLocations.first(where: \.isPrimary)?.id
        defaultHomeId = DefaultHomePersistence.displayedHomeId(
            teenDefaultId: teens.isEmpty ? nil : selectedTeen?.defaultHomeLocationId,
            primaryHomeId: primaryId
        )
        DispatchQueue.main.async { hydrated = true }
    }

    private func autosaveDefaults() {
        guard hydrated, let teenId = selectedTeenId ?? teens.first?.id else { return }
        Task {
            await model.saveCurfews(teenId: teenId, weeknight: clock(weeknight), weekend: clock(weekend))
            flashSaved()
        }
    }

    private func autosaveOverride() {
        guard hydrated, let teenId = selectedTeenId ?? teens.first?.id else { return }
        let previous = overrideSaveTask
        let value = overrideOn ? clock(tonight) : nil
        overrideSaveTask = Task {
            await previous?.value
            if await model.saveTonightOverride(teenId: teenId, clock: value) {
                flashSaved()
            }
        }
    }

    private func flashSaved() {
        withAnimation(.easeInOut(duration: 0.2)) { showSaved = true }
        Task {
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            withAnimation(.easeInOut(duration: 0.25)) { showSaved = false }
        }
    }

    private var familyTimeZone: TimeZone {
        TimeZone(identifier: model.familyTimeZoneIdentifier) ?? .current
    }

    private func clock(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = familyTimeZone
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    private func date(from clock: String) -> Date {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = familyTimeZone
        formatter.dateFormat = "HH:mm"
        return formatter.date(from: String(clock.prefix(5))) ?? Date()
    }
}
