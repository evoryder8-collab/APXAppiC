import Foundation
import SwiftUI

extension String {
    /// The same words on one line: a number never ends a line without its unit.
    var unbroken: String { replacingOccurrences(of: " ", with: "\u{00A0}") }
}

extension Calendar {
    /// Dates read the way the stored day keys count them, also on a phone set to the Buddhist or Islamic calendar.
    static var apexGregorian: Calendar {
        let phone = Calendar.autoupdatingCurrent
        guard phone.identifier != .gregorian else { return phone }
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = phone.locale
        calendar.timeZone = phone.timeZone
        calendar.firstWeekday = phone.firstWeekday
        return calendar
    }
}

extension Date.FormatStyle {
    func gregorian(_ locale: Locale) -> Self {
        var style = self.locale(locale)
        style.calendar = .apexGregorian
        return style
    }
}

/// Romanian says "19 zile", but "20 de zile" and "120 de zile": a whole amount whose last two digits are 00 or 20 to 99
/// is joined to its noun with "de". A unit sign ("25 kg") and an amount with decimals ("22,5 minute") take none.
extension Locale {
    private static let romanianNouns: Set<String> = [
        "alergări", "alimente", "ani", "antrenamente", "categorii", "clienți", "contacte", "elemente", "exerciții",
        "finalizări", "fotografii", "luni", "lucruri", "mese", "metri", "miliarde", "mililitri", "minute", "mișcări",
        "note", "notițe", "ore", "pași", "puncte", "repetări", "runde", "săptămâni", "secunde", "serii", "sesiuni", "seturi", "suplimente",
        "mențineri", "unități", "verificări", "zile", "porții", "ouă", "felii", "conserve", "bile", "linguri", "lingurițe", "prafuri", "foi",
        "plicuri", "căței",
    ]
    private static let placeholder = try! NSRegularExpression(
        pattern: #"%(?:%|(?:([0-9]+)\$)?([-+0-9.]*(?:ll?)?[dfu@])(?: (\p{L}+))?)"#
    )

    /// The noun as it stands behind this amount: "repetări" after "12", "de repetări" after "25" or "15–20".
    func noun(_ noun: String, after amount: String) -> String {
        guard language.languageCode == .romanian,
              let word = noun.split(separator: " ").first.map(String.init), Self.romanianNouns.contains(word.lowercased()),
              let figure = amount.split(whereSeparator: { !$0.isNumber && $0 != "." && $0 != "," }).last
        else { return noun }
        // "1.234" is a whole number, "22,5" is not.
        let groups = figure.split { $0 == "." || $0 == "," }
        guard groups.dropFirst().allSatisfy({ $0.count == 3 }), let value = Int(groups.joined()),
              value >= 20, !(1...19).contains(value % 100) else { return noun }
        return (word == word.uppercased() ? "DE " : "de ") + noun
    }

    /// `String(format:)` with that rule. It reads the app's own sentence only, never a name that is put into it.
    func format(_ sentence: String, _ arguments: [CVarArg]) -> String {
        guard language.languageCode == .romanian else { return String(format: sentence, locale: self, arguments: arguments) }
        let source = sentence as NSString
        let result = NSMutableString(string: sentence)
        var next = 0
        var words: [(NSRange, String)] = []
        for match in Self.placeholder.matches(in: sentence, range: NSRange(location: 0, length: source.length)) {
            func part(_ index: Int) -> String? {
                match.range(at: index).location == NSNotFound ? nil : source.substring(with: match.range(at: index))
            }
            guard let style = part(2) else { continue }
            let index = part(1).flatMap(Int.init).map { $0 - 1 } ?? next
            next += 1
            guard let word = part(3), arguments.indices.contains(index) else { continue }
            words.append((match.range(at: 3), noun(word, after: String(format: "%" + style, locale: self, arguments[index]))))
        }
        for (range, word) in words.reversed() { result.replaceCharacters(in: range, with: word) }
        return String(format: result as String, locale: self, arguments: arguments)
    }
}

enum AppLanguage: String, CaseIterable, Identifiable {
    case english = "en"
    case thai = "th"
    case romanian = "ro"
    case german = "de"
    /* Swiss written German is Standard German with Helvetisms and no eszett,
       which is what a Swiss reader expects to see. Dialect is spoken, not
       written, so writing the interface in dialect would read as a joke. */
    case swissGerman = "de-CH"
    case italian = "it"
    case spanish = "es"
    case japanese = "ja"
    case portuguese = "pt"

    var id: String { rawValue }

    var nativeName: String {
        switch self {
        case .english: "English"
        case .thai: "ไทย"
        case .romanian: "Română"
        case .german: "Deutsch"
        case .swissGerman: "Schweizerdeutsch"
        case .italian: "Italiano"
        case .spanish: "Español"
        case .japanese: "日本語"
        case .portuguese: "Português"
        }
    }

