import SwiftUI

/// The page after the questions: first the own plan, then the one permission, explained before it is asked for.
///
/// iOS gives one chance at Apple Health, and a prompt that arrives with no context gets declined. So the page
/// says what it buys and what happens without it. Reminders are asked for where they are switched on.
struct ConsentView: View {
    @Environment(AppSession.self) private var session
    @State private var language = LanguageState.shared
    @State private var page: Page?
    @State private var healthAsked = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Page {
        case reveal(PlanReveal), health
    }

    var body: some View {
        ZStack {
            AuroraField(animated: !reduceMotion)
                .ignoresSafeArea()
            switch page {
            case .reveal(let reveal):
                // The guide can change the energy choice, so the numbers are read again.
                PlanRevealView(reveal: session.planReveal ?? reveal) {
                    session.closePlanReveal()
                    showHealth()
                }
            case .health: health
            case nil: EmptyView()
            }
        }
        .onAppear {
            if let reveal = session.planReveal { page = .reveal(reveal) } else { showHealth() }
        }
    }

    /// Without Apple Health on the device there is nothing to ask for.
    private func showHealth() {
        if HealthKitManager.shared.isAvailable { page = .health } else { finish() }
    }

    private func finish() {
        guard let operation = session.accountOperationLease() else { return }
        Task { await session.finishOnboarding(operation: operation) }
    }

    private var health: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(language.text("One permission, optional"))
                            .font(APEXFont.display(27))
                            .fixedSize(horizontal: false, vertical: true)
                        Text(language.text("You can say no and everything still works. You can change it later in Settings."))
                            .font(APEXFont.body(13))
                            .foregroundStyle(APEXColor.secondaryInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    healthCard
                }
                .disabled(session.isDeveloperSandbox)
                .padding(22)
                if session.isDeveloperSandbox { DeveloperSandboxNotice() }
            }

            Button(action: finish) {
                HStack {
                    Text(language.text("Continue"))
                    Image(systemName: "arrow.right")
                }
            }
            .buttonStyle(APEXPrimaryButtonStyle())
            .accessibilityIdentifier("consent-finish")
            .padding(22)
        }
    }

    private var healthCard: some View {
        GlassCard(radius: 26, padding: 19) {
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 10) {
                    Image(systemName: "heart.text.square.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(APEXColor.violet)
                    Text(language.text("Apple Health")).font(APEXFont.body(17, weight: .bold, cap: 38))
                }
                Text(language.text("Reads the steps, workouts and sleep you already record, so your targets follow the week you actually had. Without it, you enter activity by hand."))
                    .font(APEXFont.body(13))
                    .foregroundStyle(APEXColor.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    guard !session.isDeveloperSandbox, let operation = session.accountOperationLease() else { return }
                    healthAsked = true
                    Task { _ = await session.connectHealth(operation: operation) }
                } label: {
                    Text(healthAsked ? language.text("Asked") : language.text("Allow Health access"))
                        .font(APEXFont.body(14, weight: .bold))
                        .foregroundStyle(healthAsked ? APEXColor.secondaryInk : APEXColor.violet)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(healthAsked)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
