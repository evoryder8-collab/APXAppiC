import Foundation

/// A plan as the server has it. `plan` stays as it came, so what a newer app wrote is never lost here.
struct PlanRow: Codable, Equatable, Sendable {
    let id: UUID
    let revision: Int
    let plan: JSONValue
}

/// What one load found. `row` is nil when no plan is running.
struct FoundMealPlan: Codable, Equatable, Sendable {
    var row: PlanRow?
    var allowed = true
}

enum PlanReply: Equatable, Sendable {
    case saved(PlanRow)
    /// Somebody else was faster. Nil means the plan was ended.
    case refused(PlanRow?)
    /// This account may not save plans now.
    case closed
}

/// What a screen sees.
struct StoredPlan: Equatable, Sendable {
    var plan: MealPlan?
    /// A newer app wrote the plan. It is kept, but not shown, changed or overwritten.
    var needsNewerApp = false
    var waiting = false
    var allowed = true
    /// False until the server has answered once on this phone. Until then, no plan here does not mean that there is none.
    var isKnown = false
}

/// Keeps a person's meal plan on this phone and in step with the server. The website does the same in src/lib/cookbook/planStore.ts.
struct PlanRecord: Codable, Equatable, Sendable {
    struct Change: Codable, Equatable, Sendable {
        var id: UUID
        var plan: JSONValue
    }

    /// The newest plan the server told us. What waits below was made from it, so it is the base of a merge.
    var row: PlanRow?
    /// A change the server does not have yet.
    var unsent: Change?
    /// Ended here, and the server does not know yet.
    var ending: [UUID] = []
    /// A plan from a newer app that `unsent` cannot be merged with.
    var ahead: PlanRow?
    var allowed = true
    /// The server has answered once.
    var isKnown = false

    private static let daysKept = 56
    /// How long a batch stays after its last box is gone.
    private static let emptyKept = 30

    var shown: StoredPlan {
        let now = unsent?.plan ?? row.flatMap { ending.contains($0.id) ? nil : $0.plan }
        let plan = now.flatMap(Self.read)
        let needsNewerApp = now != nil && plan == nil || ahead.map { Self.read($0.plan) == nil } == true
        return StoredPlan(plan: needsNewerApp ? nil : plan, needsNewerApp: needsNewerApp,
                          waiting: unsent != nil || !ending.isEmpty, allowed: allowed, isKnown: isKnown)
    }

    /// `edit` gets the plan as it stands now, or nil when none is running. When it answers nothing, nothing changes. `today` is
    /// a day key.
    func changed(today: String, _ edit: (MealPlan?) -> MealPlan?) -> PlanRecord {
        let shown = shown
        guard !shown.needsNewerApp, var next = edit(shown.plan) else { return self }
        // The server takes 256 KB. Without this a daily user would reach that after about half a year and nothing would be saved again.
        if let day = APEXDateMath.date(from: today), let first = APEXDateMath.calendar.date(byAdding: .day, value: -Self.daysKept, to: day) {
            let key = APEXDateMath.key(from: first)
            next.days = next.days.filter { $0.key >= key }
            next.bought = next.bought.filter { $0.key >= key }
            let empty = PlanNumbers.addDays(today, -Self.emptyKept)
            next.batches?.removeAll { batch in batch.day < empty && batch.boxes.allSatisfy { ($0.gone?.day).map { $0 < empty } ?? false } }
        }
        guard var stored = Self.json(next) else { return self }
        var record = self
        if let before = shown.plan, let raw = unsent?.plan ?? row?.plan, let was = Self.json(before) {
            stored = Self.carried(raw, was: was, now: stored)
            record.unsent = Change(id: unsent?.id ?? row?.id ?? UUID(), plan: stored)
        } else {
            record.unsent = Change(id: UUID(), plan: stored)
        }
        return record
    }

    func ended() -> PlanRecord {
        guard shown.plan != nil, let id = unsent?.id ?? row?.id else { return self }
        var record = self
        record.unsent = nil
        record.ending.append(id)
        return record
    }

    /// The server knows that this plan is over.
    func confirmed(ended id: UUID) -> PlanRecord {
        var record = self
        record.ending.removeAll { $0 == id }
        if row?.id == id { record.row = nil }
        return record
    }

    /// Takes over what a read found, unless this phone moved on since the read began (`before`).
    func adopting(_ found: FoundMealPlan, before: PlanRow?) -> PlanRecord {
        var record = self
        (record.allowed, record.isKnown) = (found.allowed, true)
        guard row == before, unsent == nil, found.row.map({ ending.contains($0.id) }) != true else { return record }
        record.row = found.row
        return record
    }

