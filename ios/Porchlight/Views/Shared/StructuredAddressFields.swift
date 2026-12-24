import SwiftUI

struct StructuredAddressFields: View {
    @Binding var address: StructuredAddress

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
            }
        }
    }
}
