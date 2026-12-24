import Foundation

/*
 * The searchable movement library behind the custom workout builder.
 *
 * Generated from the web's src/data/exerciseCatalog.ts by
 * Tools/generate-exercise-catalog.mts, so the two platforms offer the same
 * movements with the same defaults and the same translations. Regenerate
 * after editing the web catalogue rather than editing this data by hand.
 */
struct ExerciseCatalogItem: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let movementID: String
    let name: String
    let category: String
    let categories: [String]
    let equipment: String
    let muscles: [String]
    let dayType: String
    let sets: Int
    let reps: Int
    let rest: Int
    let unit: String
    let perSide: Bool
    let loadable: Bool
    let incrementKG: Double
    let names: [String: String]
    let aliases: [String: [String]]

    /// The person's own language, falling back to the catalogue name.
    func localizedName(_ language: AppLanguage) -> String {
        names[language.rawValue] ?? name
    }

    /// The note a custom workout keeps of a movement.
    var note: String { "\(equipment) · \(muscles.joined(separator: ", "))" }

    @MainActor
    func equipment(in language: LanguageState) -> String {
        equipment.components(separatedBy: " · ").map { place in
            place.components(separatedBy: " or ").map { language.text($0) }.joined(separator: " / ")
        }.joined(separator: " · ")
    }

    /// The note as the person reads it, in their language.
    @MainActor
    func detail(in language: LanguageState) -> String {
        let worked = muscles.map { code in
            // "frontDelts" reads "Front delts".
            let words = code.replacing(#/[A-Z]/#) { " " + $0.output.lowercased() }
            return language.text(words.prefix(1).uppercased() + words.dropFirst())
        }
        return "\(equipment(in: language)) · \(worked.joined(separator: ", "))"
    }

    /// What a search reads of this movement, a name a line: the one shown in this language and every name and alias in
    /// every language, so "flotari" finds push-ups whichever language the app is set to. In plain words, so "push up"
    /// finds "Push-Up" and "flexion" finds "Flexión". Every name is there once more without spaces, for "pushup".
    /// Most names stay English, so the third line has the app's own word for each of theirs: "Kniebeuge" finds squats.
    @MainActor
    fileprivate func searchText(_ language: AppLanguage) -> String {
        let table = LanguageState.table(language)
        let shown = table?.localizedString(forKey: name, value: names[language.rawValue] ?? name, table: "Localizable") ?? name
        // In German "Push" would become "Drücken", and "Rücken" would find every push-up.
        let words = name.split { !$0.isLetter }.filter { language != .german || $0 != "Push" }.map(String.init).map { table?.localizedString(forKey: $0, value: $0, table: "Localizable") ?? $0 }
        let others = [id, movementID, equipment] + names.values + aliases.values.flatMap { $0 } + muscles + categories
        let lines = ([name, shown, words.joined(separator: " ")] + Set(others)).map(MealMemory.normalizedSearchText)
        return (lines.map { " \($0) " } + lines.map { $0.replacing(" ", with: "") }).joined(separator: "\n")
    }
}

struct ExerciseCatalogCategory: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let label: String
}

enum ExerciseCatalog {
    private struct Payload: Codable {
        let categories: [ExerciseCatalogCategory]
        let categoryOrders: [String: [String]]
        let exercises: [ExerciseCatalogItem]
        let hingeOptions: [ExerciseCatalogItem]
    }

    private static let payload: Payload = {
        guard let url = Bundle.main.url(forResource: "exercise-catalog", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(Payload.self, from: data)
        else {
            /* An empty catalogue still lets the builder open and explain
               itself, rather than taking the screen down with it. */
            return Payload(categories: [], categoryOrders: [:], exercises: [], hingeOptions: [])
        }
        return decoded
    }()

    static var all: [ExerciseCatalogItem] { payload.exercises }
    static var categories: [ExerciseCatalogCategory] { payload.categories }
    static let choices = all.flatMap { item in
        item.id == "single_leg_romanian_deadlift" ? payload.hingeOptions : [item]
    }

    private static let itemsByName = Dictionary(
        (all + payload.hingeOptions).map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first }
    )
    private static let itemsByNote = Dictionary(all.map { ($0.note, $0) }, uniquingKeysWith: { first, _ in first })

