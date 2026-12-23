import SwiftUI
import UIKit

struct AddTeenView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var demo: DemoStore
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var weeknight = AddTeenView.date(from: "22:00")
    @State private var weekend = AddTeenView.date(from: "23:30")
    @State private var showShare = false

    var body: some View {
        NavigationStack {
            Form {
                if model.demoMode {
                    Section("New teen") {
                        TextField("Name", text: $name)
                        DatePicker("Weeknight curfew", selection: $weeknight, displayedComponents: .hourAndMinute)
                        DatePicker("Weekend curfew", selection: $weekend, displayedComponents: .hourAndMinute)
                    }
                    Section {
                        Button("Add teen") {
                            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !trimmed.isEmpty else { return }
                            demo.addTeen(
                                name: trimmed,
                                weeknight: clock(weeknight),
                                weekend: clock(weekend)
                            )
                            model.family = demo.family
                            dismiss()
                        }
                        .font(Theme.buttonFont)
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                } else {
                    Section("Pair another teen") {
                        Text("Share this family invite code. The teen installs Porchlight, chooses Teen Mode, and joins with the code.")
                            .font(Theme.bodyFont)
                            .foregroundStyle(Theme.textSecondary)
                        LabeledContent("Invite code", value: model.activeFamily?.inviteCode ?? "—")
                            .monospacedDigit()
                        Button("Share invite code") { showShare = true }
                            .font(Theme.buttonFont)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(PorchBackground(nightstandGlow: true))
            .navigationTitle("Add Teen")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .sheet(isPresented: $showShare) {
                ShareSheet(items: [shareText])
            }
        }
        .preferredColorScheme(.dark)
    }

    private var shareText: String {
        let code = model.activeFamily?.inviteCode ?? ""
        return "Join our Porchlight family with invite code \(code)."
    }

    private func clock(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    private static func date(from clock: String) -> Date {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.date(from: clock) ?? Date()
    }
}
