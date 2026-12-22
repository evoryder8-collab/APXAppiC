import Foundation

enum AppRoute: Equatable {
    case launching
    /// The commercial front door: what a new install opens to.
    case welcome
    case emailAuth(signUp: Bool)
    /// A brand-new account answers these before anything is generated for it.
    case resetPassword
    case induction
    /// Signed in, but nothing of the account could be read yet. Never a reason to ask the setup questions.
    case loadFailed
    case consent
    case persona
    case login(Persona)
    case portal
}

enum PortalDestination: Hashable {
    case nutrition
    case transition
    case mainPhase
    case customWorkouts
    case orbit
    case avatar
    case visualProgress
    case settings
    case coachWorkspace
    case coachPlan
    case coachWorkouts
}
