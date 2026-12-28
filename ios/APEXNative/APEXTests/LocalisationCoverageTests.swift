import Supabase
import XCTest
@testable import APEX

/// Guards against the two ways a screen ends up half-translated.
///
/// The app looked partly untranslated for a long time and the tables were not
/// the problem: 301 strings were written as bare literals that never asked for
/// a translation at all, and most of them already had Romanian and Thai
/// sitting unused in the files. Adding a language would have made that worse,
/// because the new table would have been just as ignored.
///
/// So two rules, enforced here rather than remembered. Every user-facing
/// string must go through the lookup, and every key the lookup asks for must
/// exist in every language shipped.
final class LocalisationCoverageTests: XCTestCase {

    /// Languages held to full parity with each other. A key present in one and
    /// absent in another is the shape of a half-finished pass, so these fail
    /// the moment they diverge.
    private let completeLanguages = ["de", "de-CH", "it", "es", "pt", "ja", "ro", "th"]

    /// Kept explicit so a newly introduced locale starts behind the parity gate
    /// until its full and compact tables are complete.
    private let inProgressLanguages: [String] = []

    private var languages: [String] { completeLanguages + inProgressLanguages }

    private func table(_ language: String) -> [String: String]? {
        guard let url = Bundle.main.url(forResource: "Localizable", withExtension: "strings",
                                        subdirectory: nil, localization: language)
        else { return nil }
        return NSDictionary(contentsOf: url) as? [String: String]
    }

    func testEveryLanguageHasATable() {
        for language in languages {
            XCTAssertNotNil(table(language), "no strings table for \(language)")
        }
    }

