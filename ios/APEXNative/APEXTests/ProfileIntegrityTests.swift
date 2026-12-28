import XCTest
@testable import APEX

final class ProfileIntegrityTests: XCTestCase {
    func testProfileCreationExplicitlyRequestsAStandardUnknownBaseline() throws {
        let request = ProfileCreationRequest(userID: UUID(), goal: "maintain")
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any]
        )

        XCTAssertEqual(object["profile_kind"] as? String, "standard")
        XCTAssertNil(object["bespoke_protocol_id"])
        XCTAssertNil(object["body_fat_pct"])
        XCTAssertNil(object["body_fat_source"])
    }

    func testConstantinePresentationCannotAuthorizeAnOrdinaryAccount() {
        let ordinary = profile(persona: .constantine)
        let targets = EnergyEngine.targets(profile: ordinary, logs: [], catalog: [])

        XCTAssertFalse(EnergyEngine.usesPersonalProtocol(ordinary))
        XCTAssertNotEqual(targets.targetCalories, 2_450)
    }

    func testOnlyTheExactProtectedOwnerReceivesTheConstantineProtocol() {
        let protectedID = UUID(uuidString: "9a0fffbc-bb02-40ac-834a-d4e339b32574")!
        let exact = profile(
            userID: protectedID,
            persona: .constantine,
            kind: .bespoke,
            protocolID: .constantineV85
        )
        let wrongOwner = profile(
            persona: .constantine,
            kind: .bespoke,
            protocolID: .constantineV85
        )

        XCTAssertTrue(EnergyEngine.usesPersonalProtocol(exact))
        XCTAssertEqual(EnergyEngine.targets(profile: exact, logs: [], catalog: []).targetCalories, 2_450)
        XCTAssertFalse(EnergyEngine.usesPersonalProtocol(wrongOwner))
    }

    func testEveryProtectedAccountRequiresItsExactOwnerPersonaAndProtocol() {
        let fixtures: [(String, Persona, ProfileIntegrityPolicy.ProtocolID)] = [
            ("9a0fffbc-bb02-40ac-834a-d4e339b32574", .constantine, .constantineV85),
            ("f1cc8158-0480-47c9-a2f1-bd03890182f9", .june, .juneV84),
            ("ed1fa9d3-9d39-4d39-9b66-a51f2d140492", .matthew, .matthewV1),
            ("ce883869-fe72-4371-9788-5723d76f07b5", .iulian, .iulianV2),
        ]

        for (rawID, persona, protocolID) in fixtures {
            let exact = profile(
                userID: UUID(uuidString: rawID)!, persona: persona,
                kind: .bespoke, protocolID: protocolID
            )
            let impostor = profile(persona: persona, kind: .bespoke, protocolID: protocolID)
            XCTAssertEqual(ProfileIntegrityPolicy.authorizedProtocol(for: exact), protocolID)
            XCTAssertNil(ProfileIntegrityPolicy.authorizedProtocol(for: impostor))
        }
    }

    func testFitnessBrainParityTargetPathUsesTheSameAuthorizationBoundary() {
        var ordinary = FBProfile(
            userID: UUID().uuidString, persona: .constantine, sex: "male",
            weightKG: 71, bodyFatPct: 22.5, customBMR: 1_680,
            heightCM: 177, birthdate: "1992-07-25", activityLevel: .moderate,
            goal: .recomp, baselineDate: "2026-01-01",
            profileKind: "standard", bodyFatSource: "dexa"
        )
        XCTAssertNotEqual(
            FitnessBrainTargets.computeTargets(ordinary, asOf: "2026-08-30").kcal,
            2_450
        )

        ordinary.userID = "9a0fffbc-bb02-40ac-834a-d4e339b32574"
        ordinary.profileKind = "bespoke"
        ordinary.bespokeProtocolID = "constantine-v8.5"
        XCTAssertEqual(
            FitnessBrainTargets.computeTargets(ordinary, asOf: "2026-08-30").kcal,
            2_450
        )
    }

    func testOnlyMeasuredBodyFatCanSelectTheLeanMassEquation() {
        let unknown = profile(bodyFat: nil, source: nil)
        let selfEstimated = profile(bodyFat: 20, source: .selfEstimate)
        let measured = profile(bodyFat: 20, source: .dexa)

        XCTAssertEqual(EnergyEngine.bmr(for: unknown), EnergyEngine.bmr(for: selfEstimated))
        XCTAssertNotEqual(EnergyEngine.bmr(for: measured), EnergyEngine.bmr(for: selfEstimated))
        XCTAssertFalse(ProfileIntegrityPolicy.isBodyFatEnergyEligible(selfEstimated))
        XCTAssertTrue(ProfileIntegrityPolicy.isBodyFatEnergyEligible(measured))
    }

    func testLegacyProfileDecodingFailsClosedWithoutDiscardingBodyFat() throws {
        let encoded = try JSONEncoder().encode(profile(bodyFat: 23, source: .legacyUnverified))
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "profile_kind")
        object.removeValue(forKey: "bespoke_protocol_id")
        object.removeValue(forKey: "body_fat_source")
        let decoded = try JSONDecoder().decode(
            Profile.self,
            from: JSONSerialization.data(withJSONObject: object)
        )

        XCTAssertEqual(decoded.bodyFatPercent, 23)
        XCTAssertEqual(ProfileIntegrityPolicy.resolve(decoded).kind, .standard)
        XCTAssertFalse(ProfileIntegrityPolicy.isBodyFatEnergyEligible(decoded))
    }

    func testNewAvatarRequirementSurvivesCacheAndExemptsExistingAndBespokeAccounts() throws {
        var standard = profile()
        XCTAssertFalse(standard.needsAvatarStartingPoints)
        standard.avatarStartingPointsRequired = true
        let cached = try JSONDecoder().decode(Profile.self, from: JSONEncoder().encode(standard))
        XCTAssertTrue(cached.needsAvatarStartingPoints)
        let payload = try JSONSerialization.jsonObject(with: JSONEncoder().encode(RemoteProfilePayload(standard))) as? [String: Any]
        XCTAssertNil(payload?["avatar_starting_points_required"])
        standard.avatarStartingPoints = AvatarStartingPoints.balanced
        XCTAssertFalse(standard.needsAvatarStartingPoints)
        var bespoke = profile(userID: UUID(uuidString: "f1cc8158-0480-47c9-a2f1-bd03890182f9")!,
                              persona: .june, kind: .bespoke, protocolID: .juneV84)
        bespoke.avatarStartingPointsRequired = true
        XCTAssertFalse(bespoke.needsAvatarStartingPoints)
    }

    func testRemoteProfilePayloadPersistsAStandardPolicyAndExplicitBodyFatClear() throws {
        let value = profile(bodyFat: nil, source: nil)
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(
                with: JSONEncoder().encode(try RemoteProfilePayload(value))
            ) as? [String: Any]
        )

        XCTAssertEqual(object["profile_kind"] as? String, "standard")
        XCTAssertTrue(object["bespoke_protocol_id"] is NSNull)
        XCTAssertTrue(object["body_fat_pct"] is NSNull)
        XCTAssertTrue(object["body_fat_source"] is NSNull)
        XCTAssertNil(object["custom_bmr"])
    }

    /// PhotosPicker performs asynchronous preparation before AppSession sees
    /// the bytes. Carrying the initiating owner through that gap prevents an
    /// account-B screen from previewing or saving account A's selected image.
    func testAvatarPickerCarriesTheInitiatingOwnerAcrossPhotoPreparation() throws {
        let nativeRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: nativeRoot.appending(path: "APEX/Features/Settings/ProfileAvatarPicker.swift")
        )
        let changeStart = try XCTUnwrap(source.range(of: ".onChange(of: picked)"))
        let changeEnd = try XCTUnwrap(
            source.range(of: "@ViewBuilder", range: changeStart.upperBound..<source.endIndex)
        )
        let change = String(source[changeStart.lowerBound..<changeEnd.lowerBound])
        let leaseCapture = try XCTUnwrap(
            change.range(of: "let operation = session.accountOperationLease()"),
            "capture the selected photo's owner and generation before launching its Task"
        )
        let task = try XCTUnwrap(change.range(of: "Task {"))
        XCTAssertLessThan(leaseCapture.lowerBound, task.lowerBound)
        XCTAssertTrue(
            change.contains("upload(item, operation: operation"),
            "the initiating account lease must enter the asynchronous preparation pipeline"
        )

        let uploadStart = try XCTUnwrap(
            source.range(of: "private func upload(")
        )
        let upload = String(source[uploadStart.lowerBound...])
        let preparation = try XCTUnwrap(upload.range(of: "item.loadTransferable(type: Data.self)"))
        let ownerRevalidation = try XCTUnwrap(
            upload.range(of: "session.accountOperationIsCurrent(operation)"),
            "discard prepared state when either the owner or generation changed"
        )
        let preview = try XCTUnwrap(upload.range(of: "preview = UIImage(data: prepared)"))
        let save = try XCTUnwrap(
            upload.range(of: "session.setAvatar(data: prepared, operation: operation)")
        )
        XCTAssertLessThan(preparation.lowerBound, ownerRevalidation.lowerBound)
        XCTAssertLessThan(ownerRevalidation.lowerBound, save.lowerBound)
        XCTAssertLessThan(save.lowerBound, preview.lowerBound, "preview only a confirmed accepted upload")
        XCTAssertTrue(upload.contains("catch is CancellationError"))
        XCTAssertTrue(upload.contains("uploadID == requestID"), "a superseded picker task must not clear newer state")
    }

    /// AppSession's concrete remote service is not injectable yet, so this
    /// contract pins the observable safety boundary around the awaited upload.
    func testAvatarUploadRejectsLateRemoteCompletionFromAnotherAccount() throws {
        let nativeRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: nativeRoot.appending(path: "APEX/App/AppSession.swift")
        )
        let start = try XCTUnwrap(
            source.range(of: "func setAvatar(data: Data, operation: AccountOperationLease) async throws")
        )
        let end = try XCTUnwrap(
            source.range(of: "/// Pull today's activity", range: start.upperBound..<source.endIndex)
        )
        let upload = String(source[start.lowerBound..<end.lowerBound])
        let initialOwnerCheck = try XCTUnwrap(
            upload.range(of: "try requireCurrentAccountOperation(operation)"),
            "the upload must validate the synchronously captured account lease"
        )
        let remoteCall = try XCTUnwrap(upload.range(of: "try await service.uploadAvatar("))
        let revalidation = try XCTUnwrap(
            upload.range(of: "try requireCurrentAccountOperation(operation)", range: remoteCall.upperBound..<upload.endIndex),
            "reject the remote result after either an owner or generation change"
        )
        let publication = try XCTUnwrap(upload.range(of: "self.data.profile = profile"))

        XCTAssertLessThan(initialOwnerCheck.lowerBound, remoteCall.lowerBound)
        XCTAssertLessThan(remoteCall.lowerBound, revalidation.lowerBound)
        XCTAssertLessThan(revalidation.lowerBound, publication.lowerBound)
        XCTAssertTrue(upload.contains("catch {\n                try requireCurrentAccountOperation(operation)"))
    }

    func testAStoredPersonaIsAFounderOnlyOnThatFoundersVerifiedAccount() {
        XCTAssertNil(profile(persona: .constantine).bespokePersona)
        XCTAssertNil(profile(persona: .june).bespokePersona)
        XCTAssertNil(profile(persona: .june, kind: .bespoke, protocolID: .juneV84).bespokePersona)

        let june = profile(
            userID: UUID(uuidString: "f1cc8158-0480-47c9-a2f1-bd03890182f9")!,
            persona: .june, kind: .bespoke, protocolID: .juneV84
        )
        XCTAssertEqual(june.bespokePersona, .june)
    }

    func testAStoredJunePersonaDoesNotUnlockJunesActivityThresholds() {
        let day = "2026-12-03"
        // 7,200 steps with no energy figure: Moderate on June's own cut-offs, Light on everyone else's.
        func level(_ profile: Profile) -> ActivityLevel {
            let settings = UserSettings(
                userID: profile.userID, voiceOn: false, ticksOn: false, notificationsOn: false, guardianFactor: 1,
                addons: ["watch_activity_history": .array([WearableActivityRecord(
                    date: day, steps: 7_200, activeCalories: 0, exerciseMinutes: 0,
                    source: "apple_health", updatedAt: "\(day)T20:00:00Z"
                ).jsonValue])]
            )
            return NutritionRecordedActivity.resolve(profile: profile, settings: settings, logs: [], date: day).level
        }
        let june = profile(
            userID: UUID(uuidString: "f1cc8158-0480-47c9-a2f1-bd03890182f9")!,
            persona: .june, kind: .bespoke, protocolID: .juneV84
        )

        XCTAssertEqual(level(profile(persona: .june)), .light)
        XCTAssertEqual(level(june), .moderate)
    }

    func testScreensHandFounderRulesTheVerifiedPersona() throws {
        let features = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("APEX/Features")
        func source(_ file: String) throws -> String {
            try String(contentsOf: features.appendingPathComponent(file), encoding: .utf8)
        }
        for file in ["Portal/SimpleHomeView.swift", "Nutrition/NutritionView.swift", "Nutrition/NutritionParityViews.swift"] {
            let text = try source(file)
            XCTAssertFalse(text.contains("persona: profile.persona"), file)
            XCTAssertFalse(text.contains("?.persona ?? .constantine"), file)
        }
        XCTAssertTrue(try source("Nutrition/MealComposerView.swift")
            .contains("protocolOwner: session.data.profile?.bespokePersona"))
    }

    /// On a phone set to the Islamic calendar the shorter years made this person a year older (`-testRegion SA`).
    func testAgeCountsGregorianYearsOnEveryPhoneCalendar() throws {
        let gregorian = Calendar(identifier: .gregorian)
        let born = try XCTUnwrap(gregorian.date(from: DateComponents(year: 1990, month: 10, day: 21, hour: 12)))
        let years = try XCTUnwrap(gregorian.dateComponents([.year], from: born, to: .now).year)
        var person = profile()
        person.birthdate = "1990-10-21"
        XCTAssertEqual(person.age, years)
        XCTAssertTrue(TrainingInduction.BodyBaseline(
            sex: "female", weightKG: 64, heightCM: 169, birthdate: person.birthdate
        ).isValid)
    }

    func testTheDayAndTimeAPersonPicksAreStoredTheSameOnEveryPhone() throws {
        let original = NSTimeZone.default
        defer { NSTimeZone.default = original }
        for zone in ["Pacific/Auckland", "Pacific/Honolulu", "America/Sao_Paulo"] {
            NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: zone))
            for day in ["1990-03-14", "1990-10-21", "1992-02-29"] {
                let shown = try XCTUnwrap(StoredDateKind.birthdate.date(from: day))
                XCTAssertEqual(StoredDateKind.birthdate.stored(shown), day, zone)
            }
            for (identifier, year, month, day) in [
                (Calendar.Identifier.buddhist, 2533, 3, 14), (.islamicUmmAlQura, 1410, 8, 16), (.japanese, 2, 3, 14),
            ] {
                var calendar = Calendar(identifier: identifier)
                calendar.timeZone = .gmt
                var parts = DateComponents(year: year, month: month, day: day)
                if identifier == .japanese { parts.era = calendar.component(.era, from: .now) - 1 }
                let picked = try XCTUnwrap(calendar.date(from: parts))
                XCTAssertEqual(StoredDateKind.birthdate.stored(picked), "1990-03-14", "\(identifier)")
            }
            for time in ["00:00", "07:30", "19:00"] {
                let shown = try XCTUnwrap(StoredDateKind.clockTime.date(from: time))
                XCTAssertEqual(StoredDateKind.clockTime.stored(shown), time, zone)
            }
        }
        XCTAssertNil(StoredDateKind.birthdate.date(from: ""))
        XCTAssertNil(StoredDateKind.birthdate.date(from: "1990-02-31"))
    }

    func testBirthdatesRunToTheHundredthYearAndOnlyAges19To100CanBeSaved() {
        let today = "2026-12-22"
        let range = StoredDateKind.birthdates(today: today)
        XCTAssertEqual(StoredDateKind.birthdate.stored(range.lowerBound), "1925-12-23")
        XCTAssertEqual(StoredDateKind.birthdate.stored(range.upperBound), today)
        for (day, supported) in [
            ("1925-12-22", false), ("1925-12-23", true), ("2007-12-22", true), ("2007-12-23", false), ("", false),
        ] {
            XCTAssertEqual(StoredDateKind.isSupported(birthdate: day, today: today), supported, day)
        }
    }

    func testANameIsTrimmedAndRefusedWhenItIsEmptyOrLongerThan40Characters() {
        XCTAssertEqual(Profile.acceptedName("  Mia  "), "Mia")
        XCTAssertEqual(Profile.acceptedName(String(repeating: "ส", count: 40))?.count, 40)
        XCTAssertNil(Profile.acceptedName(String(repeating: "a", count: 41)))
        for empty in ["", "   ", "\n"] { XCTAssertNil(Profile.acceptedName(empty)) }
    }

    /// The stored name of an account without one, and the server's words for it, are not for a person to read.
    @MainActor
    func testAPersonWithoutANameIsCalledAnAthleteAndAGivenNameIsKept() {
        let language = LanguageState.shared
        let before = language.language
        defer { language.language = before }
        for (chosen, athlete) in [(AppLanguage.english, "FITR MAX athlete"), (.german, "FITR MAX-Athlet"), (.japanese, "FITR MAXアスリート")] {
            language.language = chosen
            XCTAssertEqual(profile().shownName, athlete)
            for nameless in ["APEX Athlete", "APEX client", "APEX coach", " ", nil] { XCTAssertEqual(PersonName.shown(nameless), athlete) }
            XCTAssertEqual(PersonName.shown("Apex"), "Apex", "a name somebody typed")
        }
        language.language = .english
        func room(host name: String) -> TrainTogetherRoomInfo {
            TrainTogetherRoomInfo(
                id: UUID(), code: "ABCDEF", kind: .friends, title: "Push day", hostUserID: UUID(), hostName: name, isHost: false,
                startsAt: .now, plan: .init(name: "", warmupText: "", warmupDuration: 0, exercises: []), state: .lobby(at: .now),
                version: 1, sharedControl: false, status: "live", memberCount: 1, serverNow: .now, accepted: nil
            )
        }
        XCTAssertNil(room(host: "APEX").givenHostName, "the server sends the first word of the stored name")
        XCTAssertEqual(room(host: "APEX").shownHostName, "FITR MAX athlete")
        XCTAssertEqual(room(host: "Mia").givenHostName, "Mia")
        XCTAssertEqual(room(host: "Mia").shownHostName, "Mia")
    }

    /// Apple gives the name at the first sign-in only, before the setup has made a profile.
    @MainActor
    func testTheNameFromAppleReplacesOnlyTheDefaultName() async throws {
        let session = AppSession(developerSandboxRole: .coach)
        defer { session.invalidateDeveloperSandbox() }
        let operation = try XCTUnwrap(session.accountOperationLease())
        func name(startingAs current: String, from apple: String?) async throws -> String? {
            session.data = APEXDebugFixture.dashboard(userID: operation.ownerID)
            session.data.profile?.displayName = current
            session.keepAppleName(apple, for: operation.ownerID)
            try await session.adoptAppleName(operation: operation)
            return session.profile?.displayName
        }
        let first = try await name(startingAs: "APEX Athlete", from: "Mia Example")
        XCTAssertEqual(first, "Mia Example")
        let chosen = try await name(startingAs: "Mimi", from: "Mia Example")
        XCTAssertEqual(chosen, "Mimi", "a name the person chose stays")
        let later = try await name(startingAs: "APEX Athlete", from: nil)
        XCTAssertEqual(later, "APEX Athlete", "an earlier name must not come back")
    }

    func testASetupBegunWithATypedBirthdateKeepsIt() {
        XCTAssertEqual(InductionView.birthdate(day: "18", month: "3", year: "1994"), "1994-03-18")
        XCTAssertEqual(InductionView.birthdate(day: "١٨", month: "٣", year: "١٩٩٤"), "1994-03-18")
        for typed in [("", "", ""), ("31", "2", "1994"), ("eighteen", "3", "1994")] {
            XCTAssertEqual(InductionView.birthdate(day: typed.0, month: typed.1, year: typed.2), "", "\(typed)")
        }
    }

    private func profile(
        userID: UUID = UUID(),
        persona: Persona = .constantine,
        kind: ProfileIntegrityPolicy.Kind = .standard,
        protocolID: ProfileIntegrityPolicy.ProtocolID? = nil,
        bodyFat: Double? = 20,
        source: ProfileIntegrityPolicy.BodyFatSource? = .legacyUnverified
    ) -> Profile {
        Profile(
            id: userID, userID: userID, persona: persona,
            profileKind: kind, bespokeProtocolID: protocolID,
            displayName: "APEX Athlete", sex: "male", weightKG: 80,
            bodyFatPercent: bodyFat, bodyFatSource: source, bodyFatMeasuredAt: nil,
            customBMR: nil, heightCM: 180, birthdate: "1990-01-01",
            activityLevel: .moderate, goal: .recomp,
            targetKcal: nil, targetProteinG: nil, targetFatG: nil, targetCarbsG: nil,
            trainingTime: "07:00", baselineDate: "2026-01-01", profileNote: "",
            seedVersion: 1, calibrationK: 1, calibrationHistory: [],
            updatedAt: "2026-01-01T00:00:00Z"
        )
    }
}

