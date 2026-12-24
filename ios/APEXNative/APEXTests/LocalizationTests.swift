import XCTest
@testable import APEX

@MainActor
final class LocalizationTests: XCTestCase {
    func testThaiRuntimeSeedAndNumericCoachingCopyAreFullyLocalized() {
        let state = LanguageState.shared
        let previous = state.language
        defer { state.language = previous }
        state.language = .thai

        XCTAssertEqual(state.text("Endurance · Clarity · Mastery"), "ความอึด · ความชัดเจน · ความเชี่ยวชาญ")
        XCTAssertEqual(state.text("Bulgarian Split Squat"), "บัลแกเรียนสปลิตสควอต")
        XCTAssertEqual(
            state.text("Optional 35 g carbohydrate adjustment around the run. Review the exact change before applying it."),
            "ปรับคาร์โบไฮเดรตรอบการวิ่งได้อีก 35 กรัม โปรดตรวจการเปลี่ยนแปลงก่อนยืนยัน"
        )
        XCTAssertEqual(
            state.text("Sedentary day: oats 45 g instead of 80 g."),
            "ระดับเคลื่อนไหวน้อย: ปรับข้าวโอ๊ตเป็น 45 กรัม แทน 80 กรัม"
        )
    }

    func testRomanianRuntimeCampaignCopyIsLocalizedWithoutChangingCanonicalData() {
        let state = LanguageState.shared
        let previous = state.language
        defer { state.language = previous }
        state.language = .romanian

        let canonical = "3 campaign sessions are recorded as completed."
        XCTAssertEqual(state.text(canonical), "Sunt înregistrate 3 sesiuni de campanie finalizate.")
        XCTAssertEqual(
            state.text("Very active day: protein stays pinned; nut mix adjusts to 35 g."),
            "Nivel foarte activ: proteina rămâne fixă, iar mixul de nuci se ajustează la 35 g."
        )
        XCTAssertEqual(canonical, "3 campaign sessions are recorded as completed.")
    }