    func testEveryOfferedLanguageHasAuthoredAccessRecoveryCopy() throws {
        let fullKeys: Set<String> = [
            "Access needs attention",
            "FITR MAX could not confirm access for this account. Your account data has not been changed.",
            "This version of FITR MAX needs an update before it can open this account. Your account data has not been changed.",
            "Purchases are not available in this TestFlight build.",
            "Check access again",
            "Access is still unavailable. Try again when online, or sign out safely.",
            "Sign in again to check access.",
            "TestFlight access is included for every account through 31 December 2027.",
            "TestFlight access is active through 31 December 2027.",
            "Early access is active.",
            "Update FITR MAX to continue.",
            "Access is not available for this account.",
            "Review access",
        ]

        for language in languages {
            guard let translations = table(language) else { continue }
            let missing = fullKeys.subtracting(translations.keys)
            XCTAssertTrue(missing.isEmpty, "\(language) is missing access-recovery copy: \(missing.sorted())")
            let blank = fullKeys.filter {
                translations[$0]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false
            }
            XCTAssertTrue(blank.isEmpty, "\(language) has blank access-recovery copy: \(blank.sorted())")
        }

        let compactValues = [
            "en": "Review access", "de": "Zugriff prüfen", "de-CH": "Zugriff prüefe",
            "it": "Verifica accesso", "es": "Revisar acceso", "pt": "Rever acesso",
            "ja": "アクセス権を確認", "ro": "Verifică accesul", "th": "ตรวจสอบสิทธิ์",
        ]
        for (language, expected) in compactValues {
            guard let url = Bundle.main.url(
                forResource: "LocalizableShort",
                withExtension: "strings",
                subdirectory: nil,
                localization: language
            ) else {
                XCTFail("Missing compact table for \(language)")
                continue
            }
            let data = try Data(contentsOf: url)
            let compact = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String]
            XCTAssertEqual(compact?["Review access"], expected)
        }
    }

    func testEveryOfferedLanguageHasFoodDataAcknowledgementCopy() throws {
        let keys: Set<String> = [
            "Food data acknowledgements",
            "Legal & data",
            "Licensing, attribution and provenance stay here instead of cluttering individual nutrient rows.",
            "See where FITR MAX food data comes from and how it is adapted.",
            "FITR MAX uses adapted data from:",
            "Marija Langwagen, Jette Jakobsen and Anders Poulsen: The Danish Food Composition Database, version 6.1, May 2026, National Food Institute, Technical University of Denmark.",
            "Source dataset",
            "DTU disclaimer",
            "FITR MAX extracted, normalized and mapped selected source records to reviewed FITR MAX food entries. These changes are by FITR MAX; DTU does not endorse FITR MAX.",
            "DTU does not guarantee that the database is error-free or suitable for a particular purpose. Check the current package label when exact product values matter.",
        ]

        for language in languages {
            let translations = try XCTUnwrap(table(language), "Missing table for \(language)")
            let missing = keys.subtracting(translations.keys)
            XCTAssertTrue(missing.isEmpty, "\(language) is missing food-data acknowledgement copy: \(missing.sorted())")
            let blank = keys.filter {
                translations[$0]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false
            }
            XCTAssertTrue(blank.isEmpty, "\(language) has blank food-data acknowledgement copy: \(blank.sorted())")
        }
    }

    func testEveryCanonicalNutrientDisplayKeyIsAuthoredInEveryOfferedLanguage() throws {
        let keys: Set<String> = [
            "Calories", "Total fat", "Saturated fat", "Trans fat",
            "Monounsaturated fat", "Polyunsaturated fat", "Cholesterol", "Sodium",
            "Salt", "Total carbs", "Dietary fibre", "Total sugars", "Starch", "Protein",
            "Water", "Omega-3 fat", "Alpha-linolenic acid (ALA)",
            "Docosahexaenoic acid (DHA)", "Docosapentaenoic acid (DPA)",
            "Eicosapentaenoic acid (EPA)", "Omega-6 fat", "Arachidonic acid (AA)",
            "Gamma-linolenic acid (GLA)", "Linoleic acid (LA)", "Vitamin A",
            "Beta-carotene", "Vitamin D", "Vitamin E", "Vitamin K", "Vitamin C",
            "Thiamin (B1)", "Riboflavin (B2)", "Niacin (B3)",
            "Pantothenic acid (B5)", "Vitamin B6", "Biotin (B7)", "Folate (B9)",
            "Vitamin B12", "Calcium", "Iron", "Magnesium", "Phosphorus", "Potassium",
            "Zinc", "Copper", "Manganese", "Selenium", "Iodine"
        ]

        for language in languages {
            let translations = try XCTUnwrap(table(language), "Missing table for \(language)")
            let missing = keys.subtracting(translations.keys)
            XCTAssertTrue(
                missing.isEmpty,
                "\(language) is missing canonical nutrient labels: \(missing.sorted())"
            )
            let blank = keys.filter {
                translations[$0]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false
            }
            XCTAssertTrue(blank.isEmpty, "\(language) has blank nutrient labels: \(blank.sorted())")
        }
    }

    @MainActor
    /// The server answers in English only, and an unread answer keeps a person out of the app.
    func testEverySignInFailureReadsInTheLanguageOfTheApp() throws {
        func refusal(_ code: String, _ message: String) throws -> AuthError {
            let url = try XCTUnwrap(URL(string: "https://example.test"))
            let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 400, httpVersion: nil, headerFields: nil))
            return .api(message: message, errorCode: ErrorCode(code), underlyingData: Data(), underlyingResponse: response)
        }
        func refusedWrite(_ reason: String) -> FailedOfflineOperation {
            FailedOfflineOperation(operation: .delete(table: "logged_meals", id: UUID()), reason: reason)
        }
        let failures: [(any Error, String)] = [
            (try refusal("invalid_credentials", "Invalid login credentials"), "The email address or password is incorrect."),
            (try refusal("user_already_exists", "User already registered"), "This email address already has an account. Sign in instead."),
            (try refusal("email_exists", "A user with this email address has already been registered"), "This email address already has an account. Sign in instead."),
            (try refusal("email_not_confirmed", "Email not confirmed"), "Confirm your email first. Open the link we sent you, then sign in here."),
            (AuthError.weakPassword(message: "Password should be at least 8 characters.", reasons: ["length"]), "Choose a longer password that is hard to guess."),
            (try refusal("same_password", "New password should be different from the old password."), "Choose a password that is different from your old one."),
            (try refusal("email_address_invalid", "Email address \"a@b\" is invalid"), "This email address cannot be used. Check it or try another one."),
            (try refusal("validation_failed", "Unable to validate email address: invalid format"), "Check your email address and password, then try again."),
            (try refusal("signup_disabled", "Signups not allowed for this instance"), "New accounts cannot be created right now. Please try again later."),
            (try refusal("over_email_send_rate_limit", "For security purposes, you can only request this after 42 seconds."), "Too many attempts. Wait a few minutes, then try again."),
            (try refusal("over_request_rate_limit", "Request rate limit reached"), "Too many attempts. Wait a few minutes, then try again."),
            (try refusal("otp_expired", "Email link is invalid or has expired"), "This link is no longer valid. Request a new one."),
            (AuthError.pkceGrantCodeExchange(message: "Email link is invalid or has expired"), "This link is no longer valid. Request a new one."),
            (AuthError.sessionMissing, "Sign in again to continue."),
            (try refusal("user_banned", "User is banned"), "This account is blocked and cannot sign in."),
            (try refusal("unexpected_failure", "Database error saving new user"), "That did not work. Please try again in a moment."),
            (URLError(.notConnectedToInternet), "Could not reach FITR MAX. Try again when you are online."),
            (PostgrestError(code: "23514", message: "new row for relation \"profile\" violates check constraint"),
             "That did not work. Please try again in a moment."),
            (CocoaError(.fileWriteOutOfSpace), "That did not work. Please try again in a moment."),
            // The app's own errors already say what to do.
            (APEXServiceError.staleMeal, "This meal changed or its full ingredient list is unavailable. Refresh and reopen it before editing."),
            (StructuredMealDeletionError.targetChanged, "That meal changed before it could be removed. Refresh and try again."),
            (StructuredMealDeletionError.durabilityUnavailable, "That meal could not be removed safely. Refresh and try again."),
            (HealthWaterWriteError.unavailable, "Apple Health water tracking is unavailable."),
            (HealthWaterWriteError.denied, "Apple Health water sharing is off."),
            (WatchHydrationPreferences.ValidationError.targetOutOfRange, "Choose a daily target from 1.00 to 6.00 litres."),
            (CustomWorkoutLifecycle.Error.missingWorkout, "That workout is no longer available."),
            (OrbitRouteError.unavailable, "Automatic routing is unavailable. You can still start a free run."),
            (OrbitPosterError.photoPermission, "Photo access was not granted. You can still use the Share button."),
            (OrbitGPXError.invalid, "The GPX file did not contain a usable route."),
            (VisualProgressError.encodingFailed, "FITR MAX could not prepare this photo without losing quality."),
            // Two of them speak of the app's inside.
            (APEXServiceError.configurationMissing, "That did not work. Please try again in a moment."),
            (APEXServiceError.invalidOfflineOperation, "That did not work. Please try again in a moment."),
            // A refusal of the database keeps its meaning where the person can act on it.
            (PostgrestError(code: "22023", message: "invitation has expired"), "This invitation is no longer valid. Ask your coach for a new one."),
            (PostgrestError(code: "42501", message: "sign in with the invited email address"), "Sign in with the email address your coach invited."),
            (PostgrestError(code: "23505", message: "client already has a live coach relationship"),
             "You already have a coach. End that connection before you accept a new invitation."),
            (PostgrestError(code: "23514", message: "no sponsored seat available"), "No sponsored seat is free right now."),
            (PostgrestError(code: "40001", message: "plan changed on another device"), "This plan changed on another device. Reopen it before saving."),
            (PostgrestError(code: "P0001", message: "authentication required"), "Sign in again to continue."),
            (refusedWrite("This meal changed. Reopen it before saving."), "This meal changed. Reopen it before saving."),
            (refusedWrite(SyncFailurePolicy.presetConflictHelp), SyncFailurePolicy.presetConflictHelp),
            (refusedWrite("null value in column \"kcal\" violates not-null constraint"),
             "FITR MAX could not sync that change. Please try again after refreshing your account."),
        ]
        for (error, key) in failures {
            XCTAssertEqual(AuthFailureCopy.key(for: error), key)
            for language in languages {
                let translation = try XCTUnwrap(table(language)?[key], "\(language) has no \(key)")
                XCTAssertNotEqual(translation, key, language)
            }
        }
    }

    /// Work is cancelled when the account changes or the screen closes. Nobody is waiting for an answer then, and a
    /// message that is still open belongs to something else.
    @MainActor
    func testCancelledWorkShowsNothingAndLeavesAnOpenMessageAlone() {
        XCTAssertNil(AuthFailureCopy.key(for: CancellationError()))
        XCTAssertNil(AuthFailureCopy.key(for: URLError(.cancelled)))
        let session = AppSession()
        session.showAlert(for: CancellationError())
        XCTAssertNil(session.alertMessage)
        session.alertMessage = "Choose starting points"
        session.showAlert(for: URLError(.cancelled))
        XCTAssertEqual(session.alertMessage, "Choose starting points")
        session.showAlert(for: URLError(.notConnectedToInternet))
        XCTAssertEqual(session.alertMessage, "Could not reach FITR MAX. Try again when you are online.")
    }

    func testFoodDataAcknowledgementLinksUseThePublishedDatasetLicenceAndDisclaimer() {
        let source = FoodDataAcknowledgementsView.sourceURL.absoluteString
        let licence = FoodDataAcknowledgementsView.licenceURL.absoluteString
        let disclaimer = FoodDataAcknowledgementsView.disclaimerURL.absoluteString
        XCTAssertEqual(source, "https://doi.org/10.11583/DTU.32312844")
        XCTAssertEqual(licence, "https://creativecommons.org/licenses/by/4.0/")
        XCTAssertEqual(disclaimer, "https://fcdb.fooddata.dk/disclaimer")
    }

    func testTablesAreNotMissingKeysTheOthersHave() {
        var keysByLanguage: [String: Set<String>] = [:]
        for language in completeLanguages {
            guard let table = table(language) else { continue }
            keysByLanguage[language] = Set(table.keys)
        }
        guard let reference = keysByLanguage.values.max(by: { $0.count < $1.count }) else { return }
        for (language, keys) in keysByLanguage {
            let missing = reference.subtracting(keys)
            XCTAssertTrue(missing.isEmpty,
                          "\(language) is missing \(missing.count) keys, e.g. \(missing.prefix(3))")
        }
    }

    /// A key in a new table that exists nowhere else is a typo, and a typo here
    /// is invisible: the lookup simply falls through to English and the string
    /// stays English forever.
    func testInProgressTablesInventNoKeysOfTheirOwn() {
        /* The reference is the Romanian table plus the typed keys, whose
           English lives inline in Swift rather than in any table. A new
           language reaches those through the tables, so its file legitimately
           carries keys Romanian's file does not. */
        guard var reference = table("ro").map({ Set($0.keys) }) else {
            return XCTFail("no Romanian table to compare against")
        }
        reference.formUnion(LocalizedKey.allEnglishValues)
        for language in inProgressLanguages {
            guard let keys = table(language).map({ Set($0.keys) }) else { continue }
            let unknown = keys.subtracting(reference)
            XCTAssertTrue(
                unknown.isEmpty,
                "\(language) has \(unknown.count) keys no other language has, e.g. \(unknown.prefix(3))"
            )
        }
    }

    /// A translation must not carry script from an unrelated language.
    ///
    /// A Cyrillic fragment once ended up glued to the front of a Japanese
    /// string. It renders, it is not an error, and nobody who does not read
    /// Japanese would ever notice, which is precisely why a machine should be
    /// the one checking.
    func testTranslationsDoNotMixUnrelatedScripts() {
        let cyrillic = CharacterSet(charactersIn: "\u{0400}"..."\u{04FF}")
        let thaiRange = CharacterSet(charactersIn: "\u{0E00}"..."\u{0E7F}")
        for language in languages {
            guard let table = table(language) else { continue }
            for (key, value) in table {
                /* A key that already carries foreign script is a string about
                   languages, such as the list of language names, where every
                   script belongs on purpose. */
                if key.rangeOfCharacter(from: thaiRange) != nil { continue }
                XCTAssertNil(
                    value.rangeOfCharacter(from: cyrillic),
                    "\(language) has Cyrillic in \"\(key)\": \(value)"
                )
                if language != "th" {
                    XCTAssertNil(
                        value.rangeOfCharacter(from: thaiRange),
                        "\(language) has Thai script in \"\(key)\": \(value)"
                    )
                }
            }
        }
    }

    /// The built app keeps the later of two entries for one key, so a correction of the earlier one changed nothing.
    func testNoTableHoldsAKeyTwice() throws {
        let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("APEX/Resources")
        for language in AppLanguage.allCases where language != .english {
            let table = try String(contentsOf: resources.appendingPathComponent("\(language.rawValue).lproj/Localizable.strings"), encoding: .utf8)
            let keys = table.matches(of: /(?m)^\s*"((?:[^"\\]|\\.)*)"\s*=/).map { String($0.1) }
            XCTAssertGreaterThan(keys.count, 6_000, language.rawValue)
            XCTAssertEqual(Dictionary(grouping: keys, by: { $0 }).filter { $0.value.count > 1 }.keys.sorted(), [], language.rawValue)
        }
    }

    /// An English word must not be left stranded inside a non-Latin translation.
    ///
    /// Latin letters belong in Japanese and Thai all the time: product names,
    /// units, people. So the test is not whether Latin appears, but whether a
    /// Latin word appears that is not in the English being translated. "App
    /// Store" and "SkiErg" survive because the original says them; a Japanese
    /// question ending in "continuous" does not, because the original never
    /// contained that word and the sentence was simply left half written.
    func testNonLatinTranslationsDoNotStrandEnglishWords() {
        /* Names the app owns. A translator may introduce one where the English
           left the subject implicit, which Thai in particular often needs, so
           these are allowed even when the original does not say them. */
        let ownNames: Set<String> = ["apex", "fitr", "orbit", "focus"]
        let words = try! NSRegularExpression(pattern: "[A-Za-z]{4,}")
        for language in ["ja", "th"] {
            guard let table = table(language) else { continue }
            for (key, value) in table where key != value {
                let source = key.lowercased()
                let range = NSRange(value.startIndex..., in: value)
                for match in words.matches(in: value, range: range) {
                    guard let found = Range(match.range, in: value) else { continue }
                    let word = String(value[found])
                    XCTAssertTrue(
                        source.contains(word.lowercased()) || ownNames.contains(word.lowercased()),
                        """
                        \(language) leaves the English word "\(word)" inside \
                        "\(key)", and the original never used it: \(value)
                        """
                    )
                }
            }
        }
    }

    /// A label shouted in English must stay shouted in translation.
    ///
    /// These are section headings and stat labels, and the capitals are what
    /// makes them read as headings rather than as sentences. A translation that
    /// quietly drops to sentence case looks like a different kind of element on
    /// the screen. Latin scripts only: Japanese and Thai have no letter case.
    /// Abbreviations that a translation may legitimately spell out in full.
    private static let acronyms: Set<String> = [
        "TDEE", "BMR", "EVOO", "RPE", "RIR", "PAL", "HRV", "KCAL", "REPS", "SEC",
    ]

    func testShoutedLabelsStayShouted() {
        for language in ["de", "de-CH", "it", "es", "pt", "ro"] {
            guard let table = table(language) else { continue }
            for (key, value) in table {
                let keyLetters = key.filter(\.isLetter)
                /* Four letters, so initialisms and units are not swept in. */
                guard keyLetters.count >= 4, keyLetters.allSatisfy(\.isUppercase) else { continue }
                /* Keys marked SHORT hold weekday abbreviations, where the
                   language decides the casing: Romanian writes "Mi", not "MI". */
                guard !key.contains("SHORT") else { continue }
                /* Acronyms are not shouted labels, they are abbreviations, and
                   a language may spell one out: TDEE properly becomes
                   "Gesamtumsatz" and EVOO "ulei de masline extravirgin".
                   Listed rather than guessed at, because no rule separates an
                   initialism from a capitalised word reliably. */
                guard !Self.acronyms.contains(key) else { continue }
                let valueLetters = value.filter(\.isLetter)
                guard !valueLetters.isEmpty else { continue }
                /* An acronym spelled out is a translation, not a casing slip:
                   EVOO properly becomes "ulei de masline extravirgin". */
                let keyWords = key.split(separator: " ").count
                let valueWords = value.split(separator: " ").count
                guard valueWords <= keyWords + 1 else { continue }
                XCTAssertTrue(
                    valueLetters.allSatisfy(\.isUppercase),
                    "\(language) lowercases the shouted label \"\(key)\": \(value)"
                )
            }
        }
    }

    /// A translated format string must take exactly the arguments the original does.
    ///
    /// This is the one class of translation error that is not merely ugly. The
    /// caller passes an Int where the format says %d; if a translation drops
    /// that placeholder the argument is ignored, and if it invents one the
    /// formatter reads memory that was never passed. Word order may move freely,
    /// so this compares the multiset of specifiers rather than the sequence.
    func testFormatStringsTakeTheSameArguments() {
        /* No space flag: "15% calorie" would otherwise read as a "% c"
           specifier, and a percentage written in prose is not a placeholder.
           Nothing in this app formats with the space flag. */
        let specifier = try! NSRegularExpression(
            pattern: "%(?:[0-9]+\\$)?(?:[-+#0]*)(?:[0-9]+)?(?:\\.[0-9]+)?[@dfsxXeEgGcup%]"
        )
        /* "%2$@" takes the same argument as "%@": a translation may reorder. */
        let position = try! NSRegularExpression(pattern: "^%[0-9]+\\$")
        func specifiers(_ text: String) -> [String] {
            let range = NSRange(text.startIndex..., in: text)
            return specifier.matches(in: text, range: range)
                .compactMap { Range($0.range, in: text).map { String(text[$0]) } }
                .map { position.stringByReplacingMatches(in: $0, range: NSRange($0.startIndex..., in: $0), withTemplate: "%") }
                /* A literal percent consumes no argument. */
                .filter { $0 != "%%" }
                .sorted()
        }
        for language in languages {
            guard let table = table(language) else { continue }
            for (key, value) in table {
                let expected = specifiers(key)
                guard !expected.isEmpty else { continue }
                XCTAssertEqual(
                    specifiers(value), expected,
                    "\(language) changes the arguments of \"\(key)\": \(value)"
                )
            }
        }
    }

    func testMealDeletionSafetyCopyIsAuthoredInEveryOfferedLanguage() {
        let changedKey = "That meal changed before it could be removed. Refresh and try again."
        let durabilityKey = "That meal could not be removed safely. Refresh and try again."
        let expected: [String: [String]] = [
            "de": [
                "Diese Mahlzeit wurde geändert, bevor sie entfernt werden konnte. Aktualisiere die Ansicht und versuche es erneut.",
                "Diese Mahlzeit konnte nicht sicher entfernt werden. Aktualisiere die Ansicht und versuche es erneut.",
            ],
            "de-CH": [
                "Die Mahlzit isch gänderet worde, bevor si het chöne entfernt werde. Aktualisier d Aasicht und probier’s nomal.",
                "Die Mahlzit het nöd sicher chöne entfernt werde. Aktualisier d Aasicht und probier’s nomal.",
            ],
            "it": [
                "Il pasto è stato modificato prima che potesse essere rimosso. Aggiorna e riprova.",
                "Non è stato possibile rimuovere il pasto in modo sicuro. Aggiorna e riprova.",
            ],
            "es": [
                "La comida cambió antes de que pudiera eliminarse. Actualiza y vuelve a intentarlo.",
                "No se pudo eliminar la comida de forma segura. Actualiza y vuelve a intentarlo.",
            ],
            "pt": [
                "A refeição foi alterada antes de poder ser removida. Atualiza e tenta novamente.",
                "Não foi possível remover a refeição em segurança. Atualiza e tenta novamente.",
            ],
            "ja": [
                "削除する前に食事内容が変更されました。更新して、もう一度お試しください。",
                "食事を安全に削除できませんでした。更新して、もう一度お試しください。",
            ],
            "ro": [
                "Masa s-a modificat înainte de a putea fi eliminată. Reîmprospătează și încearcă din nou.",
                "Masa nu a putut fi eliminată în siguranță. Reîmprospătează și încearcă din nou.",
            ],
            "th": [
                "มื้ออาหารถูกเปลี่ยนแปลงก่อนที่จะนำออกได้ โปรดรีเฟรชแล้วลองอีกครั้ง",
                "ไม่สามารถนำมื้ออาหารออกได้อย่างปลอดภัย โปรดรีเฟรชแล้วลองอีกครั้ง",
            ],
        ]

        for language in completeLanguages {
            guard let translations = table(language), let values = expected[language] else {
                XCTFail("Missing meal-deletion localization contract for \(language)")
                continue
            }
            XCTAssertEqual(translations[changedKey], values[0])
            XCTAssertEqual(translations[durabilityKey], values[1])
        }
    }

    /// A language may not be offered to users until its table is complete.
    ///
    /// This is the check that stops the readiness flag from being a claim. A
    /// language marked ready must actually have every key, because the person
    /// who suffers a half-finished translation is the one who reads it: they
    /// see a native sentence beside an English one and cannot tell an
    /// unfinished string from a broken app.
    func testNoLanguageIsOfferedBeforeItIsFinished() {
        guard let reference = table("ro").map({ Set($0.keys) }) else {
            return XCTFail("no Romanian table to compare against")
        }
        for language in AppLanguage.allCases where language.isReleaseReady {
            guard language != .english else { continue }
            guard let keys = table(language.rawValue).map({ Set($0.keys) }) else {
                return XCTFail("\(language.rawValue) is offered but has no table")
            }
            let missing = reference.subtracting(keys)
            XCTAssertTrue(
                missing.isEmpty,
                """
                \(language.rawValue) is marked release ready but is missing \
                \(missing.count) strings. Either finish it or set isReleaseReady \
                to false, because shipping it half done is worse for the people \
                who read it than shipping English.
                """
            )
        }
    }

    /// Records how far each language has got. Not a pass or fail on its own:
    /// it is here so the number is printed by the suite rather than being
    /// anybody's recollection.
    func testCoverageIsRecorded() {
        guard let reference = table("ro")?.count, reference > 0 else { return }
        for language in languages {
            let count = table(language)?.count ?? 0
            let percent = Int((Double(count) / Double(reference) * 100).rounded())
            print("localisation coverage \(language): \(count)/\(reference) (\(percent)%)")
        }
    }

    /// Settings says what the detailed photo card shows, in the website's words (Settings.tsx, translations.ts).
    func testSettingsSaysWhatTheDetailedPhotoCardShowsInEveryOfferedLanguage() throws {
        let key = "Detailed exports add the days between the photos and what you did in that time: weight lifted, strength gained, distance, sets, reps and water."
        let german = "Detaillierte Exporte zeigen zusätzlich die Tage zwischen den Fotos und was du in dieser Zeit gemacht hast: gehobenes Gewicht, gewonnene Kraft, Distanz, Sätze, Wiederholungen und Wasser."
        let expected = [
            "de": german,
            "de-CH": german,
            "es": "Las exportaciones detalladas añaden los días entre las fotos y lo que hiciste en ese tiempo: peso levantado, fuerza ganada, distancia, series, repeticiones y agua.",
            "it": "Le esportazioni dettagliate aggiungono i giorni tra le foto e ciò che hai fatto in quel periodo: peso sollevato, forza guadagnata, distanza, serie, ripetizioni e acqua.",
            "pt": "As exportações detalhadas acrescentam os dias entre as fotos e o que fizeste nesse tempo: peso levantado, força ganha, distância, séries, repetições e água.",
            "ja": "詳細な書き出しには、写真と写真の間の日数と、その間に行ったこと（挙上した重量、伸びた筋力、距離、セット数、レップ数、水分）が追加されます。",
            "ro": "Exportul detaliat adaugă zilele dintre fotografii și ce ai făcut în acest timp: greutate ridicată, forță câștigată, distanță, seturi, repetări și apă.",
            "th": "การส่งออกแบบละเอียดจะเพิ่มจำนวนวันระหว่างสองภาพ และสิ่งที่คุณทำในช่วงนั้น ได้แก่ น้ำหนักที่ยก ความแข็งแรงที่เพิ่มขึ้น ระยะทาง จำนวนเซต จำนวนครั้ง และน้ำที่ดื่ม",
        ]
        for language in completeLanguages {
            let translations = try XCTUnwrap(table(language), language)
            XCTAssertEqual(translations[key], expected[language], language)
            XCTAssertNil(translations["Detailed exports add elapsed days, completed workouts, and strength/load stats."],
                         "\(language) keeps the sentence for the card before it carried the totals")
        }
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let website = try String(contentsOf: repo.appending(path: "src/lib/translations.ts"), encoding: .utf8)
        XCTAssertTrue(website.contains("['\(key)', '\(expected["ro"]!)', '\(expected["th"]!)']"),
                      "Romanian and Thai read as on the website")
        let settings = try String(contentsOf: repo.appending(path: "ios/APEXNative/APEX/Features/Settings/SettingsView.swift"), encoding: .utf8)
        XCTAssertTrue(settings.contains("language.text(\"\(key)\")"), "Settings shows it while Detailed is chosen")
    }

    func testNothingIsTranslatedToItsOwnEnglish() {
        // A key whose value equals the key is an untranslated placeholder that
        // passes every other check while showing English on screen.
        // Exercise names are deliberately classified separately for every
        // market. An `english` classification is a sourced terminology choice,
        // not untranslated interface copy, so the stranded-copy guard must use
        // the committed exercise policy as its allowlist.
        let exerciseNames = Set(ExerciseCatalog.all.map(\.name))
        for language in languages {
            guard let table = table(language) else { continue }
            let untouched = table.filter { key, value in
                // Names (products, supplements, programmes) and value-only
                // templates are the same in every language; only running
                // text, which has lowercase words, can be stranded English.
                key == value
                    && key.count > 12
                    && key.split(separator: " ").filter({ $0.count > 2 && $0.allSatisfy(\.isLowercase) }).count >= 2
                    && !exerciseNames.contains(key)
            }
            XCTAssertLessThan(untouched.count, 40,
                              "\(language) has \(untouched.count) values identical to their English")
        }
    }

    func testEveryOfferedLanguageHasTheAuthoredCompactTable() throws {
        let languages = ["en", "de", "de-CH", "it", "es", "pt", "ja", "ro", "th"]
        let portalKeys = [
            "Fitness Plan",
            "Transition Phase",
            "Main Phase",
            "If you haven't trained in a long time.",
            "Fit enough to start the main journey.",
            "Return here after a long break to rebuild consistency, movement quality and training tolerance.",
            "Choose this when regular training feels manageable and you're ready to build strength, muscle and performance.",
        ]
        let expectedPortalValues: [String: [String]] = [
            "en": ["Fitness Plan", "Transition", "Main", "Back after a long break?", "Ready for the main phase.", "Rebuild your base after a break.", "Ready to build strength and muscle."],
            "de": ["Trainingsplan", "Übergang", "Hauptphase", "Nach längerer Pause", "Bereit für die Hauptphase", "Zurück zu Rhythmus und Technik", "Kraft und Muskeln aufbauen"],
            "de-CH": ["Trainingsplan", "Übergang", "Hauptphase", "Nach ere längere Pause", "Bereit für d Hauptphase", "Zrugg zu Rhythmus und Technik", "Chraft und Muskle ufbaue"],
            "it": ["Piano di allenamento", "Transizione", "Principale", "Rientro dopo una lunga pausa", "Pronto per la fase principale", "Ritrova la base dopo la pausa", "Forza e massa, si parte"],
            "es": ["Plan de entrenamiento", "Transición", "Principal", "Vuelves tras un parón largo", "Listo para la fase principal", "Recupera tu base tras el parón", "A por fuerza y músculo"],
            "pt": ["Plano de treino", "Transição", "Principal", "Regresso após uma pausa longa", "Pronto para a fase principal", "Recupera a base após a pausa", "Força e músculo a seguir"],
            "ja": ["トレーニングプラン", "移行期", "メイン", "ブランク明けはここから", "メイン開始の準備OK", "ブランク後の土台づくり", "筋力と筋肉を伸ばす"],
            "ro": ["Plan de antrenament", "Tranziție", "Principală", "Revii după o pauză lungă.", "Ești gata pentru etapa principală.", "Reia ritmul după o pauză lungă.", "Gata pentru forță și masă."],
            "th": ["แผนการฝึก", "ช่วงเปลี่ยนผ่าน", "ช่วงหลัก", "กลับมาฝึกหลังพักนาน", "พร้อมเริ่มช่วงหลัก", "เรียกพื้นฐานกลับมาหลังพักนาน", "พร้อมเพิ่มแรงและกล้ามเนื้อ"],
        ]
        let expectedRemoveMealValues = [
            "en": "Remove meal", "de": "Mahlzeit löschen", "de-CH": "Mahlzit lösche",
            "it": "Rimuovi pasto", "es": "Eliminar comida", "pt": "Remover refeição",
            "ja": "食事を削除", "ro": "Elimină masa", "th": "ลบมื้อ",
        ]
        let workoutEditingKeys = ["Edit workout", "Save changes", "Replace workout"]
        let expectedWorkoutEditingValues: [String: [String]] = [
            "en": ["Edit", "Save", "Replace"],
            "de": ["Bearbeiten", "Speichern", "Ersetzen"],
            "de-CH": ["Bearbeite", "Speichere", "Ersetze"],
            "it": ["Modifica", "Salva", "Sostituisci"],
            "es": ["Editar entreno", "Guardar", "Reemplazar"],
            "pt": ["Editar treino", "Guardar", "Substituir"],
            "ja": ["編集", "保存", "置き換える"],
            "ro": ["Editează", "Salvează", "Înlocuiește"],
            "th": ["แก้ไขการฝึก", "บันทึก", "แทนที่การฝึก"],
        ]
        var expectedKeys: Set<String>?

        for language in languages {
            guard let url = Bundle.main.url(
                forResource: "LocalizableShort",
                withExtension: "strings",
                subdirectory: nil,
                localization: language
            ) else {
                XCTFail("Missing compact table for \(language)")
                continue
            }
            let data = try Data(contentsOf: url)
            let table = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String]
            XCTAssertEqual(table?.count, 108, "Unexpected compact-label count for \(language)")
            for key in ["Manage water access", "Enable water sharing", "Open Health"] {
                XCTAssertNotNil(table?[key], "Missing water-access label: \(key) / \(language)")
            }
            for key in DeveloperSandboxRole.allCases.map(\.titleKey) {
                XCTAssertFalse((table?[key] ?? "").isEmpty, "Missing UI mode label: \(key) in \(language)")
            }
            for key in ["My account", "Individual subscriber", "Invited client"] {
                XCTAssertFalse((table?[key] as? String ?? "").isEmpty, "Missing sandbox label: \(key) in \(language)")
            }
            XCTAssertFalse(table?.values.contains(where: { $0.isEmpty }) ?? true)
            XCTAssertEqual(
                table?["Remove meal"],
                expectedRemoveMealValues[language],
                "Missing authored compact meal-removal label for \(language)"
            )
            for (key, expected) in zip(
                workoutEditingKeys,
                expectedWorkoutEditingValues[language] ?? []
            ) {
                XCTAssertEqual(
                    table?[key],
                    expected,
                    "Unexpected compact workout-editing copy for \(language): \(key)"
                )
            }
            let keys = Set(table?.keys.map { $0 } ?? [])
            XCTAssertTrue(
                Set(portalKeys).isSubset(of: keys),
                "Missing compact Fitness Plan copy for \(language)"
            )
            let calibrationKeys = [
                "Edit", "Back", "Continue", "Review my baseline",
                "Save baseline", "Save result", "Connect Apple Health", "Not tested",
                "Save DEXA results", "Add another",
                "I'm not sure or haven't done this recently",
            ]
            XCTAssertTrue(
                Set(calibrationKeys).isSubset(of: keys),
                "Missing compact baseline-calibration copy for \(language)"
            )
            for (key, expected) in zip(portalKeys, expectedPortalValues[language] ?? []) {
                XCTAssertEqual(table?[key], expected, "Unexpected compact Fitness Plan copy for \(language): \(key)")
            }
            let externalWorkoutValues: [String: [String]] = [
                "en": ["APPLE HEALTH", "Hide from FITR MAX"],
                "de": ["APPLE HEALTH", "In FITR MAX ausblenden"],
                "de-CH": ["APPLE HEALTH", "In FITR MAX usblände"],
                "it": ["APPLE HEALTH", "Nascondi da FITR MAX"],
                "es": ["APPLE HEALTH", "Ocultar de FITR MAX"],
                "pt": ["APPLE HEALTH", "Ocultar da FITR MAX"],
                "ja": ["APPLE HEALTH", "FITR MAXで非表示"],
                "ro": ["APPLE HEALTH", "Ascunde din FITR MAX"],
                "th": ["APPLE HEALTH", "ซ่อนจาก FITR MAX"],
            ]
            for (key, expected) in zip(["APPLE HEALTH", "Hide from FITR MAX"], externalWorkoutValues[language] ?? []) {
                XCTAssertEqual(table?[key], expected, "Unexpected compact HealthKit copy for \(language): \(key)")
            }
            let linkedWearableValues: [String: [String]] = [
                "en": ["Already done?", "Watch linked"],
                "de": ["Schon fertig?", "Uhr verknüpft"],
                "de-CH": ["Scho fertig?", "Uhr verknüpft"],
                "it": ["Già finito?", "Orologio collegato"],
                "es": ["¿Ya terminaste?", "Reloj vinculado"],
                "pt": ["Já terminaste?", "Relógio ligado"],
                "ja": ["もう完了？", "ウォッチ連携"],
                "ro": ["Ai terminat?", "Ceas asociat"],
                "th": ["เสร็จแล้ว?", "เชื่อมต่อนาฬิกา"],
            ]
            for (key, expected) in zip(["Already finished?", "Wearable linked"], linkedWearableValues[language] ?? []) {
                XCTAssertEqual(table?[key], expected, "Unexpected compact wearable copy for \(language): \(key)")
            }
            let workoutInsightKeys = ["Day", "Week", "Year", "Custom", "Export PNG", "Share PNG", "h", "min"]
            let workoutInsightValues: [String: [String]] = [
                "en": ["Day", "Week", "Year", "Custom", "Export PNG", "Share PNG", "h", "min"],
                "de": ["Tag", "Woche", "Jahr", "Eigene", "PNG sichern", "PNG teilen", "Std.", "Min."],
                "de-CH": ["Tag", "Wuche", "Jahr", "Eigene", "PNG sichere", "PNG teile", "Std.", "Min."],
                "it": ["Giorno", "Settimana", "Anno", "Date", "Crea PNG", "Condividi PNG", "h", "min"],
                "es": ["Día", "Semana", "Año", "Fechas", "Crear PNG", "Compartir PNG", "h", "min"],
                "pt": ["Dia", "Semana", "Ano", "Datas", "Criar PNG", "Partilhar PNG", "h", "min"],
                "ja": ["日", "週", "年", "期間指定", "PNG作成", "PNG共有", "時間", "分"],
                "ro": ["Zi", "Săpt.", "An", "Interval", "Creează PNG", "Distribuie PNG", "h", "min"],
                "th": ["วัน", "สัปดาห์", "ปี", "กำหนดช่วง", "สร้าง PNG", "แชร์ PNG", "ชม.", "นาที"],
            ]
            for (key, expected) in zip(workoutInsightKeys, workoutInsightValues[language] ?? []) {
                XCTAssertEqual(table?[key], expected, "Unexpected compact workout insight copy for \(language): \(key)")
            }
            let onboardingKeys = [
                "Stamina", "Upper body", "Lower body", "Mobility", "Building your baseline",
                "Foundation", "Developing", "Capable", "Strong signal",
            ]
            let onboardingValues: [String: [String]] = [
                "en": ["Stamina", "Upper", "Lower", "Mobility", "Building baseline", "Foundation", "Developing", "Capable", "Strong"],
                "de": ["Ausdauer", "Oberkörper", "Unterkörper", "Mobilität", "Startprofil läuft", "Basis", "Im Aufbau", "Solide", "Stark"],
                "de-CH": ["Usduur", "Oberkörper", "Unterkörper", "Mobilität", "Startprofil läuft", "Basis", "Im Ufbau", "Solide", "Stark"],
                "it": ["Resistenza", "Superiore", "Inferiore", "Mobilità", "Creazione base", "Base", "In sviluppo", "Capace", "Forte"],
                "es": ["Resistencia", "Superior", "Inferior", "Movilidad", "Creando base", "Base", "En progreso", "Capaz", "Fuerte"],
                "pt": ["Resistência", "Superior", "Inferior", "Mobilidade", "A criar base", "Base", "Em evolução", "Capaz", "Forte"],
                "ja": ["持久力", "上半身", "下半身", "可動性", "基準値作成中", "基礎", "成長段階", "良好", "強い"],
                "ro": ["Rezistență", "Superior", "Inferior", "Mobilitate", "Se creează baza", "Bază", "În dezvoltare", "Capabil", "Puternic"],
                "th": ["ความอึด", "ช่วงบน", "ช่วงล่าง", "การเคลื่อนไหว", "กำลังสร้างค่าฐาน", "พื้นฐาน", "กำลังพัฒนา", "ทำได้ดี", "แข็งแรง"],
            ]
            for (key, expected) in zip(onboardingKeys, onboardingValues[language] ?? []) {
                XCTAssertEqual(table?[key], expected, "Unexpected compact onboarding copy for \(language): \(key)")
            }
            if let expectedKeys {
                XCTAssertEqual(keys, expectedKeys, "Compact keys drifted for \(language)")
            } else {
                expectedKeys = keys
            }
            if language == "de-CH" {
                XCTAssertFalse(table?.values.contains(where: { $0.contains("ß") }) ?? true)
            }
        }
    }

    func testEveryOfferedLanguageHasAuthoredCoachPlatformCopy() throws {
        let fullKeys: Set<String> = [
            "Accept and continue", "Accept coach invitation", "Access provided by your coach.", "Acknowledge plan",
            "Activate plan", "Add exercise", "Add session", "Average daily energy",
            "Average daily water", "Avatar scores", "Body measurements", "Check-in notes",
            "Client email", "Coach note", "Coach workspace", "Daily activity",
            "Coach-sponsored accounts follow the coach plan. An individual subscription keeps custom workouts available.",
            "Create private invite", "Current weight", "Development access",
            "End coach access", "Find a reviewed exercise", "Guided", "Hydration reviewed",
            "Invitation token", "Invite a client", "Managed by your coach", "Needs attention", "No clients yet",
            "Nothing has been published yet.", "Nutrition reviewed", "Objective",
            "Only categories this client consented to are visible.", "Open coach workouts",
            "Paste the private invitation token from your coach.", "Per side", "Plan studio",
            "Plan title", "Privacy controls", "Provided by", "Provided by %@", "Publish to client",
            "Publishing check", "Read-only grace period", "Review date", "Review date set",
            "Review invitation", "Save draft", "Save sharing choices", "Schedule reviewed",
            "Search clients", "Session", "Session mode", "Session name",
            "Share private invite", "Shared overview", "Sponsored seats",
            "Supplements reviewed", "Tracked", "Visual progress is always a separate opt-in.",
            "Visual progress photos", "Warm-up note", "What they may share",
            "Workouts in 30 days", "Workouts reviewed", "You decide what your coach can see.",
            "Your clients, plans and reviews in one private place.", "Your coach plan",
            "Your last valid plan stays visible, but it cannot be changed or activated.",
            "Up to date", "VERSION %d", "%d checks remain before publishing.",
            "Your sponsored account keeps nutrition, Avatar and the coach plan focused. An individual subscription restores personal builders and Orbit.",
            "minutes", "sets",
        ]

        let compactKeys = [
            "Coach workspace", "Your coach plan", "Invite a client", "Create private invite",
            "Share private invite", "Plan studio", "Add session", "Add exercise",
            "Save draft", "Publish to client", "Acknowledge plan", "Activate plan",
            "Privacy controls", "Save sharing choices", "End coach access",
            "Accept and continue", "Review invitation", "Open coach workouts",
        ]
        let criticalCompactValues: [String: [String]] = [
            "en": ["Coach", "Coach plan", "Invite", "Create invite"],
            "de": ["Coach", "Coach-Plan", "Einladen", "Einladung"],
            "de-CH": ["Coach", "Coach-Plan", "Ilade", "Iiladig"],
            "it": ["Coach", "Piano coach", "Invita", "Crea invito"],
            "es": ["Coach", "Plan del coach", "Invitar", "Crear invitación"],
            "pt": ["Coach", "Plano do coach", "Convidar", "Criar convite"],
            "ja": ["コーチ", "コーチプラン", "招待", "招待を作成"],
            "ro": ["Antrenor", "Plan antrenor", "Invită", "Creează invitația"],
            "th": ["โค้ช", "แผนโค้ช", "เชิญ", "สร้างคำเชิญ"],
        ]

        for language in languages {
            guard let translations = table(language) else {
                XCTFail("Missing full translation table for \(language)")
                continue
            }
            let missing = fullKeys.subtracting(translations.keys)
            XCTAssertTrue(missing.isEmpty, "\(language) is missing coach copy: \(missing.sorted())")
            let blank = fullKeys.filter {
                translations[$0]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false
            }
            XCTAssertTrue(blank.isEmpty, "\(language) has blank coach copy: \(blank.sorted())")

            guard let url = Bundle.main.url(
                forResource: "LocalizableShort",
                withExtension: "strings",
                subdirectory: nil,
                localization: language
            ) else {
                XCTFail("Missing compact table for \(language)")
                continue
            }
            let data = try Data(contentsOf: url)
            let compact = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String]
            XCTAssertTrue(Set(compactKeys).isSubset(of: Set(compact?.keys.map { $0 } ?? [])))
            for (key, expected) in zip(Array(compactKeys.prefix(4)), criticalCompactValues[language] ?? []) {
                XCTAssertEqual(compact?[key], expected, "Unexpected compact coach copy for \(language): \(key)")
            }
        }
    }

    func testEveryOfferedLanguageHasAuthoredExternalWorkoutReceiptsAndCompleteHealthKitNames() {
        let receiptKeys: Set<String> = [
            "APPLE HEALTH",
            "Hide this Apple Health workout from FITR MAX?",
            "Hide from FITR MAX",
            "The original workout stays in Apple Health.",
            "Active energy",
            "READ-ONLY RECEIPT",
            "Imported from Apple Health. This receipt is read-only in FITR MAX.",
            "Already finished?",
            "Pause this follow-along and finish with an external wearable activity.",
            "Session recovery",
            "Did you finish this planned workout on your own?",
            "FITR MAX has paused the follow-along. Keep only the facts you already recorded here, then optionally attach the wearable effort that belongs to this session.",
            "Choose the wearable activity that matches this workout",
            "Refresh workouts",
            "No wearable workouts were found for this day. Refresh after the activity reaches Apple Health, or finish without one.",
            "Use this activity and finish",
            "Finish without a wearable",
            "Yes, choose wearable activity",
            "Finished without a wearable",
            "No, keep training",
            "Not selected",
            "Linked wearable effort",
            "Device metrics are read-only and are not added to HealthKit energy twice.",
            "Wearable linked",
            "That wearable activity is no longer available. Choose it again.",
            "Completed externally from the FITR MAX guided player",
        ]
        let required = receiptKeys.union(HealthWorkoutCatalog.authoredNameKeys)

        for language in languages {
            guard let translations = table(language) else {
                XCTFail("Missing full translation table for \(language)")
                continue
            }
            let missing = required.subtracting(translations.keys)
            XCTAssertTrue(missing.isEmpty, "\(language) is missing \(missing.count) HealthKit receipt strings: \(missing.sorted())")
            let blank = required.filter { translations[$0]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false }
            XCTAssertTrue(blank.isEmpty, "\(language) has blank HealthKit receipt strings: \(blank.sorted())")
        }
    }

    func testEveryTranslatedLanguageHasAuthoredFullFitnessPlanCopy() {
        let keys = [
            "Fitness Plan",
            "If you haven't trained in a long time.",
            "Fit enough to start the main journey.",
            "Return here after a long break to rebuild consistency, movement quality and training tolerance.",
            "Choose this when regular training feels manageable and you're ready to build strength, muscle and performance.",
        ]
        let expectedValues: [String: [String]] = [
            "de": ["Trainingsplan", "Wenn du lange nicht trainiert hast.", "Deine Basis reicht für den Einstieg in die Hauptphase.", "Starte hier nach einer längeren Pause und finde zurück zu Rhythmus, sauberer Technik und Belastbarkeit.", "Wähle diese Phase, wenn regelmäßiges Training gut klappt und du Kraft, Muskeln und Leistung weiterentwickeln willst."],
            "de-CH": ["Trainingsplan", "Wenn du lang nüm trainiert hesch.", "Dini Basis längt für de Start i d Hauptphase.", "Fang nach ere längere Pause da aa und find zrugg zu Rhythmus, sauberer Technik und Belastbarkeit.", "Wähl die Phase, wenn regelmässigs Training guet klappt und du Chraft, Muskle und Leistig witerentwickle wotsch."],
            "it": ["Piano di allenamento", "Se non ti alleni da molto tempo.", "Hai la base per iniziare la fase principale.", "Riparti da qui dopo una lunga pausa per ritrovare costanza, tecnica e tolleranza all'allenamento.", "Scegli questa fase quando allenarti con regolarità ti risulta gestibile e sei pronto a sviluppare forza, massa muscolare e prestazione."],
            "es": ["Plan de entrenamiento", "Si llevas mucho tiempo sin entrenar.", "Tienes base para empezar la fase principal.", "Vuelve aquí tras un parón largo para recuperar constancia, técnica y tolerancia al entrenamiento.", "Elige esta fase cuando entrenar con regularidad ya te resulte llevadero y estés listo para ganar fuerza, músculo y rendimiento."],
            "pt": ["Plano de treino", "Se já não treinas há muito tempo.", "Tens base para começar a fase principal.", "Começa aqui depois de uma pausa longa para recuperares consistência, técnica e tolerância ao treino.", "Escolhe esta fase quando treinar com regularidade já for confortável e estiveres pronto para desenvolver força, músculo e desempenho."],
            "ja": ["トレーニングプラン", "しばらく運動から離れていた人向け", "メインフェーズを始められる体力がある人向け", "長いブランク明けはここから。習慣、フォーム、トレーニングに耐える力を取り戻します。", "継続して運動できる土台があり、筋力・筋肉・パフォーマンスを伸ばしたい人はこちら。"],
            "ro": ["Plan de antrenament", "Revii la antrenamente după o pauză lungă.", "Ai baza necesară pentru etapa principală.", "Revino aici după o pauză lungă ca să-ți refaci ritmul, tehnica și toleranța la efort.", "Alege etapa asta când te antrenezi deja constant și ești gata să crești în forță, masă musculară și performanță."],
            "th": ["แผนการฝึก", "กลับมาฝึกหลังหยุดไปนาน", "ฟิตพอที่จะเริ่มช่วงหลัก", "ถ้าหยุดฝึกไปนาน ให้เริ่มตรงนี้เพื่อเรียกความสม่ำเสมอ ฟอร์มการเคลื่อนไหว และความพร้อมรับการฝึกกลับมา", "เลือกช่วงนี้เมื่อฝึกเป็นประจำได้สบายแล้ว และพร้อมพัฒนาความแข็งแรง กล้ามเนื้อ และสมรรถนะ"],
        ]

        for language in completeLanguages {
            guard let table = table(language) else {
                XCTFail("Missing full table for \(language)")
                continue
            }
            for (key, expected) in zip(keys, expectedValues[language] ?? []) {
                XCTAssertEqual(table[key], expected, "Unexpected full Fitness Plan copy for \(language): \(key)")
            }
        }
    }

    func testEveryOfferedLanguageHasAuthoredRecoveryPlannerCopy() throws {
        let fullKeys: Set<String> = [
            "Recovery rhythm", "RECOVERY RHYTHM", "Session style", "FITR MAX guided",
            "A short follow-along routine using reviewed movements.", "My own session",
            "Follow a mobility or recovery video or routine you trust, then log it honestly.",
            "Your proposed dates", "%d sessions", "Add recovery sessions",
            "Plan joint care", "Plan flexibility", "Joint care", "Flexibility reset",
            "Four weeks, two short sessions each week. FITR MAX favours lower-load days and never replaces your current programme.",
            "General movement support, not diagnosis or injury treatment. Use a comfortable range, stop if pain worsens, and seek qualified care for persistent or new symptoms.",
            "Your coach manages this plan. Ask them to add the recovery rhythm for you.",
            "Hip Flexor Stretch", "Child's Pose", "Thoracic Rotation",
            "Move in a comfortable, pain-free range. Stop if symptoms worsen.",
            "Move slowly through a comfortable range.", "Keep the motion smooth and pain-free.",
            "Keep the heel grounded; do not force range.", "Use light tension, never sharp pain.",
            "Keep the pelvis controlled and breathe normally.", "Rotate only through a comfortable range.",
            "Breathe easily and stop if symptoms worsen.",
            "Follow a mobility or recovery routine you trust. Log it only after you complete it.",
            "Controlled, comfortable movement",
        ]

        for language in languages {
            guard let translations = table(language) else {
                XCTFail("Missing full translation table for \(language)")
                continue
            }
            let missing = fullKeys.subtracting(translations.keys)
            XCTAssertTrue(missing.isEmpty, "\(language) is missing recovery copy: \(missing.sorted())")
            XCTAssertTrue(
                fullKeys.allSatisfy { translations[$0]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false },
                "\(language) contains blank recovery copy"
            )
        }

        let compactValues = [
            "en": "Add sessions", "de": "Einheiten planen", "de-CH": "Einheite plane",
            "it": "Pianifica sessioni", "es": "Planificar sesiones", "pt": "Planear sessões",
            "ja": "セッション追加", "ro": "Adaugă sesiuni", "th": "เพิ่มเซสชัน",
        ]
        for (language, expected) in compactValues {
            guard let url = Bundle.main.url(
                forResource: "LocalizableShort",
                withExtension: "strings",
                subdirectory: nil,
                localization: language
            ) else {
                XCTFail("Missing compact table for \(language)")
                continue
            }
            let data = try Data(contentsOf: url)
            let table = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String]
            XCTAssertEqual(table?["Add sessions"], expected)
        }
    }

    /// The player joins these at run time, so no scan of the source finds one that is missing.
    @MainActor
    func testEveryNounAndUnitThePlayerBuildsASentenceFromIsInEveryTable() throws {
        let units = ["reps", "seconds", "minutes", "metres", "steps", "rounds", "contacts", "check"]
        let keys = Set(
            ["set", "sets", "hold", "holds", "exercise", "exercises", "round", "rounds", "Round", "ROUND", "OF", "of", "MAX", "side"]
                + units + units.map { MovementTiming.unit($0, for: 1) }
                + units.map(CustomWorkoutBuilder.workLabel) + ["sec", "%@ work", "%@ recovery"]
                + ["Skip %@", "%@ %d OF %d", "%@, %@ %d", "%@ · %@", "%@ · %@ %@", "%@ · %@ %@ / SIDE",
                   "%@ target · tap Done when completed", "Plan · %@ %@", "Plan · %@"]
        )
        for language in languages {
            let missing = keys.subtracting(try XCTUnwrap(table(language)).keys)
            XCTAssertTrue(missing.isEmpty, "\(language) is missing \(missing.sorted())")
        }
    }

    @MainActor
    func testThePlayerNamesOneOfSomethingInTheSingularInThePersonsLanguage() throws {
        let state = LanguageState.shared
        let original = state.language
        defer { state.language = original }
        func planned(_ name: String, sets: Int, _ amount: Int, _ unit: String, perSide: Bool = false) -> String {
            WorkoutDayView.prescription(
                Exercise(
                    id: UUID(), userID: UUID(), programDayID: UUID(), name: name, sets: sets, repMin: amount, repMax: amount,
                    repUnit: unit, perSide: perSide, restSeconds: 60, tempoUp: 1, tempoDown: 2, tempoPause: 0, tempoNote: "",
                    notes: "", incrementKG: 0, isLite: false, optional: false, sortOrder: 0
                ), sets: sets, language: state
            )
        }
        let boxJump = try XCTUnwrap(MovementTiming.movement(named: "Box Jump", movementID: "box_jump"))

        state.language = .english
        XCTAssertEqual(planned("Bench Press", sets: 2, 1, "rounds"), "2 SETS · 1 ROUND")
        XCTAssertEqual(planned("Plank", sets: 3, 30, "seconds"), "3 HOLDS · 30 SECONDS")
        XCTAssertEqual(planned("Dead Hang", sets: 2, 0, "max"), "2 HOLDS · MAX")
        XCTAssertEqual(planned("Bench Press", sets: 2, 0, "max", perSide: true), "2 SETS · MAX / SIDE")
        XCTAssertEqual(TrainingProgramView.dayLength(minutes: 20, exercises: 1, language: state), "~20 min · 1 exercise")
        XCTAssertEqual(TrainingProgramView.dayLength(minutes: 20, exercises: 4, language: state), "~20 min · 4 exercises")
        for (fact, shown) in [("1 reps", "1 rep"), ("12 reps", "12 reps"), ("1 rounds", "1 round"), ("40 s", "40 s"), ("30 min", "30 min"), ("1:30 min work", "1:30 min work"),
                              ("22.5 kg", "22.5 kg"), ("RIR 1", "RIR 1"), ("5:00 /km", "5:00 /km")] {
            XCTAssertEqual(ExerciseLogging.localized(fact, language: state), shown)
        }

        state.language = .german
        XCTAssertEqual(state.format("Skip %@", state.text(boxJump.setNoun)), "Runde auslassen")
        XCTAssertEqual(planned("Plank", sets: 3, 30, "seconds"), "3 HALTEN · 30 SEKUNDEN")
        XCTAssertEqual(planned("Bench Press", sets: 1, 1, "rounds"), "1 SATZ · 1 RUNDE")
        XCTAssertEqual(ExerciseLogging.localized("12 reps", language: state), "12 Wdh")
        XCTAssertEqual(ExerciseLogging.localized("Not completed", language: state), "Nicht abgeschlossen")
        state.language = .spanish
        XCTAssertEqual(state.format("Skip %@", state.text(boxJump.setNoun)), "Saltar ronda")
        XCTAssertEqual(state.format("Skip %@", state.text("hold")), "Saltar aguante")
        state.language = .japanese
        XCTAssertEqual(state.format("Skip %@", state.text(boxJump.setNoun)), "ラウンドをスキップ")
    }

    @MainActor
    func testTheMealHeadingSpeaksThePersonsLanguage() {
        let state = LanguageState.shared
        let original = state.language
        defer { state.language = original }
        state.language = .english
        XCTAssertEqual(MealBlocks.intakeHeading("breakfast", language: state), "ACTUAL INTAKE · BREAKFAST")
        for language in AppLanguage.allCases where language != .english {
            state.language = language
            for block in MealBlocks.defaults {
                let heading = MealBlocks.intakeHeading(block.kind, language: state)
                XCTAssertFalse(heading.contains("INTAKE") || heading.contains("_"), "\(language.rawValue): \(heading)")
            }
        }
        state.language = .german
        XCTAssertEqual(MealBlocks.intakeHeading("breakfast", language: state), "ZUFUHR · FRÜHSTÜCK")
    }

    @MainActor
    func testARunOfTodayIsTodayAtAnyHour() {
        let state = LanguageState.shared
        let original = state.language
        defer { state.language = original }
        state.language = .english
        XCTAssertEqual(state.daysAgo("2026-12-24", today: "2026-12-24"), "Today")
        XCTAssertEqual(state.daysAgo("2026-12-23", today: "2026-12-24"), "Yesterday")
        XCTAssertEqual(state.daysAgo("2026-11-30", today: "2026-12-24"), "24 days ago")
        // A run logged further east can carry the next day already.
        XCTAssertEqual(state.daysAgo("2026-12-25", today: "2026-12-24"), "Today")
        state.language = .german
        XCTAssertEqual(state.daysAgo("2026-12-24", today: "2026-12-24"), "Heute")
        XCTAssertEqual(state.daysAgo("2026-12-21", today: "2026-12-24"), "Vor 3 Tagen")
    }

    @MainActor
    func testCompactLookupUsesTheSelectedLanguageAndFallsBackSafely() {
        let state = LanguageState.shared
        let original = state.language
        defer { state.language = original }

        state.language = .german
        XCTAssertEqual(state.shortText("Settings"), "Optionen")
        state.language = .japanese
        XCTAssertEqual(state.shortText("Exercises"), "種目")
        state.language = .thai
        XCTAssertEqual(state.shortText("History"), "ประวัติ")
        XCTAssertEqual(state.shortText("A label without a compact form"),
                       state.text("A label without a compact form"))
    }

    func testTranslationsAvoidProseEmDashes() {
        for language in languages {
            guard let table = table(language) else { continue }
            let offenders = table.filter { $0.value.contains("\u{2014}") }
            XCTAssertTrue(offenders.isEmpty,
                          "\(language) uses an em dash in \(offenders.count) strings")
        }
    }
}
