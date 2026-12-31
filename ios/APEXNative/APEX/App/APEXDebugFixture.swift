#if DEBUG
import Foundation
import UIKit

enum APEXDebugFixture {
    static func juneSunday() -> DashboardData {
        var data = dashboard()
        data.profile?.persona = .june
        data.events = []
        data.workoutSessions = []
        data.workoutLogs = []
        let owner = data.profile!.userID
        let main = data.programs.first { $0.slug == "main" }!
        let transition = data.programs.first { $0.slug == "transition" }!
        data.programs[data.programs.firstIndex { $0.id == main.id }!].name = "Glute Architecture"
        data.programs[data.programs.firstIndex { $0.id == transition.id }!].name = "Growth Minimum"
        data.programDays[data.programDays.firstIndex { $0.programID == main.id }!].weekday = 1
        let alternate = data.programDays.firstIndex { $0.programID == transition.id }!
        data.programDays[alternate].name = "Pull B · Heavy Pull 2"
        data.programDays[alternate].weekday = 7
        data.programDays.append(ProgramDay(id: UUID(), userID: owner, programID: main.id, weekday: 7,
            name: "Rest · Full recovery", dayType: "mobility", estimatedMinutes: 0,
            warmupNote: "Full rest. A gentle walk is optional.", sortOrder: 7))
        return data
    }