    /// Sentences with a number, name or date in them were Romanian in every language except Thai.
    func testRuntimeSentencesUseTheChosenLanguageAndKeepTheirNumbers() {
        let state = LanguageState.shared
        let previous = state.language
        defer { state.language = previous }
        let sentences: [(String, [String])] = [
            ("Sedentary day: oats 45 g instead of 80 g.", ["45", "80"]),
            ("Sedentary day: dry bulgur 45 g instead of 70 g.", ["45", "70"]),
            ("Sedentary day: sweet potato 150 g instead of 250 g.", ["150", "250"]),
            ("Sedentary day: protein stays pinned; nut mix adjusts to 35 g.", ["35"]),
            ("Sedentary day: casein remains protein-led at 45 g.", ["45"]),
            ("Sedentary day: carbohydrate portions move first; protein moves last.", []),
            ("Aerobic decoupling was approximately 4.2%.", ["4", "2"]),
            ("Optional 35 g carbohydrate adjustment around the run. Review the exact change before applying it.", ["35"]),
            ("Long-run rehearsal: 90 g carbohydrate across familiar pre-run, during-run and recovery foods, plus 25 g recovery protein. Nothing changes until you apply it.", ["90", "25"]),
            ("The run carried high recovery cost and the next lower-body session is 2027-01-14. Orbit proposes protecting that session rather than silently moving it.", ["14"]),
            ("Orbit contributes 48 recorded endurance minutes. The Avatar receives one authoritative endurance record, not raw GPS points.", ["48"]),
            ("There are 61 days until the race, which is shorter than Orbit’s 12-week marathon-specific block. Choose a later event or change the objective rather than compressing the progression.", ["61"]),
            ("The race is 95 days away, but a credible Foundation plus marathon-specific journey needs approximately 180 days. A later race is recommended.", ["95", "180"]),
            ("Foundation to First Marathon was selected because the recent base is below the marathon-specific gate: 2 run days per week, approximately 15 km per week and a longest recent run near 7 km.", ["2", "15", "7"]),
            ("3 campaign sessions are recorded as completed.", ["3"]),
            ("4 recent long runs are available for comparison.", ["4"]),
            ("5 recent runs were completed at controlled perceived effort.", ["5"]),
            ("6 long-run notes mention fueling practice.", ["6"]),
            ("28 minutes at controlled marathon effort inside the session.", ["28"]),
            ("17 minutes at comfortably hard, controlled effort.", ["17"]),
            ("3 controlled blocks of 6 minutes with easy recovery.", ["3", "6"]),
            ("race week phase · first finish campaign · placed to preserve recovery around demanding work.", []),
            ("Baseline calibrated: VO2max 41.5 from your watch pulled Endurance toward 62", ["41", "62"]),
            ("Baseline credit: 12 Apple Health workouts in the 60 days before APEX", ["12"]),
            ("VO2max measured at 41.5. Endurance anchored toward 62", ["41", "62"]),
            ("Wearable cardio (35 min) fed Endurance", ["35"]),
            ("Wearable strength work (40 min) fed Strength", ["40"]),
            ("Imported mobility session (25 min) fed Flexibility", ["25"]),
            ("Apple Sleep Score 84 supported the planned training day", ["84"]),
            ("Recovery score 71 supported the planned training day", ["71"]),
            ("Meal schedule completed with a 88/100 rhythm signal. Health consistency gained context", ["88/100"]),
            ("All planned meals were logged, but their timing rhythm was 54/100", ["54/100"]),
            ("APEX will keep all 6 training days while changing how stress is placed across the week.", ["6"]),
            ("Bench Press · planned prescription", []),
            ("Long run moved from 2027-01-14 to 2027-01-15 because Camp Alpha occupies the original date. The original prescription remains visible.", ["14", "15", "Camp Alpha"]),
        ]
        for (sentence, values) in sentences {
            state.language = .romanian
            let romanian = state.text(sentence)
            for language in [AppLanguage.german, .swissGerman, .italian, .spanish, .portuguese, .japanese, .thai, .romanian] {
                state.language = language
                let shown = state.text(sentence)
                XCTAssertNotEqual(shown, AppBrand.displayText(sentence), language.rawValue)
                if language != .romanian { XCTAssertNotEqual(shown, romanian, language.rawValue) }
                for value in values { XCTAssertTrue(shown.contains(value), "\(language.rawValue): \(shown)") }
            }
            state.language = .english
            XCTAssertEqual(state.text(sentence), AppBrand.displayText(sentence))
        }
        state.language = .german
        XCTAssertEqual(state.text("17 minutes at comfortably hard, controlled effort."), "17 Minuten angenehm hart und kontrolliert.")
        XCTAssertEqual(
            state.text("race week phase · first finish campaign · placed to preserve recovery around demanding work."),
            "Rennwoche Phase · Erstes Finish Kampagne · so gelegt, dass rund um harte Einheiten genug Erholung bleibt."
        )
        XCTAssertEqual(
            state.text("There are 61 days until the race, which is shorter than Orbit’s 12-week marathon-specific block. Choose a later event or change the objective rather than compressing the progression."),
            "Bis zum Wettkampf sind es noch 61 Tage – weniger als Orbits 12-wöchiger marathonspezifischer Block. Wähle ein späteres Event oder ändere das Ziel, statt die Steigerung zu stauchen."
        )
        XCTAssertEqual(state.text("VO2max measured at 41.5. Endurance anchored toward 62"),
                       "VO2max gemessen: 41,5. Ausdauer ausgerichtet auf 62")
        XCTAssertEqual(state.text("Wearable cardio (35 min) fed Endurance"), "Wearable-Cardio (35 min) hat Ausdauer gestärkt")
        state.language = .spanish
        XCTAssertEqual(state.text("3 campaign sessions are recorded as completed."), "3 sesiones de la campaña registradas como completadas.")
    }

