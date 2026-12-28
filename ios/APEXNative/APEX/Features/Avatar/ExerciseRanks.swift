import Foundation

/// FITR MAX milestones derived entirely from the owner's finished receipts.
/// Separate from medal chapters. Editing a receipt also corrects the dates.
enum ExerciseRanks {
    struct Track: Decodable {
        let id, name: String
        let days: Bool
        var goals: [Int]
        let maleGoals: [Int]?
        let movements, aliases: [String]
    }

    struct Standing: Identifiable {
        let track: Track
        var value = 0
        var earnedOn: [String] = []
        var practiceDates: [String] = []
        var bestRepsByDay: [String: Int] = [:]
        var previousTier = 0
        var promotions: [Int] { earnedOn.indices.dropFirst(previousTier).map { $0 + 1 } }
        var id: String { track.id }
        var tier: Int { earnedOn.count }
        var title: String { tier == 0 ? "Unranked" : rankNames[tier - 1] }
    }

    struct Area: Decodable, Identifiable {
        let id, name: String
        let related: [String]
    }

    struct Practice: Identifiable {
        let area: Area
        let days: Int
        var id: String { area.id }
    }

    struct Summary {
        let ranks: [Standing]
        let mix: [Practice]
    }

    private struct Rules: Decodable {
        let rankNames: [String]
        let tracks: [Track]
        let qualities: [Area]
    }