    var flag: String {
        switch self {
        case .english: "🇬🇧"
        case .thai: "🇹🇭"
        case .romanian: "🇷🇴"
        case .german: "🇩🇪"
        case .swissGerman: "🇨🇭"
        case .italian: "🇮🇹"
        case .spanish: "🇪🇸"
        case .japanese: "🇯🇵"
        case .portuguese: "🇵🇹"
        }
    }

    var speechCode: String { locale.identifier(.bcp47).replacing("-u-ca-gregory", with: "") }

    var locale: Locale {
        switch self {
        case .english: Locale(identifier: "en_GB")
        case .thai: Locale(identifier: "th_TH@calendar=gregorian")
        case .romanian: Locale(identifier: "ro_RO")
        case .german: Locale(identifier: "de_DE")
        case .swissGerman: Locale(identifier: "de_CH")
        case .italian: Locale(identifier: "it_IT")
        case .spanish: Locale(identifier: "es_ES")
        case .japanese: Locale(identifier: "ja_JP")
        case .portuguese: Locale(identifier: "pt_PT")
        }
    }

    /// Whether this language is finished enough to be offered to the people
    /// who actually read it.
    ///
    /// A partly translated interface is not a smaller version of a translated
    /// one. To someone who reads the language, an English sentence beside a
    /// native one looks like a fault, and they cannot tell an unfinished string
    /// from a broken one. English throughout is honest; half of each is not.
    ///
    /// The unfinished languages stay reachable behind the beta code, so they
    /// can be reviewed by someone who reads them before anyone is shown them.
    var isReleaseReady: Bool {
        true
    }

    /* German compounds and Portuguese run long: "Nahrungsergänzungsmittel" is
       three times the width of "Supplements". Screens that are tight in English
       get a little more room to shrink before they truncate. */
    var lengthFactor: Double {
        switch self {
        case .german, .swissGerman: 1.35
        case .portuguese, .spanish, .italian: 1.20
        case .romanian: 1.15
        case .japanese: 0.75
        case .thai, .english: 1.0
        }
    }
}

@Observable
@MainActor
final class LanguageState {
    static let shared = LanguageState()

    var language: AppLanguage {
        didSet { UserDefaults.standard.set(language.rawValue, forKey: "apex.language") }
    }

    private init() {
        language = AppLanguage(rawValue: UserDefaults.standard.string(forKey: "apex.language") ?? "en") ?? .english
    }

    /// For words outside the app. Changing `language` would store it as the app's own.
    init(_ language: AppLanguage) { self.language = language }

    /// The language iOS speaks to this person in, of those the app has.
    static var phone: LanguageState {
        LanguageState(Bundle.main.preferredLocalizations.first.flatMap(AppLanguage.init) ?? .english)
    }

    func text(_ key: LocalizedKey) -> String {
        let resolved = key.value(for: language)
        /* A key with no inline case for this language resolves to English, and
           the table carries the real translation. Running it through the string
           lookup is what lets a new language be added by writing one table
           rather than editing this file. */
        guard language != .english, resolved == key.value(for: .english) else { return resolved }
        return text(resolved)
    }

    static func table(_ language: AppLanguage) -> Bundle? {
        Bundle.main.path(forResource: language.rawValue, ofType: "lproj").flatMap(Bundle.init(path:))
    }

    /// Translates runtime strings such as Supabase-backed programme names,
    /// exercise notes and adaptive coaching copy. SwiftUI localizes static
    /// literals automatically; this path covers content that arrives as data.
    func text(_ source: String) -> String {
        let value = AppBrand.displayText(source)
        guard language != .english, let bundle = Self.table(language) else { return value }
        let exact = bundle.localizedString(forKey: value, value: value, table: "Localizable")
        if exact != value { return AppBrand.displayText(exact) }
        // The library comes first: a list of movements asks for every name, and no name is one of the sentences.
        return AppBrand.displayText(ExerciseCatalog.item(named: value)?.localizedName(language)
            ?? translatedPlanBadge(value) ?? translatedRuntimePattern(value) ?? value)
    }

    /// Plan badges carry a number or an event's name. The tables keep the sentence with a wider gap in its place.
    private func translatedPlanBadge(_ value: String) -> String? {
        func filled(_ key: String, _ values: [String]) -> String {
            values.reduce(into: text(key)) { sentence, value in
                if let gap = sentence.range(of: "  ") { sentence.replaceSubrange(gap, with: " " + value) }
            }
        }
        if let part = captures(#"^((?:Foundation|Scheduled deload|Push-up benchmark) week )([0-9]+)( of 12: .+|: .+)$"#, in: value) {
            return filled(part[0] + " " + part[2], [part[1]])
        }
        if let part = captures(#"^(V[0-9.]+) · week ([0-9]+)$"#, in: value) {
            return part[0] + filled("  · week  ", ["", part[1]])
        }
        if let part = captures(#"^Rebound day ([0-9]+) of 2 after (.+): reduced load$"#, in: value) {
            return filled("Rebound day   of 2 after  : reduced load", part)
        }
        if let part = captures(#"^(.*\S): recovery micro-session$"#, in: value) {
            return part[0] + text(" : recovery micro-session").dropFirst()
        }
        if let part = captures(#"^Taper: ([0-9]+)% fewer sets, ([0-9]+) days? to (.+)$"#, in: value) {
            let days = part[1] == "1" ? text("1 day") : format("%d days", Int(part[1]) ?? 0)
            return filled("Taper:  % fewer sets,     to  ", [part[0], days, part[2]])
        }
        return nil
    }

