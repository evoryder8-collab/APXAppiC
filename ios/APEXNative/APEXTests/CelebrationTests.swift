import XCTest
@testable import APEX

final class CelebrationTests: XCTestCase {
    private let owner = UUID(), other = UUID(), workout = UUID()
    private var defaults = UserDefaults.standard

    override func setUp() {
        let name = "CelebrationTests-\(UUID())"
        defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: name) }
    }

    func testOneSaveGivesOneMomentLedByTheRarestThing() {
        let moment = Celebration.moment([
            .workout(workout, .sets(3)), .medal(movementID: "l_sit", level: .bronze),
            .rank(track: "push_up", tier: 1), .firstWorkout(workout),
        ], shown: [])
        XCTAssertEqual(moment?.events.map(\.id), [
            "first-workout", "rank:push_up:1", "medal:l_sit:1", "workout:\(workout.uuidString.lowercased())",
        ])
    }

    func testWhatWasShownNeverComesTwiceAndStaysWithItsAccount() throws {
        let day = Celebration.Event.day("2026-12-28", steps: 9)
        let first = try XCTUnwrap(Celebration.moment([day], shown: Celebration.shown(ownerID: owner, defaults: defaults)))
        Celebration.remember(first, today: "2026-12-28", ownerID: owner, defaults: defaults)
        // Undo and save again.
        XCTAssertNil(Celebration.moment([day], shown: Celebration.shown(ownerID: owner, defaults: defaults)))
        XCTAssertNotNil(Celebration.moment([day], shown: Celebration.shown(ownerID: other, defaults: defaults)))
        XCTAssertNotNil(Celebration.moment([.day("2026-12-29", steps: 9)], shown: Celebration.shown(ownerID: owner, defaults: defaults)))
    }

    func testAnEarnedRankIsRememberedWhileTheWorkoutItselfIsNot() throws {
        let moment = try XCTUnwrap(Celebration.moment([.rank(track: "push_up", tier: 2), .workout(workout, .none)], shown: []))
        Celebration.remember(moment, today: "2026-12-28", ownerID: owner, defaults: defaults)
        XCTAssertEqual(Celebration.shown(ownerID: owner, defaults: defaults), ["rank:push_up:2"])
    }

    func testOneHintADayAndNeverTheSameAgain() {
        func may(_ tip: Tip, _ day: String) -> Bool { Tip.mayShow(tip, on: day, ownerID: owner, defaults: defaults) }
        XCTAssertTrue(may(.waterButton, "2026-12-28"))
        Tip.show(.waterButton, on: "2026-12-28", ownerID: owner, defaults: defaults)
        XCTAssertTrue(may(.waterButton, "2026-12-28"), "It stays until it is closed.")
        XCTAssertFalse(may(.mealTime, "2026-12-28"))
        Tip.show(.mealTime, on: "2026-12-28", ownerID: owner, defaults: defaults)
        XCTAssertTrue(may(.waterButton, "2026-12-28"), "A second hint cannot take the day.")
        Tip.close(ownerID: owner, defaults: defaults)
        XCTAssertFalse(may(.waterButton, "2026-12-28"))
        XCTAssertFalse(may(.mealTime, "2026-12-28"), "The day is used up.")
        XCTAssertFalse(may(.waterButton, "2026-12-29"))
        XCTAssertTrue(may(.mealTime, "2026-12-29"))
        XCTAssertTrue(Tip.mayShow(.waterButton, on: "2026-12-28", ownerID: other, defaults: defaults))
    }
}