/// A standard account that skipped the plan builder and had its plan stored for it: the default
/// persona, one `main` programme, and guided strength days that each carry their own date.
final class StandardAccountPlanTests: XCTestCase {
    private let owner = UUID(uuidString: "3c5d1a70-6b1e-4f0a-9d2e-7a41c0e5b9f2")!
    private let programID = UUID()
    private let fridayID = UUID()
    private let tuesdayID = UUID()
    private let friday = "2026-12-04"
    private let tuesday = "2026-12-08"

    private func data(sessions: [WorkoutSession] = []) -> DashboardData {
        func day(_ id: UUID, _ name: String, on date: String, order: Int) -> ProgramDay {
            ProgramDay(
                id: id, userID: owner, programID: programID, weekday: APEXDateMath.isoWeekday(date),
                name: name, dayType: "strength", estimatedMinutes: 25, warmupNote: "", sortOrder: order,
                sessionMode: WorkoutSessionMode.guided.rawValue, scheduledDate: date
            )
        }
        func circle(_ dayID: UUID, _ rows: [(name: String, movement: String, sets: Int, reps: ClosedRange<Int>)]) -> [Exercise] {
            let group = UUID()
            return rows.enumerated().map { index, row in
                Exercise(
                    id: UUID(), userID: owner, programDayID: dayID, name: row.name, movementID: row.movement,
                    workGroupID: group, workGroupPosition: index + 1, sets: row.sets,
                    repMin: row.reps.lowerBound, repMax: row.reps.upperBound, repUnit: "reps", perSide: false,
                    restSeconds: 60, tempoUp: 1, tempoDown: 2, tempoPause: 0, tempoNote: "",
                    notes: "Morning circle · move \(index + 1) of \(rows.count)", incrementKG: 0,
                    isLite: false, optional: false, sortOrder: index + 1
                )
            }
        }

        var data = DashboardData()
        data.profile = Profile(
            id: owner, userID: owner, persona: .constantine, profileKind: .standard, bespokeProtocolID: nil,
            displayName: "Standard athlete", sex: "male", weightKG: 78, bodyFatPercent: nil,
            bodyFatSource: nil, bodyFatMeasuredAt: nil, customBMR: nil, heightCM: 180, birthdate: "1994-01-01",
            activityLevel: .moderate, goal: .maintain,
            targetKcal: nil, targetProteinG: nil, targetFatG: nil, targetCarbsG: nil,
            trainingTime: "07:00", baselineDate: "2026-12-01", profileNote: "",
            seedVersion: 1, calibrationK: 1, calibrationHistory: [], updatedAt: "2026-12-01T00:00:00Z"
        )
        data.settings = UserSettings(
            userID: owner, voiceOn: false, ticksOn: false, notificationsOn: false, guardianFactor: 1,
            addons: [TrainingInduction.skippedMarkerKey: .bool(true)]
        )
        data.programs = [Program(id: programID, userID: owner, slug: "main", name: "Official plan", description: "")]
        data.programDays = [
            day(fridayID, "AM · Day 3 · Push-Ups, Squats & Curls", on: friday, order: 3),
            day(tuesdayID, "Day 5 · Close-Grip Push-Ups, Lunges & Hammer Curls", on: tuesday, order: 5),
        ]
        data.exercises = circle(fridayID, [
            ("Push-Up", "push_up", 4, 12...12),
            ("Bodyweight Squat", "bodyweight_squat", 4, 12...12),
            ("Dumbbell Curl", "dumbbell_curl", 4, 12...12),
            ("Band Pull-Apart", "band_pull_apart", 3, 15...20),
        ]) + circle(tuesdayID, [
            ("Close-Grip Push-Up", "close_grip_push_up", 4, 12...12),
            ("Forward Lunge", "forward_lunge", 4, 12...12),
            ("Hammer Curl", "hammer_curl", 4, 12...12),
            ("Band Face Pull", "band_face_pull", 3, 15...20),
        ])
        data.workoutSessions = sessions
        return data
    }