    private static let rules: Rules = {
        guard let url = Bundle.main.url(forResource: "exercise-ranks", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let rules = try? JSONDecoder().decode(Rules.self, from: data),
              rules.tracks.allSatisfy({ track in
                  track.goals.count == rules.rankNames.count &&
                      (track.maleGoals ?? track.goals).count == rules.rankNames.count
              }) else {
            assertionFailure()
            return Rules(rankNames: [], tracks: [], qualities: [])
        }
        return rules
    }()
    static let rankNames = rules.rankNames

    private static func key(_ name: String) -> String {
        name.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }

    // A saved ID wins. With legacy receipts accept exact spellings only.
    private static let names: [String: String] = {
        var result = [String: String]()
        for item in ExerciseCatalog.all { result[key(item.name)] = item.movementID }
        for track in rules.tracks {
            for label in track.movements + track.aliases {
                let id = track.movements.contains(label) ? label : track.id
                result[key(label)] = id
                result[key(label + "s")] = id
            }
        }
        return result
    }()

    private static let areaByMovement: [String: Int] = {
        var result = [String: Int]()
        let strength = rules.qualities.firstIndex { $0.name == "Strength" }
        for item in ExerciseCatalog.all {
            result[item.movementID] = rules.qualities.firstIndex { $0.name.lowercased() == item.category }
                ?? (item.categories.contains("strength") ? strength : nil)
        }
        // One primary area per movement, with specific skills taking precedence.
        for (index, area) in rules.qualities.enumerated() {
            for id in [area.id] + area.related { result[id] = index }
        }
        return result
    }()

    static func summary(ownerID: UUID, data: DashboardData, today: Date = .now) -> Summary {
        let finished = StrengthProgress.finishedWorkouts(of: ownerID, in: data.workoutSessions)
        let first = Calendar.current.date(byAdding: .day, value: -27, to: today) ?? today
        return evaluate(ownerID, finished, data, window: first.apexDateKey...today.apexDateKey)
    }

    static func raised(by id: UUID, ownerID: UUID, data: DashboardData) -> [Standing] {
        let finished = StrengthProgress.finishedWorkouts(of: ownerID, in: data.workoutSessions)
        guard finished.contains(where: { $0.id == id }) else { return [] }
        let before = evaluate(ownerID, finished.filter { $0.id != id }, data).ranks
        let after = evaluate(ownerID, finished, data).ranks
        return zip(before, after).compactMap { previous, current in
            guard current.tier > previous.tier else { return nil }
            var raised = current
            raised.previousTier = previous.tier
            return raised
        }
    }

    static func testReps(_ raw: String) -> Int? {
        guard (1...4).contains(raw.count), raw.allSatisfy(\.isWholeNumber), let reps = Int(typed: raw), reps > 0 else { return nil }
        return reps
    }

    /// One editable, unscheduled set. Keep both IDs stable if a local save needs a retry.
    static func testDraft(movementID: String, reps: Int, setID: UUID) -> ManualWorkout.ExerciseDraft? {
        guard (1...9999).contains(reps),
              let track = rules.tracks.first(where: { $0.movements.contains(movementID) }),
              let item = ExerciseCatalog.all.first(where: { $0.movementID == movementID }) else { return nil }
        let set = ManualWorkout.SetDraft(id: setID, reps: reps, weightKG: track.days ? nil : 0)
        return ManualWorkout.ExerciseDraft(catalogID: item.id, name: item.name, movementID: movementID, sets: [set])
    }

    static let movementIDs = Set(rules.tracks.flatMap(\.movements))
    private static let practiceIDs = Set((SkillMedals.drills + SkillMedals.chapterTwo)
        .filter { MedalQuest.input($0) == .practice }.map(\.movementID))

    private static func evaluate(_ owner: UUID, _ finished: [WorkoutSession], _ data: DashboardData,
                                 window: ClosedRange<String>? = nil) -> Summary {
        let dates = Dictionary(finished.map { ($0.id, $0.date) }, uniquingKeysWith: { first, _ in first })
        var best = rules.tracks.map { _ in [String: Int]() }
        var days = rules.qualities.map { _ in Set<String>() }
        for log in data.workoutLogs where log.userID == owner && !log.skipped {
            guard let date = dates[log.sessionID], !date.isEmpty else { continue }
            let saved = log.movementID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let id = saved.isEmpty ? names[key(log.exerciseName)] ?? "" : saved
            if window?.contains(date) == true, let area = areaByMovement[id],
               [log.reps, log.durationSeconds, log.contacts, log.rounds, log.workSeconds].contains(where: { ($0 ?? 0) > 0 })
                || (log.distanceMeters ?? 0) > 0 || practiceIDs.contains(id) {
                days[area].insert(date)
            }
            guard let reps = log.reps, reps > 0, (log.weightKG ?? 0) >= 0,
                  let index = rules.tracks.firstIndex(where: { $0.movements.contains(id) }),
                  !log.exerciseName.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains(where: {
                      ["assisted","assistance","negative","incline","knee","knees","scapular","eccentric"].contains($0)
                  }) else { continue }
            best[index][date] = max(best[index][date] ?? 0, reps)
        }
        let useMaleGoals = data.profile?.userID == owner && data.profile?.sex == "male"
        let ranks = rules.tracks.enumerated().map { index, rule in
            var track = rule
            if useMaleGoals, let goals = rule.maleGoals { track.goals = goals }
            var row = Standing(track: track)
            row.bestRepsByDay = best[index]
            row.practiceDates = row.bestRepsByDay.keys.sorted()
            for date in row.practiceDates {
                row.value = track.days ? row.value + 1 : max(row.value, best[index][date] ?? 0)
                while row.tier < track.goals.count && row.value >= track.goals[row.tier] { row.earnedOn.append(date) }
            }
            return row
        }
        var mix = zip(rules.qualities, days).map { Practice(area: $0, days: $1.count) }
        // Prefer a complementary skill only when the activity counts are tied.
        let cardio = mix.first { $0.id == "marching_in_place" }?.days ?? 0
        let lifting = mix.first { $0.id == "bodyweight_squat" }?.days ?? 0
        let prefer = cardio > lifting ? "bodyweight_squat" : lifting > cardio ? "cat_cow" : "single_leg_stand"
        mix.sort { a, b in
            if a.days != b.days { return a.days < b.days }
            return a.id == prefer && b.id != prefer
        }
        return Summary(ranks: ranks, mix: mix)
    }
}
