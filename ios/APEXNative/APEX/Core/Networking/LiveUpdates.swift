import Foundation
import Supabase

/// What the live channel says.
enum LiveSignal: Sendable {
    /// The server listens for us. It says so again after a lost connection, without what changed meanwhile.
    case listening
    /// The server refused. The channel counts as open all the same, and nothing would ever arrive.
    case refused(String)
    /// The channel or its connection ended. Often the library is already at work on it.
    case ended
    case change(LiveChange)

    /// Nil for anything the phone has no use for.
    init?(_ message: RealtimeMessageV2) {
        if let data = message.payload["data"]?.objectValue {
            guard let table = data["table"]?.stringValue.flatMap(LiveTable.init) else { return nil }
            let isRemoval = data["type"]?.stringValue == "DELETE"
            guard let row = data[isRemoval ? "old_record" : "record"]?.objectValue else { return nil }
            self = .change(LiveChange(table: table, isRemoval: isRemoval, row: row))
        } else if message.status == .error {
            self = .refused(message.payload["message"]?.stringValue ?? "")
        } else if message.status == .ok, message.payload["extension"]?.stringValue == "postgres_changes" {
            self = .listening
        } else {
            return nil
        }
    }
}

/// The tables whose changes reach an open app. Only one that a migration publishes is ever heard (tests/live-tables.test.ts).
/// `rpg_snapshots` is not here, because the phone works those out itself after every read.
enum LiveTable: String, CaseIterable, Sendable {
    case profile, settings, meals, supplements, programs, exercises, events
    case mealLogs = "meal_logs", supplementLogs = "supplement_logs", programDays = "program_days"
    case workoutSessions = "workout_sessions", workoutLogs = "workout_logs", deloadMarks = "deload_marks"
    case activityLogs = "activity_logs", dailyLogs = "daily_logs"
    case hydrationEvents = "hydration_events", hydrationPresets = "hydration_presets", hydrationPreferences = "hydration_preferences"
    case foodPreferences = "food_preferences", mealPresets = "meal_presets", mealPresetItems = "meal_preset_items"
    case loggedMeals = "logged_meals", loggedFoodEntries = "logged_food_entries", mealPlans = "meal_plans"
    case healthMetrics = "health_metrics", fitnessEvidence = "fitness_evidence", importedActivities = "imported_activities"
    case progressPhotos = "progress_photos", orbitRoutes = "orbit_routes", orbitRuns = "orbit_runs"
    case orbitCampaigns = "orbit_campaigns", orbitCampaignSessions = "orbit_campaign_sessions"
}

struct LiveChange: Sendable {
    let table: LiveTable
    let isRemoval: Bool
    /// Of a removed row only the key, and everybody hears of it, because the server no longer knows whose it was.
    let row: JSONObject

    /// Several changes of one row have the same. Only the last of them says how the row is now.
    var place: String { "\(table.rawValue) \((row["id"] ?? row["user_id"])?.stringValue ?? "")" }

    /// Whether the phone would show something else after a read. What it just saved itself comes back as a change too.
    func isNews(for owner: UUID, in data: DashboardData, plan: PlanRow?) -> Bool {
        // A coach also hears of the clients' rows.
        guard isRemoval || uuid("user_id") == owner else { return false }
        return switch table {
        case .profile: isNews(among: data.profile.map { [$0] })
        // One row per person, which stays as long as the account.
        case .settings: !isRemoval && differs(from: data.settings)
        case .hydrationPreferences: !isRemoval && differs(from: data.hydrationPreferences)
        case .mealPlans:
            // An older save of this phone, or a plan it ended itself, comes back as well.
            uuid("id") == plan?.id
                ? isRemoval || (row["revision"]?.intValue ?? .max) > (plan?.revision ?? 0) || row["ended_at"]?.stringValue != nil
                : !isRemoval && row["ended_at"]?.stringValue == nil
        case .meals: isNews(among: data.meals)
        case .supplements: isNews(among: data.supplements)
        case .programs: isNews(among: data.programs)
        case .exercises: isNews(among: data.exercises)
        case .events: isNews(among: data.events)
        case .mealLogs: isNews(among: data.mealLogs)
        case .supplementLogs: isNews(among: data.supplementLogs)
        case .programDays: isNews(among: data.programDays)
        case .workoutSessions: isNews(among: data.workoutSessions)
        case .workoutLogs: isNews(among: data.workoutLogs)
        case .deloadMarks: isNews(among: data.deloadMarks)
        case .activityLogs: isNews(among: data.activityLogs)
        case .dailyLogs: isNewDay(among: data.dailyLogs)
        case .hydrationEvents: isNews(among: data.hydrationEvents)
        case .hydrationPresets: isNews(among: data.hydrationPresets)
        case .foodPreferences: isNews(among: data.foodPreferences)
        case .mealPresets: isNews(among: data.mealPresets)
        case .mealPresetItems: isNews(among: data.mealPresetItems)
        // The server adds up and rounds a meal its own way, so the numbers of an own meal differ. It never changes one in place:
        // an edited meal has a new key and new entries.
        case .loggedMeals:
            data.loggedMeals.contains {
                $0.id == uuid("id") && (isRemoval || $0.clientIdempotencyKey == row["client_idempotency_key"]?.stringValue)
            } == isRemoval
        case .loggedFoodEntries: data.loggedFoodEntries.contains { $0.id == uuid("id") } == isRemoval
        case .healthMetrics: isNews(among: data.healthMetrics)
        case .fitnessEvidence: isNews(among: data.fitnessEvidence)
        case .importedActivities: isNews(among: data.importedActivities)
        case .progressPhotos: isNews(among: data.progressPhotos)
        case .orbitRoutes: isNews(among: data.orbitRoutes)
        case .orbitRuns: isNews(among: data.orbitRuns)
        case .orbitCampaigns: isNews(among: data.orbitCampaigns)
        case .orbitCampaignSessions: isNews(among: data.orbitCampaignSessions)
        }
    }

    private func isNews<Row: Codable & Identifiable>(among rows: [Row]?) -> Bool where Row.ID == UUID {
        let id = uuid("id"), held = rows?.first { $0.id == id }
        return isRemoval ? held != nil : differs(from: held)
    }

    /// The server begins a day under an id of its own, and it adds up the meals its own way. Those meals are heard themselves.
    private func isNewDay(among days: [DailyLog]) -> Bool {
        if isRemoval { return isNews(among: days) }
        let held = days.first { $0.date == row["date"]?.stringValue }
        let isSum = held?.nutritionSource == "structured" && row["nutrition_source"]?.stringValue == "structured"
        return differs(from: held, except: isSum ? ["id", "kcal", "protein_g", "fat_g", "carbs_g"] : ["id"])
    }

    /// Compared as the phone reads it. When in doubt it differs: a read too many costs little, a change nobody sees costs more.
    private func differs<Row: Codable>(from held: Row?, except own: Set<String> = []) -> Bool {
        guard let held, let new = try? row.decode(as: Row.self) else { return true }
        // The phone writes a time as "…Z", the server answers with "…+00:00".
        func fields(_ row: Row) -> [String: JSONValue]? {
            (try? JSONDecoder().decode([String: JSONValue].self, from: JSONEncoder().encode(row)))?.filter { !own.contains($0.key) }.mapValues { value in
                MealTimingEngine.instant(value.stringValue).map { .number($0.timeIntervalSince1970) } ?? value
            }
        }
        let now = fields(new)
        return now == nil || now != fields(held)
    }

    private func uuid(_ column: String) -> UUID? { row[column]?.stringValue.flatMap(UUID.init(uuidString:)) }
}