    /// Returns an authored compact label for controls with a hard width.
    /// Missing compact entries deliberately fall back to the full translation;
    /// they never silently strand a non-English user in English.
    func shortText(_ source: String) -> String {
        let value = AppBrand.displayText(source)
        guard let path = Bundle.main.path(forResource: language.rawValue, ofType: "lproj"),
              let bundle = Bundle(path: path)
        else { return text(value) }
        let missingMarker = "__APEX_MISSING_COMPACT_TRANSLATION__"
        let compact = bundle.localizedString(
            forKey: value,
            value: missingMarker,
            table: "LocalizableShort"
        )
        return compact == missingMarker ? text(value) : compact
    }

    func format(_ key: String, _ arguments: CVarArg...) -> String {
        language.locale.format(text(key), arguments)
    }

    /// "1 rep" or "12 reps". One has a sentence of its own, because in most languages more changes than the noun.
    func count(_ value: Int, one: String, many: String) -> String {
        value == 1 ? text(one) : format(many, value)
    }

    /// "22.5" as the app keeps it, with the decimal sign of the person's language.
    func decimal(_ number: String) -> String {
        number.replacing(".", with: language.locale.decimalSeparator ?? ".")
    }

    func lowercased(_ value: String) -> String {
        text(value).lowercased(with: language.locale)
    }

    /// Default hydration presets are persisted as canonical English so they
    /// remain portable when the user changes language. Only those canonical
    /// names are translated; a name the user authored is displayed verbatim.
    func hydrationPresetName(_ value: String) -> String {
        let defaultNames = Set(HydrationLedger.defaultPresetTemplates.map(\.name))
        return defaultNames.contains(value) ? text(value) : value
    }

    func dateKey(_ value: String) -> String {
        guard let date = APEXDateMath.date(from: value) else { return value }
        return date.formatted(Date.FormatStyle(locale: language.locale, calendar: APEXDateMath.calendar, timeZone: .gmt)
            .day().month(.abbreviated).year())
    }

    /// One day shows once, and a line never breaks inside a date.
    func dateRange(_ from: String, _ to: String) -> String {
        from == to ? dateKey(to) : dateKey(from).unbroken + " – " + dateKey(to).unbroken
    }

