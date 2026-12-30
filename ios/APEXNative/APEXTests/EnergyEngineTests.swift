import XCTest
@testable import APEX

final class EnergyEngineTests: XCTestCase {
    func testWeeklyCalibrationWaitsSevenCalendarDaysAndRejectsInvalidHistory() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-09-09T12:00:00Z"))
        let cases: [(String?, Bool)] = [
            (nil, true), ("2026-09-09T01:00:00Z", false),
            ("2026-09-03T12:00:00Z", false), ("2026-09-02T23:59:59Z", true),
            ("2026-09-02T23:59:59.123Z", true), ("2026-09-10T12:00:00Z", false),
            ("invalid", false)
        ]
        for (last, expected) in cases {
            XCTAssertEqual(EnergyEngine.isWeeklyCalibrationDue(lastAppliedAt: last, now: now, calendar: calendar), expected, last ?? "no history")
        }
    }

    func testNutritionBalanceReportsActualExcessInsteadOfZeroRemaining() {
        let balance = NutritionCalorieBalance.resolve(target: 1_685, consumed: 2_119)

        XCTAssertEqual(balance.label, "Exceeding by")
        XCTAssertEqual(balance.amount, 434)
        XCTAssertTrue(balance.isOverTarget)
    }

    func testNutritionBalanceStillReportsCaloriesRemainingBelowTarget() {
        let balance = NutritionCalorieBalance.resolve(target: 1_685, consumed: 1_200)

        XCTAssertEqual(balance.label, "Remaining")
        XCTAssertEqual(balance.amount, 485)
        XCTAssertFalse(balance.isOverTarget)
    }

    func testActivityCatalogueLeadsWithBroadlyUsefulGroupsBeforeSpecialistWork() {
        XCTAssertEqual(
            ActivityCategoryPresentation.order,
            ["work", "life", "camera", "therapy", "training", "device"]
        )
        XCTAssertEqual(
            ActivityCategoryPresentation.order.map(ActivityCategoryPresentation.title),
            [
                "Work: general",
                "Errands & life",
                "Work: camera",
                "Work: hands-on therapy",
                "Training",
                "Device import",
            ]
        )
    }

    func testQuickSedentaryRecompUsesProfileAndSafetyFloor() {
        let result = EnergyEngine.targets(profile: profile(weight: 70, level: .sedentary, goal: .recomp), logs: [], catalog: [])

        XCTAssertEqual(result.bmr, 1_580)
        XCTAssertEqual(result.tdee, 1_896)
        XCTAssertEqual(result.pal, 1.20, accuracy: 0.001)
        XCTAssertEqual(result.level, .sedentary)
        XCTAssertGreaterThanOrEqual(result.targetCalories, Int((Double(result.bmr) * 1.05).rounded(.down)))
    }

    func testMeasuredRestingEnergyOverridesEstimatedBMRForGenericProfiles() {
        let result = EnergyEngine.targets(
            profile: profile(
                weight: 70,
                level: .moderate,
                goal: .maintain,
                customBMR: 1_683
            ),
            logs: [],
            catalog: []
        )

        XCTAssertEqual(result.bmr, 1_683)
        XCTAssertEqual(result.tdee, 2_609)
        XCTAssertEqual(result.targetCalories, 2_609)
    }

    func testOwnedSettingsMeasuredRestingEnergyOverridesLegacyProfileValue() {
        let storedProfile = profile(
            weight: 70,
            level: .moderate,
            goal: .maintain,
            customBMR: 1_500
        )
        let settings = UserSettings(
            userID: storedProfile.userID,
            voiceOn: true,
            ticksOn: true,
            notificationsOn: true,
            guardianFactor: 0.96,
            addons: ["custom_bmr": .number(1_683)]
        )

        let result = EnergyEngine.targets(
            profile: storedProfile,
            logs: [],
            catalog: [],
            settings: settings
        )

        XCTAssertEqual(result.bmr, 1_683)
        XCTAssertEqual(result.tdee, 2_609)
    }

    func testExplicitNullClearsLegacyMeasuredRestingEnergyForTheSameOwner() {
        let storedProfile = profile(
            weight: 70,
            level: .sedentary,
            goal: .maintain,
            bodyFatPercent: nil,
            bodyFatSource: nil,
            customBMR: 1_683
        )
        let settings = UserSettings(
            userID: storedProfile.userID,
            voiceOn: true,
            ticksOn: true,
            notificationsOn: true,
            guardianFactor: 0.96,
            addons: ["custom_bmr": .null]
        )

        let result = EnergyEngine.targets(
            profile: storedProfile,
            logs: [],
            catalog: [],
            settings: settings
        )
        var formulaOnlyProfile = storedProfile
        formulaOnlyProfile.customBMR = nil
        let formulaBMR = EnergyEngine.bmr(for: formulaOnlyProfile)

        XCTAssertEqual(result.bmr, Int(formulaBMR.rounded()))
        XCTAssertEqual(
            result.tdee,
            Int((formulaBMR * formulaOnlyProfile.activityLevel.multiplier).rounded())
        )
        XCTAssertNotEqual(result.bmr, 1_683)
        XCTAssertEqual(result.restingEnergyProvenance, .mifflinEstimate)
        XCTAssertFalse(result.requiresReview)
        XCTAssertFalse(result.reviewReasons.contains(.legacyBMRNeedsReview))
    }

    func testDEXAEstimateCannotReplaceValidIndirectCalorimetry() {
        var measured: [String: JSONValue] = [
            "custom_bmr": .number(1_720),
            "custom_bmr_source": .string("indirect_calorimetry"),
        ]

        RestingEnergyPolicy.storeDEXAReportEstimate(1_600, in: &measured)

        XCTAssertEqual(measured["custom_bmr"]?.numberValue, 1_720)
        XCTAssertEqual(
            measured["custom_bmr_source"]?.stringValue,
            RestingEnergyProvenance.indirectCalorimetry.rawValue
        )

        var empty: [String: JSONValue] = [:]
        RestingEnergyPolicy.storeDEXAReportEstimate(1_600, in: &empty)
        XCTAssertEqual(empty["custom_bmr"]?.numberValue, 1_600)
        XCTAssertEqual(
            empty["custom_bmr_source"]?.stringValue,
            RestingEnergyPolicy.dexaReportEstimateSource
        )
    }

    func testSettingsMeasuredRestingEnergyNeverCrossesAccountBoundary() {
        let storedProfile = profile(
            weight: 70,
            level: .sedentary,
            goal: .maintain
        )
        let otherAccountsSettings = UserSettings(
            userID: UUID(),
            voiceOn: true,
            ticksOn: true,
            notificationsOn: true,
            guardianFactor: 0.96,
            addons: ["custom_bmr": .number(1_683)]
        )

        let result = EnergyEngine.targets(
            profile: storedProfile,
            logs: [],
            catalog: [],
            settings: otherAccountsSettings
        )

        XCTAssertEqual(result.bmr, 1_580)
        XCTAssertEqual(result.tdee, 1_896)
    }

    func testFreshRemoteExplicitClearWinsOverSameOwnersCachedLegacyMeasuredBMR() {
        let ownerID = UUID()
        var remote = APEXDebugFixture.dashboard(userID: ownerID)
        remote.profile?.customBMR = nil
        remote.settings?.addons["custom_bmr"] = .null
        var cached = APEXDebugFixture.dashboard(userID: ownerID)
        cached.profile?.customBMR = 1_683

        let migrated = RestingEnergyPolicy.migrateLegacyProfileValue(
            in: &remote,
            ownerID: ownerID,
            fallbackProfile: cached.profile
        )

        XCTAssertNil(migrated)
        XCTAssertEqual(remote.settings?.addons["custom_bmr"], .null)
    }

    func testFreshRemoteMissingKeyCanMigrateSameOwnersCachedLegacyMeasuredBMR() {
        let ownerID = UUID()
        var remote = APEXDebugFixture.dashboard(userID: ownerID)
        remote.profile?.customBMR = nil
        remote.settings?.addons.removeValue(forKey: "custom_bmr")
        var cached = APEXDebugFixture.dashboard(userID: ownerID)
        cached.profile?.customBMR = 1_683

        let migrated = RestingEnergyPolicy.migrateLegacyProfileValue(
            in: &remote,
            ownerID: ownerID,
            fallbackProfile: cached.profile
        )

        XCTAssertEqual(migrated?.addons["custom_bmr"]?.numberValue, 1_683)
        XCTAssertEqual(remote.settings?.addons["custom_bmr"]?.numberValue, 1_683)
    }

    func testRemoteProfilePersistencePayloadNeverWritesSettingsBackedCustomBMRColumn() throws {
        let operation = try OfflineOperation.upsert(
            profile(weight: 70, goal: .maintain, customBMR: 1_683),
            table: "profile",
            onConflict: "user_id"
        )
        let encoded = try XCTUnwrap(operation.payload)
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )

        XCTAssertNil(object["custom_bmr"])
        XCTAssertEqual(object["goal"] as? String, Goal.maintain.rawValue)
    }

    func testLegacyJSONProfilePayloadDropsCustomBMRBeforeRemoteReplay() throws {
        let operation = try OfflineOperation.upsert(
            JSONValue.object([
                "id": .string(UUID().uuidString.lowercased()),
                "user_id": .string(UUID().uuidString.lowercased()),
                "goal": .string(Goal.maintain.rawValue),
                "custom_bmr": .number(1_683),
            ]),
            table: "profile",
            onConflict: "user_id"
        )
        let encoded = try XCTUnwrap(operation.payload)
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )

        XCTAssertNil(object["custom_bmr"])
        XCTAssertEqual(object["goal"] as? String, Goal.maintain.rawValue)
    }

    func testLiteralMeasuredBMRAndObservedTDEEResolveEveryAuditedGoalFactor() {
        XCTAssertEqual(
            EnergyEngine.targetCalories(bmr: 1_683, tdee: 1_870, goal: Goal.recomp),
            1_683
        )
        XCTAssertEqual(
            EnergyEngine.targetCalories(bmr: 1_683, tdee: 1_870, goal: Goal.maintain),
            1_870
        )
        XCTAssertEqual(
            EnergyEngine.targetCalories(bmr: 1_683, tdee: 1_870, goal: Goal.bulk),
            1_964
        )
    }

    func testConstantineBespokeModerateRecompRemainsFixedWhenActivityLogsExist() {
        let result = EnergyEngine.targets(
            profile: profile(
                userID: UUID(uuidString: "9a0fffbc-bb02-40ac-834a-d4e339b32574")!,
                weight: 71,
                level: .moderate,
                goal: .recomp,
                persona: .constantine,
                profileKind: .bespoke,
                protocolID: .constantineV85,
                bodyFatPercent: 22.5,
                customBMR: 1_680,
                heightCM: 177,
                birthdate: "1992-07-25"
            ),
            logs: [log(typeID: "watch-strength", kcal: 900)],
            catalog: []
        )

        XCTAssertEqual(result.targetCalories, 2_450)
        XCTAssertEqual(result.tdee, 2_550)
        XCTAssertEqual(result.proteinG, 150)
        XCTAssertEqual(result.fatG, 75)
        XCTAssertEqual(result.carbsG, 293)
    }

    func testJuneBespokeModerateBulkRemainsFixedWhenActivityLogsExist() {
        let result = EnergyEngine.targets(
            profile: profile(
                userID: UUID(uuidString: "f1cc8158-0480-47c9-a2f1-bd03890182f9")!,
                weight: 41,
                level: .moderate,
                goal: .bulk,
                persona: .june,
                profileKind: .bespoke,
                protocolID: .juneV84,
                sex: "female",
                bodyFatPercent: 18,
                heightCM: 153,
                birthdate: "1983-06-19"
            ),
            logs: [log(typeID: "watch-strength", kcal: 900)],
            catalog: []
        )

        XCTAssertEqual(result.targetCalories, 2_400)
        XCTAssertEqual(result.tdee, 2_300)
        XCTAssertEqual(result.proteinG, 85)
        XCTAssertEqual(result.fatG, 95)
        XCTAssertEqual(result.carbsG, 301)
    }

    func testEveryConstantineAndJuneGoalActivityCombinationMatchesAuthoredTables() {
        let levels: [ActivityLevel] = [.sedentary, .light, .moderate, .very, .extra]
        let goals: [Goal] = [.recomp, .maintain, .bulk]
        let fixtures: [(
            userID: UUID,
            persona: Persona,
            protocolID: ProfileIntegrityPolicy.ProtocolID,
            weight: Double,
            calories: [Goal: [Int]],
            maintain: [Int],
            protein: [Goal: Int],
            fat: [Goal: Int]
        )] = [
            (
                UUID(uuidString: "9a0fffbc-bb02-40ac-834a-d4e339b32574")!,
                .constantine,
                .constantineV85,
                71,
                [
                    .recomp: [2_300, 2_400, 2_450, 2_650, 2_900],
                    .maintain: [2_400, 2_500, 2_550, 2_750, 3_000],
                    .bulk: [2_550, 2_650, 2_700, 2_900, 3_150],
                ],
                [2_400, 2_500, 2_550, 2_750, 3_000],
                [.recomp: 150, .maintain: 150, .bulk: 150],
                [.recomp: 75, .maintain: 80, .bulk: 85]
            ),
            (
                UUID(uuidString: "f1cc8158-0480-47c9-a2f1-bd03890182f9")!,
                .june,
                .juneV84,
                41,
                [
                    .recomp: [2_200, 2_200, 2_200, 2_350, 2_550],
                    .maintain: [2_200, 2_250, 2_300, 2_450, 2_650],
                    .bulk: [2_300, 2_350, 2_400, 2_550, 2_750],
                ],
                [2_200, 2_250, 2_300, 2_450, 2_650],
                [.recomp: 85, .maintain: 85, .bulk: 85],
                [.recomp: 90, .maintain: 92, .bulk: 95]
            ),
        ]

        for fixture in fixtures {
            for (levelIndex, level) in levels.enumerated() {
                for goal in goals {
                    let result = EnergyEngine.targets(
                        profile: profile(
                            userID: fixture.userID,
                            weight: fixture.weight,
                            level: level,
                            goal: goal,
                            persona: fixture.persona,
                            profileKind: .bespoke,
                            protocolID: fixture.protocolID,
                            sex: fixture.persona == .june ? "female" : "male"
                        ),
                        logs: [log(typeID: "strength", kcal: 900)],
                        catalog: [],
                        wearableActiveCalories: 1_100
                    )

                    XCTAssertEqual(
                        result.targetCalories,
                        fixture.calories[goal]?[levelIndex],
                        "\(fixture.persona.rawValue) \(goal.rawValue) \(level.rawValue) calories"
                    )
                    XCTAssertEqual(result.tdee, fixture.maintain[levelIndex])
                    XCTAssertEqual(result.proteinG, fixture.protein[goal])
                    XCTAssertEqual(result.fatG, fixture.fat[goal])
                }
            }
        }
    }

    func testNetBlocksAvoidRestingEnergyDoubleCount() {
        let profile = profile(weight: 70)
        let massage = activity(id: "massage-session", met: 4, input: .count, minutes: 60)
        let market = activity(id: "supermarket-trip", met: 3, input: .count, minutes: 25)
        let steps = activity(id: "incidental-steps", met: 1.2, input: .steps)

        let massageKcal = EnergyEngine.blockCalories(type: massage, quantity: 2, durationMinutes: 60, distanceKM: nil, watchKcal: nil, weightKG: 70)
        let marketKcal = EnergyEngine.blockCalories(type: market, quantity: 1, durationMinutes: 25, distanceKM: nil, watchKcal: nil, weightKG: 70)
        let stepsKcal = EnergyEngine.blockCalories(type: steps, quantity: 8_000, durationMinutes: nil, distanceKM: nil, watchKcal: nil, weightKG: 70)
        let logs = [
            log(typeID: massage.id, kcal: massageKcal),
            log(typeID: market.id, kcal: marketKcal),
            log(typeID: steps.id, kcal: stepsKcal)
        ]
        let result = EnergyEngine.targets(profile: profile, logs: logs, catalog: [massage, market, steps])

        XCTAssertEqual(massageKcal, 392, accuracy: 0.01)
        XCTAssertEqual(marketKcal, 52.5, accuracy: 0.01)
        XCTAssertEqual(stepsKcal, 308, accuracy: 0.01)
        XCTAssertEqual(result.tdee, 2_648)
        XCTAssertEqual(result.estimatedLevel, .moderate, "What the blocks amount to")
        XCTAssertEqual(result.level, .sedentary, "The target still carries the level that was chosen")
    }

    func testDistanceAndDiscountedWatchUseMaximumNotSum() {
        let run = activity(id: "jog-run", met: 7, input: .distance, distanceFactor: 1, supportsWatch: true)
        let result = EnergyEngine.blockCalories(
            type: run,
            quantity: 1,
            durationMinutes: nil,
            distanceKM: 5,
            watchKcal: 420,
            weightKG: 70
        )

        XCTAssertEqual(result, 350, accuracy: 0.001)
    }

    func testWearableActiveEnergySupersedesRatherThanAddsActivityEstimates() {
        let logs = [
            log(typeID: "strength", kcal: 400),
            log(typeID: "walk", kcal: 200),
        ]

        XCTAssertEqual(
            EnergyEngine.resolvedActiveCalories(wearableActiveCalories: 900, logs: logs),
            900
        )
        XCTAssertEqual(
            EnergyEngine.resolvedActiveCalories(wearableActiveCalories: nil, logs: logs),
            600
        )
        XCTAssertEqual(
            EnergyEngine.resolvedActiveCalories(wearableActiveCalories: -20, logs: logs),
            600
        )
    }

    func testLoggedActivityAboveTheWatchFigureIsTheDaysActivityEnergy() {
        let logs = [
            log(typeID: "strength", kcal: 500),
            log(typeID: "walk", kcal: 269),
        ]
        XCTAssertEqual(EnergyEngine.resolvedActiveCalories(wearableActiveCalories: 441, logs: logs), 769)

        let result = EnergyEngine.targets(
            profile: profile(weight: 70, level: .moderate, goal: .maintain, customBMR: 1_683),
            logs: logs,
            catalog: [],
            wearableActiveCalories: 441
        )
        XCTAssertEqual(result.tdee, 2_789, "1,683 x 1.2 resting plus the 769 kcal logged, not the Watch's 441.")
        XCTAssertEqual(
            WearableActivityEngine.resolve(
                persona: .iulian,
                wearable: WearableActivityRecord(
                    date: "2026-08-16", steps: 0, activeCalories: 441, exerciseMinutes: 0,
                    source: "apple_health", updatedAt: "2026-08-16T20:00:00Z"
                ),
                logs: logs
            ).activeCalories,
            769,
            "The figure above the listed blocks is never smaller than the blocks."
        )
    }

    func testTheTargetIsLabelledWithTheLevelThatProducedIt() {
        for level in ActivityLevel.allCases {
            let quick = EnergyEngine.targets(
                profile: profile(weight: 70, level: level, goal: .maintain, customBMR: 1_683), logs: [], catalog: []
            )
            XCTAssertEqual(quick.targetCalories, Int((1_683 * level.multiplier).rounded()))
            XCTAssertEqual(quick.level, level, "\(quick.targetCalories) kcal came from \(level.title)")
            XCTAssertEqual(quick.estimatedLevel, level, "With nothing measured, the day's estimate is the chosen level")
        }

        // The audited screen: Extra active chosen, a 441 kcal day on the Watch, resting energy 1,780.
        let measured = EnergyEngine.targets(
            profile: profile(weight: 80, level: .extra, goal: .maintain, customBMR: 1_780),
            logs: [], catalog: [], wearableActiveCalories: 441
        )
        XCTAssertEqual(measured.targetCalories, 3_382)
        XCTAssertEqual(measured.level, .extra, "The label beside 3,382 kcal names the level that produced it")
        XCTAssertEqual(measured.tdee, 2_577)
        XCTAssertEqual(measured.estimatedLevel, .light, "The day's 2,577 kcal estimate carries its own level")
    }

    func testGenericPreciseTargetsDoNotAddWearableBurnToActivityEstimatesAgain() {
        let result = EnergyEngine.targets(
            profile: profile(
                weight: 70,
                level: .moderate,
                goal: .maintain,
                customBMR: 1_683
            ),
            logs: [
                log(typeID: "strength", kcal: 400),
                log(typeID: "walk", kcal: 200),
            ],
            catalog: [],
            wearableActiveCalories: 900
        )

        /* Two figures on purpose. The target is the plan's, from the chosen level, and never
           chases the day's burn. The other is the day's estimate. Each now carries its own label. */
        XCTAssertEqual(result.tdee, 2_920, "The day's estimate: resting energy plus the Watch's 900 kcal")
        XCTAssertEqual(result.targetCalories, 2_609, "The plan's target: 1,683 kcal at Moderately active")
        XCTAssertEqual(result.level, .moderate)
        XCTAssertEqual(result.proteinG, 133)
        XCTAssertEqual(result.fatG, 80)
        XCTAssertEqual(result.carbsG, 339)
    }

    func testZeroWearableValueCannotEraseValidActivityLogs() {
        let result = EnergyEngine.targets(
            profile: profile(
                weight: 70,
                level: .moderate,
                goal: .maintain,
                customBMR: 1_683
            ),
            logs: [
                log(typeID: "strength", kcal: 400),
                log(typeID: "walk", kcal: 200),
            ],
            catalog: [],
            wearableActiveCalories: 0
        )

        XCTAssertEqual(result.tdee, 2_620)
        XCTAssertEqual(result.targetCalories, 2_609)
        XCTAssertEqual(result.proteinG, 133)
        XCTAssertEqual(result.fatG, 80)
        XCTAssertEqual(result.carbsG, 339)
    }

    func testWearableBurnDoesNotActAsQuickModeCalorieEatBack() {
        let generic = profile(
            weight: 70,
            level: .moderate,
            goal: .maintain,
            customBMR: 1_683
        )
        let withoutWearable = EnergyEngine.targets(
            profile: generic,
            logs: [],
            catalog: []
        )
        let withWearable = EnergyEngine.targets(
            profile: generic,
            logs: [],
            catalog: [],
            wearableActiveCalories: 900
        )

        XCTAssertEqual(withWearable.targetCalories, withoutWearable.targetCalories)
        XCTAssertEqual(withWearable.proteinG, withoutWearable.proteinG)
        XCTAssertEqual(withWearable.fatG, withoutWearable.fatG)
        XCTAssertEqual(withWearable.carbsG, withoutWearable.carbsG)
        XCTAssertGreaterThan(withWearable.tdee, withoutWearable.tdee)
        XCTAssertEqual(withWearable.targetCalories, 2_609)
    }

    func testWearableImportNeverSilentlyChangesAnAuthoredPersonalProtocolMode() {
        XCTAssertFalse(
            WearableActivityEngine.shouldAutomaticallyApplyMode(
                profile: profile(
                    userID: UUID(uuidString: "9a0fffbc-bb02-40ac-834a-d4e339b32574")!,
                    weight: 71,
                    persona: .constantine,
                    profileKind: .bespoke,
                    protocolID: .constantineV85
                ),
                requested: true,
                hasActivityLogs: false
            )
        )
        XCTAssertFalse(
            WearableActivityEngine.shouldAutomaticallyApplyMode(
                profile: profile(
                    userID: UUID(uuidString: "f1cc8158-0480-47c9-a2f1-bd03890182f9")!,
                    weight: 41,
                    persona: .june,
                    profileKind: .bespoke,
                    protocolID: .juneV84,
                    sex: "female"
                ),
                requested: true,
                hasActivityLogs: false
            )
        )
        XCTAssertTrue(
            WearableActivityEngine.shouldAutomaticallyApplyMode(
                profile: profile(weight: 70, persona: .iulian),
                requested: true,
                hasActivityLogs: false
            )
        )
        XCTAssertFalse(
            WearableActivityEngine.shouldAutomaticallyApplyMode(
                profile: profile(weight: 70, persona: .iulian),
                requested: true,
                hasActivityLogs: true
            )
        )
    }

    func testNutritionAssessmentUsesRecordedActivityWithoutChangingJunesTarget() {
        let june = profile(
            userID: UUID(uuidString: "f1cc8158-0480-47c9-a2f1-bd03890182f9")!,
            weight: 41, level: .moderate, goal: .bulk, persona: .june,
            profileKind: .bespoke, protocolID: .juneV84, sex: "female"
        )
        let day = "2026-11-02"
        let settings = UserSettings(
            userID: june.userID, voiceOn: true, ticksOn: true,
            notificationsOn: true, guardianFactor: 0.96,
            addons: ["watch_activity_history": .array([
                WearableActivityRecord(date: "2026-11-01", steps: 7_000, activeCalories: 350,
                    exerciseMinutes: 25, source: "apple_health", updatedAt: "2026-11-01T20:00:00Z").jsonValue,
                WearableActivityRecord(date: day, steps: 8_000, activeCalories: 800,
                    exerciseMinutes: 30, source: "apple_health", updatedAt: "2026-11-02T20:00:00Z").jsonValue,
            ])]
        )
        let ownLog = log(typeID: "walking", kcal: 500, userID: june.userID, date: day)
        var otherOwner = log(typeID: "walking", kcal: 9_000)
        otherOwner.date = day
        var otherDate = ownLog
        otherDate.date = "2026-11-04"
        otherDate.durationMinutes = 200
        let logs = [ownLog, otherOwner, otherDate]
        let activity = NutritionRecordedActivity.resolve(profile: june, settings: settings, logs: logs, date: day)
        XCTAssertEqual(activity.level, .extra)
        XCTAssertEqual(activity.activeCalories, 800, "Wearable active energy already covers the logged effort.")
        XCTAssertEqual(activity.exerciseMinutes, 30)
        XCTAssertEqual(NutritionRecordedActivity.resolve(profile: june, settings: settings, logs: logs,
            date: "2026-11-01").level, .moderate)

        let planned = EnergyEngine.targets(profile: june, logs: [], catalog: [], settings: settings)
        let observed = EnergyEngine.targets(profile: june, logs: [ownLog], catalog: [],
            settings: settings, wearableActiveCalories: activity.activeCalories)
        XCTAssertEqual(planned.level, .moderate, "The authored plan mode remains independently selected.")
        XCTAssertEqual(planned.targetCalories, 2_400)
        XCTAssertEqual(observed.targetCalories, planned.targetCalories, "The label fix must not add calorie eat-back.")

        let foreignSettings = UserSettings(
            userID: UUID(), voiceOn: true, ticksOn: true,
            notificationsOn: true, guardianFactor: 0.96, addons: settings.addons
        )
        let isolated = NutritionRecordedActivity.resolve(profile: june, settings: foreignSettings, logs: logs, date: day)
        XCTAssertEqual(isolated.activeCalories, 500)
        XCTAssertEqual(isolated.level, .moderate)
    }

    func testTheSuggestedLevelIsTheLevelOfTheDaysOwnEstimate() {
        // Resting energy 1,780 kcal, Moderately active chosen.
        let athlete = profile(weight: 80, level: .moderate, goal: .maintain, customBMR: 1_780)
        let day = "2026-11-02"
        func settings(steps: Int, kcal: Int, minutes: Int) -> UserSettings {
            UserSettings(
                userID: athlete.userID, voiceOn: true, ticksOn: true, notificationsOn: true, guardianFactor: 0.96,
                addons: ["watch_activity_history": .array([WearableActivityRecord(
                    date: day, steps: steps, activeCalories: kcal, exerciseMinutes: minutes,
                    source: "apple_health", updatedAt: "\(day)T20:00:00Z"
                ).jsonValue])]
            )
        }
        func recorded(_ settings: UserSettings) -> WearableActivityEngine.Resolution {
            NutritionRecordedActivity.resolve(profile: athlete, settings: settings, logs: [], date: day)
        }

        // A long walk: 125 exercise minutes and 11,203 steps, 441 kcal on the Watch.
        let walk = settings(steps: 11_203, kcal: 441, minutes: 125)
        let estimate = EnergyEngine.targets(profile: athlete, logs: [], catalog: [], settings: walk, wearableActiveCalories: 441)
        XCTAssertEqual(estimate.tdee, 2_577)
        XCTAssertEqual(recorded(walk).level, .light, "A 2,577 kcal day is Lightly active, whatever the minute count says")
        XCTAssertEqual(
            NutritionRecordedActivity.suggestion(profile: athlete, settings: walk, logs: [], date: day), .light
        )

        // Whatever the day measures, the suggestion is the level of the estimate on the same screen.
        for kcal in stride(from: 20, through: 1_600, by: 20) {
            let measured = settings(steps: 11_203, kcal: kcal, minutes: 125)
            XCTAssertEqual(
                recorded(measured).level,
                EnergyEngine.targets(
                    profile: athlete, logs: [], catalog: [], settings: measured, wearableActiveCalories: kcal
                ).estimatedLevel,
                "\(kcal) kcal"
            )
        }

        // Without an energy figure, steps and minutes are the only evidence there is.
        XCTAssertEqual(recorded(settings(steps: 8_000, kcal: 0, minutes: 0)).level, .moderate)

        // Nothing to suggest when the day agrees with the choice, or has nothing on it.
        XCTAssertNil(NutritionRecordedActivity.suggestion(
            profile: athlete, settings: settings(steps: 9_000, kcal: 700, minutes: 40), logs: [], date: day
        ), "700 kcal is a Moderately active day, which is already chosen")
        XCTAssertNil(NutritionRecordedActivity.suggestion(profile: athlete, settings: walk, logs: [], date: "2026-11-03"))
    }

    func testWearableTargetEnergyIsIsolatedByOwnerAndDate() {
        let ownerID = UUID()
        let settings = UserSettings(
            userID: ownerID,
            voiceOn: true,
            ticksOn: true,
            notificationsOn: true,
            guardianFactor: 0.96,
            addons: [
                "watch_activity_history": .array([
                    WearableActivityRecord(
                        date: "2026-08-29",
                        steps: 8_000,
                        activeCalories: 640,
                        exerciseMinutes: 55,
                        source: "apple_health",
                        updatedAt: "2026-08-29T20:00:00Z"
                    ).jsonValue,
                    WearableActivityRecord(
                        date: "2026-08-30",
                        steps: 4_000,
                        activeCalories: 320,
                        exerciseMinutes: 25,
                        source: "apple_health",
                        updatedAt: "2026-08-30T12:00:00Z"
                    ).jsonValue,
                ])
            ]
        )

        XCTAssertEqual(
            WearableActivityRecord.activeCalories(
                on: "2026-08-29",
                settings: settings,
                ownerID: ownerID
            ),
            640
        )
        XCTAssertNil(
            WearableActivityRecord.activeCalories(
                on: "2026-08-29",
                settings: settings,
                ownerID: UUID()
            )
        )
        XCTAssertNil(
            WearableActivityRecord.activeCalories(
                on: "2026-08-31",
                settings: settings,
                ownerID: ownerID
            )
        )
    }

    func testChampionshipWorkloadMapsToExtraActive() {
        let profile = profile(weight: 70)
        let filming = activity(id: "gimbal-filming", met: 3.2, input: .duration)
        let travel = activity(id: "travel-day", met: 2.5, input: .duration)
        let filmingKcal = EnergyEngine.blockCalories(type: filming, quantity: 1, durationMinutes: 480, distanceKM: nil, watchKcal: nil, weightKG: 70)
        let travelKcal = EnergyEngine.blockCalories(type: travel, quantity: 1, durationMinutes: 120, distanceKM: nil, watchKcal: nil, weightKG: 70)
        let result = EnergyEngine.targets(
            profile: profile,
            logs: [log(typeID: filming.id, kcal: filmingKcal), log(typeID: travel.id, kcal: travelKcal)],
            catalog: [filming, travel]
        )

        XCTAssertEqual(result.estimatedLevel, .extra)
        XCTAssertGreaterThanOrEqual(result.pal, 2)
    }

    func testGoalChangeRecalculatesEveryMacroAndEnergyStillBalances() {
        let recomp = EnergyEngine.targets(profile: profile(weight: 70, level: .moderate, goal: .recomp), logs: [], catalog: [])
        let maintain = EnergyEngine.targets(profile: profile(weight: 70, level: .moderate, goal: .maintain), logs: [], catalog: [])
        let bulk = EnergyEngine.targets(profile: profile(weight: 70, level: .moderate, goal: .bulk), logs: [], catalog: [])

        XCTAssertGreaterThan(recomp.proteinG, maintain.proteinG)
        XCTAssertGreaterThan(maintain.proteinG, bulk.proteinG)
        XCTAssertLessThan(recomp.fatG, maintain.fatG)
        XCTAssertLessThan(maintain.fatG, bulk.fatG)
        XCTAssertLessThan(recomp.carbsG, maintain.carbsG)
        XCTAssertLessThan(maintain.carbsG, bulk.carbsG)

        for target in [recomp, maintain, bulk] {
            let macroCalories = target.proteinG * 4 + target.fatG * 9 + target.carbsG * 4
            XCTAssertLessThanOrEqual(abs(macroCalories - target.targetCalories), 3)
        }
    }

    func testQuestionnaireGoalsResolveThreePlanAwareEnergyChoices() {
        let expected: [String: [String]] = [
            "rebuild": ["Light balance", "Balanced fitness", "Fuel progress"],
            "muscle": ["Lean recomp", "Maintain", "Lean bulk"],
            "fat_loss": ["Accelerated cut", "Steady cut", "Gentle cut"],
            "strength": ["Strength recomp", "Strength base", "Power surplus"],
            "endurance": ["Light fuel", "Balanced fuel", "High-volume fuel"],
        ]

        for (trainingGoal, labels) in expected {
            let presets = NutritionGoalPolicy.presets(
                context: .init(trainingGoal: trainingGoal, planWeeks: 12)
            )
            XCTAssertEqual(presets.map(\.label), labels)
            XCTAssertEqual(presets.map(\.goal), [.recomp, .maintain, .bulk])
            XCTAssertTrue(presets.allSatisfy { $0.explanation.count > 20 })
            XCTAssertTrue(presets.allSatisfy { $0.caution.count > 20 })
        }
    }

    func testGoalContextTrimsWhitespaceBeforeNormalization() {
        XCTAssertEqual(NutritionGoalPolicy.normalizedTrainingGoal(" muscle \n"), "muscle")
        XCTAssertEqual(NutritionGoalPolicy.normalizedTrainingGoal(" FAT_LOSS "), "fat_loss")
        XCTAssertEqual(NutritionGoalPolicy.normalizedTrainingGoal(" general\t"), "rebuild")
    }

    func testGenericLeanRecompMaintainAndLeanBulkUseBoundedEvidenceBasedSeeds() {
        let bmr = 1_683.0
        let tdee = 1_870.0

        XCTAssertEqual(
            EnergyEngine.targetCalories(bmr: bmr, tdee: tdee, goal: .recomp),
            1_683
        )
        XCTAssertEqual(
            EnergyEngine.targetCalories(bmr: bmr, tdee: tdee, goal: .maintain),
            1_870
        )
        XCTAssertEqual(
            EnergyEngine.targetCalories(bmr: bmr, tdee: tdee, goal: .bulk),
            1_964
        )
    }

    func testMacroAllocationNeverPublishesMoreEnergyThanTheCalorieTarget() {
        let result = EnergyEngine.targets(
            profile: profile(
                weight: 160,
                level: .sedentary,
                goal: .maintain,
                bodyFatPercent: nil,
                bodyFatSource: nil,
                customBMR: 800,
                heightCM: 165
            ),
            logs: [],
            catalog: []
        )

        XCTAssertEqual(result.proteinG, 0)
        XCTAssertEqual(result.fatG, 0)
        XCTAssertEqual(result.carbsG, 0)
        XCTAssertTrue(result.requiresReview)
        XCTAssertTrue(result.reviewReasons.contains(.macroEnergyConflict))
        XCTAssertFalse(result.isPublishable)
    }

    func testRestingEnergyAndTargetProvenanceStayExplicit() {
        let ownerID = UUID()
        let base = profile(
            userID: ownerID,
            weight: 70,
            level: .moderate,
            goal: .maintain,
            bodyFatPercent: nil,
            bodyFatSource: nil,
            customBMR: nil
        )
        let measuredSettings = UserSettings(
            userID: ownerID,
            voiceOn: true,
            ticksOn: true,
            notificationsOn: true,
            guardianFactor: 0.96,
            addons: [
                "custom_bmr": .number(1_683),
                "custom_bmr_source": .string("indirect_calorimetry"),
            ]
        )

        let measured = EnergyEngine.targets(
            profile: base,
            logs: [],
            catalog: [],
            settings: measuredSettings
        )
        XCTAssertEqual(measured.restingEnergyProvenance, .indirectCalorimetry)
        XCTAssertEqual(measured.targetProvenance, .calculatedEstimate)

        let dexaReportSettings = UserSettings(
            userID: ownerID,
            voiceOn: true,
            ticksOn: true,
            notificationsOn: true,
            guardianFactor: 0.96,
            addons: [
                "custom_bmr": .number(1_683),
                "custom_bmr_source": .string("dexa_report_estimate"),
            ]
        )
        let dexaReport = EnergyEngine.targets(
            profile: base,
            logs: [],
            catalog: [],
            settings: dexaReportSettings
        )
        XCTAssertNotEqual(dexaReport.bmr, 1_683)
        XCTAssertEqual(dexaReport.restingEnergyProvenance, .mifflinEstimate)
        XCTAssertTrue(dexaReport.reviewReasons.contains(.dexaEstimatedBMRStored))

        var legacy = base
        legacy.customBMR = 1_683
        let legacyResult = EnergyEngine.targets(profile: legacy, logs: [], catalog: [])
        XCTAssertEqual(legacyResult.restingEnergyProvenance, .legacyUserEntered)
        XCTAssertTrue(legacyResult.reviewReasons.contains(.legacyBMRNeedsReview))

        let bodyComposition = EnergyEngine.targets(
            profile: profile(weight: 70, bodyFatPercent: 20, bodyFatSource: .dexa),
            logs: [],
            catalog: []
        )
        XCTAssertEqual(bodyComposition.restingEnergyProvenance, .bodyCompositionEstimate)

        let equation = EnergyEngine.targets(profile: base, logs: [], catalog: [])
        XCTAssertEqual(equation.restingEnergyProvenance, .mifflinEstimate)
    }

    func testUnderNineteenProfileIsFlaggedForProfessionalReview() {
        let result = EnergyEngine.targets(
            profile: profile(
                weight: 65,
                level: .moderate,
                goal: .recomp,
                bodyFatPercent: nil,
                bodyFatSource: nil,
                heightCM: 172,
                birthdate: "2010-01-01"
            ),
            logs: [],
            catalog: []
        )

        XCTAssertTrue(result.requiresReview)
        XCTAssertTrue(result.reviewReasons.contains(.underNineteen))
        XCTAssertFalse(result.isPublishable)
        XCTAssertEqual(result.targetCalories, 0)
        XCTAssertEqual(result.proteinG, 0)
        XCTAssertEqual(result.fatG, 0)
        XCTAssertEqual(result.carbsG, 0)
    }

    func testImpossibleAndFutureBirthdatesFailAsInvalidRatherThanProducingTargets() {
        for birthdate in ["1990-02-31", "2030-01-01"] {
            let result = EnergyEngine.targets(
                profile: profile(
                    weight: 70,
                    level: .moderate,
                    goal: .maintain,
                    bodyFatPercent: nil,
                    bodyFatSource: nil,
                    birthdate: birthdate
                ),
                logs: [],
                catalog: []
            )

            XCTAssertFalse(result.isPublishable, birthdate)
            XCTAssertTrue(result.reviewReasons.contains(.invalidBirthdate), birthdate)
            XCTAssertEqual(result.targetCalories, 0, birthdate)
        }
    }

    func testImplausibleGenericDemographicsFailClosed() {
        let result = EnergyEngine.targets(
            profile: profile(
                weight: 70,
                level: .moderate,
                goal: .maintain,
                sex: "unspecified",
                bodyFatPercent: nil,
                bodyFatSource: nil
            ),
            logs: [],
            catalog: []
        )

        XCTAssertFalse(result.isPublishable)
        XCTAssertTrue(result.reviewReasons.contains(.implausibleDemographics))
        XCTAssertEqual(result.targetCalories, 0)
        XCTAssertEqual(result.proteinG, 0)
        XCTAssertEqual(result.fatG, 0)
        XCTAssertEqual(result.carbsG, 0)
    }

    func testNonFiniteGenericInputsFailClosedWithoutIntegerConversionTrap() {
        let invalidWeight = EnergyEngine.targets(
            profile: profile(
                weight: .nan,
                level: .moderate,
                goal: .maintain,
                bodyFatPercent: nil,
                bodyFatSource: nil
            ),
            logs: [],
            catalog: []
        )
        let invalidRestingEnergy = EnergyEngine.targets(
            profile: profile(
                weight: 70,
                level: .moderate,
                goal: .maintain,
                bodyFatPercent: nil,
                bodyFatSource: nil,
                customBMR: .infinity
            ),
            logs: [],
            catalog: []
        )

        XCTAssertFalse(invalidWeight.isPublishable)
        XCTAssertTrue(invalidWeight.reviewReasons.contains(.implausibleDemographics))
        XCTAssertEqual(invalidWeight.targetCalories, 0)
        XCTAssertFalse(invalidRestingEnergy.isPublishable)
        XCTAssertTrue(invalidRestingEnergy.reviewReasons.contains(.implausibleBMR))
        XCTAssertGreaterThan(invalidRestingEnergy.bmr, 0)
        XCTAssertEqual(invalidRestingEnergy.targetCalories, 0)
    }

    func testFormulaRestingEnergyOutsideSupportedRangeFailsClosed() {
        let low = EnergyEngine.targets(
            profile: profile(
                weight: 30,
                level: .sedentary,
                goal: .recomp,
                sex: "female",
                bodyFatPercent: nil,
                bodyFatSource: nil,
                heightCM: 120,
                birthdate: "1950-01-01"
            ),
            logs: [],
            catalog: []
        )
        let high = EnergyEngine.targets(
            profile: profile(
                weight: 300,
                level: .sedentary,
                goal: .maintain,
                bodyFatPercent: nil,
                bodyFatSource: nil,
                heightCM: 230,
                birthdate: "2000-01-01"
            ),
            logs: [],
            catalog: []
        )

        for result in [low, high] {
            XCTAssertFalse(result.isPublishable)
            XCTAssertTrue(result.reviewReasons.contains(.implausibleBMR))
            XCTAssertEqual(result.targetCalories, 0)
            XCTAssertEqual(result.proteinG, 0)
            XCTAssertEqual(result.fatG, 0)
            XCTAssertEqual(result.carbsG, 0)
        }
        XCTAssertEqual(
            EnergyEngine.targetCalories(bmr: 799, tdee: 1_200, goal: .maintain),
            0
        )
        XCTAssertEqual(
            EnergyEngine.targetCalories(bmr: 4_001, tdee: 4_800, goal: .maintain),
            0
        )
    }

    func testMalformedBespokeReferenceDataKeepsAuthoredTargetsFiniteAndReviewable() {
        let result = EnergyEngine.targets(
            profile: profile(
                userID: UUID(uuidString: "9a0fffbc-bb02-40ac-834a-d4e339b32574")!,
                weight: .nan,
                level: .moderate,
                goal: .recomp,
                persona: .constantine,
                profileKind: .bespoke,
                protocolID: .constantineV85,
                bodyFatPercent: 22.5,
                bodyFatSource: .dexa,
                heightCM: 177,
                birthdate: "malformed"
            ),
            logs: [],
            catalog: []
        )

        XCTAssertEqual(result.targetCalories, 2_450)
        XCTAssertEqual(result.tdee, 2_550)
        XCTAssertEqual(result.proteinG, 150)
        XCTAssertEqual(result.fatG, 75)
        XCTAssertEqual(result.carbsG, 293)
        XCTAssertEqual(result.bmr, 0)
        XCTAssertTrue(result.requiresReview)
        XCTAssertTrue(result.reviewReasons.contains(.invalidBirthdate))
        XCTAssertTrue(result.reviewReasons.contains(.implausibleDemographics))
        XCTAssertTrue(result.isPublishable)
        XCTAssertTrue(result.pal.isFinite)

        let lowReference = EnergyEngine.targets(
            profile: profile(
                userID: UUID(uuidString: "9a0fffbc-bb02-40ac-834a-d4e339b32574")!,
                weight: 30,
                level: .moderate,
                goal: .recomp,
                persona: .constantine,
                profileKind: .bespoke,
                protocolID: .constantineV85,
                sex: "male",
                bodyFatPercent: nil,
                bodyFatSource: nil,
                heightCM: 120,
                birthdate: "1950-01-01"
            ),
            logs: [],
            catalog: []
        )
        let oversizedReference = EnergyEngine.targets(
            profile: profile(
                userID: UUID(uuidString: "9a0fffbc-bb02-40ac-834a-d4e339b32574")!,
                weight: 1e300,
                level: .moderate,
                goal: .recomp,
                persona: .constantine,
                profileKind: .bespoke,
                protocolID: .constantineV85,
                bodyFatPercent: nil,
                bodyFatSource: nil
            ),
            logs: [],
            catalog: []
        )

        for unsafeReference in [lowReference, oversizedReference] {
            XCTAssertEqual(unsafeReference.targetCalories, 2_450)
            XCTAssertEqual(unsafeReference.proteinG, 150)
            XCTAssertEqual(unsafeReference.fatG, 75)
            XCTAssertEqual(unsafeReference.carbsG, 293)
            XCTAssertEqual(unsafeReference.bmr, 0)
            XCTAssertTrue(unsafeReference.reviewReasons.contains(.implausibleBMR))
            XCTAssertTrue(unsafeReference.requiresReview)
            XCTAssertTrue(unsafeReference.isPublishable)
            XCTAssertTrue(unsafeReference.pal.isFinite)
        }
    }

    func testZeroEnergyLogDoesNotSwitchTheTargetIntoPreciseMode() {
        let athlete = profile(
            weight: 70,
            level: .moderate,
            goal: .maintain,
            bodyFatPercent: nil,
            bodyFatSource: nil,
            customBMR: 1_683
        )
        let quick = EnergyEngine.targets(profile: athlete, logs: [], catalog: [])
        let incomplete = EnergyEngine.targets(
            profile: athlete,
            logs: [log(typeID: "incomplete", kcal: 0)],
            catalog: []
        )

        XCTAssertEqual(incomplete.tdee, quick.tdee)
        XCTAssertEqual(incomplete.targetCalories, quick.targetCalories)
        XCTAssertEqual(incomplete.level, quick.level)
    }

    func testShortFatLossPlanStaysBoundedAndFeedsTheEnergyEngine() {
        let fourWeek = NutritionGoalPolicy.presets(
            context: .init(trainingGoal: "fat_loss", planWeeks: 4)
        )
        let sixMonth = NutritionGoalPolicy.presets(
            context: .init(trainingGoal: "fat_loss", planWeeks: 26)
        )
        XCTAssertEqual(fourWeek[0].factor, 0.80, accuracy: 0.0001)
        XCTAssertEqual(sixMonth[0].factor, 0.86, accuracy: 0.0001)
        XCTAssertTrue(fourWeek.allSatisfy { $0.factor >= 0.80 && $0.factor < 1 })

        let context = NutritionPlanContext(trainingGoal: "fat_loss", planWeeks: 8)
        let result = EnergyEngine.targets(
            profile: profile(weight: 80, level: .moderate, goal: .maintain),
            logs: [],
            catalog: [],
            planContext: context
        )
        let factor = NutritionGoalPolicy.presets(context: context)[1].factor
        XCTAssertEqual(
            result.targetCalories,
            Int((Double(result.tdee) * factor).rounded())
        )
        XCTAssertEqual(NutritionGoalPolicy.recommendedGoal(for: "fat_loss"), .maintain)
        XCTAssertEqual(NutritionGoalPolicy.recommendedGoal(for: "muscle"), .bulk)
    }

    func testEveryFatLossPresetEatsLikeADeficitAndNeverBelowMaintain() {
        func athlete(_ goal: Goal) -> Profile {
            profile(weight: 80, level: .moderate, goal: goal, bodyFatPercent: nil, bodyFatSource: nil)
        }
        let maintain = EnergyEngine.targets(profile: athlete(.maintain), logs: [], catalog: [])
        XCTAssertEqual(maintain.proteinG, 152)

        let cut = NutritionPlanContext(trainingGoal: "fat_loss", planWeeks: 12)
        for preset in NutritionGoalPolicy.presets(context: cut) {
            XCTAssertEqual(preset.energyGoal, .recomp, "\(preset.label) is a deficit whatever slot it sits in")
            let result = EnergyEngine.targets(profile: athlete(preset.goal), logs: [], catalog: [], planContext: cut)
            XCTAssertTrue(result.isPublishable, preset.label)
            XCTAssertEqual(result.proteinG, 168, "\(preset.label): 2.1 g per kg, the deficit rule")
            XCTAssertGreaterThanOrEqual(result.proteinG, maintain.proteinG, preset.label)

            let scored = FitnessBrainTargets.computeTargets(
                FBProfile(
                    userID: UUID().uuidString, persona: .iulian, sex: "male", weightKG: 80, bodyFatPct: nil,
                    customBMR: nil, heightCM: 175, birthdate: "1990-01-01", activityLevel: .moderate,
                    goal: FBGoal(rawValue: preset.goal.rawValue)!, baselineDate: "2026-01-01"
                ),
                asOf: Date().apexDateKey, trainingGoal: "fat_loss", planWeeks: 12
            )
            XCTAssertEqual(Int(scored.proteinG), result.proteinG, "\(preset.label): the Avatar grades against the target on screen")
            XCTAssertEqual(Int(scored.fatG), result.fatG, preset.label)
            XCTAssertEqual(Int(scored.carbsG), result.carbsG, preset.label)
        }

        // Outside a fat-loss plan each slot already is what its name says.
        for context in [nil, "muscle", "strength", "endurance", "rebuild"].map({
            $0.map { NutritionPlanContext(trainingGoal: $0, planWeeks: 12) }
        }) {
            XCTAssertEqual(NutritionGoalPolicy.presets(context: context).map(\.energyGoal), [.recomp, .maintain, .bulk])
        }
    }

    /// Website twin: 'nobody underweight is asked to eat below what they burn, whichever figure is read'.
    func testNobodyUnderweightIsAskedToEatBelowWhatTheyBurn() throws {
        func scored(_ person: Profile, _ plan: NutritionPlanContext?) throws -> FBTargets {
            FitnessBrainTargets.computeTargets(
                FBProfile(userID: person.userID.uuidString, persona: .iulian, sex: person.sex, weightKG: person.weightKG,
                          bodyFatPct: nil, customBMR: nil, heightCM: person.heightCM, birthdate: person.birthdate,
                          activityLevel: .moderate, goal: try XCTUnwrap(FBGoal(rawValue: person.goal.rawValue)), baselineDate: ""),
                asOf: Date().apexDateKey, trainingGoal: plan?.trainingGoal, planWeeks: plan?.planWeeks
            )
        }
        func person(_ weight: Double, _ goal: Goal) -> Profile {
            profile(weight: weight, level: .moderate, goal: goal, sex: "female", bodyFatPercent: nil, bodyFatSource: nil)
        }
        let plans = [nil, NutritionPlanContext(trainingGoal: "rebuild", planWeeks: 12), NutritionPlanContext(trainingGoal: "muscle", planWeeks: 12)]
            + [4, 8, 12, 26].map { NutritionPlanContext(trainingGoal: "fat_loss", planWeeks: $0) }
        for plan in plans {
            let maintenance = EnergyEngine.targets(profile: person(45, .maintain), logs: [], catalog: [])
            for goal in [Goal.recomp, .maintain, .bulk] {
                let thin = person(45, goal)
                let chosen = NutritionGoalPolicy.preset(for: goal, context: plan)
                let targets = EnergyEngine.targets(profile: thin, logs: [], catalog: [], planContext: plan)
                let label = "\(plan?.trainingGoal ?? "no plan") \(plan?.planWeeks ?? 0) \(goal)"
                if chosen.factor < 1 {
                    XCTAssertEqual(
                        [targets.targetCalories, targets.proteinG, targets.fatG, targets.carbsG],
                        [maintenance.tdee, maintenance.proteinG, maintenance.fatG, maintenance.carbsG], label
                    )
                    XCTAssertEqual(targets.calorieNotes, [.lowBodyWeight], label)
                } else {
                    XCTAssertEqual(Double(targets.targetCalories), Double(targets.tdee) * chosen.factor, accuracy: 1, label)
                    XCTAssertEqual(targets.calorieNotes, [], label)
                }
                XCTAssertEqual(Double(targets.targetCalories), try scored(thin, plan).kcal, accuracy: 2, "The Avatar agrees: " + label)
                // The choice in a goal picker and in the plan briefing promises what the target does.
                XCTAssertEqual(chosen.applied(to: thin, settings: nil).factor, max(1, chosen.factor), label)
            }
        }
        // 18.4 against 18.5: the usual target returns by itself.
        let heightSquared = 1.75 * 1.75
        for (index, note) in [(18.4, [NutritionReviewReason.lowBodyWeight]), (18.5, []), (22, [])] {
            let targets = EnergyEngine.targets(profile: person(index * heightSquared, .recomp), logs: [], catalog: [])
            XCTAssertEqual(targets.calorieNotes, note, "\(index)")
            XCTAssertEqual(targets.targetCalories < targets.tdee, note.isEmpty, "\(index)")
        }
        // Logged activity describes the day and leaves the held target where it is.
        let active = EnergyEngine.targets(profile: person(45, .recomp), logs: [log(typeID: "walk", kcal: 400)], catalog: [])
        XCTAssertEqual(active.targetCalories, EnergyEngine.targets(profile: person(45, .maintain), logs: [], catalog: []).tdee)
    }

    /// Website twin: 'every limit on the target is said directly under the calorie number'.
    func testEveryLimitOnTheTargetIsExplainedAndAsksForNoReview() {
        let born = "\(Calendar(identifier: .gregorian).component(.year, from: Date()) - 40)-01-01"
        let cut = NutritionPlanContext(trainingGoal: "fat_loss", planWeeks: 4)
        func woman(_ weight: Double, height: Double, birthdate: String, bmr: Double? = nil) -> Profile {
            profile(weight: weight, goal: .recomp, sex: "female", bodyFatPercent: nil, bodyFatSource: nil,
                    customBMR: bmr, heightCM: height, birthdate: birthdate)
        }
        let small = woman(45, height: 150, birthdate: born)
        let lifted = EnergyEngine.targets(profile: small, logs: [], catalog: [], planContext: cut)
        XCTAssertEqual([lifted.tdee, lifted.targetCalories], [1_232, 1_200], "985 kcal before")
        XCTAssertEqual(lifted.calorieNotes, [.lowCalorieTarget])
        XCTAssertFalse(lifted.requiresReview)
        // Every choice in the picker promises the same number, 3 % below what she burns.
        for preset in NutritionGoalPolicy.presets(context: cut).map({ $0.applied(to: small, settings: nil) }) {
            XCTAssertEqual((1_232 * preset.factor).rounded(), 1_200, preset.label)
            XCTAssertEqual(preset.explanation, NutritionReviewReason.lowCalorieTarget.message)
            XCTAssertEqual(preset.energyGoal, .recomp)
        }
        // The stop is above what this body burns. Eating more than that is no muscle gain.
        let lowBurn = NutritionGoalPolicy.preset(for: .recomp, context: cut)
            .applied(to: woman(50, height: 150, birthdate: born, bmr: 900), settings: nil)
        XCTAssertGreaterThan(lowBurn.factor, 1)
        XCTAssertEqual(lowBurn.energyGoal, .maintain)

        let large = EnergyEngine.targets(profile: woman(95, height: 165, birthdate: "1966-01-01", bmr: 1_520), logs: [], catalog: [], planContext: cut)
        XCTAssertEqual([large.targetCalories, large.proteinG, large.fatG, large.carbsG], [1_459, 128, 67, 86], "171 g protein before")
        XCTAssertEqual(large.calorieNotes, [.proteinLimit])
        XCTAssertFalse(large.reviewReasons.contains(.lowCalorieTarget))
    }

    /// Website twin: 'an authored protocol keeps its own figures at any weight'.
    func testAnAuthoredProtocolKeepsItsOwnFiguresAtAnyWeight() throws {
        let id = try XCTUnwrap(UUID(uuidString: "9a0fffbc-bb02-40ac-834a-d4e339b32574"))
        func constantine(_ weight: Double) -> Profile {
            profile(userID: id, weight: weight, level: .moderate, goal: .recomp, persona: .constantine,
                    profileKind: .bespoke, protocolID: .constantineV85)
        }
        XCTAssertTrue(EnergyEngine.usesPersonalProtocol(constantine(45)))
        let light = EnergyEngine.targets(profile: constantine(45), logs: [], catalog: [])
        let usual = EnergyEngine.targets(profile: constantine(70), logs: [], catalog: [])
        XCTAssertEqual([light.targetCalories, light.proteinG, light.fatG, light.carbsG],
                       [usual.targetCalories, usual.proteinG, usual.fatG, usual.carbsG])
        XCTAssertFalse(light.calorieNotes.contains(.lowBodyWeight))
        let preset = NutritionGoalPolicy.preset(for: .recomp, context: nil)
        XCTAssertEqual(preset.applied(to: constantine(45), settings: nil), preset)
    }

    func testMacroPolicyMatchesCrossClientLiteralFixtures() {
        XCTAssertEqual(
            EnergyEngine.macroTargets(
                weightKG: 70, level: .moderate, goal: .recomp, targetCalories: 2_200
            ),
            .init(proteinG: 147, fatG: 61, carbsG: 265)
        )
        XCTAssertEqual(
            EnergyEngine.macroTargets(
                weightKG: 70, level: .moderate, goal: .maintain, targetCalories: 2_400
            ),
            .init(proteinG: 133, fatG: 73, carbsG: 302)
        )
        XCTAssertEqual(
            EnergyEngine.macroTargets(
                weightKG: 70, level: .moderate, goal: .bulk, targetCalories: 2_600
            ),
            .init(proteinG: 126, fatG: 81, carbsG: 341)
        )
    }

    // MARK: Weekly calibration samples

    private func calibrationNow() -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 9, day: 20, hour: 12))!
    }

    /// Fourteen closed days ending yesterday. Each takes its weight, intake and how many meals were logged.
    private func fortnight(
        owner: UUID,
        weight: (Int) -> Double?,
        intake: Int = 2_600,
        meals: Int = 3
    ) -> DashboardData {
        var data = DashboardData()
        data.profile = profile(userID: owner, weight: 81, level: .moderate, goal: .maintain)
        for offset in -14 ... -1 {
            let day = Calendar.current.date(byAdding: .day, value: offset, to: calibrationNow())!.apexDateKey
            data.dailyLogs.append(DailyLog(
                id: UUID(), userID: owner, date: day, kcal: intake, proteinG: 150, fatG: 80, carbsG: 300, waterL: 0,
                estimatedTDEE: 2_600, computedPAL: 1.5, activityMode: "precise", weightKG: weight(offset),
                nutritionSource: "structured"
            ))
            for _ in 0..<meals {
                data.loggedMeals.append(LoggedMeal(
                    id: UUID(), userID: owner, localDate: day, mealSlot: "lunch", displayName: "Meal",
                    sourcePresetID: nil, sourcePlannedMealID: nil, loggedAt: "\(day)T12:00:00Z",
                    clientIdempotencyKey: UUID().uuidString, loggedAs: "manual",
                    totalKcal: Double(intake) / Double(meals), totalProteinG: 50, totalCarbsG: 100, totalFatG: 27
                ))
            }
        }
        return data
    }

    private func calibration(_ data: DashboardData) -> EnergyEngine.WeeklyCalibration? {
        EnergyEngine.weeklyCalibration(profile: data.profile!, data: data, now: calibrationNow())
    }

    func testCalibrationDoesNotLearnFromPartlyLoggedDays() {
        // One 1,400 kcal meal a day against a 2,600 kcal estimate is an unfinished diary, not a fortnight of starving.
        let partial = fortnight(owner: UUID(), weight: { _ in 80 }, intake: 1_400, meals: 1)
        XCTAssertNil(calibration(partial), "Nothing to learn: no day was fully logged")
    }

    func testCalibrationDoesNotReadACopiedProfileWeightAsAWeighIn() {
        // One real 82 kg weigh-in among days that carry the 81 kg profile weight, copied on when each was finalised.
        let copied = fortnight(owner: UUID(), weight: { $0 == -13 ? 82 : 81 })
        XCTAssertNil(calibration(copied), "A weight nobody measured is not a kilogram lost")
    }

    func testCalibrationStillLearnsFromFullyLoggedDaysWithRealWeighIns() throws {
        let owner = UUID()
        // A steady 80 kg on the scale while eating 2,300 kcal a day: the 2,600 kcal estimate runs high.
        var honest = fortnight(owner: owner, weight: { _ in 80 }, intake: 2_300)
        let result = try XCTUnwrap(calibration(honest))
        XCTAssertEqual(result.sampleDays, 14, "Every closed day of the fortnight, and not today")
        XCTAssertEqual(result.predictedTDEE, 2_600)
        XCTAssertEqual(result.observedTDEE, 2_300)
        XCTAssertEqual(
            result.nextK,
            EnergyEngine.calibratedK(
                currentK: 1, meanDailyIntake: 2_300, predictedDailyTDEE: 2_600,
                startingEMAWeight: 80, endingEMAWeight: 80, elapsedDays: 13
            ),
            accuracy: 1e-9
        )

        // Today is still open: a morning with breakfast only changes nothing.
        let today = calibrationNow().apexDateKey
        honest.dailyLogs.append(DailyLog(
            id: UUID(), userID: owner, date: today, kcal: 400, proteinG: 20, fatG: 10, carbsG: 50, waterL: 0,
            estimatedTDEE: 2_600, computedPAL: 1.5, activityMode: "precise", weightKG: 79.3,
            nutritionSource: "structured"
        ))
        XCTAssertEqual(calibration(honest), result)
    }

    func testCalibrationNeverSamplesAnotherAccountsRows() {
        // A fortnight that would calibrate, cached beside an account that logged nothing.
        var cached = fortnight(owner: UUID(), weight: { _ in 80 }, intake: 2_300)
        XCTAssertNotNil(calibration(cached))
        cached.profile = profile(userID: UUID(), weight: 81, level: .moderate, goal: .maintain)
        XCTAssertNil(calibration(cached), "Another account's days and weigh-ins teach this one nothing")
    }

    func testCalibrationNudgesUpwardAndClamps() {
        let next = EnergyEngine.calibratedK(
            currentK: 1,
            meanDailyIntake: 2_300,
            predictedDailyTDEE: 2_100,
            startingEMAWeight: 70,
            endingEMAWeight: 70,
            elapsedDays: 13
        )
        XCTAssertEqual(next, 1.0190476, accuracy: 0.00001)

        let clamped = EnergyEngine.calibratedK(
            currentK: 1.14,
            meanDailyIntake: 4_000,
            predictedDailyTDEE: 1_800,
            startingEMAWeight: 70,
            endingEMAWeight: 70,
            elapsedDays: 13
        )
        XCTAssertEqual(clamped, 1.15, accuracy: 0.00001)
    }

    func testSameCatalogBlockUsesViewingUsersWeight() {
        let massage = activity(id: "massage-session", met: 4, input: .count, minutes: 60)
        let at70 = EnergyEngine.blockCalories(type: massage, quantity: 1, durationMinutes: 60, distanceKM: nil, watchKcal: nil, weightKG: 70)
        let at58 = EnergyEngine.blockCalories(type: massage, quantity: 1, durationMinutes: 60, distanceKM: nil, watchKcal: nil, weightKG: 58)

        XCTAssertEqual(at70, 196, accuracy: 0.001)
        XCTAssertEqual(at58, 162.4, accuracy: 0.001)
        XCTAssertNotEqual(at70, at58)
    }

    func testUserFacingActivityTargetsFilterLogsByOwnerAndDate() throws {
        let nativeRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let boundaries: [(path: String, start: String, end: String)] = [
            (
                "APEX/Features/Nutrition/NutritionView.swift",
                "private var dayActivities: [ActivityLog]",
                "private var dayWearableActiveCalories"
            ),
            (
                "APEX/Features/Nutrition/NutritionView.swift",
                "private var yesterdayLogs: [ActivityLog]",
                "private var frequentTypes"
            ),
            (
                "APEX/Features/Nutrition/NutritionView.swift",
                "private var preciseLogs: [ActivityLog]",
                "private var allReconciled"
            ),
            (
                "APEX/Features/Nutrition/NutritionParityViews.swift",
                "enum NutritionRecordedActivity",
                "struct NutritionGlanceCard: View"
            ),
            (
                "APEX/Features/Nutrition/NutritionParityViews.swift",
                "struct NutritionTargetSheet: View",
                "private var targets: NutritionTargets?"
            ),
            (
                // The targets of the Nutrition and Simple screens and of the composer's and the Watch's meal guide.
                "APEX/Features/Nutrition/EnergyEngine.swift",
                "func nutritionTargets(on day: String)",
                "guard let had"
            ),
            (
                "APEX/Features/Portal/SimpleHomeView.swift",
                "private var activities: [ActivityLog]",
                "private var targets: NutritionTargets?"
            ),
        ]

        for boundary in boundaries {
            let source = try String(contentsOf: nativeRoot.appending(path: boundary.path))
            let lower = try XCTUnwrap(
                source.range(of: boundary.start),
                "Missing activity-target boundary \(boundary.start) in \(boundary.path)"
            )
            let upper = try XCTUnwrap(
                source.range(of: boundary.end, range: lower.upperBound..<source.endIndex),
                "Missing activity-target boundary end \(boundary.end) in \(boundary.path)"
            )
            let compact = source[lower.lowerBound..<upper.lowerBound].filter { !$0.isWhitespace }

            XCTAssertTrue(
                compact.contains("$0.userID=="),
                "\(boundary.path) \(boundary.start) must reject another account's activity logs"
            )
            XCTAssertTrue(
                compact.contains("$0.date=="),
                "\(boundary.path) \(boundary.start) must reject activity logs from another date"
            )
        }
    }

    func testBlockedTargetsNeverReachNumericNativePrescriptionViews() throws {
        let nativeRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let paritySource = try String(
            contentsOf: nativeRoot.appending(path: "APEX/Features/Nutrition/NutritionParityViews.swift")
        )
        let sheetStart = try XCTUnwrap(paritySource.range(of: "struct NutritionTargetSheet: View"))
        let sheetEnd = try XCTUnwrap(
            paritySource.range(
                of: "struct NutritionGoalPresetPicker: View",
                range: sheetStart.upperBound..<paritySource.endIndex
            )
        )
        let sheet = paritySource[sheetStart.lowerBound..<sheetEnd.lowerBound]
        let compactSheet = sheet.filter { !$0.isWhitespace }
        let publishableSheetBranches = compactSheet
            .components(separatedBy: "iflettargets,targets.isPublishable{")
            .count - 1

        XCTAssertEqual(
            publishableSheetBranches,
            2,
            "The target-sheet calorie header and macro/TDEE footer must both require a publishable target"
        )
        XCTAssertTrue(
            sheet.contains("This target needs review before use."),
            "A blocked target sheet must explain the review state instead of displaying zeroes"
        )

        let composerSource = try String(
            contentsOf: nativeRoot.appending(path: "APEX/Features/Nutrition/MealComposerView.swift")
        )
        // The meal guide is shared by the composer and the Watch, so the block lives in MealBlocks.
        let guideSource = try String(contentsOf: nativeRoot.appending(path: "APEX/Core/Engine/MealBlocks.swift"))
        let targetStart = try XCTUnwrap(guideSource.range(of: "static func macroGuide("))
        let targetEnd = try XCTUnwrap(
            guideSource.range(
                of: "return (Double(targets.targetCalories)",
                range: targetStart.upperBound..<guideSource.endIndex
            )
        )
        let targetResolver = guideSource[targetStart.lowerBound..<targetEnd.lowerBound]
            .filter { !$0.isWhitespace }
        let compactComposer = composerSource.filter { !$0.isWhitespace }
        XCTAssertTrue(
            compactComposer.contains("MealBlocks.macroGuide("),
            "The meal composer must take its guide from the shared, guarded resolver"
        )

        XCTAssertTrue(
            targetResolver.contains("targets.isPublishableelse{returnnil}"),
            "Meal macro prescriptions must be absent when EnergyEngine blocks the target"
        )
        XCTAssertTrue(
            compactComposer.contains("ifletmealTargets{"),
            "Meal target cards must render only when a publishable prescription exists"
        )
        XCTAssertTrue(
            composerSource.contains("This target needs review before use."),
            "The composer must explain a blocked target instead of displaying 0 g goals"
        )
    }

    private func profile(
        userID: UUID = UUID(),
        weight: Double,
        level: ActivityLevel = .sedentary,
        goal: Goal = .recomp,
        persona: Persona = .iulian,
        profileKind: ProfileIntegrityPolicy.Kind = .standard,
        protocolID: ProfileIntegrityPolicy.ProtocolID? = nil,
        sex: String = "male",
        bodyFatPercent: Double? = 20,
        bodyFatSource: ProfileIntegrityPolicy.BodyFatSource? = .dexa,
        customBMR: Double? = nil,
        heightCM: Double = 175,
        birthdate: String = "1990-01-01"
    ) -> Profile {
        return Profile(
            id: userID,
            userID: userID,
            persona: persona,
            profileKind: profileKind,
            bespokeProtocolID: protocolID,
            displayName: "Test User",
            sex: sex,
            weightKG: weight,
            bodyFatPercent: bodyFatPercent,
            bodyFatSource: bodyFatSource,
            bodyFatMeasuredAt: nil,
            customBMR: customBMR,
            heightCM: heightCM,
            birthdate: birthdate,
            activityLevel: level,
            goal: goal,
            targetKcal: nil,
            targetProteinG: nil,
            targetFatG: nil,
            targetCarbsG: nil,
            trainingTime: "07:00",
            baselineDate: "2026-01-01",
            profileNote: "",
            seedVersion: 1,
            calibrationK: 1,
            calibrationHistory: [],
            updatedAt: "2026-01-01T00:00:00Z"
        )
    }

    private func activity(
        id: String,
        met: Double,
        input: ActivityInputStyle,
        minutes: Int? = nil,
        distanceFactor: Double? = nil,
        supportsWatch: Bool = false
    ) -> ActivityType {
        ActivityType(
            id: id,
            category: "test",
            name: id,
            icon: "figure.walk",
            met: met,
            inputStyle: input,
            defaultDurationMinutes: minutes,
            isTrainingLinked: false,
            notes: "",
            distanceFactor: distanceFactor,
            supportsWatch: supportsWatch
        )
    }

    private func log(typeID: String, kcal: Double, userID: UUID? = nil, date: String = "2026-08-16") -> ActivityLog {
        let id = UUID()
        return ActivityLog(
            id: id,
            userID: userID ?? id,
            date: date,
            typeID: typeID,
            quantity: 1,
            durationMinutes: nil,
            distanceKM: nil,
            watchKcal: nil,
            computedKcal: kcal,
            source: "manual",
            reconciled: false,
            createdAt: "2026-08-16T00:00:00Z",
            updatedAt: "2026-08-16T00:00:00Z"
        )
    }
}
