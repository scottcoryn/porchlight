import SwiftUI

struct RootView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Group {
            switch LaunchRouting.destination(
                isSignedIn: model.isSignedIn,
                demoMode: model.demoMode,
                bootstrap: model.familyBootstrap,
                hasFamily: model.activeFamily != nil,
                role: model.activeRole
            ) {
            case .auth:
                AuthView()
            case .loading:
                BootstrapStatusView(message: nil)
            case .retry(let message):
                BootstrapStatusView(message: message) {
                    Task { await model.refreshBootstrap() }
                }
            case .onboarding:
                OnboardingFlowView()
            case .teen:
                TeenHomeView()
            case .parent:
                ParentHomeView()
            }
        }
        .background(PorchBackground())
        .tint(Theme.accentAmber)
    }
}

struct BootstrapStatusView: View {
    @EnvironmentObject private var model: AppModel
    var message: String?
    var retry: (() -> Void)?

    var body: some View {
        VStack(spacing: 18) {
            Image("PorchlightMark")
                .resizable()
                .scaledToFit()
                .frame(width: 72, height: 72)
                .accessibilityHidden(true)
            Text("Porchlight")
                .font(Theme.headlineFont)
                .foregroundStyle(Theme.textPrimary)
            if let message {
                Text(message)
                    .font(Theme.bodyFont)
                    .foregroundStyle(Theme.statusAlert)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if let retry {
                    Button("Try again", action: retry)
                        .buttonStyle(PorchButtonStyle())
                    Button("Use Demo Mode") { model.signInDemo(role: .parent) }
                    Button("Sign in again") { model.signOut() }
                }
            } else {
                ProgressView()
                    .tint(Theme.accentAmber)
                Text("Loading your family…")
                    .font(Theme.captionFont)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(TwilightBackground())
        .preferredColorScheme(.dark)
    }
}
