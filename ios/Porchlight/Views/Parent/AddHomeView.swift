import SwiftUI

struct AddHomeView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var label = ""
    @State private var homeAddress = StructuredAddress()
    @State private var busy = false
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    GlassSection(title: "Home") {
                        TextField("Label, e.g. Mom's House", text: $label)
                            .twilightGlassField()
                        StructuredAddressFields(address: $homeAddress)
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
            .onChange(of: homeAddress) { _, _ in errorText = nil }
        }
        .preferredColorScheme(.dark)
    }

    private var canSave: Bool {
        !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && homeAddress.validationMessage == nil
    }

    private func save() async {
        let trimmedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedLabel.isEmpty {
            errorText = "Enter a home label."
            return
        }
        if let message = homeAddress.validationMessage {
            errorText = message
            return
        }
        busy = true
        defer { busy = false }
        do {
            let resolved = try await AddressGeocoder.resolve(homeAddress)
            await model.addHome(label: trimmedLabel, address: resolved.formattedAddress, coordinate: resolved.coordinate)
            dismiss()
        } catch {
            errorText = error.localizedDescription
        }
    }
}
