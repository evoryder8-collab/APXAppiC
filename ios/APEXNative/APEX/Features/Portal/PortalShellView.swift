import SwiftUI

struct PortalShellView: View {
    @Environment(AppSession.self) private var session
    @State private var showBaselineCalibration = false

    var body: some View {
        if session.coachClientPolicy.canUseAvatar, session.profile?.needsAvatarStartingPoints == true {
            if let operation = session.accountOperationLease() {
                AvatarStartingPointsEditor(initial: nil, onSignOut: { Task { await session.signOut() } }) { points in
                    try await session.saveAvatarStartingPoints(points, operation: operation)
                }
                .id(operation.ownerID)
            } else {
                ProgressView()
            }
        } else {
            portal
        }
    }

    private var portal: some View {
        @Bindable var session = session

        return NavigationStack(path: $session.navigationPath) {
            Group {
                if session.interfaceMode == .simple {
                    SimpleHomeView()
                        .transition(.opacity.combined(with: .scale(scale: 0.99)))
                } else {
                    PortalHomeView()
                        .transition(.opacity.combined(with: .scale(scale: 1.01)))
                }
            }
                .animation(.snappy(duration: 0.32), value: session.interfaceMode)
                .navigationDestination(for: PortalDestination.self) { destination in
                    destinationView(destination)
                }
        }
        .trainTogetherFlow()
        .reminderFlow()
        .popUpFlow()
        .sheet(isPresented: $showBaselineCalibration) {
            BaselineCalibrationSheet()
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationContentInteraction(.scrolls)
        }
    }

    @ViewBuilder
    private func destinationView(_ destination: PortalDestination) -> some View {
        if session.isDeveloperSandbox && (destination == .orbit || destination == .visualProgress) {
            DeveloperSandboxNotice()
        } else if !session.portalDestinationIsAllowed(destination) {
            CoachFeatureLockedView()
        } else {
            switch destination {
        case .coachWorkspace:
            CoachWorkspaceView()
        case .coachPlan: CoachPlanView()
        case .coachWorkouts:
            TrainingProgramView(slug: "coach", accent: APEXColor.violet)
        case .nutrition:
            NutritionView()
        case .transition:
            TrainingProgramView(slug: "transition", accent: APEXColor.teal)
        case .mainPhase:
            TrainingProgramView(slug: "main", accent: APEXColor.violet)
        /* Web parity: custom workouts are the same section with its own programme. */
        case .customWorkouts:
            TrainingProgramView(slug: "custom", accent: APEXColor.violet)
        case .orbit:
            OrbitHomeView()
        case .avatar:
            AvatarView { showBaselineCalibration = true }
        case .visualProgress:
            VisualProgressView()
        case .settings: SettingsView()
            }
        }
    }
}

private struct CoachFeatureLockedView: View {
    @State private var language = LanguageState.shared
    var body: some View {
        ContentUnavailableView(
            language.text("Managed by your coach"),
            systemImage: "person.crop.circle.badge.checkmark",
            description: Text(language.text("Your sponsored account keeps nutrition, Avatar and the coach plan focused. An individual subscription restores personal builders and Orbit."))
        )
    }
}

/// The sign-out button sits in its own room at the end of a screen and scrolls with it, so it is never over a control.
enum APEXDock {
    static let height: CGFloat = 52
    static let clearance: CGFloat = 62
}

extension View {
    /// Adds the sign-out button below everything else in a scrolling screen.
    /// Not after a lazy stack of unlike cards: it only estimates its height, and the button then covers the last card.
    func dockClearance() -> some View {
        padding(.bottom, APEXDock.clearance)
            .overlay(alignment: .bottomTrailing) {
                LogoutDockButton()
                    .padding(.trailing, 20)
                    .padding(.bottom, 5)
            }
    }
}

private struct LogoutDockButton: View {
    @Environment(AppSession.self) private var session
    @State private var showConfirmation = false

    var body: some View {
        Button {
            showConfirmation = true
        } label: {
            Image(systemName: "rectangle.portrait.and.arrow.right")
                .font(.system(size: 18, weight: .bold))
                .frame(width: APEXDock.height, height: APEXDock.height)
                .foregroundStyle(APEXColor.ink)
                .background(.ultraThinMaterial.opacity(0.97), in: Circle())
                .overlay(Circle().stroke(.white.opacity(0.95)))
                .shadow(color: .black.opacity(0.09), radius: 16, y: 7)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(LanguageState.shared.text("Log out"))
        .accessibilityIdentifier("portal-logout")
        .confirmationDialog(
            LanguageState.shared.text(.logoutWarning),
            isPresented: $showConfirmation,
            titleVisibility: .visible
        ) {
            Button(LanguageState.shared.text(.yesLogout), role: .destructive) {
                Task { await session.signOut() }
            }
            Button(LanguageState.shared.text(.cancel), role: .cancel) {}
        }
    }
}
