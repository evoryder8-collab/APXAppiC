import Foundation

enum MedalQuest {
    enum Input { case seconds, reps, practice }

    static func input(_ drill: SkillMedals.Drill) -> Input {
        if drill.measure == .holdSeconds { return .seconds }
        let fields = ExerciseLogging.descriptor(movementNamed: drill.name, movementID: drill.movementID).fields
        return fields.contains(.reps) ? .reps : .practice
    }

    static func draft(_ drill: SkillMedals.Drill, value: Int?, setID: UUID) -> ManualWorkout.ExerciseDraft? {
        let kind = input(drill)
        guard kind == .practice ? value == nil : (1...9999).contains(value ?? 0),
              let item = ExerciseCatalog.all.first(where: { $0.movementID == drill.movementID }) else { return nil }
        let set = ManualWorkout.SetDraft(id: setID, reps: kind == .reps ? value ?? 0 : 0,
                                         durationSeconds: kind == .seconds ? value : nil)
        return .init(catalogID: item.id, name: item.name, movementID: drill.movementID, sets: [set])
    }

    struct Trophy: Identifiable {
        let id: String  // day the third distinct exercise was completed
        let names: [String]
    }

    struct History {
        var current = Set<String>()
        var trophies = [Trophy]()
    }

    /// Rebuild trophies from receipts so corrections also fix the trophy shelf.
    static func history(_ rows: [SkillMedals.Standing], _ ranks: [ExerciseRanks.Standing], today: Date = .now) -> History {
        var events = [(day: String, id: String, name: String)]()
        for row in rows {
            for day in row.practiceDates { events.append((day, row.drill.movementID, row.drill.name)) }
        }
        for row in ranks {
            for day in row.practiceDates { events.append((day, row.id, row.track.name)) }
        }
        let key = today.apexDateKey
        let calendar = Calendar(identifier: .gregorian)
        func monday(_ date: Date) -> String {
            let offset = (calendar.component(.weekday, from: date) + 5) % 7
            return (calendar.date(byAdding: .day, value: -offset, to: date) ?? date).apexDateKey
        }
        var weeks = [String: Set<String>]()
        var names = [String: [String]]()
        var result = History()
        var lastDay = "", week = ""
        for event in events.sorted(by: { ($0.day, $0.id) < ($1.day, $1.id) }) where event.day <= key {
            if event.day != lastDay {
                guard let date = ISO8601DateFormatter.apexDateOnly.date(from: event.day) else { continue }
                lastDay = event.day
                week = monday(date)
            }
            guard weeks[week, default: []].insert(event.id).inserted else { continue }
            names[week, default: []].append(event.name)
            if let three = names[week], three.count == 3 {
                result.trophies.append(Trophy(id: event.day, names: three))
            }
        }
        result.current = weeks[monday(today)] ?? []
        result.trophies.reverse()
        return result
    }

    static func choices(_ rows: [SkillMedals.Standing], week: Set<String>) -> [SkillMedals.Standing] {
        let open = rows.filter { $0.level != .gold }
        let fresh = open.filter { !week.contains($0.drill.movementID) }
        let pool = !fresh.isEmpty && week.count < 3 ? fresh : open
        let closest = SkillMedals.next(in: pool)?.drill.movementID
        let order = [closest, "single_leg_stand", "heel_toe_walk", "tandem_stance", "step_down_control",
                     "plank", "cat_cow", "dead_bug"]
        func score(_ row: SkillMedals.Standing) -> Int { order.firstIndex(of: row.drill.movementID) ?? order.count }
        return pool.sorted { score($0) < score($1) }
    }
}
