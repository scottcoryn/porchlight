import SwiftUI

@main
struct PorchlightApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environmentObject(model.demo)
                .environmentObject(model.store)
                .task { await model.bootstrapLiveSession() }
                .onOpenURL { url in
                    Task { await model.handleAuthCallback(url) }
                }
                .onChange(of: scenePhase) { _, phase in
                    guard phase == .active else { return }
                    Task { await model.refreshFamilyIfNeeded() }
                }
        }
    }
}
