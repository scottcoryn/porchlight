import Combine
import Foundation
import StoreKit

@MainActor
final class StoreKitManager: ObservableObject {
    static let monthlyId = "app.porchlight.family.monthly"
    static let yearlyId = "app.porchlight.family.yearly"

    @Published var products: [Product] = []
    @Published var isEntitled = false
    @Published var isLoading = false
    @Published var errorMessage: String?

    func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            products = try await Product.products(for: [Self.monthlyId, Self.yearlyId])
                .sorted { $0.price < $1.price }
            await refreshEntitlement()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func purchase(_ product: Product) async {
        do {
            let result = try await product.purchase()
            if case .success(let verification) = result, case .verified(let transaction) = verification {
                await transaction.finish()
                await refreshEntitlement()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func restore() async {
        try? await AppStore.sync()
        await refreshEntitlement()
    }

    func refreshEntitlement() async {
        var entitled = false
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result,
               [Self.monthlyId, Self.yearlyId].contains(transaction.productID) {
                entitled = true
            }
        }
        isEntitled = entitled
    }

    func displayPrice(for product: Product) -> String {
        product.displayPrice
    }
}