    private func todaysSessions(_ data: DashboardData, on date: String) -> [SimpleHomeLogic.DailyGuidedSession] {
        let schedule = SimpleHomeLogic.trainingSchedule(
            in: data, on: date, coachManaged: false, followsCoach: false, includeCustom: true
        )
        return SimpleHomeLogic.dailyGuidedSessions(
            plans: schedule.plans(in: data, on: date, lite: false),
            sessions: data.workoutSessions, ownerID: owner, date: date
        )
    }

    func testThePlanIsTheStoredSessionOnItsOwnDateAndNothingElse() throws {
        let data = data()
        func plans(on date: String) -> [PlannedDay] {
            TrainingPlanEngine.programDays(data, slug: "main", date: date, lite: false)
        }
        XCTAssertEqual(plans(on: friday).count, 1)
        let plan = try XCTUnwrap(plans(on: friday).first)

        XCTAssertEqual(plan.programDay?.id, fridayID)
        XCTAssertEqual(plan.badges, [])
        XCTAssertFalse(plan.isDeload)
        XCTAssertEqual(plan.exercises.map(\.name), ["Push-Up", "Bodyweight Squat", "Dumbbell Curl", "Band Pull-Apart"])
        XCTAssertEqual(plan.exercises.map(\.plannedSets), [4, 4, 4, 3])
        XCTAssertEqual(plan.exercises.map { [$0.exercise.repMin, $0.exercise.repMax] }, [[12, 12], [12, 12], [12, 12], [15, 20]])
        XCTAssertEqual(plan.exercises.map(\.exercise.workGroupPosition), [1, 2, 3, 4])
        XCTAssertEqual(Set(plan.exercises.map(\.exercise.workGroupID)).count, 1)
        XCTAssertTrue(plan.exercises.allSatisfy {
            $0.exercise.restSeconds == 60 && !$0.swapped && $0.exercise.notes.hasPrefix("Morning circle · ")
        })

        // A dated day is not a weekly one: the next Friday and the days around it stay empty.
        for other in ["2026-12-03", "2026-12-05", "2026-12-11"] {
            XCTAssertTrue(plans(on: other).isEmpty, other)
        }
    }

