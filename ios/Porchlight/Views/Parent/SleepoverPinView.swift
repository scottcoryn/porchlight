import CoreLocation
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
                    Button(busy ? "Saving pin…" : "Drop sleepover pin") {
                        Task { await save() }
                    }
                    .buttonStyle(PorchButtonStyle())
                    .disabled(busy)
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
        }
        .preferredColorScheme(.dark)
    }

    private func save() async {
        busy = true
        defer { busy = false }
        do {
            let coordinate: Coordinate
            if model.demoMode {
                coordinate = Coordinate(lat: 37.7899, lng: -122.4094)
            } else {
                let placemarks = try await CLGeocoder().geocodeAddressString(address)
                guard let location = placemarks.first?.location else {
                    throw NSError(domain: "Porchlight", code: 1)
                }
                coordinate = Coordinate(lat: location.coordinate.latitude, lng: location.coordinate.longitude)
            }
            await model.saveSleepover(
                teenId: teenId,
                label: label.trimmingCharacters(in: .whitespacesAndNewlines),
                address: address.trimmingCharacters(in: .whitespacesAndNewlines),
                coordinate: coordinate
            )
            dismiss()
        } catch {
            errorText = "Could not pin that address."
        }
    }
}
