import XCTest
@testable import APEX

final class PopUpTests: XCTestCase {
    private let calm = PopUps.Moment(isBusy: false, secondsOpen: 0)
    private let busy = PopUps.Moment(isBusy: true, secondsOpen: 600)

    func testOneAtATimeAndTheMostImportantFirst() {
        var waiting = Set(PopUp.allCases)
        var order: [PopUp] = []
        while let next = PopUps.next(waiting, at: .init(isBusy: false, secondsOpen: 600)) {
            order.append(next)
            waiting.remove(next)
        }
        XCTAssertEqual(order, [.reveal, .reminderVisit, .joinWorkout, .healthLink, .healthAccess])
    }

    func testNothingOpensWhileThePersonIsBusy() {
        for popUp in PopUp.allCases { XCTAssertNil(PopUps.next([popUp], at: busy), "\(popUp)") }
        XCTAssertNil(PopUps.next([], at: calm))
    }

    func testOnlyTheQuietHealthPermissionLeavesTheFirstTwoMinutesAlone() {
        for popUp in PopUp.allCases {
            XCTAssertEqual(PopUps.next([popUp], at: calm), popUp == .healthAccess ? nil : popUp)
        }
        XCTAssertNil(PopUps.next([.healthAccess], at: .init(isBusy: false, secondsOpen: 119)))
        XCTAssertEqual(PopUps.next([.healthAccess], at: .init(isBusy: false, secondsOpen: 120)), .healthAccess)
        // A phone that was never asked reads nothing at all, and may only ever be opened for a minute.
        XCTAssertEqual(PopUps.next([.healthAccess], at: .init(isBusy: false, secondsOpen: 0, healthWasNeverAsked: true)), .healthAccess)
        XCTAssertNil(PopUps.next([.healthAccess], at: .init(isBusy: true, secondsOpen: 0, healthWasNeverAsked: true)))
    }

    func testTheOneThatIsOpenKeepsItsTurnUntilItIsAnswered() {
        // Its own sheet makes the moment busy, and a more important one may arrive behind it.
        XCTAssertEqual(PopUps.next([.reminderVisit, .healthLink], showing: .healthLink, at: busy), .healthLink)
        XCTAssertNil(PopUps.next([.reminderVisit], showing: .healthLink, at: busy))
        XCTAssertEqual(PopUps.next([.reminderVisit], showing: .healthLink, at: calm), .reminderVisit)
    }

    func testNothingOpensBeforeTheMomentOfTheDayOrOverIt() {
        func holds(waits: Bool, waitedFor: TimeInterval = 0, beganAgo: TimeInterval = .infinity) -> Bool {
            PopUps.holdsForTheDay(waits: waits, waitedFor: waitedFor, beganAgo: beganAgo, stay: 6)
        }
        XCTAssertFalse(holds(waits: false), "No day was completed")
        XCTAssertTrue(holds(waits: true), "The receipt stands in front of it")
        XCTAssertTrue(holds(waits: true, waitedFor: 6.5))
        XCTAssertFalse(holds(waits: true, waitedFor: 8), "Its card is out of sight, so it may never come")
        XCTAssertTrue(holds(waits: false, beganAgo: 1), "It plays")
        XCTAssertFalse(holds(waits: false, beganAgo: 6))
    }

    func testAPlanNobodyLookedAtWaitsForItsOwnAccountOnly() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "pop-ups-\(UUID())"))
        let sam = UUID(), alex = UUID()
        XCTAssertNil(PopUps.reveal(ownerID: sam, defaults: defaults))
        PopUps.keepReveal(5, ownerID: sam, defaults: defaults)
        XCTAssertEqual(PopUps.reveal(ownerID: sam, defaults: defaults), 5)
        XCTAssertNil(PopUps.reveal(ownerID: alex, defaults: defaults))
        // Without a plan nothing was asked for, and the page waits all the same.
        PopUps.keepReveal(0, ownerID: alex, defaults: defaults)
        XCTAssertEqual(PopUps.reveal(ownerID: alex, defaults: defaults), 0)
        // Deleting an account removes every key with its id in it.
        XCTAssertTrue(defaults.dictionaryRepresentation().keys.contains { $0.contains(sam.uuidString.lowercased()) })
        PopUps.keepReveal(nil, ownerID: sam, defaults: defaults)
        XCTAssertNil(PopUps.reveal(ownerID: sam, defaults: defaults))
    }

    func testAWorkoutCodeStaysWithTheAccountItWasMeantFor() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "pop-ups-\(UUID())"))
        let sam = UUID(), alex = UUID()
        // Typed on the Welcome page: the next account that signs in gets it, and no one after that.
        PopUps.keepJoinCode("ABC234", for: nil, defaults: defaults)
        XCTAssertEqual(PopUps.joinCode(for: nil, defaults: defaults), "ABC234")
        XCTAssertEqual(PopUps.joinCode(for: sam, defaults: defaults), "ABC234")
        XCTAssertNil(PopUps.joinCode(for: nil, defaults: defaults), "The Welcome page no longer offers it")
        XCTAssertNil(PopUps.joinCode(for: alex, defaults: defaults))
        XCTAssertEqual(PopUps.joinCode(for: sam, defaults: defaults), "ABC234", "It is still there for the person it is for")
        // A link opened while signed in, then used.
        PopUps.keepJoinCode("XYZ789", for: alex, defaults: defaults)
        XCTAssertEqual(PopUps.joinCode(for: alex, defaults: defaults), "XYZ789")
        PopUps.keepJoinCode(nil, for: alex, defaults: defaults)
        XCTAssertNil(PopUps.joinCode(for: alex, defaults: defaults))
        XCTAssertEqual(PopUps.joinCode(for: sam, defaults: defaults), "ABC234")
    }

    /// Build 479 and earlier kept one code for the whole phone, under the same key.
    func testACodeKeptByAnEarlierBuildIsNotLost() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "pop-ups-\(UUID())"))
        defaults.set("OLD234", forKey: "fitr.train-together.pending-code")
        XCTAssertEqual(PopUps.joinCode(for: UUID(), defaults: defaults), "OLD234")
    }
}
