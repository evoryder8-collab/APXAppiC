import Foundation

/// What the person just achieved. Only the line after their own save on this phone may ask for it,
/// so sync, imports and corrections of old workouts stay quiet.
enum Celebration {
    /// In the order in which they lead: the first one a save earned is the main one.
    enum Event: Equatable, Sendable {
        case firstWorkout(UUID)
        case rank(track: String, tier: Int)
        case chapter(Int)
        case fullWeek(monday: String, done: Int, planned: Int)
        case medal(movementID: String, level: SkillMedals.Level)
        case newBest(exercise: String, kg: Double, reps: Int?, workout: UUID)
        case workout(UUID, Figure)
        case day(String, steps: Int)

        /// What this phone remembers, so the same achievement is shown once.
        var id: String {
            switch self {
            case .firstWorkout: "first-workout"
            case .rank(let track, let tier): "rank:\(track):\(tier)"
            case .chapter(let number): "chapter:\(number)"
            case .fullWeek(let monday, _, _): "week:\(monday)"
            case .medal(let movement, let level): "medal:\(movement):\(level.rawValue)"
            case .newBest(let exercise, _, _, let workout): "best:\(workout.uuidString.lowercased()):\(exercise)"
            case .workout(let id, _): "workout:\(id.uuidString.lowercased())"
            case .day(let day, _): "day:\(day)"
            }
        }

        fileprivate var place: Int {
            switch self {
            case .firstWorkout: 0
            case .rank: 1
            case .chapter: 2
            case .fullWeek: 3
            case .medal: 4
            case .newBest: 5
            case .workout: 6
            case .day: 7
            }
        }

        /// A workout and its bests carry an id that is saved once. The others can be true again after an undo.
        fileprivate var canComeBack: Bool {
            switch self {
            case .workout, .newBest: false
            default: true
            }
        }
    }

    /// The workout's own number, as the receipt below shows it.
    enum Figure: Equatable, Sendable {
        case volume(kg: Double)
        case sets(Int)
        case none
    }

    /// One card. The first event is the main one, the others are lines under it.
    struct Moment: Identifiable, Equatable, Sendable {
        let events: [Event]
        var id: String { events.first?.id ?? "" }
    }

    /// One moment for everything a save earned, or nil when all of it was shown before.
    static func moment(_ events: [Event], shown: Set<String>) -> Moment? {
        let new = events.filter { !shown.contains($0.id) }.enumerated()
            .sorted { ($0.element.place, $0.offset) < ($1.element.place, $1.offset) }.map(\.element)
        return new.isEmpty ? nil : Moment(events: new)
    }

    static func shown(ownerID: UUID, defaults: UserDefaults = .standard) -> Set<String> {
        Set(memory(ownerID, defaults).keys)
    }

    /// Remembered when the moment starts: closing the app in that second may lose it, but it never comes twice.
    static func remember(_ moment: Moment, today: String, ownerID: UUID, defaults: UserDefaults = .standard) {
        var kept = memory(ownerID, defaults)
        for event in moment.events where event.canComeBack { kept[event.id] = today }
        defaults.set(kept, forKey: key(ownerID))
    }

    /// Event id to the account's day on which it was shown.
    private static func memory(_ ownerID: UUID, _ defaults: UserDefaults) -> [String: String] {
        defaults.dictionary(forKey: key(ownerID)) as? [String: String] ?? [:]
    }

    private static func key(_ ownerID: UUID) -> String {
        "apex.celebrations.shown.v1.\(ownerID.uuidString.lowercased())"
    }
}