    func testATuesdaySessionKeepsItsOwnExercisesInsteadOfAFoundersBenchmark() throws {
        let plan = try XCTUnwrap(TrainingPlanEngine.programDays(data(), slug: "main", date: tuesday, lite: false).first)

        XCTAssertEqual(plan.badges, [])
        XCTAssertEqual(plan.exercises.map(\.name), ["Close-Grip Push-Up", "Forward Lunge", "Hammer Curl", "Band Face Pull"])
        XCTAssertEqual(plan.exercises.map(\.plannedSets), [4, 4, 4, 3])
        XCTAssertFalse(plan.exercises.contains(where: \.swapped))
    }

    func testTheHomeScreenOffersThatOneSessionToStart() {
        let sessions = todaysSessions(data(), on: friday)

        XCTAssertEqual(sessions.map(\.id), [fridayID])
        XCTAssertEqual(sessions.first?.statusLabel, "Start")
    }

    func testACompletedSessionWithNoLoggedSetsCountsAsDone() {
        let finished = WorkoutSession(
            id: UUID(), userID: owner, date: friday, programDayID: fridayID, isLite: false, isDeload: false,
            isEventRecovery: false, completed: true, qualityScore: 1, startedAt: nil, completedAt: nil, notes: ""
        )
        let data = data(sessions: [finished])
        XCTAssertTrue(data.workoutLogs.isEmpty)

        let calendar = TrainingCalendarDay.resolve(data, slug: "main", date: friday, today: friday)
        XCTAssertEqual(calendar.state, .completed)
        XCTAssertEqual(calendar.sessionID, finished.id)

        let sessions = todaysSessions(data, on: friday)
        XCTAssertEqual(sessions.map(\.completedSessionID), [finished.id])
        XCTAssertEqual(sessions.first?.statusLabel, "Completed")
    }