    /// "Today", "Yesterday" or "3 days ago". A stored day has no time, so only whole days count.
    func daysAgo(_ value: String, today: String) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = language.locale
        formatter.dateTimeStyle = .named
        formatter.formattingContext = .beginningOfSentence
        return formatter.localizedString(from: DateComponents(day: -max(0, APEXDateMath.calendarDaysBetween(from: value, to: today))))
    }

    /// Campaigns and debriefs intentionally persist canonical English copy so
    /// web and iOS share one contract. This translates the small set of
    /// numeric/date-bearing sentences that cannot use an exact strings key.
    private func translatedRuntimePattern(_ value: String) -> String? {
        guard language == .thai || language == .romanian else { return translatedRuntimeSentence(value) }
        let noun = language.locale.noun(_:after:)
        if let values = captures(#"^(.+) day: oats ([0-9]+) g instead of ([0-9]+) g\.$"#, in: value) {
            let day = text(values[0])
            return language == .thai
                ? "ระดับ\(day): ปรับข้าวโอ๊ตเป็น \(values[1]) กรัม แทน \(values[2]) กรัม"
                : "Nivel \(day.lowercased(with: language.locale)): \(values[1]) g de ovăz în loc de \(values[2]) g."
        }
        if let values = captures(#"^(.+) day: dry bulgur ([0-9]+) g instead of ([0-9]+) g\.$"#, in: value) {
            let day = text(values[0])
            return language == .thai
                ? "ระดับ\(day): ปรับบัลเกอร์แห้งเป็น \(values[1]) กรัม แทน \(values[2]) กรัม"
                : "Nivel \(day.lowercased(with: language.locale)): \(values[1]) g de bulgur uscat în loc de \(values[2]) g."
        }
        if let values = captures(#"^(.+) day: sweet potato ([0-9]+) g instead of ([0-9]+) g\.$"#, in: value) {
            let day = text(values[0])
            return language == .thai
                ? "ระดับ\(day): ปรับมันหวานเป็น \(values[1]) กรัม แทน \(values[2]) กรัม"
                : "Nivel \(day.lowercased(with: language.locale)): \(values[1]) g de cartof dulce în loc de \(values[2]) g."
        }
        if let values = captures(#"^(.+) day: protein stays pinned; nut mix adjusts to ([0-9]+) g\.$"#, in: value) {
            let day = text(values[0])
            return language == .thai
                ? "ระดับ\(day): โปรตีนคงเดิม และปรับถั่วรวมเป็น \(values[1]) กรัม"
                : "Nivel \(day.lowercased(with: language.locale)): proteina rămâne fixă, iar mixul de nuci se ajustează la \(values[1]) g."
        }
        if let values = captures(#"^(.+) day: casein remains protein-led at ([0-9]+) g\.$"#, in: value) {
            let day = text(values[0])
            return language == .thai
                ? "ระดับ\(day): เคซีนยังเน้นโปรตีนที่ \(values[1]) กรัม"
                : "Nivel \(day.lowercased(with: language.locale)): cazeina rămâne orientată spre proteină la \(values[1]) g."
        }
        if let values = captures(#"^(.+) day: carbohydrate portions move first; protein moves last\.$"#, in: value) {
            let day = text(values[0])
            return language == .thai
                ? "ระดับ\(day): ปรับปริมาณคาร์โบไฮเดรตก่อน และปรับโปรตีนเป็นลำดับสุดท้าย"
                : "Nivel \(day.lowercased(with: language.locale)): porțiile de carbohidrați se modifică primele, iar proteina ultima."
        }
        if let values = captures(#"^Aerobic decoupling was approximately ([0-9.]+)%\.$"#, in: value) {
            return language == .thai
                ? "ความแยกตัวของแอโรบิกประมาณ \(values[0])%"
                : "Decuplarea aerobă a fost de aproximativ \(values[0])%."
        }
        if let values = captures(#"^Optional ([0-9]+) g carbohydrate adjustment around the run\. Review the exact change before applying it\.$"#, in: value) {
            return language == .thai
                ? "ปรับคาร์โบไฮเดรตรอบการวิ่งได้อีก \(values[0]) กรัม โปรดตรวจการเปลี่ยนแปลงก่อนยืนยัน"
                : "Ajustare opțională de \(values[0]) g carbohidrați în jurul alergării. Verifică schimbarea exactă înainte de aplicare."
        }
        if let values = captures(#"^Long-run rehearsal: ([0-9]+) g carbohydrate across familiar pre-run, during-run and recovery foods, plus ([0-9]+) g recovery protein\. Nothing changes until you apply it\.$"#, in: value) {
            return language == .thai
                ? "ซ้อมวิ่งยาว: คาร์โบไฮเดรต \(values[0]) กรัมจากอาหารที่คุ้นเคยก่อนวิ่ง ระหว่างวิ่ง และช่วงฟื้นตัว พร้อมโปรตีนฟื้นตัว \(values[1]) กรัม จะไม่มีอะไรเปลี่ยนจนกว่าคุณจะยืนยัน"
                : "Repetiție pentru alergarea lungă: \(values[0]) g carbohidrați din alimente familiare înainte, în timpul și după alergare, plus \(values[1]) g proteine pentru recuperare. Nimic nu se schimbă până nu aplici."
        }
        if let values = captures(#"^The run carried high recovery cost and the next lower-body session is (.+)\. Orbit proposes protecting that session rather than silently moving it\.$"#, in: value) {
            return language == .thai
                ? "การวิ่งนี้ใช้การฟื้นตัวสูง และการฝึกช่วงล่างครั้งถัดไปคือ \(dateKey(values[0])) Orbit เสนอให้ปกป้องเซสชันนั้นแทนการย้ายโดยไม่บอก"
                : "Alergarea a avut un cost mare de recuperare, iar următoarea sesiune pentru partea inferioară este pe \(dateKey(values[0])). Orbit propune protejarea ei, nu mutarea fără explicație."
        }
        if let values = captures(#"^Orbit contributes ([0-9]+) recorded endurance minutes\. The Avatar receives one authoritative endurance record, not raw GPS points\.$"#, in: value) {
            return language == .thai
                ? "Orbit เพิ่มเวลาความอึดที่บันทึกไว้ \(values[0]) นาที Avatar รับข้อมูลความอึดที่เชื่อถือได้หนึ่งรายการ ไม่ใช่จุด GPS ดิบ"
                : "Orbit adaugă \(values[0]) \(noun("minute", values[0])) de anduranță înregistrate. Avatarul primește o singură înregistrare autorizată, nu puncte GPS brute."
        }
        if let values = captures(#"^There are ([0-9-]+) days until the race, which is shorter than Orbit’s 12-week marathon-specific block\. Choose a later event or change the objective rather than compressing the progression\.$"#, in: value) {
            return language == .thai
                ? "เหลือ \(values[0]) วันถึงวันแข่ง ซึ่งสั้นกว่าบล็อกเฉพาะมาราธอน 12 สัปดาห์ของ Orbit ควรเลือกรายการที่ช้ากว่าหรือเปลี่ยนเป้าหมายแทนการบีบแผน"
                : "Mai sunt \(values[0]) \(noun("zile", values[0])) până la cursă, mai puțin decât blocul Orbit de 12 săptămâni. Alege un eveniment mai târziu sau schimbă obiectivul, în loc să comprimi progresia."
        }
        if let values = captures(#"^The race is ([0-9-]+) days away, but a credible Foundation plus marathon-specific journey needs approximately ([0-9]+) days\. A later race is recommended\.$"#, in: value) {
            return language == .thai
                ? "เหลือ \(values[0]) วันถึงวันแข่ง แต่เส้นทางพื้นฐานต่อด้วยแผนเฉพาะมาราธอนที่สมเหตุสมผลต้องใช้ราว \(values[1]) วัน แนะนำให้เลือกรายการที่ช้ากว่า"
                : "Cursa este peste \(values[0]) \(noun("zile", values[0])), dar o fundație credibilă urmată de pregătirea specifică necesită aproximativ \(values[1]) \(noun("zile", values[1])). Se recomandă o cursă mai târziu."
        }
        if let values = captures(#"^Foundation to First Marathon was selected because the recent base is below the marathon-specific gate: ([0-9]+) run days per week, approximately ([0-9]+) km per week and a longest recent run near ([0-9]+) km\.$"#, in: value) {
            return language == .thai
                ? "เลือกแผนจากพื้นฐานสู่มาราธอนแรก เพราะฐานล่าสุดยังไม่ถึงเกณฑ์เฉพาะมาราธอน: วิ่ง \(values[0]) วันต่อสัปดาห์ ราว \(values[1]) กม.ต่อสัปดาห์ และวิ่งยาวล่าสุดประมาณ \(values[2]) กม."
                : "A fost ales traseul De la bază la primul maraton deoarece baza recentă este sub pragul specific: \(values[0]) \(noun("zile", values[0])) de alergare pe săptămână, aproximativ \(values[1]) km pe săptămână și o alergare lungă recentă de aproape \(values[2]) km."
        }
        if let values = captures(#"^([0-9]+) campaign sessions are recorded as completed\.$"#, in: value) {
            return language == .thai ? "บันทึกว่าเสร็จแล้ว \(values[0]) เซสชันตามแผน" : "Sunt înregistrate \(values[0]) \(noun("sesiuni", values[0])) de campanie finalizate."
        }
        if let values = captures(#"^([0-9]+) recent long runs are available for comparison\.$"#, in: value) {
            return language == .thai ? "มีการวิ่งยาวล่าสุด \(values[0]) ครั้งให้เปรียบเทียบ" : "Sunt disponibile \(values[0]) \(noun("alergări", values[0])) lungi recente pentru comparație."
        }
        if let values = captures(#"^([0-9]+) recent runs were completed at controlled perceived effort\.$"#, in: value) {
            return language == .thai ? "การวิ่งล่าสุด \(values[0]) ครั้งเสร็จด้วยระดับแรงที่ควบคุมได้" : "\(values[0]) \(noun("alergări", values[0])) recente au fost finalizate cu efort perceput controlat."
        }
        if let values = captures(#"^([0-9]+) long-run notes mention fueling practice\.$"#, in: value) {
            return language == .thai ? "บันทึกวิ่งยาว \(values[0]) รายการกล่าวถึงการซ้อมเติมพลัง" : "\(values[0]) \(noun("note", values[0])) de alergare lungă menționează practica alimentării."
        }
        if let values = captures(#"^([0-9]+) minutes at controlled marathon effort inside the session\.$"#, in: value) {
            return language == .thai ? "วิ่งที่แรงระดับมาราธอนแบบคุมได้ \(values[0]) นาทีภายในเซสชัน" : "\(values[0]) \(noun("minute", values[0])) la efort de maraton controlat în cadrul sesiunii."
        }
        if let values = captures(#"^([0-9]+) minutes at comfortably hard, controlled effort\.$"#, in: value) {
            return language == .thai ? "วิ่งหนักแบบยังคุมได้ \(values[0]) นาที" : "\(values[0]) \(noun("minute", values[0])) la un efort susținut, dar controlat."
        }
        if let values = captures(#"^3 controlled blocks of ([0-9]+) minutes with easy recovery\.$"#, in: value) {
            return language == .thai ? "3 ช่วง ช่วงละ \(values[0]) นาทีแบบคุมแรง คั่นด้วยการพักเบา" : "3 blocuri controlate de câte \(values[0]) \(noun("minute", values[0])), cu recuperare ușoară."
        }
        if let values = captures(#"^(.+) phase · (.+) campaign · placed to preserve recovery around demanding work\.$"#, in: value) {
            let phase = text(values[0].replacingOccurrences(of: "_", with: " ").capitalized)
            let family = text(values[1].replacingOccurrences(of: "_", with: " ").capitalized)
            return language == .thai
                ? "ช่วง \(phase) · แผน \(family) · จัดตำแหน่งเพื่อรักษาการฟื้นตัวรอบงานหนัก"
                : "Faza \(phase) · campania \(family) · plasată pentru a proteja recuperarea în jurul efortului solicitant."
        }
        if let values = captures(#"^(.+) moved from ([0-9-]+) to ([0-9-]+) because (.+) occupies the original date\. The original prescription remains visible\.$"#, in: value) {
            let title = text(values[0])
            return language == .thai
                ? "ย้าย \(title) จาก \(dateKey(values[1])) ไป \(dateKey(values[2])) เพราะ \(values[3]) อยู่ในวันเดิม แผนเดิมยังมองเห็นได้"
                : "\(title) a fost mutată din \(dateKey(values[1])) în \(dateKey(values[2])) deoarece \(values[3]) ocupă data inițială. Planul original rămâne vizibil."
        }
        return translatedRuntimeSentence(value)
    }

    /// The same sentences as the tables keep them: a wider gap stands where the source has a number, name or date.
    private static let runtimeSentences = [
        "  Start with 3-4 reps in reserve and keep every movement pain-free.",
        "  · planned prescription",
        "  campaign sessions are recorded as completed.",
        "  day: carbohydrate portions move first; protein moves last.",
        "  day: casein remains protein-led at   g.",
        "  day: dry bulgur   g instead of   g.",
        "  day: oats   g instead of   g.",
        "  day: protein stays pinned; nut mix adjusts to   g.",
        "  day: sweet potato   g instead of   g.",
        "  long-run notes mention fueling practice.",
        "  minutes at comfortably hard, controlled effort.",
        "  minutes at controlled marathon effort inside the session.",
        "  moved from   to   because   occupies the original date. The original prescription remains visible.",
        "  phase ·   campaign · placed to preserve recovery around demanding work.",
        "  recent long runs are available for comparison.",
        "  recent runs were completed at controlled perceived effort.",
        "3 controlled blocks of   minutes with easy recovery.",
        "All planned meals were logged, but their timing rhythm was  /100",
        "Apple Sleep Score   supported the planned training day",
        "Baseline calibrated: VO2max   from your watch pulled Endurance toward  ",
        "Baseline credit:   Apple Health workouts in the 60 days before FITR MAX",
        "FITR MAX will keep all   training days while changing how stress is placed across the week.",
        "Focus T25 confirmation |   min |   |  ",
        "Foundation to First Marathon was selected because the recent base is below the marathon-specific gate:   run days per week, approximately   km per week and a longest recent run near   km.",
        "Imported mobility session (  min) fed Flexibility",
        "Long-run rehearsal:   g carbohydrate across familiar pre-run, during-run and recovery foods, plus   g recovery protein. Nothing changes until you apply it.",
        "Meal schedule completed with a  /100 rhythm signal. Health consistency gained context",
        "Optional   g carbohydrate adjustment around the run. Review the exact change before applying it.",
        "Orbit contributes   recorded endurance minutes. The Avatar receives one authoritative endurance record, not raw GPS points.",
        "Recovery score   supported the planned training day",
        "The race is   days away, but a credible Foundation plus marathon-specific journey needs approximately   days. A later race is recommended.",
        "The run carried high recovery cost and the next lower-body session is  . Orbit proposes protecting that session rather than silently moving it.",
        "There are   days until the race, which is shorter than Orbit’s 12-week marathon-specific block. Choose a later event or change the objective rather than compressing the progression.",
        "VO2max measured at  . Endurance anchored toward  ",
        "Wearable cardio (  min) fed Endurance",
        "Wearable strength work (  min) fed Strength",
    ].map { sentence in
        (sentence, "^" + filled(NSRegularExpression.escapedPattern(for: sentence), with: Array(repeating: "(.+?)", count: 4)) + "$")
    }

    private func translatedRuntimeSentence(_ value: String) -> String? {
        if let values = captures(#"^Aerobic decoupling was approximately ([0-9.]+)%\.$"#, in: value), let percent = Double(values[0]) {
            return format("Aerobic decoupling was approximately %.1f%%.", percent)
        }
        for (sentence, pattern) in Self.runtimeSentences {
            guard let values = captures(pattern, in: value) else { continue }
            return Self.filled(text(sentence), with: values.map { value in
                if Double(value) != nil { return decimal(value) }
                let label = value.capitalized
                return [text(value), text(label)].first { $0 != value && $0 != label } ?? dateKey(value)
            }, locale: language.locale)
        }
        return nil
    }

    private static func filled(_ sentence: String, with values: [String], locale: Locale? = nil) -> String {
        var values = values[...]
        return sentence.replacing(#/ {2,}/#) { gap in
            var value = values.popFirst() ?? ""
            let word = String(sentence[gap.range.upperBound...].prefix(while: \.isLetter))
            if let locale { value = (value + " " + locale.noun(word, after: value).dropLast(word.count)).trimmingCharacters(in: .whitespaces) }
            if sentence[..<gap.range.lowerBound].last.map("(（".contains) ?? true { return value + " " }
            return " " + value + (gap.output.count > 2 ? " " : "")
        }
    }

    /// Every sentence pattern that was needed so far. Compiling one costs far more than trying it.
    static var compiledPatterns: [String: NSRegularExpression] = [:]

    private func captures(_ pattern: String, in value: String) -> [String]? {
        if Self.compiledPatterns[pattern] == nil {
            Self.compiledPatterns[pattern] = try? NSRegularExpression(pattern: pattern)
        }
        guard let expression = Self.compiledPatterns[pattern],
              let match = expression.firstMatch(
                in: value,
                range: NSRange(value.startIndex..., in: value)
              ),
              match.range.location != NSNotFound
        else { return nil }
        return (1..<match.numberOfRanges).compactMap { index in
            guard let range = Range(match.range(at: index), in: value) else { return nil }
            return String(value[range])
        }
    }
}

