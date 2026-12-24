import ActivityKit
import Combine
import Foundation

@MainActor
final class LiveActivityManager: ObservableObject {
    @Published var isActive = false
    @Published var lastError: String?

    private var activity: Activity<PorchlightCurfewAttributes>?

    var canStart: Bool {
        ActivityAuthorizationInfo().areActivitiesEnabled
    }

    func refreshState() {
        activity = Activity<PorchlightCurfewAttributes>.activities.first
        isActive = activity != nil
        if isActive {
            lastError = nil
        }
    }

    func clearTransientError() {
        lastError = nil
    }

    func start(
        familyName: String,
        teenName: String,
        curfewClock: String,
        countdown: String,
        homeLabel: String,
        status: String
    ) {
        lastError = nil
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            lastError = "Live Activities are turned off for Porchlight."
            return
        }
        let attributes = PorchlightCurfewAttributes(familyName: familyName)
        let state = PorchlightCurfewAttributes.ContentState(
            teenName: teenName,
            curfewClock: curfewClock,
            countdown: countdown,
            homeLabel: homeLabel,
            status: status
        )
        do {
            activity = try Activity.request(
                attributes: attributes,
                content: ActivityContent(state: state, staleDate: nil),
                pushType: nil
            )
            isActive = true
            lastError = nil
        } catch {
            lastError = error.localizedDescription
            isActive = false
        }
    }

    func update(
        teenName: String,
        curfewClock: String,
        countdown: String,
        homeLabel: String,
        status: String
    ) async {
        guard let activity else { return }
        let state = PorchlightCurfewAttributes.ContentState(
            teenName: teenName,
            curfewClock: curfewClock,
            countdown: countdown,
            homeLabel: homeLabel,
            status: status
        )
        await activity.update(ActivityContent(state: state, staleDate: nil))
    }

    func end() async {
        guard let activity else { return }
        await activity.end(nil, dismissalPolicy: .immediate)
        self.activity = nil
        isActive = false
    }
}