    @MainActor
    func testEveryMoveInThePlanHasBothOfItsPhotographs() throws {
        var press = try XCTUnwrap(data().exercises.first)
        press.name = "Incline-Bench Overhead Press"
        press.movementID = "dumbbell_overhead_press"

        for row in data().exercises + [press] {
            guard case let .pair(id, _)? = GuidedArtwork.movement(row) else { return XCTFail(row.name) }
            XCTAssertEqual(id, row.movementID)
            for stem in [id + "-1", id + "-2"] {
                XCTAssertNotNil(GuidedArtwork.image(stem)?.cgImage, stem)
            }
        }
    }

    /// Friday's curl and the same curl stored again as Tuesday's own entry.
    private func curlOnBothDays() throws -> (friday: Exercise, tuesday: Exercise) {
        let exercises = data().exercises
        let friday = try XCTUnwrap(exercises.first { $0.movementID == "dumbbell_curl" })
        var tuesday = try XCTUnwrap(exercises.first { $0.movementID == "hammer_curl" })
        tuesday.name = friday.name
        tuesday.movementID = friday.movementID
        return (friday, tuesday)
    }

    private func loggedSet(
        _ exercise: Exercise, _ weightKG: Double?, at createdAt: String, set: Int = 1, session: UUID = UUID()
    ) -> WorkoutLog {
        WorkoutLog(
            id: UUID(), userID: owner, sessionID: session, exerciseID: exercise.id, exerciseName: exercise.name,
            setNumber: set, weightKG: weightKG, reps: 12, rir: nil, movementID: exercise.movementID,
            skipped: false, overrideFlag: false, createdAt: createdAt
        )
    }

