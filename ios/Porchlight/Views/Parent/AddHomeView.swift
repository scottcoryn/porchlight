import CoreLocation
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
                    .disabled(busy || label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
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
        }
        .preferredColorScheme(.dark)
    }

    private func save() async {
        busy = true
        defer { busy = false }
        let trimmedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedAddress = address.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let coordinate = try await geocode(trimmedAddress)
            await model.addHome(label: trimmedLabel, address: trimmedAddress, coordinate: coordinate)
            dismiss()
        } catch {
            if model.demoMode {
                await model.addHome(
                    label: trimmedLabel,
                    address: trimmedAddress,
                    coordinate: Coordinate(lat: 37.7849, lng: -122.4094)
                )
                dismiss()
            } else {
                errorText = "Could not find that address. Try a fuller street address."
            }
        }
    }

    private func geocode(_ address: String) async throws -> Coordinate {
        let placemarks = try await CLGeocoder().geocodeAddressString(address)
        guard let location = placemarks.first?.location else {
            throw NSError(domain: "Porchlight", code: 1)
        }
        return Coordinate(lat: location.coordinate.latitude, lng: location.coordinate.longitude)
    }
}
