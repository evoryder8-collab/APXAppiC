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
            ("Long run moved from 2027-01-14 to 2027-01-15 because Camp Alpha occupies the original date. The original prescription remains visible.", ["14", "15", "Camp Alpha"]),
        ]
        for (sentence, values) in sentences {
            state.language = .romanian
            let romanian = state.text(sentence)
            for language in [AppLanguage.german, .swissGerman, .italian, .spanish, .portuguese, .japanese, .thai, .romanian] {
                state.language = language
                let shown = state.text(sentence)
                XCTAssertNotEqual(shown, sentence, language.rawValue)
                if language != .romanian { XCTAssertNotEqual(shown, romanian, language.rawValue) }
                for value in values { XCTAssertTrue(shown.contains(value), "\(language.rawValue): \(shown)") }
            }
            state.language = .english
            XCTAssertEqual(state.text(sentence), sentence)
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
        state.language = .spanish
        XCTAssertEqual(state.text("3 campaign sessions are recorded as completed."), "3 sesiones de la campaña registradas como completadas.")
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
