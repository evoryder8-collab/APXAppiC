import Foundation

/// The person's own meals and supplement times of today and tomorrow that still wait for an answer.
/// Nothing else ever becomes a reminder here.
enum MealReminders {
    enum Subject: Equatable, Sendable {
        case meal(kind: String)
        case supplements([UUID])
    }

    struct Slot: Equatable, Sendable {
        let day: String
        /// Minutes after midnight in the account's time zone.
        let minute: Int
        let subject: Subject

        /// Names the meal or the time and never the contents, so a renewed reminder replaces the older one.
        var key: String {
            switch subject {
            case .meal(let kind): Slot.mealKey(day: day, kind: kind)
            case .supplements: ["stack", day, String(minute)].joined(separator: ".")
            }
        }

        static func mealKey(day: String, kind: String) -> String { ["meal", day, kind].joined(separator: ".") }
    }

    /// What a reminder offers to log: only a meal that repeats, never one that was eaten once.
    struct Usual: Equatable, Sendable {
        let mealID: UUID
        let kcal: Int
        let foods: [String]
    }

    /// Every slot without an answer, also those whose time has passed: their reminder may still be on the lock screen.
    static func open(
        ownerID: UUID,
        data: DashboardData,
        now: Date = .now,
        trainsOn: (String) -> Bool = { _ in true }
    ) -> [Slot] {
        guard let settings = data.settings, settings.userID == ownerID, settings.notificationsOn else { return [] }
        let today = data.accountDay(at: now)
        let blocks = MealBlocks.enabled(settings.addons["meal_blocks"])
        let stack = data.supplements.filter { $0.userID == ownerID && !$0.archived }
        let trainingMinute = data.profile.flatMap { minutes($0.trainingTime) } ?? 19 * 60

        return [today, APEXDateMath.adding(days: 1, to: today)].flatMap { day -> [Slot] in
            let logged = Set(data.loggedMeals.filter { $0.userID == ownerID && $0.localDate == day }.map(MealBlocks.kind(for:)))
            let meals = blocks.filter { !logged.contains($0.kind) }.compactMap { block in
                minutes(block.time).map { Slot(day: day, minute: $0, subject: .meal(kind: block.kind)) }
            }

            let taken = Set(data.supplementLogs.filter { $0.userID == ownerID && $0.date == day }.map(\.supplementID))
            let due = stack.contains(where: \.trainingDaysOnly) && !trainsOn(day) ? stack.filter { !$0.trainingDaysOnly } : stack
            // The time of a group is its earliest one, as on the Simple page.
            var times: [Int: [Supplement]] = [:]
            for group in Dictionary(grouping: due, by: \.groupLabel).values {
                guard let time = group.map({ minute(of: $0, trainingMinute: trainingMinute) }).min() else { continue }
                times[time, default: []] += group.filter { !taken.contains($0.id) }
            }
            let supplements = times.sorted { $0.key < $1.key }.compactMap { time, open in
                open.isEmpty ? nil : Slot(
                    day: day, minute: time, subject: .supplements(open.sorted { $0.sortOrder < $1.sortOrder }.map(\.id))
                )
            }
            return meals + supplements
        }
    }

