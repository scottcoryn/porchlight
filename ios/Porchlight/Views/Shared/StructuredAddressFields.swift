import SwiftUI

struct StructuredAddressFields: View {
    @Binding var address: StructuredAddress
    @State private var lookupTask: Task<Void, Never>?
    @State private var lookupID = 0
    @State private var lookingUpZip = false
    @State private var lastAutofilledCity = ""
    @State private var lastAutofilledState = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Street address", text: $address.street)
                .textInputAutocapitalization(.words)
                .twilightGlassField()
            TextField("City", text: $address.city)
                .textInputAutocapitalization(.words)
                .twilightGlassField()
            HStack(spacing: 12) {
                TextField("State", text: $address.state)
                    .textInputAutocapitalization(.characters)
                    .twilightGlassField()
                TextField("ZIP", text: $address.zip)
                    .keyboardType(.numbersAndPunctuation)
                    .twilightGlassField()
                    .overlay(alignment: .trailing) {
                        if lookingUpZip {
                            ProgressView()
                                .controlSize(.mini)
                                .tint(Theme.accentAmber)
                                .padding(.trailing, 12)
                                .accessibilityLabel("Looking up ZIP code")
                        }
                    }
            }
        }
        .onAppear {
            scheduleZipLookup(address.zip)
        }
        .onChange(of: address.zip) { _, newValue in
            scheduleZipLookup(newValue)
        }
        .onDisappear {
            lookupTask?.cancel()
            lookingUpZip = false
        }
    }

    private func scheduleZipLookup(_ raw: String) {
        lookupTask?.cancel()
        guard let zip = AddressGeocoder.fiveDigitZip(from: raw) else {
            lookingUpZip = false
            return
        }
        lookingUpZip = true
        lookupID += 1
        let id = lookupID
        lookupTask = Task {
            try? await Task.sleep(nanoseconds: 280_000_000)
            guard !Task.isCancelled, id == lookupID else { return }
            let place = await AddressGeocoder.cityState(forZip: zip)
            guard !Task.isCancelled, id == lookupID else { return }
            guard AddressGeocoder.fiveDigitZip(from: address.zip) == zip else { return }
            lookingUpZip = false
            guard let place else { return }
            applyAutofill(place)
        }
    }

    private func applyAutofill(_ place: (city: String, state: String)) {
        if !place.city.isEmpty, shouldReplace(address.city, lastAutofill: lastAutofilledCity) {
            address.city = place.city
            lastAutofilledCity = place.city
        }
        if !place.state.isEmpty, shouldReplace(address.state, lastAutofill: lastAutofilledState) {
            address.state = place.state
            lastAutofilledState = place.state
        }
    }

    private func shouldReplace(_ current: String, lastAutofill: String) -> Bool {
        let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return true }
        guard !lastAutofill.isEmpty else { return false }
        return trimmed.caseInsensitiveCompare(lastAutofill) == .orderedSame
    }
}