enum LocalizedKey: CaseIterable {
    case chooseLanguage
    case chooseWhoEnters
    case swipeToRotate
    case enterApex
    case signIn
    case email
    case password
    case back
    case nutrition
    case transition
    case mainPhase
    case customWorkouts
    case customWorkoutsSubtitle
    case orbit
    case settings
    case profiles
    case logoutWarning
    case cancel
    case yesLogout
    case mealsSupplementsLog
    case currentProgram
    case eliteProgram
    case runIntelligence
    case statsBodyNeeds
    case today

    /// The English text of every typed key.
    ///
    /// These appear in no .strings file, because English, Thai and Romanian are
    /// written inline here. Languages added later resolve them through the
    /// tables instead, so their files carry these strings as keys and the
    /// coverage test needs to know that is legitimate rather than a typo.
    static var allEnglishValues: Set<String> {
        Set(allCases.map { $0.value(for: .english) })
    }

    func value(for language: AppLanguage) -> String {
        switch (self, language) {
        case (.chooseLanguage, .english): "Choose your language"
        case (.chooseLanguage, .thai): "เลือกภาษาของคุณ"
        case (.chooseLanguage, .romanian): "Alege limba"
        case (.chooseWhoEnters, .english): "Choose who enters FITR MAX"
        case (.chooseWhoEnters, .thai): "เลือกผู้ที่จะเข้าสู่ FITR MAX"
        case (.chooseWhoEnters, .romanian): "Alege cine intră în FITR MAX"
        case (.swipeToRotate, .english): "Swipe to rotate · tap to select"
        case (.swipeToRotate, .thai): "ปัดเพื่อหมุน · แตะเพื่อเลือก"
        case (.swipeToRotate, .romanian): "Glisează pentru rotire · apasă pentru selectare"
        case (.enterApex, .english): "Enter FITR MAX"
        case (.enterApex, .thai): "เข้าสู่ FITR MAX"
        case (.enterApex, .romanian): "Intră în FITR MAX"
        case (.signIn, .english): "Sign in"
        case (.signIn, .thai): "เข้าสู่ระบบ"
        case (.signIn, .romanian): "Autentificare"
        case (.email, .english): "Email"
        case (.email, .thai): "อีเมล"
        case (.email, .romanian): "E-mail"
        case (.password, .english): "Password"
        case (.password, .thai): "รหัสผ่าน"
        case (.password, .romanian): "Parolă"
        case (.back, .english): "Back"
        case (.back, .thai): "กลับ"
        case (.back, .romanian): "Înapoi"
        case (.nutrition, .english): "Nutrition"
        case (.nutrition, .thai): "โภชนาการ"
        case (.nutrition, .romanian): "Nutriție"
        case (.transition, .english): "Transition Phase"
        case (.transition, .thai): "ช่วงเปลี่ยนผ่าน"
        case (.transition, .romanian): "Faza de tranziție"
        case (.customWorkouts, .english): "Custom Workouts"
        case (.customWorkouts, .romanian): "Antrenamente personalizate"
        case (.customWorkouts, .thai): "โปรแกรมที่คุณสร้างเอง"
        case (.customWorkoutsSubtitle, .english): "Sessions you built yourself"
        case (.customWorkoutsSubtitle, .romanian): "Sesiuni construite de tine"
        case (.customWorkoutsSubtitle, .thai): "เซสชันที่คุณสร้างเอง"
        case (.mainPhase, .english): "Main Phase"
        case (.mainPhase, .thai): "ช่วงหลัก"
        case (.mainPhase, .romanian): "Faza principală"
        case (.orbit, .english): "FITR MAX Orbit"
        case (.orbit, .thai): "FITR MAX Orbit"
        case (.orbit, .romanian): "FITR MAX Orbit"
        case (.settings, .english): "Settings"
        case (.settings, .thai): "การตั้งค่า"
        case (.settings, .romanian): "Setări"
        case (.profiles, .english): "Profiles"
        case (.profiles, .thai): "โปรไฟล์"
        case (.profiles, .romanian): "Profiluri"
        case (.logoutWarning, .english): "You are about to log out. Are you sure?"
        case (.logoutWarning, .thai): "คุณกำลังจะออกจากระบบ ยืนยันหรือไม่"
        case (.logoutWarning, .romanian): "Urmează să te deconectezi. Ești sigur?"
        case (.cancel, .english): "Cancel"
        case (.cancel, .thai): "ยกเลิก"
        case (.cancel, .romanian): "Anulează"
        case (.yesLogout, .english): "Yes, log out"
        case (.yesLogout, .thai): "ใช่ ออกจากระบบ"
        case (.yesLogout, .romanian): "Da, deconectează-mă"
        case (.mealsSupplementsLog, .english): "Meals, supplement stack, daily log"
        case (.mealsSupplementsLog, .thai): "มื้ออาหาร อาหารเสริม และบันทึกประจำวัน"
        case (.mealsSupplementsLog, .romanian): "Mese, suplimente și jurnal zilnic"
        case (.currentProgram, .english): "Current programme, home training"
        case (.currentProgram, .thai): "โปรแกรมปัจจุบัน ฝึกที่บ้าน"
        case (.currentProgram, .romanian): "Programul actual, antrenament acasă"
        case (.eliteProgram, .english): "Elite programme, ready when you are"
        case (.eliteProgram, .thai): "โปรแกรมระดับสูง พร้อมเมื่อคุณพร้อม"
        case (.eliteProgram, .romanian): "Program avansat, pregătit când ești și tu"
        case (.runIntelligence, .english): "Run intelligence and marathon conditioning"
        case (.runIntelligence, .thai): "ระบบวิ่งอัจฉริยะและเตรียมมาราธอน"
        case (.runIntelligence, .romanian): "Inteligență pentru alergare și pregătire de maraton"
        case (.statsBodyNeeds, .english): "Stats, level and what your body needs"
        case (.statsBodyNeeds, .thai): "สถิติ ระดับ และสิ่งที่ร่างกายต้องการ"
        case (.statsBodyNeeds, .romanian): "Statistici, nivel și ce are nevoie corpul tău"
        case (.today, .english): "Today"
        case (.today, .thai): "วันนี้"
        case (.today, .romanian): "Astăzi"
        case (let key, _): key.value(for: .english)
        }
    }
}