    /// Thai letters show at once whether an English word is left, and every table holds the same keys.
    func testMovementAndSupplementLibrariesReadInThePersonsLanguage() throws {
        let state = LanguageState.shared
        let previous = state.language
        defer { state.language = previous }
        state.language = .thai

        for item in ExerciseCatalog.all {
            let line = ExerciseCatalog.localizedNote(item.note, language: state)
            XCTAssertNil(line.firstMatch(of: #/[A-Za-z]{3,}/#), line)
        }
        for entry in SupplementCatalogue.all {
            let line = SupplementCatalogue.localizedDose(entry.formattedDose(2.5), language: state)
                + state.text(entry.timing) + state.text(entry.name)
            XCTAssertNotEqual(state.text(entry.timing), entry.timing)
            if !["IU", "billion CFU"].contains(entry.unit) { XCTAssertFalse(line.contains(entry.unit), line) }
        }
        for source in HydrationSource.allCases where ![.iPhone, .healthKitExternal].contains(source) {
            XCTAssertNotEqual(state.text(source.label), source.label)
        }

        // A name only the library knows, and one the programme's own table knows better.
        state.language = .japanese
        XCTAssertEqual(state.text("Trap Bar Deadlift"), "トラップバーデッドリフト")
        state.language = .german
        XCTAssertEqual(state.text("Glute Bridge"), "Gesäßbrücke")
        XCTAssertEqual(ExerciseCatalog.search("Gesäßbr", category: "all", language: .german).first?.name, "Glute Bridge")
        XCTAssertEqual(SupplementCatalogue.localizedDose("2.5 g", language: state), "2,5 g")
        XCTAssertEqual(SupplementCatalogue.localizedDose("5000 IU", language: state), "5000 IE")
        state.language = .english
        XCTAssertEqual(ExerciseCatalog.localizedNote("Bench or Plyo Box or Step · chest, triceps, frontDelts", language: state),
                       "Bench / Plyo Box / Step · Chest, Triceps, Front delts")
    }

    /// A list of movements asks for every name. Trying the sentence patterns on each took a tenth of a second.
    func testMovementNamesAreFoundWithoutTryingTheSentencePatterns() {
        let state = LanguageState.shared
        let previous = state.language
        defer { state.language = previous }
        for language in AppLanguage.allCases where language != .english {
            state.language = language
            LanguageState.compiledPatterns = [:]
            for item in ExerciseCatalog.choices { _ = state.text(item.name) }
            XCTAssertEqual(LanguageState.compiledPatterns.count, 0, language.rawValue)
        }
        state.language = .german
        XCTAssertNotEqual(state.text("Very active day: oats 45 g instead of 80 g."), "Very active day: oats 45 g instead of 80 g.")
        XCTAssertGreaterThan(LanguageState.compiledPatterns.count, 0)
    }

    /// The website and older builds read the stored name, so an untouched "Frühstück" stays "Breakfast" there.
    func testAnUntouchedMealNameIsStoredInEnglish() {
        let state = LanguageState.shared
        let previous = state.language
        defer { state.language = previous }
        state.language = .german
        let request = MealComposerRequest.create(date: .now, slot: "breakfast")
        XCTAssertEqual(request.shownName("Breakfast", in: state), "Frühstück")
        XCTAssertEqual(request.storedName("Frühstück", in: state), "Breakfast")
        XCTAssertEqual(request.storedName("Frühstück bei Oma", in: state), "Frühstück bei Oma")
        for (typed, name) in [("Chicken with rice\n", "Chicken with rice"), ("Chicken with \n", "Chicken with rice"),
                              ("Chicken \nwith rice", "Chicken with rice"), ("Chicken\nRice", "Chicken Rice"), ("Soup", "Soup")] {
            XCTAssertEqual(MealComposerRequest.oneLine(typed, after: "Chicken with rice"), name, typed)
        }
        XCTAssertEqual(request.shownName("Frühstück bei Oma", in: state), "Frühstück bei Oma")
    }

    func testOneOfSomethingIsCountedInTheSingular() {
        let state = LanguageState.shared
        let previous = state.language
        defer { state.language = previous }
        state.language = .english
        let counted = [("1 rep", "%d reps"), ("1 session", "%d sessions"), ("1 exercise", "%d exercises"), ("1 completion", "%d completions"),
                       ("1 day apart", "%d days apart"), ("1 completed workout between", "%d completed workouts between"),
                       ("Logged on 1 day", "Logged on %d days")]
        XCTAssertEqual(state.count(0, one: "1 rep", many: "%d reps"), "0 reps")
        XCTAssertEqual(state.count(2, one: "1 rep", many: "%d reps"), "2 reps")
        for (one, many) in counted { XCTAssertEqual(state.count(1, one: one, many: many), one) }
        for language in [AppLanguage.german, .swissGerman, .italian, .spanish, .portuguese, .romanian] {
            state.language = language
            // "rep" is shortened to one form in most languages.
            for (one, many) in counted.dropFirst() {
                let shown = state.count(1, one: one, many: many)
                XCTAssertNotEqual(shown, one, language.rawValue)
                XCTAssertNotEqual(shown, state.format(many, 1), "\(language.rawValue): \(shown)")
            }
        }

        state.language = .romanian
        XCTAssertEqual([2, 19, 20, 45, 100, 101, 119, 120].map { state.count($0, one: "1 session", many: "%d sessions") },
                       ["2 sesiuni", "19 sesiuni", "20 de sesiuni", "45 de sesiuni", "100 de sesiuni", "101 sesiuni", "119 sesiuni", "120 de sesiuni"])
        XCTAssertEqual(state.count(25, one: "1 day apart", many: "%d days apart"), "la 25 de zile distanță")
    }

    /// Romanian says "19 zile", but "20 de zile": every sentence with a number goes through one rule.
    func testRomanianJoinsAnAmountFromTwentyOnToItsNoun() {
        let state = LanguageState.shared
        let previous = state.language
        defer { state.language = previous }
        state.language = .romanian

        XCTAssertEqual([1, 2, 19, 20, 21, 99, 100, 101, 119, 120, 1_015, 1_234].map { state.format("%d days", $0) },
                       ["1 zile", "2 zile", "19 zile", "20 de zile", "21 de zile", "99 de zile", "100 de zile", "101 zile", "119 zile",
                        "120 de zile", "1.015 zile", "1.234 de zile"])
        let sentences: [(String, [CVarArg], String)] = [
            ("Taken on %d of %d days · longest streak %d days", [20, 30, 21], "Luată în 20 din 30 de zile · cea mai lungă serie 21 de zile"),
            ("Taken on %d of %d days · longest streak %d days", [25, 119, 3], "Luată în 25 din 119 zile · cea mai lungă serie 3 zile"),
            ("SET %d OF %d", [20, 25], "SETUL 20 DIN 25"),
            ("%d SETS · %@ %@", [20, "30", "s"], "20 DE SETURI · 30 s"),
            ("%d millilitres water", [250], "250 de mililitri de apă"),
            ("%d / 300 points", [120], "120 / 300 de puncte"),
            ("%d kcal", [450], "450 kcal"), ("%d min", [45], "45 min"), ("%d ml", [250], "250 ml"), ("%d g", [30], "30 g"),
            ("%.1f km", [22.5], "22,5 km"), ("%.0f kg", [100.0], "100 kg"), ("%d percent", [80], "80 la sută"),
            ("%+.1f over %d days · tap for the full story", [22.5, 28], "+22,5 în 28 de zile · apasă pentru povestea completă"),
            ("%@ steps · %@", ["8.432", "x"], "8.432 de pași · x"), ("%@ steps · %@", ["2.012", "x"], "2.012 pași · x"),
            // A name a person typed stays as it is, also when it looks like an amount.
            ("%@ · %d items", ["20 zile fără zahăr", 3], "20 zile fără zahăr · 3 elemente"),
            ("%@ · %d items", ["Prânz", 24], "Prânz · 24 de elemente"),
        ]
        for (key, values, expected) in sentences {
            XCTAssertEqual(state.language.locale.format(state.text(key), values), expected)
        }
        XCTAssertEqual(state.text("42 minutes at comfortably hard, controlled effort."), "42 de minute la un efort susținut, dar controlat.")
        XCTAssertEqual(state.text("12 minutes at comfortably hard, controlled effort."), "12 minute la un efort susținut, dar controlat.")
        XCTAssertEqual(state.text("Baseline credit: 24 Apple Health workouts in the 60 days before FITR MAX"),
                       "Credit inițial: 24 de antrenamente Apple Health în cele 60 de zile dinainte de FITR MAX")

        let locale = state.language.locale
        XCTAssertEqual(["12", "15–20", "20–115", "1.234", "22,5", "+25", "MAX", ""].map { locale.noun("repetări", after: $0) },
                       ["repetări", "de repetări", "repetări", "de repetări", "repetări", "de repetări", "repetări", "repetări"])
        XCTAssertEqual([locale.noun("REPETĂRI", after: "20"), locale.noun("kg", after: "20"), locale.noun("selectate", after: "20")],
                       ["DE REPETĂRI", "kg", "selectate"])
        XCTAssertEqual(ExerciseLogging.localized("20 reps", language: state), "20 de repetări")
        XCTAssertEqual(ExerciseLogging.localized("45 seconds", language: state), "45 de secunde")

        state.language = .german
        XCTAssertEqual(state.format("%d days", 20), "20 Tage")
        XCTAssertEqual(state.language.locale.noun("minute", after: "20"), "minute")
    }

    func testHydrationPresetNamesAreNaturalInEveryOfferedLanguage() {
        let state = LanguageState.shared
        let previous = state.language
        defer { state.language = previous }

        let expected: [AppLanguage: [String]] = [
            .german: ["Glas", "Flasche", "Kaffee", "Tee", "Saft", "Proteinshake"],
            .swissGerman: ["Glas", "Flasche", "Kaffee", "Tee", "Saft", "Proteinshake"],
            .italian: ["Bicchiere", "Bottiglia", "Caffè", "Tè", "Succo", "Frullato"],
            .spanish: ["Vaso", "Botella", "Café", "Té", "Zumo", "Batido"],
            .portuguese: ["Copo", "Garrafa", "Café", "Chá", "Sumo", "Batido"],
            .japanese: ["コップ", "ボトル", "コーヒー", "お茶", "ジュース", "プロテインシェイク"],
            .romanian: ["Pahar", "Sticlă", "Cafea", "Ceai", "Suc", "Shake proteic"],
            .thai: ["แก้ว", "ขวด", "กาแฟ", "ชา", "น้ำผลไม้", "โปรตีนเชค"],
        ]
        let canonical = HydrationLedger.defaultPresetTemplates.map(\.name)

        for (language, translations) in expected {
            state.language = language
            XCTAssertEqual(canonical.map(state.text), translations, "Bad hydration terms for \(language.rawValue)")
        }

        state.language = .romanian
        XCTAssertEqual(state.hydrationPresetName("Glass"), "Pahar")
        XCTAssertEqual(state.hydrationPresetName("Paharul meu mare"), "Paharul meu mare")
    }

    func testRomanianSessionBriefingUsesNaturalTrainingLanguage() {
        let state = LanguageState.shared
        let previous = state.language
        defer { state.language = previous }
        state.language = .romanian

        XCTAssertEqual(state.text("Worked today"), "Zone vizate azi")
        XCTAssertEqual(state.text("Also involved"), "Alți mușchi implicați")
        XCTAssertEqual(state.text("Why this shape"), "De ce este structurată așa")
        XCTAssertEqual(state.text("Range of motion"), "Mobilitate articulară")
        XCTAssertEqual(state.text("Mobility and reset"), "Mobilitate și detensionare")
        XCTAssertEqual(
            state.text("Range you can control is the range you keep. This works the hips and the upper back through positions that sitting takes away, holding them long enough for the nervous system to accept them."),
            "Controlul contează mai mult decât amplitudinea. Sesiunea mobilizează șoldurile și partea superioară a spatelui în poziții pe care statul prelungit pe scaun le limitează, fără să forțeze capătul mișcării."
        )
        XCTAssertEqual(
            state.text("Breathe out at the end of each position. Holding your breath keeps the tension you came to release."),
            "Expiră lent la capătul fiecărei mișcări și păstrează respirația relaxată. Dacă trebuie să-ți ții respirația, redu amplitudinea."
        )
    }

    func testEnglishReturnsCanonicalSharedValue() {
        let state = LanguageState.shared
        let previous = state.language
        defer { state.language = previous }
        state.language = .english

        XCTAssertEqual(state.text("Heart Bowl"), "Heart Bowl")
    }
}
