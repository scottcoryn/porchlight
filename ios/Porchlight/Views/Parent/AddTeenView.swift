import SwiftUI
import UIKit

struct AddTeenView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var demo: DemoStore
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var weeknight = Date()
    @State private var weekend = Date()
    @State private var showShare = false
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if model.demoMode {
                        GlassSection(title: "New teen") {
                            TextField("Name", text: $name)
                                .twilightGlassField()
                            DatePicker("Weeknight curfew", selection: $weeknight, displayedComponents: .hourAndMinute)
                                .tint(Theme.accentAmber)
                            DatePicker("Weekend curfew", selection: $weekend, displayedComponents: .hourAndMinute)
                                .tint(Theme.accentAmber)
                            if let errorText {
                                Text(errorText)
                                    .font(Theme.captionFont)
                                    .foregroundStyle(Theme.statusAlert)
                            }
                        }
                        Button("Add teen") {
                            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !trimmed.isEmpty else {
                                errorText = "Enter a teen's name."
                                return
                            }
                            errorText = nil
                            demo.addTeen(
                                name: trimmed,
                                weeknight: clock(weeknight),
                                weekend: clock(weekend)
                            )
                            model.family = demo.family
                            dismiss()
                        }
                        .buttonStyle(PorchButtonStyle())
                        .opacity(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.72 : 1)
                        .onChange(of: name) { _, _ in
                            errorText = nil
                        }
                    } else {
                        GlassSection(title: "Pair another teen") {
                            Text("Share this family invite code. The teen installs Porchlight, chooses Teen Mode, and joins with the code.")
                                .font(Theme.bodyFont)
                                .foregroundStyle(Theme.textSecondary)
                            HStack {
                                Text("Invite code")
                                    .foregroundStyle(Theme.textSecondary)
                                Spacer()
                                Text(model.activeFamily?.inviteCode ?? "—")
                                    .foregroundStyle(Theme.textPrimary)
                                    .monospacedDigit()
                            }
                            .font(Theme.labelFont)
                        }
                        Button("Share invite code") { showShare = true }
                            .buttonStyle(PorchButtonStyle())
                    }
                }
                .padding(20)
            }
            .background(TwilightBackground())
            .environment(\.timeZone, familyTimeZone)
            .navigationTitle("Add Teen")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .sheet(isPresented: $showShare) {
                ShareSheet(items: [shareText])
            }
            .onAppear {
                weeknight = date(from: "22:00")
                weekend = date(from: "23:30")
            }
        }
        .preferredColorScheme(.dark)
    }

    private var shareText: String {
        let code = model.activeFamily?.inviteCode ?? ""
        return "Join our Porchlight family with invite code \(code)."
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
        return formatter.date(from: clock) ?? Date()
    }
}