    /// The meals the reminders can offer, by slot. Asynchronous, because it reads four weeks of meals and every food.
    static func usualMeals(
        for slots: [Slot], ownerID: UUID, data: DashboardData, language: AppLanguage
    ) async -> [String: Usual] {
        let foods = Dictionary(data.foods.map { ($0.id.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
        var usual: [String: Usual] = [:]
        for slot in slots {
            guard case .meal(let kind) = slot.subject,
                  let suggestion = usualMeal(kind: kind, on: slot.day, ownerID: ownerID, data: data) else { continue }
            usual[slot.key] = Usual(
                mealID: suggestion.id,
                kcal: Int(suggestion.kcal.rounded()),
                foods: suggestion.items.map { item in
                    item.foodID.flatMap { foods[$0.uuidString.lowercased()]?.localizedName(language) } ?? item.name
                }
            )
        }
        return usual
    }

    static func usualMeal(kind: String, on day: String, ownerID: UUID, data: DashboardData) -> UsualMeal.Suggestion? {
        UsualMeal.suggestions(block: kind, on: day, ownerID: ownerID, data: data).first {
            if case .usual = $0.basis { true } else { false }
        }
    }

    static func isLogged(kind: String, on day: String, ownerID: UUID, data: DashboardData) -> Bool {
        data.loggedMeals.contains { $0.userID == ownerID && $0.localDate == day && MealBlocks.kind(for: $0) == kind }
    }

    private static func minute(of supplement: Supplement, trainingMinute: Int) -> Int {
        if supplement.timing == "clock", let clock = supplement.clockTime.flatMap(minutes) { return clock }
        return ((trainingMinute + (supplement.offsetMinutes ?? 0)) % 1_440 + 1_440) % 1_440
    }

    private static func minutes(_ clock: String) -> Int? {
        let parts = clock.split(separator: ":").compactMap { Int($0) }
        guard parts.count >= 2, (0..<24).contains(parts[0]), (0..<60).contains(parts[1]) else { return nil }
        return parts[0] * 60 + parts[1]
    }
}

extension MealReminders {
    /// What the switch in Settings can honestly say.
    enum Delivery: Equatable, Sendable {
        case on, off
        /// The account wants reminders, but nobody switched them on on this phone.
        case askHere
        /// Wanted here, and iOS does not let them through.
        case refused

        var explanation: String {
            switch self {
            case .on, .off: "One quiet reminder at your own meal and supplement times. Nothing comes for what you have already logged."
            case .askHere: "Switched on for your account, but not on this iPhone yet. Switch it on here to get the reminders."
            case .refused: "This iPhone does not allow notifications from FITR MAX. Allow them in the iPhone settings and the reminders start."
            }
        }
    }

    static func delivery(wanted: Bool, agreedHere: Bool, allowed: Bool) -> Delivery {
        guard wanted else { return .off }
        guard agreedHere else { return .askHere }
        return allowed ? .on : .refused
    }
}

/// What a notification was about, read back when the person answers it. The app may have been started only for that,
/// so it carries everything the answer needs.
struct ReminderTopic: Codable, Equatable, Sendable {
    enum Subject: Codable, Equatable, Sendable {
        case meal(day: String, kind: String, usual: UUID?, kcal: Int?)
        /// `slot` is the reminder's key, for "Later".
        case supplements(day: String, slot: String, ids: [UUID])
        case evening(DailyNudges.Kind)
        /// The receipts of a one-tap answer, for "Undo".
        case savedMeal(day: String, kind: String, id: UUID)
        case takenSupplements(day: String, slot: String, ids: [UUID])
    }

    let ownerID: UUID
    let subject: Subject

    private static let key = "topic"

    var userInfo: [String: String] {
        guard let json = try? JSONEncoder().encode(self) else { return [:] }
        return [Self.key: String(decoding: json, as: UTF8.self)]
    }

    init(ownerID: UUID, subject: Subject) {
        self.ownerID = ownerID
        self.subject = subject
    }

    init?(userInfo: [AnyHashable: Any]) {
        guard let json = userInfo[Self.key] as? String,
              let topic = try? JSONDecoder().decode(Self.self, from: Data(json.utf8)) else { return nil }
        self = topic
    }

    static let warning = "warning.", receipt = "receipt."

    /// One warning and one receipt for each meal or time. A warning is true until the meal is logged, a receipt after that.
    var noteName: String {
        switch subject {
        case .meal(let day, let kind, _, _): Self.warning + MealReminders.Slot.mealKey(day: day, kind: kind)
        case .savedMeal(let day, let kind, _): Self.receipt + MealReminders.Slot.mealKey(day: day, kind: kind)
        case .supplements(_, let slot, _): Self.warning + slot
        case .takenSupplements(_, let slot, _): Self.receipt + slot
        case .evening(let kind): Self.warning + kind.rawValue
        }
    }

    /// Where a tap leads.
    enum Place: Equatable, Sendable {
        case meal(day: String, kind: String, items: [MealComposerItem])
        case day(String)
        case supplements(day: String)
        case reminders
    }

    func place(in data: DashboardData) -> Place {
        switch subject {
        case .meal(let day, let kind, let usual, _):
            // Answered since. A second meal page would invite logging it twice.
            guard !MealReminders.isLogged(kind: kind, on: day, ownerID: ownerID, data: data) else { return .day(day) }
            guard usual != nil else { return .meal(day: day, kind: kind, items: []) }
            let offered = UsualMeal.suggestions(block: kind, on: day, ownerID: ownerID, data: data)
            let suggestion = offered.first { $0.id == usual } ?? MealReminders.usualMeal(kind: kind, on: day, ownerID: ownerID, data: data)
            return .meal(day: day, kind: kind, items: suggestion?.items ?? [])
        case .savedMeal(let day, _, _): return .day(day)
        case .supplements(let day, _, _), .takenSupplements(let day, _, _): return .supplements(day: day)
        case .evening(.creatineMissed): return .supplements(day: data.accountDay())
        case .evening(.proteinShort): return .reminders
        }
    }
}

/// The words of a reminder, in the language the app is set to.
@MainActor
enum MealReminderCopy {
    private static let shownNames = 3

    static func title(_ subject: MealReminders.Subject, _ language: LanguageState) -> String {
        switch subject {
        case .meal(let kind): mealName(kind, language)
        case .supplements: language.text("Supplements")
        }
    }

    static func body(
        _ slot: MealReminders.Slot, usual: MealReminders.Usual?, supplements: [Supplement], _ language: LanguageState
    ) -> String {
        switch slot.subject {
        case .meal:
            guard let usual else { return language.text("What are you having?") }
            return language.format("Your usual: %@, %d kcal", list(usual.foods), usual.kcal)
        case .supplements(let ids):
            return list(ids.compactMap { id in supplements.first { $0.id == id } }.map { language.text($0.name) })
        }
    }

    static func mealName(_ kind: String, _ language: LanguageState) -> String {
        language.text(MealBlocks.defaults.first { $0.kind == kind }?.label ?? "Meal")
    }

    /// The lock screen cuts a long text at its end, and the calories stand there.
    private static func list(_ names: [String]) -> String {
        let hidden = names.count - shownNames
        return names.prefix(shownNames).joined(separator: ", ") + (hidden > 0 ? " +\(hidden)" : "")
    }
}