    /// The finished workout a logged set belongs to: without it the set is nobody's last time.
    private func workout(of log: WorkoutLog) -> WorkoutSession {
        WorkoutSession(
            id: log.sessionID, userID: owner, date: String(log.createdAt.prefix(10)), programDayID: UUID(), isLite: false,
            isDeload: false, isEventRecovery: false, completed: true, qualityScore: 1, startedAt: nil,
            completedAt: log.createdAt, notes: ""
        )
    }

    private func startingWeight(
        _ exercise: Exercise, set: Int = 1, recorded: [WorkoutSetInput] = [], after logs: [WorkoutLog]
    ) -> Double {
        WorkoutPlayerView.startingWeight(for: exercise, set: set, recorded: recorded, last: LastTime.sets(
            for: exercise, ownerID: owner, through: "2026-12-28", sessions: logs.map(workout(of:)), logs: logs
        ))
    }

    func testAnEntryWithItsOwnLoggedWeightStartsThereEvenAfterAHeavierSetOfTheSameMovementElsewhere() throws {
        let curl = try curlOnBothDays()
        XCTAssertEqual(startingWeight(curl.friday, after: [
            loggedSet(curl.friday, 10, at: "2026-11-27T07:00:00Z"),
            loggedSet(curl.friday, 12.5, at: "2026-12-04T07:00:00Z"),
            loggedSet(curl.tuesday, 20, at: "2026-12-08T07:00:00Z"),
        ]), 12.5)
    }

