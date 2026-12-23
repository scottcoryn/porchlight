import SwiftUI

struct DemoControlsView: View {
    @EnvironmentObject private var demo: DemoStore
    @EnvironmentObject private var model: AppModel

    var body: some View {
        PorchCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Simulator controls")
                    .font(.headline)
                    .foregroundStyle(Theme.primaryText)
                Text("These buttons drive the same curfew rules as the backend, without Supabase or Twilio.")
                    .font(Theme.captionFont)
                    .foregroundStyle(Theme.mutedText)

                ForEach(DemoScenario.allCases) { scenario in
                    Button(scenario.title) { demo.run(scenario) }
                        .buttonStyle(PorchButtonStyle(filled: scenario != .idle))
                }

                Button(demo.role == .parent ? "Switch to Teen Mode" : "Switch to Parent Mode") {
                    let next: FamilyRole = demo.role == .parent ? .teen : .parent
                    model.signInDemo(role: next)
                }
                .buttonStyle(PorchButtonStyle(filled: false))

                if !demo.events.isEmpty {
                    Divider().overlay(Theme.stroke)
                    ForEach(Array(demo.events.prefix(6).enumerated()), id: \.offset) { _, event in
                        Text(event)
                            .font(Theme.captionFont)
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
            }
        }
    }
}