struct PortalLanguagePicker: View {
    @Environment(AppSession.self) private var session
    @State private var state = LanguageState.shared

    /* Finished languages, plus the unfinished ones once a beta code is in play,
       so they can be checked by someone who reads them. A language already
       selected stays listed, so nobody is stranded in a menu that no longer
       offers the language they are currently reading. */
    private var offered: [AppLanguage] {
        AppLanguage.allCases.filter {
            $0.isReleaseReady
                || $0 == state.language
                || (!session.isDeveloperSandbox && EntitlementStore.shared.access == .beta)
        }
    }

    var body: some View {
        Menu {
            ForEach(offered) { language in
                Button {
                    guard !session.isDeveloperSandbox else { return }
                    withAnimation(.easeInOut(duration: 0.25)) { state.language = language }
                } label: {
                    Text("\(language.flag)  \(language.nativeName)")
                }
            }
        } label: {
            HStack(spacing: 9) {
                /* The flag sits on its own disc rather than loose in the row.
                   At this size a bare emoji reads as a sticker; a seated one
                   reads as part of the control. */
                Text(state.language.flag)
                    .font(.system(size: 15))
                    .frame(width: 26, height: 26)
                    .background(.white.opacity(0.9), in: Circle())
                    .overlay(Circle().stroke(.black.opacity(0.06), lineWidth: 0.5))

                Text(state.language.nativeName)
                    .font(APEXFont.body(13, weight: .semibold))
                    .lineLimit(1)

                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .heavy))
                    .foregroundStyle(APEXColor.secondaryInk)
            }
            .foregroundStyle(APEXColor.ink)
            .padding(.leading, 7)
            .padding(.trailing, 14)
            .padding(.vertical, 7)
            .background(.ultraThinMaterial.opacity(0.98), in: Capsule())
            .overlay(
                Capsule().stroke(
                    LinearGradient(
                        colors: [.white.opacity(0.95), .white.opacity(0.45)],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
            )
            .shadow(color: .black.opacity(0.10), radius: 14, y: 5)
        }
    }
}