    func testAnEntryNeverLoggedStartsAtTheLastWeightUsedForTheSameMovement() throws {
        let curl = try curlOnBothDays()
        XCTAssertEqual(startingWeight(curl.tuesday, after: [
            loggedSet(curl.friday, 12.5, at: "2026-12-04T07:00:00Z"),
            loggedSet(curl.friday, 10, at: "2026-11-27T07:00:00Z"),
        ]), 12.5)
    }

    func testASetLoggedWithoutAWeightIsNotTheLastWeight() throws {
        let curl = try curlOnBothDays()
        let logs = [
            loggedSet(curl.friday, 12.5, at: "2026-11-27T07:00:00Z"),
            loggedSet(curl.friday, nil, at: "2026-12-04T07:00:00Z"),
            loggedSet(curl.tuesday, nil, at: "2026-12-08T07:00:00Z"),
        ]
        XCTAssertEqual(startingWeight(curl.friday, after: logs), 12.5)
        XCTAssertEqual(startingWeight(curl.tuesday, after: logs), 12.5)
    }

    func testEachSetStartsAtItsOwnLastWeightUntilOneIsChanged() throws {
        let curl = try curlOnBothDays()
        let history = [loggedSet(curl.friday, 10, at: "2026-11-27T07:00:00Z")]
        func typed(_ weightKG: Double?, set: Int = 1, skipped: Bool = false) -> WorkoutSetInput {
            WorkoutSetInput(
                exerciseID: curl.tuesday.id, exerciseName: curl.tuesday.name, setNumber: set,
                weightKG: weightKG, reps: skipped ? nil : 10, rir: nil,
                movementID: curl.tuesday.movementID, skipped: skipped
            )
        }
        func next(_ set: Int, _ recorded: [WorkoutSetInput], after logs: [WorkoutLog]) -> Double {
            startingWeight(curl.tuesday, set: set, recorded: recorded, after: logs)
        }
        XCTAssertEqual(next(1, [], after: history), 10)
        XCTAssertEqual(next(2, [typed(12.5)], after: history), 12.5)
        XCTAssertEqual(next(2, [typed(nil, skipped: true)], after: history), 10, "A skipped set says nothing about the load.")
        XCTAssertEqual(
            next(2, [typed(nil)], after: history), 0,
            "A set saved with no load is a correction too: the next one must not go back to history."
        )

        // 10, 12.5 and 15 kg last time, all in one workout.
        let first = history[0]
        let steps = [first] + [12.5, 15].enumerated().map {
            loggedSet(curl.friday, $1, at: first.createdAt, set: $0 + 2, session: first.sessionID)
        }
        XCTAssertEqual(next(2, [typed(10)], after: steps), 12.5, "the same start keeps last time's steps")
        XCTAssertEqual(next(3, [typed(12.5), typed(12.5, set: 2)], after: steps), 12.5, "a changed weight stays until it is changed again")
        XCTAssertEqual(next(3, [typed(11), typed(12.5, set: 2)], after: steps), 12.5, "back at last time's number is a choice too")
        XCTAssertEqual(next(4, [typed(10)], after: steps), 15)
    }

    func testAFocusT25SessionCanBeSavedOnceItsTimeIsUp() {
        func timed(_ name: String, movementID: String? = nil, unit: String, amount: Int) -> Exercise {
            Exercise(
                id: UUID(), userID: owner, programDayID: fridayID, name: name, movementID: movementID, sets: 1,
                repMin: amount, repMax: amount, repUnit: unit, perSide: false, restSeconds: 60, tempoUp: 0, tempoDown: 0,
                tempoPause: 0, tempoNote: "", notes: "", incrementKG: 0, isLite: false, optional: false, sortOrder: 99
            )
        }
        // The Focus T25 session as planned on a T25 day, and an ordinary hold.
        for exercise in [
            timed("Focus T25 · Core", unit: "minutes", amount: 25),
            timed("Plank", movementID: "plank", unit: "seconds", amount: 45),
        ] {
            let seconds = PlayerTimeline.timedSeconds(exercise) ?? 0
            let done = GuidedWorkout.setInput(
                for: exercise, setNumber: 1, measuredWork: seconds, signedLoadKG: 0, skipped: false)
            XCTAssertTrue(
                PlayerTimeline.completionReviewInputs(exercises: [exercise], recorded: [done]).isEmpty,
                "\(exercise.name) ran its full time: the workout must not wait for a typed number."
            )
        }
        let plank = GuidedWorkout.setInput(
            for: timed("Plank", movementID: "plank", unit: "seconds", amount: 45),
            setNumber: 1, measuredWork: 45, signedLoadKG: 0, skipped: false)
        XCTAssertEqual(plank.durationSeconds, 45)
        XCTAssertNil(plank.reps, "Where the movement has a time field, the seconds are never counted as reps.")
    }

    func testOnlyTypedNumbersSaveWithTheWorkoutsOwnSaveButton() {
        func row(_ name: String, movementID: String? = nil, reps: Int? = nil) -> WorkoutSetInput {
            WorkoutSetInput(
                exerciseID: UUID(), exerciseName: name, setNumber: 1, weightKG: nil, reps: reps, rir: nil,
                movementID: movementID, skipped: false
            )
        }
        XCTAssertTrue(GuidedWorkout.savesWithTheWorkout(row("Push-ups", reps: 9)))
        XCTAssertFalse(GuidedWorkout.savesWithTheWorkout(row("Push-ups")))
        XCTAssertFalse(
            GuidedWorkout.savesWithTheWorkout(row("Mobility Flow", movementID: "mobility_flow")),
            "A stretch nobody touched must not be saved as done."
        )
    }

