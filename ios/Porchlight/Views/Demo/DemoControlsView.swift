import SwiftUI

struct DemoControlsView: View {
    @EnvironmentObject private var demo: DemoStore
    @EnvironmentObject private var model: AppModel
    @Environment(\.colorScheme) private var scheme
    var teenId: UUID? = nil

    var body: some View {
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
                    if scenario == .allHomeOnTime || scenario == .idle || scenario == .momsHouse {
                        demo.run(scenario)
                    } else {
                        demo.run(scenario, teenId: targetTeenId)
                    }
                    Task { await model.refreshLiveActivity() }
                }
                .buttonStyle(PorchButtonStyle(filled: scenario != .idle))
            }

            Button(model.liveActivity.isActive ? "End Lock Screen Live Activity" : "Start Lock Screen Live Activity") {
                Task {
                    if model.liveActivity.isActive {
                        await model.endLiveActivity()
                    } else {
                        await model.startLiveActivity()
                    }
                }
            }
            .buttonStyle(PorchButtonStyle(filled: false))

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
        .modifier(DemoControlsChrome(useGlass: scheme == .dark))
    }

    private var targetTeenId: UUID {
        teenId ?? (demo.role == .teen ? demo.previewTeenId : demo.selectedTeenId)
    }

    private var controlCaption: String {
        let name = demo.teenProfile(for: targetTeenId)?.displayName ?? "the selected teen"
        return "Scenarios run for \(name), except Reset evening and All Home On Time."
    }
}

private struct DemoControlsChrome: ViewModifier {
    var useGlass: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if useGlass {
            content.twilightGlassCard()
        } else {
            content
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(Color(hex: 0x162033).opacity(0.06), lineWidth: 1)
                )
        }
    }
}