    static func item(named name: String) -> ExerciseCatalogItem? { itemsByName[name] }

    @MainActor
    static func localizedNote(_ note: String, language: LanguageState) -> String {
        itemsByNote[note]?.detail(in: language) ?? language.text(note)
    }

    static func hingeOption(named name: String) -> ExerciseCatalogItem? {
        payload.hingeOptions.first { $0.name == name }
    }

    static func pairedHingeName(_ name: String) -> String {
        guard let option = hingeOption(named: name), option.id == option.movementID else { return name }
        return "Single-Leg Romanian Deadlift"
    }

    private static let movementIDsByName: [String: String] = {
        var names: [String: String] = [:]
        for item in all + payload.hingeOptions {
            let labels = [item.id, item.movementID, item.name] + Array(item.names.values) + item.aliases.values.flatMap { $0 }
            for label in labels {
                let key = lookupKey(label)
                if names[key] == nil { names[key] = item.movementID }
            }
        }
        return names
    }()

    /// Movements that need dumbbells, leaving out those that can equally use a barbell, a backpack or a kettlebell.
    private static let dumbbellMovementIDs = Set(
        all.filter { $0.equipment.components(separatedBy: " · ").contains("Dumbbells") }.map(\.movementID)
    )

    static func usesDumbbells(movementID: String) -> Bool {
        dumbbellMovementIDs.contains(movementID)
    }

    /// How many dumbbells one rep moves, for each movement that needs dumbbells; nil for one that needs none.
    /// The load typed is one dumbbell's, so totals multiply by this and everything else keeps the typed load.
    static func dumbbellsPerRep(movementID: String) -> Int? { dumbbellsByMovement[movementID] }

    private static let dumbbellsByMovement: [String: Int] = [
        // A dumbbell in each hand, or both rowed or pressed in one rep.
        "dumbbell_romanian_deadlift": 2, "single_leg_romanian_deadlift": 2, "bulgarian_split_squat": 2,
        "split_squat": 2, "reverse_lunge": 2, "walking_lunge": 2, "forward_lunge": 2, "step_up": 2,
        "dumbbell_bench_press": 2, "incline_dumbbell_press": 2, "dumbbell_floor_press": 2, "dumbbell_overhead_press": 2,
        "chest_supported_row": 2, "farmers_carry": 2, "dumbbell_curl": 2, "incline_dumbbell_curl": 2, "hammer_curl": 2,
        "lateral_raise": 2, "shrug": 2, "devils_press": 2, "man_maker": 2, "overhead_carry": 2, "arnold_press": 2,
        "front_raise": 2, "decline_press": 2, "bent_over_dumbbell_row": 2, "dumbbell_step_up_with_knee_drive": 2,
        "dumbbell_curtsy_lunge": 2, "dumbbell_rdl_to_row": 2, "dumbbell_renegade_row_with_push_up": 2,
        "dumbbell_pullover_to_press": 2, "dumbbell_zottman_curl": 2, "dumbbell_reverse_fly_incline": 2,
        "dumbbell_y_raise": 2, "dumbbell_cuban_press": 2, "dumbbell_tate_press": 2, "dumbbell_floor_fly": 2,
        "dumbbell_squeeze_press": 2,
        // One dumbbell: held at the chest or hips, lifted by one arm, or one arm at a time.
        "hip_thrust_dumbbell": 1, "b_stance_hip_thrust": 1, "goblet_squat": 1, "heel_elevated_goblet_squat": 1,
        "one_arm_dumbbell_row": 1, "suitcase_carry": 1, "overhead_triceps_extension": 1, "renegade_row": 1,
        "suitcase_deadlift": 1, "half_kneeling_press": 1, "plank_pull_through": 1, "bird_dog_row": 1,
        "single_arm_dumbbell_press": 1, "single_arm_floor_press": 1, "single_arm_bench_press": 1, "dumbbell_pullover": 1,
        "dumbbell_side_bend": 1, "dumbbell_sumo_squat": 1, "alternating_dumbbell_bench_press": 1,
        "dumbbell_cross_body_hammer_curl": 1, "dumbbell_concentration_curl": 1, "suitcase_carry_single_dumbbell": 1,
    ]

