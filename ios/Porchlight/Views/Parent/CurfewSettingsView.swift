import SwiftUI

struct CurfewSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var demo: DemoStore
    @State private var weeknight = Date()
    @State private var weekend = Date()
    @State private var tonight = Date()
    @State private var overrideOn = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Default curfews") {
                    DatePicker("Weeknights", selection: $weeknight, displayedComponents: .hourAndMinute)
                    DatePicker("Weekends (Fri & Sat)", selection: $weekend, displayedComponents: .hourAndMinute)
                    Button("Save defaults") {
                        if model.demoMode {
                            demo.updateCurfews(weeknight: clock(weeknight), weekend: clock(weekend))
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
                        if model.demoMode {
                            demo.setTonightOverride(overrideOn ? clock(tonight) : nil)
                        }
                    }
                    .font(Theme.buttonFont)
                    Text("A tonight override automatically falls away tomorrow. Defaults stay in place.")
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
            .onAppear(perform: load)
        }
    }

    private func load() {
        weeknight = date(from: model.demoMode ? demo.currentTeen.weeknightCurfew : "22:00")
        weekend = date(from: model.demoMode ? demo.currentTeen.weekendCurfew : "23:30")
        tonight = date(from: "23:30")
    }

    private func clock(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    private func date(from clock: String) -> Date {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.date(from: clock) ?? Date()
    }
}
