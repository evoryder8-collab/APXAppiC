import AppIntents

/// The meals a person can name. The raw values are the kinds of the meal blocks.
enum MealName: String, AppEnum {
    case breakfast, lunch, dinner, snack
    case evening = "post_workout"

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Meal"
    static let caseDisplayRepresentations: [MealName: DisplayRepresentation] = [
        .breakfast: "Breakfast", .lunch: "Lunch", .dinner: "Dinner", .snack: "Snack", .evening: "Evening recovery",
    ]
}

struct LogNextStepIntent: AppIntent {
    static let title: LocalizedStringResource = "Log the next step"
    static let description = IntentDescription("Logs what FITR MAX offers right now: your usual meal, supplements or water. A workout opens the app.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & OpensIntent { await carryOut(.nextStep) }
}

struct LogUsualMealIntent: AppIntent {
    static let title: LocalizedStringResource = "Log my usual meal"
    static let description = IntentDescription("Logs your planned or usual meal. Without a meal it takes the one of this hour.")

    @Parameter(title: "Meal")
    var meal: MealName?

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & OpensIntent { await carryOut(.meal(meal?.rawValue)) }
}

struct LogWaterIntent: AppIntent {
    static let title: LocalizedStringResource = "Log water"
    static let description = IntentDescription("Logs one glass of water in your own size.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog { await carryOut(.water) }
}

struct TakeSupplementsIntent: AppIntent {
    static let title: LocalizedStringResource = "Take my supplements"
    static let description = IntentDescription("Ticks the supplements that are due right now.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog { await carryOut(.supplements) }
}

struct StartWorkoutIntent: AppIntent {
    static let title: LocalizedStringResource = "Start my workout"
    static let description = IntentDescription("Opens today’s workout.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        // `openAppWhenRun` has opened the app, so the answer does not ask for it again.
        .result(dialog: IntentDialog("\(await ReminderRouter.shared.carryOut(.workout).words)"))
    }
}

/// Only brings the app to the front, after an order that ends there.
struct OpenAppIntent: AppIntent {
    static let title: LocalizedStringResource = "Open FITR MAX"
    static let isDiscoverable = false
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult { .result() }
}

@MainActor
private func carryOut(_ order: StepOrder) async -> IntentResultContainer<Never, Never, Never, IntentDialog> {
    let answer = await ReminderRouter.shared.carryOut(order), words = IntentDialog("\(answer.words)")
    // shortcut: before iOS 18.2 an order opens the app always or never, so there its place waits until the person opens it.
    if #available(iOS 18.2, *), answer.opensApp { return .result(opensIntent: OpenAppIntent(), dialog: words) }
    return .result(dialog: words)
}

struct FITRShortcuts: AppShortcutsProvider {
    static let shortcutTileColor: ShortcutTileColor = .teal

    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: LogNextStepIntent(),
            phrases: [
                "Log the next step in \(.applicationName)",
                "Log my next step with \(.applicationName)",
                "Log what is next in \(.applicationName)",
            ],
            shortTitle: "Log the next step", systemImageName: "checkmark.circle.fill"
        )
        AppShortcut(
            intent: LogUsualMealIntent(),
            phrases: [
                "Log my usual \(\.$meal) with \(.applicationName)",
                "Log my \(\.$meal) in \(.applicationName)",
                "Log my usual meal with \(.applicationName)",
                "Log my usual meal in \(.applicationName)",
            ],
            shortTitle: "Log my usual meal", systemImageName: "fork.knife"
        )
        AppShortcut(
            intent: LogWaterIntent(),
            phrases: [
                "Log water with \(.applicationName)",
                "Log water in \(.applicationName)",
                "Log a glass of water in \(.applicationName)",
            ],
            shortTitle: "Log water", systemImageName: "drop.fill"
        )
        AppShortcut(
            intent: TakeSupplementsIntent(),
            phrases: [
                "Take my supplements with \(.applicationName)",
                "I took my supplements, log them in \(.applicationName)",
                "Log my supplements in \(.applicationName)",
            ],
            shortTitle: "Take my supplements", systemImageName: "pills.fill"
        )
        AppShortcut(
            intent: StartWorkoutIntent(),
            phrases: [
                "Start my workout with \(.applicationName)",
                "Start my workout in \(.applicationName)",
                "Start my training in \(.applicationName)",
            ],
            shortTitle: "Start my workout", systemImageName: "figure.strengthtraining.traditional"
        )
    }
}
