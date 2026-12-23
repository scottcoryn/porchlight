import SwiftUI
import StoreKit

struct PaywallView: View {
    @EnvironmentObject private var store: StoreKitManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {
                Text("Porchlight Family")
                    .font(Theme.headlineFont)
                    .foregroundStyle(Theme.textPrimary)
                Text("14-day free trial, then $4.99/month or $39.99/year for the whole family.")
                    .font(Theme.bodyFont)
                    .foregroundStyle(Theme.textSecondary)

                if store.products.isEmpty {
                    planCard(title: "Monthly", price: "$4.99/month", subtitle: "14-day free trial")
                    planCard(title: "Yearly", price: "$39.99/year", subtitle: "14-day free trial")
                } else {
                    ForEach(store.products, id: \.id) { product in
                        Button {
                            Task { await store.purchase(product) }
                        } label: {
                            planCard(
                                title: product.displayName,
                                price: product.displayPrice,
                                subtitle: "Includes a 14-day free trial"
                            )
                        }
                    }
                }

                Button("Restore purchases") {
                    Task { await store.restore() }
                }
                .font(Theme.buttonFont)
                .foregroundStyle(Theme.accentAmber)

                Spacer()
            }
            .padding(24)
            .background(PorchBackground())
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .task { await store.load() }
        }
    }

    private func planCard(title: String, price: String, subtitle: String) -> some View {
        PorchCard {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).foregroundStyle(Theme.textPrimary).font(Theme.buttonFont)
                Text(price)
                    .foregroundStyle(Theme.accentAmber)
                    .font(Theme.headlineFont)
                    .monospacedDigit()
                Text(subtitle).foregroundStyle(Theme.textSecondary).font(Theme.captionFont)
            }
        }
    }
}
