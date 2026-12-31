import Foundation

/// The person's own meals and supplement times of today and tomorrow that still wait for an answer.
/// Nothing else ever becomes a reminder here.
enum MealReminders {
    enum Subject: Equatable, Sendable {
        case meal(kind: String)
        case supplements([UUID])
        /// The one word of the evening about the boxes (`MealPrep.evening`). `again` is the meal to cook a new pot for.
        case boxes(thaw: [MealPlan.BoxRef], freeze: [MealPlan.BoxRef], again: String?)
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
            case .boxes: ["boxes", day, "evening"].joined(separator: ".")
            }
        }

        /// It needs no switch of its own: it comes with the boxes, and goes with them.
        var isAboutBoxes: Bool { if case .boxes = subject { true } else { false } }

        static func mealKey(day: String, kind: String) -> String { ["meal", day, kind].joined(separator: ".") }
    }

    /// What a reminder offers to log: only a meal that repeats or one of the plan, never one that was eaten once.
    struct Usual: Equatable, Sendable {
        let offer: ReminderTopic.Offer
        let foods: [String]
        /// The name of the planned dish.
        var dish: String?
        /// Where its box stands.
        var place: String?
    }

    /// Every slot without an answer, also those whose time has passed: their reminder may still be on the lock screen.
    static func open(
        ownerID: UUID,
        data: DashboardData,
        plan: PlanMenu? = nil,
        now: Date = .now,
        trainsOn: (String) -> Bool = { _ in true }
    ) -> [Slot] {
        guard let settings = data.settings, settings.userID == ownerID else { return [] }
        let today = data.accountDay(at: now), days = [today, APEXDateMath.adding(days: 1, to: today)]
        let boxes = plan.map { boxes($0, days, ownerID: ownerID, data: data, now: now, trainsOn: trainsOn) } ?? []
        guard settings.notificationsOn else { return boxes }

        return boxes + days.flatMap { day -> [Slot] in
            let answered = MealBlocks.answered(on: day, ownerID: ownerID, data: data)
            let meals = MealBlocks.asked(on: day, ownerID: ownerID, data: data, plan: plan)
                .filter { !answered.contains($0.kind) }
                .compactMap { block in
                    DayClock.minutes(block.time).map { Slot(day: day, minute: $0, subject: .meal(kind: block.kind)) }
                }

            let taken = Set(data.supplementLogs.filter { $0.userID == ownerID && $0.date == day }.map(\.supplementID))
            var times: [Int: [Supplement]] = [:]
            for group in SupplementGroup.all(ownerID: ownerID, data: data, trains: trainsOn(day)) {
                times[group.minute, default: []] += group.items.filter { !taken.contains($0.id) }
            }
            let supplements = times.sorted { $0.key < $1.key }.compactMap { time, open in
                open.isEmpty ? nil : Slot(
                    day: day, minute: time, subject: .supplements(open.sorted { $0.sortOrder < $1.sortOrder }.map(\.id))
                )
            }
            return meals + supplements
        }
    }

    /// One word an evening at most, at the time of the person's last reminder of that day. Tomorrow's is worked out as if today's
    /// boxes were eaten, for whoever does not open the app until then.
    private static func boxes(
        _ menu: PlanMenu, _ days: [String], ownerID: UUID, data: DashboardData, now: Date, trainsOn: (String) -> Bool
    ) -> [Slot] {
        guard menu.plan.batches?.isEmpty == false, data.settings?.showsBoxes != false, var facts = PlanFacts(boxesOf: data, now: now) else { return [] }
        var plan = menu.plan
        return days.compactMap { day in
            defer {
                for each in MealPrep.prepDays(plan, from: day, facts, menu.book) where each.day == day { plan = MealPrep.ate(plan, each.at.ref, on: day, as: each.meal) }
                (facts.now, facts.eaten) = (nil, [])
            }
            let (thaw, freeze, low) = MealPrep.evening(plan, today: day, facts, menu.book), again = low.filter { menu.mayCook && !menu.notAgain.contains($0.batch.id) }
            guard !thaw.isEmpty || !freeze.isEmpty || !again.isEmpty else { return nil }
            let own = data.settings?.notificationsOn != true ? [] : MealBlocks.asked(on: day, ownerID: ownerID, data: data, plan: menu).compactMap { DayClock.minutes($0.time) }
                + SupplementGroup.all(ownerID: ownerID, data: data, trains: trainsOn(day)).map(\.minute)
            let evening = DailyNudges.eveningHour * 60 + DailyNudges.eveningMinute
            return Slot(day: day, minute: own.max().flatMap { $0 >= evening - 150 ? $0 : nil } ?? evening,
                        subject: .boxes(thaw: thaw.map(\.ref), freeze: freeze.map(\.ref), again: again.first?.meal))
        }
    }

    /// The meals the reminders can offer, by slot. Asynchronous, because it reads four weeks of meals and every food.
    static func usualMeals(
        for slots: [Slot], ownerID: UUID, data: DashboardData, plan: PlanMenu? = nil, language: AppLanguage
    ) async -> [String: Usual] {
        var usual: [String: Usual] = [:]
        for slot in slots {
            guard case .meal(let kind) = slot.subject,
                  let suggestion = usualMeal(kind: kind, on: slot.day, ownerID: ownerID, data: data, plan: plan) else { continue }
            usual[slot.key] = Usual(
                offer: suggestion.offer,
                foods: suggestion.items.foodNames(in: data.foods, language: language),
                dish: suggestion.planned == nil ? nil : suggestion.name, place: suggestion.place
            )
        }
        return usual
    }

    static func usualMeal(
        kind: String, on day: String, ownerID: UUID, data: DashboardData, plan: PlanMenu? = nil
    ) -> UsualMeal.Suggestion? {
        guard MealBlocks.planned(kind, ownerID: ownerID, data: data) == nil else { return nil }
        return UsualMeal.suggestions(block: kind, on: day, ownerID: ownerID, data: data, plan: plan).first {
            if case .last = $0.basis { false } else { true }
        }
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
            case .on, .off: "One quiet reminder at your own meal and supplement times. Nothing comes for what you logged on this iPhone. Opening the app sets the reminders for that day and the next."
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

/// What a notification, the Next card, Siri or the Watch offers, read back when the person answers it. The app may have
/// been started only for that, so it carries everything the answer needs.
struct ReminderTopic: Codable, Equatable, Sendable {
    /// What the person read: these foods with these calories, whichever day they were last logged on.
    struct Offer: Codable, Equatable, Sendable {
        let foods: [String]
        let kcal: Int
        /// The dish of the plan with the grams the person read.
        var planned: MealPlan.Dish?
    }

    enum Subject: Codable, Equatable, Sendable {
        case meal(day: String, kind: String, usual: Offer?)
        /// `slot` is the reminder's key, for "Later".
        case supplements(day: String, slot: String, ids: [UUID])
        /// "Done" puts exactly these boxes where they belong.
        case boxes(day: String, thaw: [MealPlan.BoxRef], freeze: [MealPlan.BoxRef])
        /// Never in a reminder: the Next card, Siri and the Watch offer these two.
        case plannedMeal(day: String, kind: String, id: UUID)
        /// `id` becomes the drink's own, so the same offer answered twice is one glass.
        case water(day: String, amountML: Int, id: UUID)
        case evening(DailyNudges.Kind)
        /// Never saved from outside the app and never in a notification: it only leads to its place.
        case workout(day: String, id: UUID)
        /// The receipts of a one-tap answer, for "Undo". `version` changes with every edit of the meal.
        case savedMeal(day: String, kind: String, id: UUID, version: String)
        case takenSupplements(day: String, slot: String, ids: [UUID])
        case savedPlannedMeal(day: String, kind: String, id: UUID)
        case savedWater(day: String, id: UUID)

        /// The answer that says yes to an offer.
        var yes: ReminderAction {
            switch self {
            case .supplements: .taken
            case .boxes: .done
            default: .log
            }
        }
    }

    let ownerID: UUID
    let subject: Subject

    private static let key = "topic"

    /// Always the same bytes for the same topic, because two of them are compared.
    var data: Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(self)) ?? Data()
    }

    var userInfo: [String: String] { [Self.key: String(decoding: data, as: UTF8.self)] }

    init(ownerID: UUID, subject: Subject) {
        self.ownerID = ownerID
        self.subject = subject
    }

    init?(_ data: Data) {
        guard let topic = try? JSONDecoder().decode(Self.self, from: data) else { return nil }
        self = topic
    }

    init?(userInfo: [AnyHashable: Any]) {
        guard let json = userInfo[Self.key] as? String else { return nil }
        self.init(Data(json.utf8))
    }

    static let warning = "warning.", receipt = "receipt."

    /// One warning and one receipt for each meal or time. A warning is true until the meal is logged, a receipt after that.
    var noteName: String {
        switch subject {
        case .meal(let day, let kind, _): Self.warning + MealReminders.Slot.mealKey(day: day, kind: kind)
        case .savedMeal(let day, let kind, _, _): Self.receipt + MealReminders.Slot.mealKey(day: day, kind: kind)
        case .supplements(_, let slot, _): Self.warning + slot
        case .takenSupplements(_, let slot, _): Self.receipt + slot
        case .boxes(let day, _, _): Self.warning + MealReminders.Slot(day: day, minute: 0, subject: .boxes(thaw: [], freeze: [], again: nil)).key
        case .plannedMeal(let day, let kind, _): Self.warning + MealReminders.Slot.mealKey(day: day, kind: kind)
        case .savedPlannedMeal(let day, let kind, _): Self.receipt + MealReminders.Slot.mealKey(day: day, kind: kind)
        case .water(let day, _, _): Self.warning + MealReminders.Slot.mealKey(day: day, kind: "water")
        case .savedWater(let day, _): Self.receipt + MealReminders.Slot.mealKey(day: day, kind: "water")
        case .evening(let kind): Self.warning + kind.rawValue
        case .workout(_, let id): Self.warning + "workout.\(id)"
        }
    }

    /// Where a tap leads.
    enum Place: Equatable, Sendable {
        case meal(day: String, kind: String, usual: UsualMeal.Suggestion?)
        case day(String)
        case supplements(day: String)
        case workout(day: String, id: UUID)
        case reminders
    }

    func place(in data: DashboardData, plan: PlanMenu? = nil) -> Place {
        switch subject {
        case .meal(let day, let kind, let usual):
            // Answered since. A second meal page would invite logging it twice.
            guard !MealBlocks.answered(on: day, ownerID: ownerID, data: data).contains(kind) else { return .day(day) }
            guard let usual else {
                // The day offers the planned meal itself, one tap away.
                return MealBlocks.planned(kind, ownerID: ownerID, data: data) == nil
                    ? .meal(day: day, kind: kind, usual: nil) : .day(day)
            }
            // A dish of the plan opens as the plan has it now. The note may be older than a swap, or than an answer about an allergy.
            let read = usual.planned == nil ? UsualMeal.offered(usual, block: kind, on: day, ownerID: ownerID, data: data, plan: plan) : nil
            return .meal(day: day, kind: kind, usual: read ?? MealReminders.usualMeal(kind: kind, on: day, ownerID: ownerID, data: data, plan: plan))
        case .savedMeal(let day, _, _, _), .plannedMeal(let day, _, _), .savedPlannedMeal(let day, _, _),
             .water(let day, _, _), .savedWater(let day, _): return .day(day)
        // The card with the boxes speaks of today, also when last night's word is tapped in the morning.
        case .boxes: return .day(data.accountDay())
        case .supplements(let day, _, _), .takenSupplements(let day, _, _): return .supplements(day: day)
        case .evening(.creatineMissed): return .supplements(day: data.accountDay())
        case .evening(.proteinShort): return .reminders
        case .workout(let day, let id):
            let done = SimpleHomeLogic.completedSessionID(sessions: data.workoutSessions, ownerID: ownerID, date: day, programDayID: id)
            return done == nil ? .workout(day: day, id: id) : .day(day)
        }
    }
}