    static func movementID(matchingName name: String) -> String? {
        movementIDsByName[lookupKey(name)]
    }

    private static func lookupKey(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en"))
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
    }

    struct CircuitExample: Decodable {
        struct Step: Decodable {
            let name, amount, unit: String
            let perSide: Bool
        }

        let name, stem: String
        /// Each movement's clip ends back in its opening pose. Repeating it a little early leaves a late seek
        /// room, so the next movement never flashes up.
        let secondsPerExample, loopSeconds: Double
        let steps: [Step]

        var duration: Double { Double(steps.count) * secondsPerExample }

        @MainActor func caption(at index: Int, language: LanguageState) -> String {
            "\(index + 1)/\(steps.count) · \(language.text(steps[index].name))"
        }

        /// "seconds · per side", as it stands behind the amount.
        @MainActor func dose(at index: Int, language: LanguageState) -> String {
            let step = steps[index]
            let unit = language.language.locale.noun(language.text(step.unit), after: step.amount)
            return step.perSide ? unit + " · " + language.text("per side") : unit
        }

        var url: URL? { Bundle.main.url(forResource: stem, withExtension: "mp4", subdirectory: GuidedArtwork.directory) }

        /// In a workout the athlete is on one step, and only that movement repeats. Without a step the whole
        /// reel plays, as the preview in the shared lobby does.
        func position(at elapsed: Double, step: Int? = nil) -> (seconds: Double, index: Int) {
            let clock = elapsed.isFinite ? max(0, elapsed) : 0
            if let step {
                return (Double(step) * secondsPerExample + clock.truncatingRemainder(dividingBy: loopSeconds), step)
            }
            let seconds = clock.truncatingRemainder(dividingBy: duration)
            return (seconds, Int(seconds / secondsPerExample))
        }
    }

    private struct ArtworkRules: Decodable {
        var postureCircuit: CircuitExample?
        let aliases: [String: String]
        let excluded: [String]
        let elevatedPushUps, pushUpEndings: [String]
    }

    private static let artworkRules: ArtworkRules = {
        guard let url = Bundle.main.url(forResource: "lookup", withExtension: "json", subdirectory: GuidedArtwork.directory),
              let data = try? Data(contentsOf: url),
              let rules = try? JSONDecoder().decode(ArtworkRules.self, from: data) else {
            return ArtworkRules(aliases: [:], excluded: [], elevatedPushUps: [], pushUpEndings: [])
        }
        return rules
    }()

    private static let artworkIDs = Set(all.map(\.movementID))
    static let postureCircuit = artworkRules.postureCircuit

    // Search aliases include substitutions like “Any 10-min HIIT video” → Burpee.
    // Only exact catalog names and verified names from legacy programmes identify a photo.
    private static let artworkIDsByName: [String: Set<String>] = {
        var names: [String: Set<String>] = [:]
        for item in all + payload.hingeOptions {
            for label in [item.name, item.name + "s"] + Array(item.names.values) {
                names[lookupKey(label), default: []].insert(item.movementID)
            }
        }
        for (name, id) in artworkRules.aliases {
            names[lookupKey(name), default: []].insert(id)
        }
        return names
    }()

