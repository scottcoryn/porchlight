import SwiftUI

struct AddHomeView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var label = ""
    @State private var address = ""
    @State private var busy = false
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    GlassSection(title: "Home") {
                        TextField("Label, e.g. Mom's House", text: $label)
                            .twilightGlassField()
                        TextField("Street address", text: $address)
                            .twilightGlassField()
                        if let errorText {
                            Text(errorText)
                                .font(Theme.captionFont)
                                .foregroundStyle(Theme.statusAlert)
                        }
                    }
                    Button(busy ? "Looking up address…" : "Save home") {
                        Task { await save() }
                    }
                    .buttonStyle(PorchButtonStyle())
                    .disabled(busy)
                    .opacity(canSave ? 1 : 0.72)
                }
                .padding(20)
            }
            .background(TwilightBackground())
            .navigationTitle("Add Home")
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
            errorText = "Enter a home label."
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
            await model.addHome(label: trimmedLabel, address: resolved.formattedAddress, coordinate: resolved.coordinate)
            dismiss()
        } catch {
            errorText = AddressGeocoder.failureMessage
        }
    }
}
