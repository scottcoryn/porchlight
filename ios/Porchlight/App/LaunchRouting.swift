import Foundation

enum FamilyBootstrapState: Equatable {
    case idle
    case loading
    case loaded
    case failed(String)
}

enum RootDestination: Equatable {
    case auth
    case loading
    case retry(String)
    case onboarding
    case teen
    case parent
}

enum LaunchRouting {
    static func destination(
        isSignedIn: Bool,
        demoMode: Bool,
        bootstrap: FamilyBootstrapState,
        hasFamily: Bool,
        role: FamilyRole
    ) -> RootDestination {
        if !isSignedIn { return .auth }
        if demoMode { return role == .teen ? .teen : .parent }
        if hasFamily { return role == .teen ? .teen : .parent }
        switch bootstrap {
        case .failed(let message):
            return .retry(message)
        case .loaded:
            return .onboarding
        case .idle, .loading:
            return .loading
        }
    }
}

enum DefaultHomePersistence {
    /// Curfew shows the teen default when one is set, otherwise the family's primary home.
    static func displayedHomeId(teenDefaultId: UUID?, primaryHomeId: UUID?) -> UUID? {
        teenDefaultId ?? primaryHomeId
    }

    /// A teen default of nil means "use the primary home".
    static func teenDefaultToSave(selectedHomeId: UUID?, primaryHomeId: UUID?) -> UUID? {
        guard let selectedHomeId, selectedHomeId != primaryHomeId else { return nil }
        return selectedHomeId
    }

    /// The unique primary index requires clearing the old primary before promoting the next one.
    static func primarySwitchOrder(currentPrimaryId: UUID?, nextPrimaryId: UUID) -> [UUID] {
        guard let currentPrimaryId, currentPrimaryId != nextPrimaryId else { return [] }
        return [currentPrimaryId, nextPrimaryId]
    }
}

enum ParentRefreshPolicy {
    static let debounceSeconds: TimeInterval = 2

    static func shouldRefresh(lastRefresh: Date?, now: Date, force: Bool) -> Bool {
        if force { return true }
        guard let lastRefresh else { return true }
        return now.timeIntervalSince(lastRefresh) >= debounceSeconds
    }
}

enum LiveActivityFeedback {
    static let noTeen = "Add a teen first to start a curfew Live Activity."
    static let disabled = "Live Activities are turned off. Enable them for Porchlight in iOS Settings."
    static let started = "Live Activity started."
    static let stopped = "Live Activity stopped."

    static func startBlockReason(teenCount: Int, activitiesEnabled: Bool) -> String? {
        if teenCount == 0 { return noTeen }
        if !activitiesEnabled { return disabled }
        return nil
    }
}