/// The words of a reminder, in the language the app is set to.
@MainActor
enum MealReminderCopy {
    private static let shownNames = 3

    static func title(_ slot: MealReminders.Slot, plan: PlanMenu? = nil, _ language: LanguageState) -> String {
        switch slot.subject {
        case .meal(let kind): mealName(kind, language)
        case .supplements: language.text("Supplements")
        case .boxes(let thaw, let freeze, let again): plan.map { PrepSay.tonight(thaw, freeze, again: again, on: slot.day, $0).title } ?? ""
        }
    }

    static func body(
        _ slot: MealReminders.Slot, usual: MealReminders.Usual?, planned: Meal? = nil, supplements: [Supplement],
        plan: PlanMenu? = nil, _ language: LanguageState
    ) -> String {
        switch slot.subject {
        case .meal:
            if let planned {
                let foods = language.text(planned.foods.isEmpty ? planned.name : planned.foods)
                return [language.text("Planned meal"), foods].joined(separator: " · ")
            }
            guard let usual else { return language.text("What are you having?") }
            if let dish = usual.dish {
                let from = usual.place == "freezer" ? "From the freezer: %@, %d kcal" : usual.place == "fridge" ? "From the fridge: %@, %d kcal" : "From your plan: %@, %d kcal"
                return language.format(from, dish, usual.offer.kcal)
            }
            return language.format("Your usual: %@, %d kcal", list(usual.foods), usual.offer.kcal)
        case .supplements(let ids):
            return list(ids.compactMap { id in supplements.first { $0.id == id } }.map { language.text($0.name) })
        case .boxes(let thaw, let freeze, let again):
            return plan.map { PrepSay.tonight(thaw, freeze, again: again, on: slot.day, $0).body } ?? ""
        }
    }

    static func mealName(_ kind: String, _ language: LanguageState) -> String {
        language.text(MealBlocks.label(for: kind))
    }

    /// The lock screen cuts a long text at its end, and the calories stand there.
    private static func list(_ names: [String]) -> String {
        let hidden = names.count - shownNames
        return names.prefix(shownNames).joined(separator: ", ") + (hidden > 0 ? " +\(hidden)" : "")
    }
}