    static func dashboard(userID: UUID = UUID()) -> DashboardData {
        let transitionID = UUID()
        let mainID = UUID()
        let transitionDayID = UUID()
        let mainDayID = UUID()
        let currentDate = Date()
        let now = currentDate.ISO8601Format()
        let today = currentDate.apexDateKey
        let workoutCompletedDate = Calendar.current.date(
            bySettingHour: 18,
            minute: 30,
            second: 0,
            of: currentDate
        ) ?? currentDate
        let splitWatch = ProcessInfo.processInfo.arguments.contains("-apex-ui-test")
            && ProcessInfo.processInfo.arguments.contains("-fitr-ui-test-split-watch")
        let workoutStartedAt = workoutCompletedDate.addingTimeInterval(splitWatch ? -110 * 60 : -30 * 60).ISO8601Format()
        let workoutCompletedAt = workoutCompletedDate.ISO8601Format()
        let priorDate = Calendar.current.date(byAdding: .day, value: -30, to: .now)?.apexDateKey ?? today
        let weekday = apexWeekday(.now)

        let profile = Profile(
            id: UUID(),
            userID: userID,
            persona: .constantine,
            profileKind: .standard,
            bespokeProtocolID: nil,
            displayName: ProcessInfo.processInfo.arguments.contains("-fitr-ui-test-no-name") ? PersonName.stored : "Constantine",
            sex: "male",
            weightKG: 70,
            bodyFatPercent: 18,
            bodyFatSource: .dexa,
            bodyFatMeasuredAt: nil,
            heightCM: 178,
            birthdate: "1988-01-01",
            activityLevel: .moderate,
            goal: .recomp,
            targetKcal: nil,
            targetProteinG: nil,
            targetFatG: nil,
            targetCarbsG: nil,
            trainingTime: "19:00",
            baselineDate: today,
            profileNote: "Native UI validation profile",
            seedVersion: 1,
            calibrationK: 1,
            calibrationHistory: [],
            updatedAt: now
        )
        let settings = UserSettings(
            userID: userID,
            voiceOn: true,
            ticksOn: true,
            notificationsOn: false,
            guardianFactor: 1.4,
            addons: [
                "uiMode": .string("advanced"),
                "time_zone": .string("Europe/Zurich"),
                "meal_dayline_density": .string("medium"),
                "food_memory_mode": .string("daily")
            ]
        )

        let meals = [
            Meal(id: UUID(), userID: userID, time: "07:00", name: "Breakfast", foods: "4 eggs + 60 g oats + 30 g nut mix", kcal: 610, proteinG: 42, fatG: 28, carbsG: 50, fullDaysOnly: false, sortOrder: 1),
            Meal(id: UUID(), userID: userID, time: "12:30", name: "Lunch", foods: "Chicken + 100 g dry bulgur + vegetables", kcal: 720, proteinG: 52, fatG: 19, carbsG: 82, fullDaysOnly: false, sortOrder: 2),
            Meal(id: UUID(), userID: userID, time: "18:30", name: "Dinner", foods: "Chicken + 450 g sweet potato + avocado", kcal: 690, proteinG: 43, fatG: 22, carbsG: 78, fullDaysOnly: false, sortOrder: 3),
            Meal(id: UUID(), userID: userID, time: "21:30", name: "Evening recovery", foods: "40 g casein shake", kcal: 180, proteinG: 32, fatG: 2, carbsG: 8, fullDaysOnly: false, sortOrder: 4),
        ]
        let supplements = [
            Supplement(id: UUID(), userID: userID, name: "Taurine", dose: "3 g", timing: "wake", clockTime: "06:30", offsetMinutes: nil, groupLabel: "Wake", trainingDaysOnly: false, sortOrder: 1),
            Supplement(id: UUID(), userID: userID, name: "Fish oil", dose: "2 capsules", timing: "breakfast", clockTime: "07:00", offsetMinutes: nil, groupLabel: "Breakfast", trainingDaysOnly: false, sortOrder: 2),
            Supplement(id: UUID(), userID: userID, name: "Citrulline malate", dose: "8 g", timing: "pre-workout", clockTime: nil, offsetMinutes: -30, groupLabel: "Pre-workout", trainingDaysOnly: true, sortOrder: 3),
            Supplement(id: UUID(), userID: userID, name: "Magnesium bisglycinate", dose: "300 mg", timing: "bed", clockTime: "22:30", offsetMinutes: nil, groupLabel: "Before sleep", trainingDaysOnly: false, sortOrder: 4),
        ]
        let programs = [
            Program(id: transitionID, userID: userID, slug: "transition", name: "Transition Phase", description: "Build movement quality and resilient consistency."),
            Program(id: mainID, userID: userID, slug: "main", name: "Main Phase", description: "Progress strength, power and athletic capacity."),
            Program(id: UUID(), userID: userID, slug: "custom", name: "Custom Workouts", description: "Your own workouts."),
        ]
        let days = [
            ProgramDay(id: transitionDayID, userID: userID, programID: transitionID, weekday: weekday, name: "Full-body foundation", dayType: "upper", estimatedMinutes: 28, warmupNote: "Controlled movement quality", sortOrder: 1),
            ProgramDay(id: mainDayID, userID: userID, programID: mainID, weekday: weekday, name: "Upper strength", dayType: "push", estimatedMinutes: 42, warmupNote: "Shoulders, trunk and pressing pattern", sortOrder: 1),
        ]
        let exercises = [
            exercise(userID: userID, dayID: transitionDayID, name: "Push-ups", sets: 3, min: 8, max: 15, order: 1),
            exercise(userID: userID, dayID: transitionDayID, name: "Goblet squats", sets: 3, min: 8, max: 12, order: 2),
            exercise(userID: userID, dayID: transitionDayID, name: "Chest-supported rows", sets: 3, min: 8, max: 12, order: 3),
            exercise(userID: userID, dayID: mainDayID, name: "Dumbbell overhead press", sets: 4, min: 6, max: 10, order: 1),
            exercise(userID: userID, dayID: mainDayID, name: "Feet-elevated push-ups", sets: 3, min: 8, max: 12, order: 2),
            exercise(userID: userID, dayID: mainDayID, name: "Lateral raises", sets: 3, min: 15, max: 20, order: 3),
        ]
        // A person keeps their foods from one start to the next: a widget offers what an earlier start put there.
        let oatsID = APEXStableID.scopedUUID(namespace: "example-oats", date: "", userID: userID)
        let wheyID = APEXStableID.scopedUUID(namespace: "example-milk", date: "", userID: userID)
        let berriesID = UUID(uuidString: "10000000-0000-4000-8000-000000000046")!
        let foods = [
            food(id: oatsID, name: "Swiss rolled oats", brand: "APEX Food Memory", kcal: 370, protein: 13, carbs: 60, fat: 7),
            food(
                id: wheyID, name: "High protein milk", brand: "APEX Food Memory",
                kcal: 54, protein: 8, carbs: 5.2, fat: 0.2,
                fibre: 0, sugar: 4.8, saturatedFat: 0.1,
                nutritionBasis: "per_100ml"
            ),
            food(
                id: berriesID, name: "Strawberries, fresh", brand: nil,
                kcal: 32, protein: 0.67, carbs: 7.68, fat: 0.3,
                source: "apex_cache",
                providerProductID: "apex-curated:swiss-retail-strawberries-fresh-reference"
            ),
        ]
        let breakfastID = UUID()
        // A breakfast timestamped at test launch becomes a recovery meal after 18:30.
        let breakfastTime = ProcessInfo.processInfo.arguments.contains("-apex-ui-test-recovery-window")
            ? Calendar.current.date(bySettingHour: 7, minute: 0, second: 0, of: currentDate) ?? currentDate
            : currentDate
        let loggedBreakfast = LoggedMeal(
            id: breakfastID, userID: userID, localDate: today, mealSlot: "breakfast",
            displayName: "Breakfast", sourcePresetID: nil, sourcePlannedMealID: meals[0].id,
            loggedAt: breakfastTime.ISO8601Format(), clientIdempotencyKey: "ui-breakfast", loggedAs: "actual",
            totalKcal: 330, totalProteinG: 23.8, totalCarbsG: 46.4, totalFatG: 4.6
        )
        let loggedEntries = [
            foodEntry(id: UUID(), mealID: breakfastID, userID: userID, food: foods[0], foodID: oatsID, order: 0, quantity: 60),
            foodEntry(
                id: UUID(), mealID: breakfastID, userID: userID, food: foods[1],
                foodID: wheyID, order: 1, quantity: 200, unit: "ml"
            ),
        ]
        let presetID = UUID()
        let breakfastPreset = MealPreset(
            id: presetID, userID: userID, name: "Fast protein breakfast", mealSlot: "breakfast",
            sourcePlannedMealID: meals[0].id, archived: false, version: 1
        )
        let presetItems = [
            MealPresetItem(
                id: UUID(), presetID: presetID, userID: userID, foodID: oatsID, sortOrder: 0,
                quantity: 60, unit: "g", optional: false, locked: false, adjustable: true,
                minimumAmount: 30, maximumAmount: 100, stepAmount: 5, adjustmentRole: "carb"
            ),
            MealPresetItem(
                id: UUID(), presetID: presetID, userID: userID, foodID: wheyID, sortOrder: 1,
                quantity: 200, unit: "ml", optional: false, locked: true, adjustable: false,
                minimumAmount: nil, maximumAmount: nil, stepAmount: nil, adjustmentRole: "protein"
            ),
        ]
        let activityTypes = [
            ActivityType(id: "massage", category: "Work: hands-on therapy", name: "Massage session given", icon: "hands.sparkles", met: 4, inputStyle: .count, defaultDurationMinutes: 60, isTrainingLinked: false, notes: "Count each session and choose its length.", distanceFactor: nil, supportsWatch: false),
            ActivityType(id: "gimbal", category: "Work: camera", name: "Handheld or gimbal filming", icon: "video", met: 3.2, inputStyle: .duration, defaultDurationMinutes: 120, isTrainingLinked: false, notes: "Moving camera work.", distanceFactor: nil, supportsWatch: false),
            ActivityType(id: "run", category: "Training", name: "Jog or run", icon: "figure.run", met: 0, inputStyle: .distance, defaultDurationMinutes: nil, isTrainingLinked: true, notes: "Uses one kcal per kg per kilometre.", distanceFactor: 1, supportsWatch: true),
            ActivityType(id: "steps", category: "Steps", name: "Steps not already covered by the blocks above", icon: "shoeprints.fill", met: 0, inputStyle: .steps, defaultDurationMinutes: nil, isTrainingLinked: false, notes: "Incidental steps only.", distanceFactor: nil, supportsWatch: false),
        ]
        let dailyLog = DailyLog(
            id: UUID(), userID: userID, date: today, kcal: 610, proteinG: 42, fatG: 28, carbsG: 50,
            waterL: 1.25, estimatedTDEE: 2_350, computedPAL: 1.58, activityMode: "quick", weightKG: 70
        )
        let snapshot = RPGSnapshot(
            id: UUID(), userID: userID, date: today, overall: 68, health: 75, joint: 61,
            flexibility: 58, endurance: 66, strength: 72, strengthUpper: 76, strengthLower: 68, strengthCore: 72
        )
        let priorSnapshot = RPGSnapshot(
            id: UUID(), userID: userID, date: priorDate, overall: 62, health: 69, joint: 58,
            flexibility: 53, endurance: 60, strength: 66, strengthUpper: 70, strengthLower: 61, strengthCore: 66
        )
        var snapshots = [priorSnapshot, snapshot]
        if ProcessInfo.processInfo.arguments.contains("-apex-ui-test"),
           ProcessInfo.processInfo.arguments.contains("-fitr-ui-test-avatar-history") {
            snapshots = (0..<90).reversed().compactMap { daysAgo in
                guard let date = Calendar.current.date(byAdding: .day, value: -daysAgo, to: currentDate) else { return nil }
                return RPGSnapshot(
                    id: UUID(), userID: userID, date: date.apexDateKey,
                    overall: 68 - Double(daysAgo) / 15 + sin(Double(daysAgo) / 5) * 2,
                    health: snapshot.health, joint: snapshot.joint,
                    flexibility: snapshot.flexibility, endurance: snapshot.endurance,
                    strength: snapshot.strength, strengthUpper: snapshot.strengthUpper,
                    strengthLower: snapshot.strengthLower, strengthCore: snapshot.strengthCore
                )
            }
        }
        let workoutSession = WorkoutSession(
            id: UUID(), userID: userID, date: today, programDayID: transitionDayID,
            isLite: false, isDeload: false, isEventRecovery: false, completed: true,
            qualityScore: 0.9, startedAt: workoutStartedAt, completedAt: workoutCompletedAt,
            notes: "UI validation session"
        )
        let workoutLogs = [
            WorkoutLog(
                id: UUID(), userID: userID, sessionID: workoutSession.id,
                exerciseID: exercises[1].id, exerciseName: exercises[1].name, setNumber: 1,
                weightKG: 18, reps: 12, rir: 2, skipped: false, overrideFlag: false, createdAt: now
            ),
            WorkoutLog(
                id: UUID(), userID: userID, sessionID: workoutSession.id,
                exerciseID: exercises[1].id, exerciseName: exercises[1].name, setNumber: 2,
                weightKG: 18, reps: 11, rir: 1, skipped: false, overrideFlag: false, createdAt: now
            ),
        ]
        let healthMetrics = [
            HealthMetric(id: UUID(), userID: userID, date: priorDate, weightKG: 70.6, vo2Max: 43.1, restingHeartRate: 59),
            HealthMetric(id: UUID(), userID: userID, date: today, weightKG: 70, vo2Max: 44.3, restingHeartRate: 56),
        ]
        // A recorded track with heart rate, for the route poster. The person moved on by 900 m in a pause of ten minutes.
        let trackStart = currentDate.timeIntervalSince1970 * 1_000
        let track: [JSONValue] = ProcessInfo.processInfo.arguments.contains("-fitr-ui-test-orbit-track")
            ? (0..<256).map { index in
                let rested = index < 128 ? 0.0 : 1
                return .object([
                    "lat": .number(47 + sin(Double(index) / 40) * 0.004), "lng": .number(8 + Double(index) * 0.00026 + rested * 0.012),
                    "recorded_at": .number(trackStart + Double(index) * 7_400 + rested * 600_000),
                    "heart_rate_bpm": .number(148),
                ])
            } : []
        let rest = JSONValue.object([
            "started_at": .number(trackStart + 128 * 7_400), "ended_at": .number(trackStart + 127 * 7_400 + 600_000),
        ])
        let run = OrbitRunRecord(
            id: UUID(), userID: userID, clientIdempotencyKey: "ui-test-run", localDate: today,
            startedAt: now, endedAt: now, mission: "aerobic_base", routeID: nil,
            campaignSessionID: nil, shoeID: nil, samples: track, pauses: track.isEmpty ? [] : [rest], manualLapsM: [],
            metrics: [
                "distance_m": .number(5_120), "moving_s": .number(1_890), "avg_pace_sec_km": .number(369),
                "heart_rate_avg": track.isEmpty ? .null : .number(148), "pauses_excluded": .bool(true),
            ],
            checkIn: ["perceived_effort": .number(4)], nutritionAdjustmentAppliedAt: nil,
            status: "completed", createdAt: now, updatedAt: now
        )

        var dashboard = DashboardData(
            profile: profile,
            settings: settings,
            meals: meals,
            supplements: supplements,
            programs: programs,
            programDays: days,
            exercises: exercises,
            workoutSessions: [workoutSession],
            workoutLogs: workoutLogs,
            activityTypes: activityTypes,
            dailyLogs: [dailyLog],
            foods: foods,
            mealPresets: [breakfastPreset],
            mealPresetItems: presetItems,
            loggedMeals: [loggedBreakfast],
            loggedFoodEntries: loggedEntries,
            snapshots: snapshots,
            healthMetrics: healthMetrics,
            orbitRuns: [run]
        )
        // Two Watch recordings of the day for the quick log to suggest from: a lift and an outdoor walk.
        if ProcessInfo.processInfo.arguments.contains("-apex-ui-test"),
           (splitWatch || ProcessInfo.processInfo.arguments.contains("-fitr-ui-test-watch-recordings")) {
            func recording(_ name: String, key: String, kind: String, from hour: Int, _ minute: Int, minutes: Int,
                           kcal: Double) -> ImportedActivity {
                let start = Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: currentDate) ?? currentDate
                return ImportedActivity(
                    id: UUID(), userID: userID, date: start.apexDateKey, kind: kind, activity: name,
                    durationMinutes: minutes, source: "Apple Watch", healthKitWorkoutID: UUID(),
                    startedAt: start.ISO8601Format(), endedAt: start.addingTimeInterval(Double(minutes) * 60).ISO8601Format(),
                    workoutNameKey: key, activeEnergyKcal: kcal, sourceBundleIdentifier: "com.apple.health")
            }
            if splitWatch {
                func segment(_ hour: Int, _ minute: Int, _ duration: Int, _ kcal: Double) -> ImportedActivity {
                    recording("Traditional Strength Training", key: "health.workout.traditional_strength_training",
                              kind: "strength", from: hour, minute, minutes: duration, kcal: kcal)
                        .linkingToAPEXSession(workoutSession.id)
                }
                dashboard.importedActivities = [
                    segment(18, 5, 124, 315.448), segment(16, 39, 58, 152.791), segment(17, 38, 19, 45.714),
                ]
            } else {
                dashboard.importedActivities = [
                    recording("Traditional Strength Training", key: "health.workout.traditional_strength_training",
                              kind: "strength", from: 12, 10, minutes: 45, kcal: 210),
                    recording("Outdoor Walk", key: "health.workout.outdoor_walk", kind: "endurance", from: 16, 5,
                              minutes: 25, kcal: 95),
                ]
            }
        }
        if ProcessInfo.processInfo.arguments.contains("-apex-ui-test"),
           ProcessInfo.processInfo.arguments.contains("-fitr-ui-test-progress-photos") {
            addProgressJourney(to: &dashboard, userID: userID, currentDate: currentDate)
        }
        // As in every loaded account, the foods and the logged breakfast know their water.
        if ProcessInfo.processInfo.arguments.contains("-apex-ui-test") {
            dashboard.foods = dashboard.foods.map(FoodHydration.resolved)
            for index in dashboard.loggedFoodEntries.indices {
                let name = dashboard.loggedFoodEntries[index].snapshotName
                guard let food = dashboard.foods.first(where: { $0.name == name }) else { continue }
                dashboard.loggedFoodEntries[index].snapshotWaterML100 = food.waterML100
                dashboard.loggedFoodEntries[index].snapshotWaterBasis = food.waterBasis
            }
        }
        return dashboard
    }

    /// A small older woman on a twelve-week cut, whose calorie target is low at any healthy weight.
    static func lowTarget(weightKG: Double, in data: inout DashboardData) {
        let birthYear = Calendar(identifier: .gregorian).component(.year, from: .now) - 75
        data.profile?.sex = "female"
        data.profile?.birthdate = "\(birthYear)-01-01"
        data.profile?.heightCM = 150
        data.profile?.weightKG = weightKG
        data.profile?.bodyFatPercent = nil
        data.profile?.activityLevel = .sedentary
        data.profile?.goal = .maintain
        data.settings?.addons["training_induction"] = .object(["goal": .string("fat_loss"), "plan_weeks": .number(12)])
        data.dailyLogs = []
        data.healthMetrics = []
    }

    /// A food with no known calories, one last eaten as a quarter of a serving, and one today that was only ever found online.
    static func foodGaps(in data: inout DashboardData) {
        guard let owner = data.profile?.userID, let today = data.loggedMeals.first,
              let berries = data.foods.firstIndex(where: { $0.name.hasPrefix("Strawberries") }),
              let berriesID = UUID(uuidString: data.foods[berries].id) else { return }
        data.foods[berries].servingGramsOrML = 150
        var unknown = food(id: UUID(), name: "Unlabelled soup", brand: nil, kcal: 0, protein: 1, carbs: 5, fat: 1)
        unknown.kcal100 = nil
        data.foods.append(unknown)
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: .now)!
        let meal = LoggedMeal(
            id: UUID(), userID: owner, localDate: yesterday.apexDateKey, mealSlot: "breakfast", displayName: "Breakfast",
            sourcePresetID: nil, sourcePlannedMealID: nil, loggedAt: yesterday.ISO8601Format(),
            clientIdempotencyKey: "ui-yesterday", loggedAs: "custom",
            totalKcal: 12, totalProteinG: 0, totalCarbsG: 3, totalFatG: 0
        )
        data.loggedMeals.append(meal)
        data.loggedFoodEntries += [
            foodEntry(id: UUID(), mealID: meal.id, userID: owner, food: data.foods[berries], foodID: berriesID,
                      order: 0, quantity: 0.25, unit: "serving", mass: 37.5),
            foodEntry(id: UUID(), mealID: today.id, userID: owner,
                      food: food(id: UUID(), name: "Online muesli bar", brand: nil, kcal: 420, protein: 8, carbs: 60, fat: 15),
                      foodID: nil, order: 2, quantity: 40),
        ]
    }

    /// A plain account on the Simple page whose Next card shows one kind of step, at whatever hour the test runs:
    /// "usual", "yesterday", "first", "planned", "coming", "supplements", "workout", "water" or "done".
    /// "evening" has everything but its supplements, so one tap completes the day. "joined" is the day the person signed up.
    /// "plan" has never logged a meal and gets the dinner of a meal plan, once `planMeals` has made it.
    static func nextCard(_ kind: String, in data: inout DashboardData) {
        guard let owner = data.profile?.userID, let breakfast = data.loggedMeals.first else { return }
        let today = data.accountDay()
        let hour = String(format: "%02d:00", NextStep.minute(at: .now, in: data) / 60)
        func block(_ id: String, _ time: String, _ enabled: Bool) -> JSONValue {
            .object(["id": .string(id), "time": .string(time), "enabled": .bool(enabled)])
        }
        // Breakfast lasts all day, so no other meal can end it. Only the coming lunch follows it.
        // The dinner of a plan is due since this hour. Two hours later the plan counts it as over.
        data.settings?.addons["meal_blocks"] = .object(["blocks": .array(kind == "plan" ? [
            block("dinner", hour, true), block("breakfast", "23:58", true), block("lunch", "23:59", true),
            block("snack", "16:00", false), block("post_workout", "21:00", false),
        ] : [
            block("breakfast", "00:00", true), block("lunch", "23:59", ["coming", "evening"].contains(kind)),
            block("snack", "16:00", false), block("dinner", "19:00", kind == "evening"), block("post_workout", "21:00", false),
        ])])
        data.settings?.addons["uiMode"] = .string(PortalUIMode.simple.rawValue)
        data.settings?.addons["simple_next_card_water"] = .bool(["water", "evening", "joined"].contains(kind))
        if kind != "joined" { data.profile?.baselineDate = APEXDateMath.adding(days: -60, to: today) }
        data.loggedMeals = []
        data.loggedFoodEntries = []
        func eat(_ slot: String, daysAgo: Int) {
            let id = UUID(), day = APEXDateMath.adding(days: -daysAgo, to: today)
            data.loggedMeals.append(LoggedMeal(
                id: id, userID: owner, localDate: day, mealSlot: slot, displayName: slot.capitalized, sourcePresetID: nil,
                sourcePlannedMealID: nil, loggedAt: "\(day)T06:10:00Z", clientIdempotencyKey: "ui-next-\(id)", loggedAs: "custom",
                totalKcal: breakfast.totalKcal, totalProteinG: breakfast.totalProteinG,
                totalCarbsG: breakfast.totalCarbsG, totalFatG: breakfast.totalFatG
            ))
            for (order, food) in data.foods.prefix(2).enumerated() {
                data.loggedFoodEntries.append(foodEntry(
                    id: UUID(), mealID: id, userID: owner, food: food, foodID: UUID(uuidString: food.id), order: order,
                    quantity: order == 0 ? 60 : 200, unit: order == 0 ? "g" : "ml"
                ))
            }
        }
        if kind != "planned" { data.meals = [] }
        for day in 1...4 where kind == "usual" || kind == "coming" || (kind == "yesterday" && day == 1) {
            eat("breakfast", daysAgo: day)
            if kind == "coming" { eat("lunch", daysAgo: day) }
        }
        if !["usual", "yesterday", "first", "planned", "plan", "joined"].contains(kind) { eat("breakfast", daysAgo: 0) }
        if kind == "evening" {
            eat("lunch", daysAgo: 0)
            eat("dinner", daysAgo: 0)
            data.programDays = []
            // The account's day, which is not always the day of this phone.
            data.dailyLogs = [DailyLog(id: UUID(), userID: owner, date: today, waterL: 6, activityMode: "quick", weightKG: 70)]
        }
        if kind == "supplements" || kind == "evening" {
            data.supplements = data.supplements.prefix(2).map { item in
                var item = item
                (item.clockTime, item.groupLabel) = (hour, "Breakfast")
                return item
            }
        } else {
            data.supplements = []
        }
        if kind == "joined" {
            data.dailyLogs = []
            if PersonName.given(data.profile?.displayName) != nil { data.profile?.displayName = "Sam" }
        }
        if kind == "workout" || kind == "joined" {
            data.workoutSessions = []
            data.workoutLogs = []
            data.profile?.trainingTime = hour
        } else {
            for day in data.programDays where !data.workoutSessions.contains(where: { $0.programDayID == day.id }) {
                data.workoutSessions.append(WorkoutSession(
                    id: UUID(), userID: owner, date: today, programDayID: day.id, isLite: false, isDeload: false,
                    isEventRecovery: false, completed: true, qualityScore: 1, startedAt: nil,
                    completedAt: "\(today)T05:30:00Z", notes: ""
                ))
            }
        }
        for index in data.dailyLogs.indices {
            // The day's total comes from its meals here.
            data.dailyLogs[index].kcal = nil
            data.dailyLogs[index].proteinG = nil
            data.dailyLogs[index].carbsG = nil
            data.dailyLogs[index].fatG = nil
        }
        if kind == "water" {
            let awake = NextStep.minute(at: .now, in: data)
            data.hydrationPreferences = HydrationAccountPreferences(
                userID: owner, targetML: 2_500, targetMode: "custom", displayUnit: "liters", remindersEnabled: false,
                reminderIntervalMinutes: 90, quietHoursStartMinutes: awake + 60, quietHoursEndMinutes: max(0, awake - 540), showsPresetNames: true,
                confirmationHaptics: true, motionIntensity: "subtle", createdAt: "\(today)T00:00:00Z", updatedAt: "\(today)T00:00:00Z"
            )
        }
    }

    /// A week as the plan's own pages make it, for the places outside them.
    @MainActor static func planMeals(in session: AppSession) async {
        guard let book = Cookbook.shared, var facts = await session.planFacts(book) else { return }
        facts.now = nil
        let today = session.data.accountDay()
        var week = MealPlanFlow.tended(.draft(for: facts.goal, in: .english, seed: 1), today: today, facts, book).plan
        let days = UserDefaults.standard.integer(forKey: "fitr-ui-test-boxes")
        // Launch with `-fitr-ui-test-dinner PU072` to have that one tonight. With boxes one of those is tonight's.
        if days == 0, let dish = UserDefaults.standard.string(forKey: "fitr-ui-test-dinner").flatMap({ book.findDish($0) }) {
            let tonight = PlanTable(week, facts, book).serve(dish, today, "dinner").chosen()
            week.days[today]?["dinner"] = tonight
        }
        // Launch with `-fitr-ui-test-boxes 2` for six dinners cooked two days ago, with one eaten on each evening since.
        if days > 0, let dish = book.findDish("TX136"), let cooking = Cooking.shared {
            let day = APEXDateMath.adding(days: -days, to: today)
            let pot = MealPrep.batch("pot", MealPrep.pot(dish, "dinner", 6, week, facts, book, cooking), "dinner", on: day, count: 6)
            week = MealPrep.cooked(MealPlanFlow.withPot(week, pot, today: day, facts, book), pot.id, today: day, facts, book)
            for ago in 0..<days {
                week = MealPrep.ate(week, .init(batch: pot.id, id: "me-\(ago + 1)"), on: APEXDateMath.adding(days: ago, to: day), as: "dinner")
            }
            week = MealPlanFlow.tended(week, today: today, facts, book).plan
        }
        // Started again as the same person, the pot and its boxes are still there.
        try? await session.changeMealPlan { $0?.batches?.isEmpty == false ? $0 : week }
    }

    /// Habits that each earn a hint: "water" is 330 ml typed on three days, "meal-time" a breakfast around 08:30 that is
    /// planned for 07:00, "reminder" a breakfast at its time. "-short" leaves out one day. A plus sign joins two.
    static func hints(_ kinds: String, in data: inout DashboardData) {
        guard let owner = data.profile?.userID else { return }
        let today = data.accountDay(), clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.timeZone = data.accountTimeZone
        clock.dateFormat = "yyyy-MM-dd HH:mm:ss"
        for kind in kinds.split(separator: "+") {
            let missing = kind.hasSuffix("-short") ? 1 : 0
            func instant(_ daysAgo: Int, _ time: String) -> (day: String, at: String) {
                let day = APEXDateMath.adding(days: -daysAgo, to: today)
                return (day, clock.date(from: "\(day) \(time)")!.ISO8601Format())
            }
            if kind.hasPrefix("water") {
                data.hydrationPresets = HydrationLedger.defaultPresetTemplates.map {
                    HydrationPreset(id: $0.id, userID: owner, name: $0.name, amountML: $0.amountML, kind: $0.kind, paletteToken: $0.paletteToken,
                                    iconToken: $0.iconToken, sortOrder: $0.sortOrder, enabled: $0.enabled, createdAt: today, updatedAt: today)
                }
                for daysAgo in 1...(3 - missing) {
                    let (day, at) = instant(daysAgo, "12:00:00"), id = UUID()
                    data.hydrationEvents = (data.hydrationEvents ?? []) + [HydrationEvent(
                        id: id, userID: owner, clientIdempotencyKey: "ui-water-\(id)", localDate: day, occurredAt: at, amountML: 330,
                        kind: .water, paletteToken: "aqua", iconToken: "drop.fill", source: .iPhone, createdAt: at, updatedAt: at
                    )]
                }
                continue
            }
            data.settings?.addons["meal_blocks"] = .object(["blocks": .array(MealBlocks.defaults.map {
                .object(["id": .string($0.id), "time": .string($0.time), "enabled": .bool($0.id == "breakfast")])
            })])
            let foods = data.foods.prefix(2)
            data.loggedMeals = []
            data.loggedFoodEntries = []
            let times = kind.hasPrefix("meal-time") ? ["08:24:10", "08:31:20", "08:36:05", "08:28:40", "08:33:15"]
                : ["07:04:10", "06:51:20", "07:16:05", "07:08:40", "06:57:15"]
            for (index, time) in times.dropLast(missing).enumerated() {
                let (day, at) = instant(index + 1, time), id = UUID()
                data.loggedMeals.append(LoggedMeal(
                    id: id, userID: owner, localDate: day, mealSlot: "breakfast", displayName: "Breakfast", sourcePresetID: nil,
                    sourcePlannedMealID: nil, loggedAt: at, clientIdempotencyKey: "ui-hint-\(id)", loggedAs: "custom",
                    totalKcal: 0, totalProteinG: 0, totalCarbsG: 0, totalFatG: 0
                ))
                data.loggedFoodEntries += foods.enumerated().map { order, food in
                    foodEntry(id: UUID(), mealID: id, userID: owner, food: food, foodID: UUID(uuidString: food.id), order: order,
                              quantity: order == 0 ? 60 : 200, unit: order == 0 ? "g" : "ml")
                }
            }
        }
    }

    /// Five lunches of the last week: one that repeats, also yesterday, and two that were eaten once.
    static func usualLunches(in data: inout DashboardData) {
        guard data.foods.count >= 3 else { return }
        let (oats, milk, berries) = (data.foods[0], data.foods[1], data.foods[2])
        add([
            (1, "Lunch", [(oats, 60), (milk, 250)]), (2, "Berry bowl", [(berries, 200), (milk, 150)]),
            (3, "Lunch", [(oats, 60), (milk, 250)]), (4, "Lunch", [(oats, 80), (berries, 100), (milk, 200)]),
            (5, "Lunch", [(oats, 60), (milk, 250)]),
        ], to: &data)
    }

    /// Oats and milk for lunch on these days before today, a digit each: "123" is the last three days.
    static func sameLunch(daysAgo digits: String, in data: inout DashboardData) {
        let foods = [(data.foods[0], 60.0), (data.foods[1], 250.0)]
        add(digits.compactMap(\.wholeNumberValue).map { ($0, "Lunch", foods) }, to: &data)
    }

    private static func add(_ lunches: [(daysAgo: Int, name: String, foods: [(Food, Double)])], to data: inout DashboardData) {
        guard let owner = data.profile?.userID else { return }
        for lunch in lunches {
            let day = Calendar.current.date(byAdding: .day, value: -lunch.daysAgo, to: .now)!
            let meal = LoggedMeal(
                id: UUID(), userID: owner, localDate: day.apexDateKey, mealSlot: "lunch", displayName: lunch.name,
                sourcePresetID: nil, sourcePlannedMealID: nil, loggedAt: day.ISO8601Format(),
                clientIdempotencyKey: "ui-lunch-\(lunch.daysAgo)", loggedAs: "custom",
                totalKcal: 0, totalProteinG: 0, totalCarbsG: 0, totalFatG: 0
            )
            data.loggedMeals.append(meal)
            data.loggedFoodEntries += lunch.foods.enumerated().map { order, item in
                foodEntry(id: UUID(), mealID: meal.id, userID: owner, food: item.0, foodID: UUID(uuidString: item.0.id),
                          order: order, quantity: item.1, unit: item.0.nutritionBasis == "per_100ml" ? "ml" : "g")
            }
        }
    }

    /// The same breakfast on the last three mornings and none today. Its reminder rings in two to three minutes, the one
    /// for two supplements a minute later. Today's weight is the reading from Apple Health.
    static func reminders(in data: inout DashboardData, now: Date = .now) {
        guard let owner = data.profile?.userID, let oats = UUID(uuidString: data.foods[0].id),
              let milk = UUID(uuidString: data.foods[1].id) else { return }
        let today = data.accountDay(at: now)
        // A planned breakfast would be offered instead of the usual one.
        data.meals = []
        data.loggedMeals = (1...3).map { ago in
            let day = APEXDateMath.adding(days: -ago, to: today)
            return LoggedMeal(
                id: UUID(), userID: owner, localDate: day, mealSlot: "breakfast", displayName: "Breakfast",
                sourcePresetID: nil, sourcePlannedMealID: nil, loggedAt: "\(day)T07:00:00Z",
                clientIdempotencyKey: "ui-habit-\(ago)", loggedAs: "custom",
                totalKcal: 330, totalProteinG: 23.8, totalCarbsG: 46.4, totalFatG: 4.6
            )
        }
        data.loggedFoodEntries = data.loggedMeals.flatMap { meal in
            [
                foodEntry(id: UUID(), mealID: meal.id, userID: owner, food: data.foods[0], foodID: oats, order: 0, quantity: 60),
                foodEntry(id: UUID(), mealID: meal.id, userID: owner, food: data.foods[1], foodID: milk, order: 1, quantity: 200, unit: "ml"),
            ]
        }
        func clock(inMinutes minutes: Double) -> String {
            let time = now.addingTimeInterval(minutes * 60).formatted(
                Date.ISO8601FormatStyle(timeZone: data.accountTimeZone).time(includingFractionalSeconds: false)
            )
            return String(time.prefix(5))
        }
        let breakfast = clock(inMinutes: 3), stack = clock(inMinutes: 4)
        data.settings?.addons["meal_blocks"] = .object(["blocks": .array(MealBlocks.defaults.map { block in
            .object([
                "id": .string(block.id), "kind": .string(block.kind),
                "time": .string(block.kind == "breakfast" ? breakfast : block.time), "enabled": .bool(block.kind == "breakfast"),
            ])
        })])
        for index in data.supplements.indices {
            data.supplements[index].timing = "clock"
            data.supplements[index].clockTime = stack
            data.supplements[index].archived = index > 1
        }
        data.supplementLogs = []
        data.dailyLogs.removeAll { $0.date == today }
        // As the website stores it. This phone was never asked.
        data.settings?.notificationsOn = true
        data.settings?.addons["uiMode"] = .string(PortalUIMode.simple.rawValue)
    }

    /// Finished skill and balance drill workouts for an invented person, to look at the Avatar's medals:
    /// "few" earns a handful, "all" earns every medal, anything else earns none.
    static func skillMedalHistory(userID: UUID, planDay: UUID, amount: String) -> (sessions: [WorkoutSession], logs: [WorkoutLog]) {
        let few: [(String, Int?, Int)] = [("l_sit", 22, 1), ("crow_pose", 10, 1), ("single_leg_stand", 35, 1), ("turkish_get_up", nil, 3)]
        let plan: [(String, Int?, Int)] = switch amount {
        case "few": few
        case "weekly-pair": [("push_up", nil, 1), ("band_pull_apart", nil, 1)]
        case "ranks": [("feet_elevated_push_up", nil, 1), ("pull_up", nil, 1), ("band_pull_apart", nil, 2)]
        case "all", "one-left": SkillMedals.drills.filter { amount == "all" || $0.movementID != "l_sit" }.map { ($0.movementID, $0.measure == .holdSeconds ? $0.gold : nil, $0.measure == .holdSeconds ? 1 : $0.gold) }
        default: []
        }
        let days = plan.map(\.2).max() ?? 0
        var sessions: [WorkoutSession] = []
        var logs: [WorkoutLog] = []
        for daysAgo in stride(from: days, to: 0, by: -1) {
            let date = Calendar.current.date(byAdding: .day, value: amount == "weekly-pair" ? 0 : -daysAgo, to: Date())!.apexDateKey
            let session = WorkoutSession(
                id: UUID(), userID: userID, date: date, programDayID: planDay, isLite: false, isDeload: false,
                isEventRecovery: false, completed: true, qualityScore: 1, startedAt: date + "T07:00:00Z",
                completedAt: date + "T07:30:00Z", notes: "Skill practice"
            )
            sessions.append(session)
            for (movementID, seconds, count) in plan where daysAgo <= count {
                logs.append(WorkoutLog(
                    id: UUID(), userID: userID, sessionID: session.id, exerciseID: nil,
                    exerciseName: MovementTiming.movement(named: movementID, movementID: movementID)?.name ?? movementID,
                    setNumber: 1, weightKG: nil, reps: nil, rir: nil, movementID: movementID, durationSeconds: seconds,
                    skipped: false, overrideFlag: false, createdAt: date + "T07:20:00Z"
                ))
                if amount == "ranks" || amount == "weekly-pair" {
                    logs[logs.count - 1].reps = movementID == "pull_up" ? 8 : 18
                }
            }
        }
        return (sessions, logs)
    }

    /// The answers of one of the five persons the first look at the plan is different for.
    static func setup(of person: String) -> TrainingInduction.Submission {
        var input = TrainingInduction.Input(startDate: Date().apexDateKey)
        input.goal = "fat_loss"
        input.planWeeks = 8
        input.availableMinutes = 45
        input.bodyBaseline = .init(sex: "female", weightKG: 64.5, heightCM: 169,
                                   birthdate: person == "blocked" ? "2012-01-01" : "1994-03-18")
        input.avatarStartingPoints = ["health": 60, "joint": 45, "flexibility": 40, "endurance": 65, "strength_upper": 35, "strength_lower": 55]
        switch person {
        case "cautious": (input.sessionsPerWeek, input.painAreas) = (5, ["knee"])
        case "clearance": input.recentOperation = true
        case "skipped": return .baselineOnly(input)
        default: break
        }
        return .answered(input)
    }

    /// Today's workout as five exercises of three sets, all done four days ago, and a quick-logged walk the day after.
    static func lastTime(in data: inout DashboardData) {
        guard let owner = data.profile?.userID, let dayID = data.exercises.first?.programDayID,
              let quick = data.programDays.last?.id else { return }
        let plan: [(name: String, movementID: String, reps: Int, kg: Double, step: Double)] = [
            ("Barbell Bench Press", "barbell_bench_press", 10, 60, 2.5), ("Goblet Squat", "goblet_squat", 12, 18, 1),
            ("Romanian Deadlift", "barbell_romanian_deadlift", 10, 70, 2.5), ("Push-Up", "push_up", 14, 0, 0), ("Plank", "plank", 45, 0, 0),
        ]
        data.workoutSessions = []
        data.workoutLogs = []
        data.exercises.removeAll { $0.programDayID == dayID }
        func finished(daysAgo: Int, day: UUID, notes: String) -> WorkoutSession {
            let date = Calendar.current.date(byAdding: .day, value: -daysAgo, to: Date())!.apexDateKey
            return WorkoutSession(
                id: UUID(), userID: owner, date: date, programDayID: day, isLite: false, isDeload: false,
                isEventRecovery: false, completed: true, qualityScore: 1, startedAt: date + "T07:00:00Z",
                completedAt: date + "T07:40:00Z", notes: notes
            )
        }
        let last = finished(daysAgo: 4, day: dayID, notes: "")
        for (index, entry) in plan.enumerated() {
            var row = exercise(userID: owner, dayID: dayID, name: entry.name, sets: 3, min: 8, max: 12, order: index + 1)
            row.movementID = entry.movementID
            row.incrementKG = entry.step
            let hold = entry.movementID == "plank"
            if hold { (row.repUnit, row.repMin, row.repMax) = ("seconds", 30, 60) }
            data.exercises.append(row)
            for set in 1...3 {
                data.workoutLogs.append(WorkoutLog(
                    id: UUID(), userID: owner, sessionID: last.id, exerciseID: row.id, exerciseName: row.name, setNumber: set,
                    weightKG: hold ? nil : entry.kg, reps: hold ? nil : entry.reps - set + 1, rir: nil, movementID: row.movementID,
                    durationSeconds: hold ? entry.reps : nil, skipped: false, overrideFlag: false, createdAt: last.date + "T07:0\(index):0\(set)Z"
                ))
            }
        }
        let walk = finished(daysAgo: 3, day: quick, notes: ManualWorkout.notes(title: ""))
        data.workoutLogs.append(WorkoutLog(
            id: UUID(), userID: owner, sessionID: walk.id, exerciseID: nil, exerciseName: "Walking", setNumber: 1, weightKG: nil,
            reps: nil, rir: nil, movementID: "walk", durationSeconds: 1_800, skipped: false, overrideFlag: false,
            createdAt: walk.date + "T07:30:00Z"
        ))
        data.workoutSessions = [last, walk]
        data.settings?.voiceOn = false
    }

    static let firstProgressPhotoID = UUID(uuidString: "F0F0F0F0-0000-4000-8000-00000000F001")!
    static let latestProgressPhotoID = UUID(uuidString: "F0F0F0F0-0000-4000-8000-00000000F002")!

    /// Two invented checkpoints 74 days apart and the training, runs and water recorded around them.
    private static func addProgressJourney(to data: inout DashboardData, userID: UUID, currentDate: Date) {
        func day(_ offset: Int) -> String {
            (Calendar.current.date(byAdding: .day, value: offset, to: currentDate) ?? currentDate).apexDateKey
        }
        data.progressPhotos = [(latestProgressPhotoID, 0), (firstProgressPhotoID, -74)].map { id, offset in
            ProgressPhoto(
                id: id, userID: userID, localDate: day(offset), capturedAt: day(offset) + "T07:30:00Z", pose: "front",
                storagePath: "\(userID)/\(id)-original.jpg", thumbnailPath: "\(userID)/\(id)-thumb.jpg",
                width: 1800, height: 2400, aspectRatio: 0.75, cropX: 0.5, cropY: 0.5, cropScale: 1,
                referencePhotoID: nil, weightKG: nil, note: "", clientIdempotencyKey: "ui-test-progress-\(offset)"
            )
        }
        let lifts: [(name: String, start: Double, step: Double, reps: Int)] = [
            ("Squat", 60, 2.5, 6), ("Bench press", 40, 1.25, 8), ("Barbell row", 35, 1.25, 10),
        ]
        for (index, offset) in stride(from: -74, through: -2, by: 4).enumerated() {
            let date = day(offset)
            let session = WorkoutSession(
                id: UUID(), userID: userID, date: date, programDayID: UUID(), isLite: false, isDeload: false,
                isEventRecovery: false, completed: true, qualityScore: 0.9, startedAt: date + "T17:00:00Z",
                completedAt: date + "T18:00:00Z", notes: ""
            )
            data.workoutSessions.append(session)
            for lift in lifts {
                for set in 1...4 {
                    data.workoutLogs.append(WorkoutLog(
                        id: UUID(), userID: userID, sessionID: session.id, exerciseID: nil, exerciseName: lift.name,
                        setNumber: set, weightKG: lift.start + lift.step * Double(index), reps: lift.reps, rir: 2,
                        skipped: false, overrideFlag: false, createdAt: date + "T17:30:00Z"
                    ))
                }
            }
        }
        for offset in -74 ... -1 {
            data.dailyLogs.append(DailyLog(
                id: UUID(), userID: userID, date: day(offset), kcal: nil, proteinG: nil, fatG: nil, carbsG: nil,
                waterL: 2.4, estimatedTDEE: nil, computedPAL: nil, activityMode: "quick", weightKG: nil
            ))
        }
    }

    /// A generated stand-in for a progress photo, so the UI tests never need a real one.
    static func progressPlaceholder(for photo: ProgressPhoto, thumbnail: Bool) throws -> URL {
        let size = thumbnail ? CGSize(width: 240, height: 320) : CGSize(width: 900, height: 1200)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let early = photo.id == firstProgressPhotoID
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let colours = (early ? [UIColor.systemIndigo, UIColor.black] : [UIColor.systemTeal, UIColor.black]).map(\.cgColor)
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colours as CFArray, locations: [0, 1])!
            context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
            UIColor.white.withAlphaComponent(0.22).setFill()
            UIBezierPath(roundedRect: CGRect(x: size.width * 0.36, y: size.height * 0.12, width: size.width * 0.28,
                                             height: size.height * 0.8), cornerRadius: size.width * 0.14).fill()
        }
        let url = FileManager.default.temporaryDirectory
            .appending(path: "progress-placeholder-\(photo.id.uuidString)-\(thumbnail ? "thumb" : "full").png")
        try image.pngData()?.write(to: url)
        return url
    }

    private static func exercise(
        userID: UUID,
        dayID: UUID,
        name: String,
        sets: Int,
        min: Int,
        max: Int,
        order: Int
    ) -> Exercise {
        Exercise(
            id: UUID(), userID: userID, programDayID: dayID, name: name, sets: sets,
            repMin: min, repMax: max, repUnit: "reps", perSide: false, restSeconds: 90,
            tempoUp: 1, tempoDown: 2, tempoPause: 0, tempoNote: "controlled", notes: "",
            incrementKG: 1, isLite: false, optional: false, sortOrder: order
        )
    }

    private static func food(
        id: UUID,
        name: String,
        brand: String?,
        kcal: Double,
        protein: Double,
        carbs: Double,
        fat: Double,
        fibre: Double? = nil,
        sugar: Double? = nil,
        saturatedFat: Double? = nil,
        nutritionBasis: String = "per_100g",
        source: String = "ui_fixture",
        providerProductID: String? = nil
    ) -> Food {
        Food(
            id: id.uuidString, ownerUserID: nil, name: name, namesI18n: [:], brand: brand,
            barcode: nil, source: source, providerProductID: providerProductID, externalImageURL: nil,
            packageQuantity: nil, nutritionBasis: nutritionBasis, preparationState: "as_sold",
            kcal100: kcal, protein100: protein, carbs100: carbs, fat100: fat,
            fibre100: fibre, sugar100: sugar, saturatedFat100: saturatedFat, salt100: nil,
            servingAmount: nil, servingUnit: nil, servingGramsOrML: nil,
            pieceGramsOrML: nil, confidence: "verified"
        )
    }

    static func coachWorkspaceContext() -> CoachAccountContext {
        CoachAccountContext(
            coach: CoachProfileSummary(
                status: .development,
                displayName: "Constantine",
                seatLimit: 10,
                activeSeats: 2
            ),
            sponsorship: nil,
            currentPlan: nil,
            capabilities: CoachAccountCapabilities(coachWorkspace: true, sponsoredClient: false)
        )
    }

    static func coachPlanContext() -> CoachAccountContext {
        let relationshipID = UUID(uuidString: "33333333-3333-4333-8333-333333333333")!
        let checklist = CoachPlanChecklist(
            nutrition: true,
            workouts: true,
            supplements: true,
            hydration: true,
            schedule: true,
            reviewDate: true
        )
        let draft = CoachPlanDraft(
            title: "Foundation strength",
            objective: "Build rhythm, strength and confidence.",
            coachNote: "Keep two good repetitions in reserve.",
            reviewDate: "2026-09-15",
            checklist: checklist,
            sessions: [
                CoachSessionTemplate(
                    id: UUID(uuidString: "55555555-5555-4555-8555-555555555555")!,
                    weekday: 2,
                    name: "Full body foundation",
                    sessionMode: .guided,
                    estimatedMinutes: 45,
                    warmupNote: "Move smoothly and stay pain-free.",
                    exercises: [
                        CoachExerciseTemplate(
                            id: UUID(uuidString: "66666666-6666-4666-8666-666666666666")!,
                            movementID: "bodyweight-squat",
                            name: "Bodyweight Squat",
                            sets: 3,
                            targetMin: 8,
                            targetMax: 10,
                            unit: "reps",
                            perSide: false,
                            restSeconds: 75,
                            tempoUpSeconds: 1,
                            tempoDownSeconds: 2,
                            tempoPauseSeconds: 0,
                            notes: "Stop if form changes.",
                            optional: false,
                            groupID: nil,
                            groupPosition: nil
                        )
                    ]
                )
            ]
        )
        return CoachAccountContext(
            coach: nil,
            sponsorship: CoachSponsorshipSummary(
                relationshipID: relationshipID,
                coachDisplayName: "Constantine",
                relationshipStatus: .active,
                seatState: .active,
                offeredScopes: [.nutrition, .workouts, .activity, .hydration, .supplements, .avatar, .measurements, .recovery],
                consentedScopes: [.nutrition, .workouts, .activity, .hydration, .supplements, .avatar, .measurements, .recovery],
                graceEndsAt: nil
            ),
            currentPlan: CoachCurrentPlan(
                id: UUID(uuidString: "44444444-4444-4444-8444-444444444444")!,
                relationshipID: relationshipID,
                version: 2,
                status: .published,
                title: draft.title,
                objective: draft.objective,
                coachNote: draft.coachNote,
                reviewDate: draft.reviewDate,
                checklist: checklist,
                plan: draft,
                publishedAt: "2026-09-01T08:00:00Z",
                acknowledgedAt: nil,
                activatedAt: nil
            ),
            capabilities: CoachAccountCapabilities(coachWorkspace: false, sponsoredClient: true)
        )
    }

    static func coachRoster() -> [CoachRosterEntry] {
        [
            CoachRosterEntry(
                id: UUID(uuidString: "33333333-3333-4333-8333-333333333333")!,
                clientUserID: UUID(uuidString: "77777777-7777-4777-8777-777777777777")!,
                displayName: "June",
                relationshipStatus: .active,
                seatState: .active,
                consentedScopes: [.nutrition, .workouts, .activity, .hydration, .supplements, .avatar, .measurements, .recovery],
                planVersion: 2,
                planTitle: "Foundation strength",
                reviewDate: "2026-09-15",
                publishedAt: "2026-09-01T08:00:00Z",
                acknowledgedAt: nil,
                activatedAt: nil,
                attention: [.reviewDue, .awaitingAcknowledgement]
            )
        ]
    }

    static func coachClientOverview() -> CoachClientOverview? {
        let relationshipID = UUID(uuidString: "33333333-3333-4333-8333-333333333333")!
        return CoachClientOverview(
            relationshipID: relationshipID,
            clientUserID: UUID(uuidString: "77777777-7777-4777-8777-777777777777")!,
            displayName: "June",
            relationshipStatus: .active,
            seatState: .active,
            consentedScopes: [.nutrition, .workouts, .activity, .hydration, .supplements, .avatar, .measurements, .recovery],
            measurements: CoachClientMeasurements(
                sex: "female",
                heightCM: 165,
                weightKG: 61.5,
                bodyFatPercent: 24,
                birthdate: "1983-06-15"
            ),
            avatar: nil,
            workouts: CoachClientWorkoutSummary(completed30Days: 12, lastCompletedAt: "2026-08-31T18:30:00Z"),
            nutrition: CoachClientNutritionSummary(daysObserved: 7, averageKcal: 2085),
            hydration: CoachClientHydrationSummary(daysObserved: 7, averageLitres: 2.34),
            visualProgressShared: false,
            currentPlan: coachPlanContext().currentPlan
        )
    }

    private static func foodEntry(
        id: UUID,
        mealID: UUID,
        userID: UUID,
        food: Food,
        foodID: UUID?,
        order: Int,
        quantity: Double,
        unit: String = "g",
        mass: Double? = nil
    ) -> LoggedFoodEntry {
        let scale = (mass ?? quantity) / 100
        return LoggedFoodEntry(
            id: id, mealID: mealID, userID: userID, foodID: foodID, sortOrder: order,
            snapshotName: food.name, snapshotBrand: food.brand,
            snapshotPreparationState: food.preparationState,
            snapshotNutritionBasis: food.nutritionBasis,
            snapshotKcal100: food.kcal100 ?? 0,
            snapshotProtein100: food.protein100 ?? 0,
            snapshotCarbs100: food.carbs100 ?? 0,
            snapshotFat100: food.fat100 ?? 0,
            quantity: quantity, unit: unit, equivalentAmount: mass ?? quantity,
            kcal: (food.kcal100 ?? 0) * scale,
            proteinG: (food.protein100 ?? 0) * scale,
            carbsG: (food.carbs100 ?? 0) * scale,
            fatG: (food.fat100 ?? 0) * scale
        )
    }

    private static func apexWeekday(_ date: Date) -> Int {
        let weekday = Calendar.current.component(.weekday, from: date)
        return weekday == 1 ? 7 : weekday - 1
    }
}
#endif
