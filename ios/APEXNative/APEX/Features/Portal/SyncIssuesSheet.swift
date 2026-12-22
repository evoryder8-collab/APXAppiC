import SwiftUI

struct SyncFooterLayout<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @ViewBuilder var content: () -> Content

    var body: some View {
        if textSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) { content() }
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(spacing: 8) { content() }
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct SyncStatus<Idle: View>: View {
    let pending: Bool
    @ViewBuilder var idle: () -> Idle
    @State private var language = LanguageState.shared
    @State private var delayed = false

    var body: some View {
        if pending {
            ZStack {
                if delayed {
                    Label(language.text("Sync pending"), systemImage: "icloud.and.arrow.up")
                        .font(APEXFont.body(11, weight: .semibold))
                        .foregroundStyle(APEXColor.amberDeep)
                } else {
                    idle()
                }
            }
            .task(id: pending) {
                delayed = false
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                delayed = true
            }
            .onDisappear { delayed = false }
        } else {
            idle()
        }
    }
}

struct SyncIssuesButton: View {
    let count: Int
    let action: () -> Void
    @State private var language = LanguageState.shared

    var body: some View {
        Button(action: action) {
            Label(
                "\(count) \(language.text("needs attention"))",
                systemImage: "exclamationmark.icloud"
            )
            .font(APEXFont.mono(9))
            .foregroundStyle(APEXColor.danger)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(language.text("Shows which changes failed and why."))
    }
}

struct SyncIssuesSheet: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var discard: FailedOfflineOperation?
    @State private var busy = false
    @State private var errorMessage: String?
    @State private var language = LanguageState.shared

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(language.text("These changes could not be synced."))
                            .font(APEXFont.body(15, weight: .bold))
                        Text(language.text("They stay listed here so nothing disappears silently."))
                            .font(APEXFont.body(13))
                            .foregroundStyle(APEXColor.secondaryInk)
                    }
                    .padding(.vertical, 4)
                }

                ForEach(session.failedSyncOperations) { failure in
                    let ids = FailedOfflineOperation.relatedIDs(to: failure.id, in: session.failedSyncOperations)
                    let grouped = ids.count > 1
                    let obsolete = session.failedSyncOperations.contains { ids.contains($0.id) && $0.superseded == true }
                    VStack(alignment: .leading, spacing: 4) {
                        SyncIssueRow(failure: failure, language: language, obsolete: obsolete)
                        HStack {
                            if !obsolete {
                                Button(language.text(grouped ? "Retry together" : "Try again")) {
                                    resolve(failure, retry: true)
                                }
                            }
                            Spacer()
                            Button(language.text(grouped ? "Discard together" : "Discard"), role: .destructive) { discard = failure }
                        }
                        .buttonStyle(.borderless)
                        .disabled(busy)
                    }
                }
            }
            .navigationTitle(language.text("Sync issues"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(language.text("Done")) { dismiss() }
                }
            }
            .task { await session.refreshFailedSyncOperations() }
            .confirmationDialog(language.text("Discard unsynced changes?"), isPresented: Binding(
                get: { discard != nil }, set: { if !$0 { discard = nil } }
            ), titleVisibility: .visible, presenting: discard) { failure in
                let grouped = FailedOfflineOperation.relatedIDs(to: failure.id, in: session.failedSyncOperations).count > 1
                Button(language.text(grouped ? "Discard together" : "Discard"), role: .destructive) { resolve(failure, retry: false) }
                Button(language.text("Cancel"), role: .cancel) {}
            } message: { _ in
                Text(language.text("This removes the selected changes from this device’s sync queue. You can’t undo this."))
            }
            .alert(language.text("Sync issues"), isPresented: Binding(
                get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
            )) { Button(language.text("OK"), role: .cancel) {} } message: { Text(errorMessage ?? "") }
        }
    }

    private func resolve(_ failure: FailedOfflineOperation, retry: Bool) {
        guard !busy, let lease = session.accountOperationLease() else { return }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            guard session.accountOperationIsCurrent(lease) else { return }
            do {
                try await session.resolveSyncIssue(failure.id, retry: retry)
                guard session.accountOperationIsCurrent(lease) else { return }
                if session.failedSyncOperations.isEmpty { dismiss() }
                else if retry, session.failedSyncOperations.contains(where: { $0.id == failure.id }) {
                    let retryFailed = "FITR MAX could not sync that change. Please try again after refreshing your account."
                    if session.alertMessage == retryFailed { session.alertMessage = nil }
                    errorMessage = language.text(retryFailed)
                }
            } catch {
                if session.accountOperationIsCurrent(lease) { errorMessage = language.text(error.localizedDescription) }
            }
        }
    }
}

private struct SyncIssueRow: View {
    let failure: FailedOfflineOperation
    let language: LanguageState
    let obsolete: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(language.text(subjectKey))
                    .font(APEXFont.body(15, weight: .bold))
                Spacer(minLength: 12)
                Text(failure.failedAt.formatted(
                    .dateTime
                        .gregorian(language.language.locale)
                        .day()
                        .month(.abbreviated)
                        .hour()
                        .minute()
                ))
                    .font(APEXFont.mono(10))
                    .foregroundStyle(APEXColor.secondaryInk)
            }

            Text(language.text(explanationKey))
                .font(APEXFont.body(13))
                .foregroundStyle(APEXColor.secondaryInk)

            DisclosureGroup(language.text("Technical reason")) {
                Text(failure.reason == SyncFailurePolicy.relatedEdit ? language.text(failure.reason) : failure.reason)
                    .font(APEXFont.mono(11))
                    .textSelection(.enabled)
                    .padding(.top, 4)
            }
            .font(APEXFont.body(12, weight: .bold))
            .accessibilityIdentifier(
                "sync-technical-reason-\(failure.id.uuidString.lowercased())"
            )
        }
        .padding(.vertical, 5)
        .accessibilityElement(children: .contain)
    }

    private var subjectKey: String {
        switch failure.operation.rpcFunction ?? failure.operation.table {
        case "log_structured_meal", "save_meal_preset", "delete_meal_preset", "logged_meals", "logged_food_entries", "meal_logs":
            "Meal change"
        case "workout_sessions", "workout_logs":
            "Workout change"
        case "health_metrics":
            "Health metric"
        case "rpg_snapshots":
            "Progress update"
        case "activity_logs", "imported_activities":
            "Activity change"
        case "profile", "settings":
            "Profile change"
        default:
            "App change"
        }
    }

    private var explanationKey: String {
        if obsolete { return "A newer edit has synced. Discard this older change." }
        if failure.operation.rpcFunction == "save_meal_preset", failure.reason == SyncFailurePolicy.presetConflict {
            return SyncFailurePolicy.presetConflictHelp
        }
        if failure.reason == SyncFailurePolicy.relatedEdit { return SyncFailurePolicy.relatedEdit }
        switch SyncFailurePolicy.category(persistedReason: failure.reason) {
        case .authentication:
            return "Your sign-in expired before this change could upload. FITR MAX will retry it after authentication recovers."
        case .duplicate:
            return "The server already has this change."
        case .missingDependency:
            return "A required part of this change had not synced yet."
        case .invalidValue:
            return "The server rejected a value that no longer matches its accepted format."
        case .permission:
            return "The server does not allow this type of change."
        case .rejected:
            return "The server rejected this change."
        }
    }
}
