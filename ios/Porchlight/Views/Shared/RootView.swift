import SwiftUI

struct RootView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Group {
            if !model.isSignedIn {
                AuthView()
            } else if model.activeFamily == nil && !model.demoMode {
                OnboardingFlowView()
            } else if model.activeRole == .teen {
                TeenHomeView()
            } else {
                ParentHomeView()
            }
        }
        .background(PorchBackground())
        .tint(Theme.accentAmber)
    }
}