    /// The change that waits is what the server already has.
    var isSettled: Bool { unsent != nil && row?.id == unsent?.id && row?.plan == unsent?.plan }

    /// `self` may hold a change made while `sent` was on its way.
    func answered(_ reply: PlanReply, to sent: Change, book: Cookbook?) -> PlanRecord {
        var record = self
        let mine = unsent?.id == sent.id ? unsent : nil
        switch reply {
        case .closed:
            record.allowed = false
        case let .saved(saved):
            (record.row, record.ahead, record.allowed) = (saved, nil, true)
            if mine == sent { record.unsent = nil }
        case .refused(nil):
            // Ended on another phone, so there is nothing left to change.
            if row?.id == sent.id { record.row = nil }
            if mine != nil { record.unsent = nil }
            record.ahead = nil
        case let .refused(theirs?):
            guard Self.read(theirs.plan) != nil else {
                record.ahead = theirs
                return record
            }
            guard let mine else {
                (record.row, record.ahead) = (theirs, nil)
                return record
            }
            // Without the cookbook nobody can tell whether a meal still fits, so the change goes on waiting.
            guard let book else { return self }
            (record.row, record.ahead) = (theirs, nil)
            let base = row?.id == mine.id ? row?.plan : nil
            let plan = theirs.id == mine.id
                ? PlanMerge.plan(base: base, mine: mine.plan, theirs: theirs.plan, book: book)
                : Self.carriedOver(base: base, mine: mine.plan, theirs: theirs.plan, book: book)
            record.unsent = plan == theirs.plan ? nil : Change(id: theirs.id, plan: plan)
        }
        return record
    }

    /// Another plan is running now. Of a change to the old one only what was left out since, the diet, the recipes and the boxes go over.
    private static func carriedOver(base: JSONValue?, mine: JSONValue, theirs: JSONValue, book: Cookbook) -> JSONValue {
        guard var plan = theirs.objectValue, var answers = plan["answers"]?.objectValue else { return theirs }
        func added(_ list: (JSONValue?) -> JSONValue?) -> [JSONValue] {
            let old = list(base)?.arrayValue ?? []
            return (list(mine)?.arrayValue ?? []).filter { !old.contains($0) }
        }
        answers["leaveOut"] = .array((answers["leaveOut"]?.arrayValue ?? []) + added { $0?["answers"]?["leaveOut"] })
        if mine["answers"]?["diet"] != base?["answers"]?["diet"] { answers["diet"] = mine["answers"]?["diet"] }
        plan["answers"] = .object(answers)
        plan["recipes"] = .array(added { $0?["recipes"] })
        let batches = added { $0?["batches"] }
        if !batches.isEmpty { plan["batches"] = .array(batches) }
        return PlanMerge.plan(base: nil, mine: .object(plan), theirs: theirs, book: book)
    }

    /// Nil when only a newer app can read it.
    static func read(_ plan: JSONValue) -> MealPlan? {
        guard let version = plan["v"]?.numberValue, version <= 1, let data = try? JSONEncoder().encode(plan) else { return nil }
        return try? JSONDecoder().decode(MealPlan.self, from: data)
    }

    static func json(_ plan: MealPlan) -> JSONValue? {
        (try? JSONEncoder().encode(plan)).flatMap { try? JSONDecoder().decode(JSONValue.self, from: $0) }
    }

    /// Puts a change into the stored plan. `was` and `now` hold only the fields this app knows, `raw` holds all of them.
    /// What did not change stays exactly as it was stored.
    private static func carried(_ raw: JSONValue, was: JSONValue, now: JSONValue) -> JSONValue {
        if was == now { return raw }
        switch (raw, was, now) {
        case let (.object(raw), .object(was), .object(now)):
            // Another dish on the plate brings its own fields.
            if was["dish"] != now["dish"] { return .object(now) }
            var next = raw.filter { was[$0.key] == nil }
            for (key, value) in now {
                next[key] = if let stored = raw[key], let old = was[key] { carried(stored, was: old, now: value) } else { value }
            }
            return .object(next)
        case let (.array(raw), .array(was), .array(now)) where raw.count == was.count:
            return .array(now.map { entry in
                let index = was.firstIndex(of: entry) ?? entry["id"].flatMap { id in was.firstIndex { $0["id"] == id } }
                return index.map { carried(raw[$0], was: was[$0], now: entry) } ?? entry
            })
        default:
            return now
        }
    }
}
