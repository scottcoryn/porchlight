import SwiftUI

struct CurfewSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var demo: DemoStore
    @State private var selectedTeenId: UUID?
    @State private var weeknight = Date()
    @State private var weekend = Date()
    @State private var tonight = Date()
    @State private var overrideOn = false

    var body: some View {
        NavigationStack {
            Form {
                if !teens.isEmpty {
                    Section("Teen") {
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
                    }
                }

                Section("Default curfews") {
                    DatePicker("Weeknights", selection: $weeknight, displayedComponents: .hourAndMinute)
                    DatePicker("Weekends (Fri & Sat)", selection: $weekend, displayedComponents: .hourAndMinute)
                    Button("Save defaults") {
                        guard let teenId = selectedTeenId ?? teens.first?.id else { return }
                        Task {
                            await model.saveCurfews(
                                teenId: teenId,
                                weeknight: clock(weeknight),
                                weekend: clock(weekend)
                            )
                        }
                    }
                    .font(Theme.buttonFont)
                }
                Section("Tonight only") {
                    Toggle("Override tonight", isOn: $overrideOn)
                    if overrideOn {
                        DatePicker("Tonight's curfew", selection: $tonight, displayedComponents: .hourAndMinute)
                    }
                    Button(overrideOn ? "Apply tonight only" : "Clear override") {
                        guard let teenId = selectedTeenId ?? teens.first?.id else { return }
                        Task {
                            await model.saveTonightOverride(
                                teenId: teenId,
                                clock: overrideOn ? clock(tonight) : nil
                            )
                        }
                    }
                    .font(Theme.buttonFont)
                    Text("A tonight override applies only to the selected teen and falls away tomorrow.")
                        .font(Theme.captionFont)
                        .foregroundStyle(Theme.textSecondary)
                }
                if let family = model.activeFamily {
                    Section("Family") {
                        LabeledContent("Invite code", value: family.inviteCode)
                        LabeledContent("Home", value: family.homeAddress)
                        LabeledContent("Geofence", value: "\(Int(family.geofenceRadiusM)) m")
                        LabeledContent("Grace buffer", value: "\(family.graceMinutes) min")
                    }
                    .monospacedDigit()
                }
            }
            .scrollContentBackground(.hidden)
            .background(PorchBackground(nightstandGlow: true))
            .navigationTitle("Curfew")
            .onAppear {
                selectedTeenId = model.activeSelectedTeenId ?? teens.first?.id
                load()
            }
            .onChange(of: model.activeSelectedTeenId) { _, newValue in
                selectedTeenId = newValue ?? teens.first?.id
                load()
            }
        }
    }

    private var teens: [TeenProfile] {
        model.parentTeens
    }

    private var selectedTeen: TeenProfile? {
        let id = selectedTeenId ?? teens.first?.id
        return teens.first { $0.id == id }
    }

    private func load() {
        weeknight = date(from: selectedTeen?.weeknightCurfew ?? "22:00")
        weekend = date(from: selectedTeen?.weekendCurfew ?? "23:30")
        let override = selectedTeen.flatMap { model.teenState(for: $0.id)?.overrideClock }
        overrideOn = override != nil
        tonight = date(from: override ?? selectedTeen?.weekendCurfew ?? "23:30")
    }

    private func clock(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    private func date(from clock: String) -> Date {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.date(from: String(clock.prefix(5))) ?? Date()
    }
}