    func testAPlannedHoldInMinutesIsFilledInAsItsSeconds() throws {
        let finished = WorkoutSession(
            id: UUID(), userID: owner, date: friday, programDayID: fridayID, isLite: false, isDeload: false,
            isEventRecovery: false, completed: true, qualityScore: 1, startedAt: nil, completedAt: nil, notes: ""
        )
        var data = data(sessions: [finished])
        data.exercises.append(Exercise(
            id: UUID(), userID: owner, programDayID: fridayID, name: "Plank", sets: 1, repMin: 2, repMax: 2,
            repUnit: "minutes", perSide: false, restSeconds: 60, tempoUp: 0, tempoDown: 0, tempoPause: 0,
            tempoNote: "", notes: "", incrementKG: 0, isLite: false, optional: false, sortOrder: 99
        ))
        let plank = GuidedWorkout.missingPlannedLogs(for: finished, in: data, now: "2026-12-04T09:00:00Z")
            .first { $0.exerciseName == "Plank" }
        XCTAssertEqual(plank?.durationSeconds, 120)
    }

    func testAWorkoutSavedAsDoneWithoutSetsOffersItsPlannedSetsToFillIn() throws {
        let finished = WorkoutSession(
            id: UUID(), userID: owner, date: friday, programDayID: fridayID, isLite: false, isDeload: false,
            isEventRecovery: false, completed: true, qualityScore: 1, startedAt: nil, completedAt: nil, notes: ""
        )
        var data = data(sessions: [finished])
        let planned = data.exercises.filter { $0.programDayID == fridayID && !$0.isLite && !$0.optional }
        let curl = try XCTUnwrap(planned.first { $0.movementID == "dumbbell_curl" })
        let squat = try XCTUnwrap(planned.first { $0.movementID == "bodyweight_squat" })
        data.workoutLogs = [loggedSet(curl, 5, at: "2026-11-27T07:00:00Z")]
        data.workoutSessions += data.workoutLogs.map(workout(of:))

        let added = GuidedWorkout.missingPlannedLogs(for: finished, in: data, now: "2026-12-04T09:00:00Z")

        XCTAssertEqual(added.count, planned.map(\.sets).reduce(0, +))
        XCTAssertTrue(added.allSatisfy { $0.sessionID == finished.id && $0.userID == owner && !$0.skipped })
        let curlSets = added.filter { $0.exerciseID == curl.id }
        XCTAssertEqual(curlSets.map(\.setNumber), Array(1...curl.sets))
        XCTAssertEqual(Set(curlSets.map(\.reps)), [curl.repMin])
        XCTAssertEqual(Set(curlSets.map(\.weightKG)), [5], "a loaded lift starts at the last weight used")
        XCTAssertEqual(Set(added.filter { $0.exerciseID == squat.id }.map(\.weightKG)), [0])

        data.workoutLogs += added
        XCTAssertTrue(GuidedWorkout.missingPlannedLogs(for: finished, in: data, now: "2026-12-04T09:05:00Z").isEmpty)
    }

    func testOnlyAWorkoutWithNoSetsAtAllOpensWithItsPlannedSets() throws {
        func finished(notes: String = "") -> WorkoutSession {
            WorkoutSession(
                id: UUID(), userID: owner, date: friday, programDayID: fridayID, isLite: false, isDeload: false,
                isEventRecovery: false, completed: true, qualityScore: 1, startedAt: nil, completedAt: nil, notes: notes
            )
        }
        let empty = finished()
        var data = data(sessions: [empty])
        let curl = try XCTUnwrap(data.exercises.first { $0.programDayID == fridayID && $0.movementID == "dumbbell_curl" })
        data.workoutLogs = [loggedSet(curl, 5, at: "2026-11-27T07:00:00Z")]

        XCTAssertTrue(GuidedWorkout.opensWithPlannedSets(empty, in: data), "another workout's sets do not count")
        XCTAssertFalse(
            GuidedWorkout.opensWithPlannedSets(finished(notes: "FITR_WARMUP_V1|warmup|300"), in: data),
            "a warm-up saved on its own has no sets to add"
        )

        data.workoutLogs += GuidedWorkout.missingPlannedLogs(for: empty, in: data, now: "2026-12-04T09:00:00Z").prefix(1)
        XCTAssertFalse(
            GuidedWorkout.opensWithPlannedSets(empty, in: data),
            "a partly recorded workout is asked before its other sets are filled in"
        )
    }

    func testAMovementNeverLoggedStartsAtZero() throws {
        let curl = try curlOnBothDays()
        let squat = try XCTUnwrap(data().exercises.first { $0.movementID == "bodyweight_squat" })

        XCTAssertEqual(startingWeight(curl.tuesday, after: []), 0)
        XCTAssertEqual(startingWeight(curl.tuesday, after: [loggedSet(squat, 40, at: "2026-12-04T07:00:00Z")]), 0)
    }

    func testAnEntryWithNoMovementStartsAtTheLastWeightUnderItsName() throws {
        var curl = try curlOnBothDays()
        curl.friday.movementID = nil
        curl.tuesday.movementID = nil
        let logs = [loggedSet(curl.friday, 12.5, at: "2026-12-04T07:00:00Z")]
        XCTAssertEqual(startingWeight(curl.tuesday, after: logs), 12.5, "the same name, as on the tracked page")
        curl.tuesday.name = "Something of my own"
        XCTAssertEqual(startingWeight(curl.tuesday, after: logs), 0)
    }
}
