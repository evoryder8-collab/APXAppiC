import Foundation

/// What the app knows about a person, in the form the plan needs. It never asks for any of it. The same as
/// src/lib/cookbook/facts.ts, so both plan for the same person.
extension PlanFacts {
    /// As far ahead as a plan is written, and as far back as one is kept.
    private static let daysAhead = 14, daysBack = 56

    /// Nil while the app shows no daily target, because then there is nothing a plate could be fitted to.
    init?(
        _ data: DashboardData, _ book: Cookbook, now: Date = .now, schedule: (_ day: String) -> SimpleHomeLogic.TrainingSchedule
    ) {
        let today = data.accountDay(at: now)
        guard let profile = data.profile, let shown = data.nutritionTargets(on: today), shown.isPublishable else { return nil }
        let owner = profile.userID
        self.init(
            goal: .init(kcal: Double(shown.targetCalories), protein: Double(shown.proteinG), carbs: Double(shown.carbsG), fat: Double(shown.fatG)),
            lowest: profile.sex.lowercased() == "female" ? 1200 : 1500,
            meals: Self.meals(data), now: Self.clock(data, now),
            hidden: data.foodPreferences.filter { $0.userID == owner && $0.hidden }.map { $0.foodID.uuidString.lowercased() },
            eaten: Self.eaten(data, book, owner, from: PlanNumbers.addDays(today, -Self.daysBack), to: today)
        )
        guard !profile.trainingTime.isEmpty else { return }
        for day in (0..<Self.daysAhead).map({ PlanNumbers.addDays(today, $0) })
        where schedule(day).plans(in: data, on: day, lite: false).contains(where: { !$0.exercises.isEmpty }) {
            training[day] = profile.trainingTime
        }
    }

    /// Only what the days of the boxes ask for (`MealPrep.withBoxes`): the meals, the time, and what is eaten today. Quick enough for a
    /// widget and a card.
    init?(boxesOf data: DashboardData, now: Date = .now) {
        guard let owner = data.profile?.userID else { return nil }
        let today = data.accountDay(at: now), nothing = MealPlan.DayGoal(kcal: 0, protein: 0, carbs: 0, fat: 0)
        self.init(goal: nothing, lowest: 0, meals: Self.meals(data), now: Self.clock(data, now), eaten: data.loggedMeals.filter {
            $0.userID == owner && $0.localDate == today
        }.map { .init(day: today, meal: Self.meal(of: $0), sum: nothing, foods: []) })
    }

    /// In the order of the settings, not of the clock: their shares are added up in this order on the website too.
    private static func meals(_ data: DashboardData) -> [MealTime] {
        MealBlocks.normalized(data.settings?.addons["meal_blocks"]).filter(\.enabled).map { .init(meal: $0.kind, time: $0.time) }
    }

    private static func clock(_ data: DashboardData, _ now: Date) -> String {
        let minute = NextStep.minute(at: now, in: data)
        return String(format: "%02d:%02d", minute / 60, minute % 60)
    }

    /// A moment of the person's own is none of the plan's meals.
    static func meal(of logged: LoggedMeal) -> String? {
        MealMemory.markedBlock(logged)?.hasPrefix("custom:") == true ? nil : MealBlocks.kind(for: logged)
    }

    private static func eaten(_ data: DashboardData, _ book: Cookbook, _ owner: UUID, from first: String, to last: String) -> [Eaten] {
        let keys = Dictionary(book.foods.map { ($0.value.id, $0.key) }, uniquingKeysWith: { first, _ in first })
        let entries = Dictionary(grouping: data.loggedFoodEntries.filter { $0.userID == owner }, by: \.mealID)
        return data.loggedMeals.filter { $0.userID == owner && $0.localDate >= first && $0.localDate <= last }.map { meal in
            Eaten(
                day: meal.localDate, meal: Self.meal(of: meal),
                sum: .init(kcal: meal.totalKcal, protein: meal.totalProteinG, carbs: meal.totalCarbsG, fat: meal.totalFatG),
                foods: (entries[meal.id] ?? []).sorted { $0.sortOrder < $1.sortOrder }.map { entry in
                    let row = entry.foodID.map { keys[$0] ?? $0.uuidString.lowercased() }
                    return .init(row ?? entry.snapshotName, entry.equivalentAmount)
                }
            )
        }
    }

    /// After a night of less than six hours, short sleep on the Recovery page too, the app may offer the simplest dinner:
    /// `PlanDay.tonight(..., stop: 0, because:)`. Nil after any other night, or when Apple Health does not know.
    static func shortNight(_ data: DashboardData, now: Date = .now) -> MealPlan.Reason? {
        guard let hours = RecoveryAssessment.sleepHistory(from: data.settings?.addons)[data.accountDay(at: now)],
              hours > 0, hours < 6 else { return nil }
        return .init(kind: .shortNight, minutes: Int((hours * 60).rounded()))
    }
}

extension AppSession {
    /// Worked out away from the main actor, because it reads eight weeks of meals.
    func planFacts(_ book: Cookbook, now: Date = .now) async -> PlanFacts? {
        let data = data, policy = coachClientPolicy, isCoached = coachContext.activelyCoached
        return await Task.detached(priority: .userInitiated) {
            PlanFacts(data, book, now: now) { day in
                SimpleHomeLogic.trainingSchedule(
                    in: data, on: day, coachManaged: isCoached && !policy.canCreateCustomWorkouts,
                    followsCoach: policy.canFollowCoachPlan, includeCustom: policy.canCreateCustomWorkouts
                )
            }
        }.value
    }
}

extension MealPlan {
    /// Why a meal stands in the plan. "Tomorrow is as before" says nothing where no tomorrow is planned.
    func reasons(_ planned: Dish) -> [Reason] { (planned.why ?? []).filter { answers.week != false || $0.kind != .tonightOnly } }

    /// A plan nobody has saved yet, with what most people would answer. The kitchen is a guess from the language, one tap
    /// away from any other. `seed` is any whole number.
    static func draft(for goal: DayGoal, in language: AppLanguage, seed: Int) -> MealPlan {
        let kitchen = switch language {
        case .romanian: "romanian"
        case .thai: "thai"
        case .german: "german"
        case .swissGerman: "swiss"
        case .italian: "italian"
        case .japanese: "japanese"
        case .english, .spanish, .portuguese: "mediterranean"
        }
        return MealPlan(answers: Answers(kitchens: [kitchen]), madeFor: goal, seed: seed)
    }
}
