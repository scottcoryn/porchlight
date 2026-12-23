import SwiftUI

struct DemoControlsView: View {
    @EnvironmentObject private var demo: DemoStore
    @EnvironmentObject private var model: AppModel
    var teenId: UUID? = nil

    var body: some View {
        PorchCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Simulator controls")
                    .font(Theme.buttonFont)
                    .foregroundStyle(Theme.textPrimary)
                Text(controlCaption)
                    .font(Theme.captionFont)
                    .foregroundStyle(Theme.textSecondary)

                if demo.role == .parent {
                    Picker("Teen", selection: Binding(
                        get: { teenId ?? demo.selectedTeenId },
                        set: { demo.selectTeen($0) }
                    )) {
                        ForEach(demo.teens) { teen in
                            Text(teen.displayName).tag(teen.id)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                ForEach(DemoScenario.allCases) { scenario in
                    Button(scenario.title) {
                        if scenario == .allHomeOnTime || scenario == .idle {
                            demo.run(scenario)
                        } else {
                            demo.run(scenario, teenId: targetTeenId)
                        }
                    }
                    .buttonStyle(PorchButtonStyle(filled: scenario != .idle))
                }

                Button(demo.role == .parent ? "Switch to Teen Mode" : "Switch to Parent Mode") {
                    let next: FamilyRole = demo.role == .parent ? .teen : .parent
                    model.signInDemo(role: next)
                }
                .buttonStyle(PorchButtonStyle(filled: false))

                if !demo.events.isEmpty {
                    Divider().overlay(Theme.textSecondary.opacity(0.24))
                    ForEach(Array(demo.events.prefix(6).enumerated()), id: \.offset) { _, event in
                        Text(event)
                            .font(Theme.captionFont)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
            }
        }
    }

    private var targetTeenId: UUID {
        teenId ?? (demo.role == .teen ? demo.previewTeenId : demo.selectedTeenId)
    }

    private var controlCaption: String {
        let name = demo.teenProfile(for: targetTeenId)?.displayName ?? "the selected teen"
        return "Scenarios run for \(name), except Reset evening and All Home On Time."
    }
}
