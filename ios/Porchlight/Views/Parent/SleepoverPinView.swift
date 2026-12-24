import SwiftUI

struct SleepoverPinView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let teenId: UUID
    @State private var label = "Sleepover: Jake's"
    @State private var address = "9 Oak Court"
    @State private var busy = false
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("One-night sleepover pin")
                        .font(Theme.captionFont)
                        .foregroundStyle(Theme.textSecondary)
                    GlassSection(title: nil) {
                        TextField("Label", text: $label)
                            .twilightGlassField()
                        TextField("Tonight's address", text: $address)
                            .twilightGlassField()
                        Text("This pin lasts for tonight only and expires tomorrow morning.")
                            .font(Theme.captionFont)
                            .foregroundStyle(Theme.textSecondary)
                        if let errorText {
                            Text(errorText)
                                .font(Theme.captionFont)
                                .foregroundStyle(Theme.statusAlert)
                        }
                    }
                    Button(busy ? "Looking up address…" : "Drop sleepover pin") {
                        Task { await save() }
                    }
                    .buttonStyle(PorchButtonStyle())
                    .disabled(busy)
                    .opacity(canSave ? 1 : 0.72)
                }
                .padding(20)
            }
            .background(TwilightBackground())
            .navigationTitle("Tonight's Address")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .onChange(of: label) { _, _ in errorText = nil }
            .onChange(of: address) { _, _ in errorText = nil }
        }
        .preferredColorScheme(.dark)
    }

    private var canSave: Bool {
        !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func save() async {
        let trimmedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedAddress = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedLabel.isEmpty {
            errorText = "Enter a label for tonight's address."
            return
        }
        if trimmedAddress.isEmpty {
            errorText = "Enter a street address."
            return
        }
        if !AddressGeocoder.looksLikeStreetAddress(trimmedAddress) {
            errorText = AddressGeocoder.failureMessage
            return
        }
        busy = true
        defer { busy = false }
        do {
            let resolved = try await AddressGeocoder.resolve(trimmedAddress)
            await model.saveSleepover(
                teenId: teenId,
                label: trimmedLabel,
                address: resolved.formattedAddress,
                coordinate: resolved.coordinate
            )
            dismiss()
        } catch {
            errorText = AddressGeocoder.failureMessage
        }
    }
}