    // Some historical programme rows use a logging substitute or offer a choice.
    // The single photo on that ID would prescribe a different variant or apparatus.
    private static let unillustratedPrescriptions = Set(artworkRules.excluded.map(lookupKey))

    private static let elevatedNames = Set(artworkRules.elevatedPushUps.flatMap { prefix in
        artworkRules.pushUpEndings.map { lookupKey(prefix + " " + $0) }
    })

    static func artworkMovementID(for exercise: Exercise) -> String? {
        // The round has no single movement ID. Older plans used Bird-Dog for logging.
        if let postureCircuit, lookupKey(exercise.name) == lookupKey(postureCircuit.name) {
            return postureCircuit.stem
        }
        // A choice of two variations may use the first option's logging ID.
        // Resolve the example here without rewriting the workout or the receipt.
        if elevatedNames.contains(lookupKey(exercise.name)),
           ["", "push_up", "weighted_push_up", "close_grip_push_up"].contains(exercise.movementID ?? "")
            || elevatedNames.contains(lookupKey(exercise.movementID ?? "")) {
            return "feet_elevated_push_up"
        }
        if let id = exercise.movementID, !id.isEmpty {
            guard artworkIDs.contains(id), !FocusT25.isFocusName(exercise.name),
                  !unillustratedPrescriptions.contains(lookupKey(exercise.name)) else { return nil }
            return id
        }
        if artworkIDs.contains(exercise.name) { return exercise.name }
        let matches = artworkIDsByName[lookupKey(exercise.name)]
        return matches?.count == 1 ? matches?.first : nil
    }

    /// Prepared at the first letter: every further one would otherwise read thousands of names again.
    @MainActor private static var searchTexts: [AppLanguage: [String: String]] = [:]

    /// "lunges", "push ups" and "flies" are how people type "lunge", "push up" and "fly". Mirrors the website's search.
    private static func singular(_ word: Substring) -> String {
        if word.count > 4, word.hasSuffix("ies") { return word.dropLast(3) + "y" }
        let plural = word == "ups" || (word.count > 3 && word.hasSuffix("s") && !word.hasSuffix("ss"))
        return String(plural ? word.dropLast() : word)
    }

    @MainActor
    static func search(_ query: String, category: String, language: AppLanguage) -> [ExerciseCatalogItem] {
        let needle = MealMemory.normalizedSearchText(query)
        if !needle.isEmpty, searchTexts[language] == nil {
            searchTexts[language] = Dictionary(uniqueKeysWithValues: choices.map { ($0.id, $0.searchText(language)) })
        }
        let texts = searchTexts[language] ?? [:]
        let offered = choices.filter { category == "all" || $0.categories.contains(category) }
        let words = needle.split(separator: " ").map(singular)
        let phrase = words.joined(separator: " "), joined = words.joined()
        var matches = offered.filter { item in
            let text = texts[item.id, default: ""]
            return needle.isEmpty || text.contains(needle) || text.contains(" \(phrase) ") || (joined.count > 4 && text.contains(joined))
        }
        // A name typed in full needs no neighbours.
        if matches.count < 5, !matches.contains(where: { "\n\(texts[$0.id, default: ""])".contains("\n \(needle) \n") }) {
            // "bicep curl" names a muscle and a movement. "dumbell press" has a typing error, "Kniebeugen" another ending.
            let found = Set(matches.map(\.id))
            matches += offered.filter { item in
                let text = texts[item.id, default: ""]
                return !found.contains(item.id) && (found.isEmpty && words.allSatisfy { text.contains($0) }
                    || words.count < 5 && Set(text.split(separator: "\n", maxSplits: 3).prefix(3)).contains { MealMemory.fuzzySearchMatch(needle, String($0)) })
            }
        }
        guard let order = payload.categoryOrders[category] else { return matches }
        let ranks = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
        return matches.sorted { left, right in
            (ranks[left.movementID] ?? Int.max) < (ranks[right.movementID] ?? Int.max)
        }
    }
}
