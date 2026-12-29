/*
 * Renders the export card and writes it out, so the layout can be looked at
 * rather than assumed. A poster is a visual artefact; asserting numbers about
 * it proves very little on its own.
 */
import Vision
import XCTest
@testable import APEX

@MainActor
final class ProgressPosterRenderTests: XCTestCase {
    private func swatch(_ colours: [UIColor], size: CGSize = .init(width: 900, height: 1600)) -> UIImage {
        UIGraphicsImageRenderer(size: size).image { context in
            let cg = context.cgContext
            let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: colours.map(\.cgColor) as CFArray,
                locations: [0, 1]
            )!
            cg.drawLinearGradient(
                gradient, start: .zero,
                end: CGPoint(x: size.width, y: size.height), options: []
            )
            /* A shape in the middle, so the cover crop and the zoom are
               visible rather than a flat wash. */
            UIColor.white.withAlphaComponent(0.5).setFill()
            cg.fillEllipse(in: CGRect(x: size.width * 0.3, y: size.height * 0.3,
                                      width: size.width * 0.4, height: size.height * 0.3))
        }
    }

    /// Every figure a pair can show, the longest German a person sees on the card.
    private static let between: [ProgressPhotoEngine.Journey.Figure] = [
        .init(kind: .days, value: "74", caption: "Tage", spoken: "74 Tage"),
        .init(kind: .moved, value: "212,4\u{00A0}t", caption: "gehoben", spoken: "212,4 Tonnen gehoben"),
        .init(kind: .strength, value: "+52\u{00A0}kg", caption: "über 9 Übungen",
              detail: "Am meisten: Bulgarische Kniebeuge mit Kurzhanteln +12,5\u{00A0}kg", spoken: "+52 Kilogramm über 9 Übungen"),
        .init(kind: .distance, value: "86,2\u{00A0}km", caption: "zurückgelegt", spoken: "86,2 Kilometer zurückgelegt"),
        .init(kind: .sets, value: "1.240", caption: "Sätze", spoken: "1.240 Sätze"),
        .init(kind: .reps, value: "9.870", caption: "Wdh", spoken: "9.870 Wdh"),
        .init(kind: .water, value: "310\u{00A0}L", caption: "Wasser", spoken: "310 Liter Wasser"),
    ]

    private func input(detailed: Bool) -> ProgressPosterRenderer.Input {
        ProgressPosterRenderer.Input(
            before: swatch([.systemTeal, .black]),
            after: swatch([.systemIndigo, .black]),
            beforeMoment: "4 May 2026 at 07:12",
            afterMoment: "19 Aug 2026 at 06:37",
            beforePose: "FRONT",
            afterPose: "FRONT",
            words: .init(LanguageState.shared),
            views: .init(left: .init(scale: 1, x: 0, y: 0), right: .init(scale: 1, x: 0, y: 0)),
            fit: (1, 1),
            content: ProgressComparison.posterContent(detailed ? .detailed : .minimal),
            torsoLayout: false,
            athleteName: "Constantine",
            figures: Self.between,
            beforeWeightKG: 74.4,
            afterWeightKG: 71.0
        )
    }

    func testTheBodyWeightLineIsInTheChosenUnit() {
        let words = ProgressPosterRenderer.Words(LanguageState.shared)
        let pounds = ProgressPosterRenderer.weightLine(before: 82.1, after: 79.8, unit: .pounds, words: words)
        XCTAssertTrue(pounds.hasSuffix("181 → 176 LB  (-5 LB)"), pounds)
        let kilograms = ProgressPosterRenderer.weightLine(before: 74, after: 71, unit: .kilograms, words: words)
        XCTAssertTrue(kilograms.hasSuffix("74 → 71 \(words.kilograms)  (-3 \(words.kilograms))"), kilograms)
        // The change is the one between the two printed weights.
        let decimals = ProgressPosterRenderer.weightLine(before: 60.07, after: 58.94, unit: .kilograms, words: words)
        XCTAssertTrue(decimals.contains(LanguageState.shared.decimal("60.1 → 58.9")) && decimals.contains(LanguageState.shared.decimal("(-1.2 ")), decimals)
    }

    func testRendersAtTheWebCanvasSize() {
        let card = ProgressPosterRenderer.render(input(detailed: true))
        XCTAssertEqual(card.size.width, 1080)
        XCTAssertEqual(card.size.height, 1350)
    }

    func testBothModesProduceAFile() throws {
        for detailed in [true, false] {
            let card = ProgressPosterRenderer.render(input(detailed: detailed))
            let url = try XCTUnwrap(ProgressPosterRenderer.write(card))
            let data = try Data(contentsOf: url)
            XCTAssertGreaterThan(data.count, 20_000, "a card this size should not be nearly empty")

            /* Copied somewhere stable so the layout can actually be inspected. */
            let out = URL(fileURLWithPath: "/tmp/apex-poster-\(detailed ? "detailed" : "minimal").png")
            try? FileManager.default.removeItem(at: out)
            try data.write(to: out)
        }
    }

    /// The rows of one column of the card where two renders differ.
    private func differingRows(_ a: UIImage, _ b: UIImage, column: Int) throws -> [Int] {
        let first = try XCTUnwrap(a.cgImage), second = try XCTUnwrap(b.cgImage)
        let left = try XCTUnwrap(CFDataGetBytePtr(try XCTUnwrap(first.dataProvider?.data)))
        let right = try XCTUnwrap(CFDataGetBytePtr(try XCTUnwrap(second.dataProvider?.data)))
        return (0..<first.height).filter { row in
            let offset = row * first.bytesPerRow + column * (first.bitsPerPixel / 8)
            return (0..<3).contains { left[offset + $0] != right[offset + $0] }
        }
    }

    /// What happened between the photos sits low on the card, below the middle of the body and clear of
    /// the body-weight line, however many figures it holds.
    func testTheFiguresBetweenThePhotosSitLowOnTheCard() throws {
        var everything = input(detailed: true)
        everything.beforeWeightKG = nil
        everything.afterWeightKG = nil
        var nothing = everything
        nothing.figures = []
        var daysOnly = everything
        daysOnly.figures = [Self.between[0]]
        let full = ProgressPosterRenderer.render(everything), empty = ProgressPosterRenderer.render(nothing)

        /* Down the panel's left edge and down the right-hand column of figures. */
        for column in [70, 760] {
            let rows = try differingRows(full, empty, column: column)
            let top = try XCTUnwrap(rows.min(), "no figures were drawn in column \(column)")
            XCTAssertGreaterThan(top, 1350 / 2, "the figures reach up over the middle of the photos")
            XCTAssertLessThan(try XCTUnwrap(rows.max()), 1210, "the figures run into the body-weight line")
        }
        XCTAssertFalse(try differingRows(ProgressPosterRenderer.render(daysOnly), empty, column: 70).isEmpty,
                       "the days alone still make a panel")
        let url = try XCTUnwrap(ProgressPosterRenderer.write(full))
        let out = URL(fileURLWithPath: "/tmp/apex-poster-journey.png")
        try? FileManager.default.removeItem(at: out)
        try FileManager.default.copyItem(at: url, to: out)
    }

    /// The words a person reads on the card, read back from its pixels.
    private func words(on card: UIImage) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["de-DE", "en-US"]
        try VNImageRequestHandler(cgImage: try XCTUnwrap(card.cgImage)).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    /// The card names the app once, by the name it has today, with or without the figures.
    func testTheCardNamesTheAppOnceByItsName() throws {
        let name = AppBrand.name.replacingOccurrences(of: " ", with: "")
        for detailed in [true, false] {
            let text = try words(on: ProgressPosterRenderer.render(input(detailed: detailed)))
            let read = text.uppercased().replacingOccurrences(of: " ", with: "")
            XCTAssertEqual(read.components(separatedBy: name).count - 1, 1, "\(detailed ? "detailed" : "minimal") card:\n\(text)")
            XCTAssertFalse(read.contains("APEX"), "the old codename is on the card:\n\(text)")
        }
    }

    /// The picture of a big moment: 1080 x 1920, the receipt's own number, and nothing of the person.
    func testThePictureOfABigMomentSaysTheAchievementAndNothingOfThePerson() async throws {
        let language = LanguageState.shared
        let previous = language.language
        defer { language.language = previous }
        language.language = .english
        let workout = UUID()
        let moments: [(name: String, events: [Celebration.Event], says: [String])] = [
            ("first", [.firstWorkout(workout), .workout(workout, .volume(kg: 4_320))], ["First workout", WorkoutReceipt.kilograms(4_320)]),
            ("first-bodyweight", [.firstWorkout(workout), .workout(workout, .sets(3))], ["First workout", "3", "sets"]),
            ("rank", [.rank(track: "push_up", tier: 5)], ["Master", "Rank up"]),
            ("chapter", [.chapter(1)], ["Chapter 1 complete", "Chapter 2 unlocked"]),
            ("week", [.fullWeek(monday: "2026-12-28", trained: [true, false, true, false, false, true, false])],
             ["Full week", "3"]),
        ]
        for moment in moments {
            let earned = try XCTUnwrap(Celebration.moment(moment.events, shown: []))
            let png = try await MomentPoster(moment: earned, trophy: try XCTUnwrap(earned.trophy), day: "2026-12-28").png()
            let picture = try XCTUnwrap(UIImage(data: png)?.cgImage, moment.name)
            XCTAssertEqual([picture.width, picture.height], [1_080, 1_920], moment.name)
            let text = try words(on: UIImage(cgImage: picture))
            // Letters and digits only: a title may take two lines, and the reader mixes up the marks of a thousand.
            func plain(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }
            let read = plain(text)
            for part in moment.says + [AppBrand.name, "Dec", "28"] {
                XCTAssertTrue(read.contains(plain(part)), "\(part) on \(moment.name):\n\(text)")
            }
            if moment.name != "first" { XCTAssertFalse(read.contains("kg"), "\(moment.name):\n\(text)") }
            XCTAssertFalse(text.contains("≈") || read.contains("weight"), text)
            add({ let kept = XCTAttachment(data: png, uniformTypeIdentifier: "public.png"); kept.name = "moment-poster-\(moment.name)"; kept.lifetime = .keepAlways; return kept }())
        }
    }

    /// A German card is German from its top line to its footer, the dates included. The German and Japanese cards are
    /// kept as pictures, to look at their longer and wider words beside the photo dates.
    func testACardForSomeoneWhoReadsGermanIsInGerman() throws {
        let language = LanguageState.shared
        let previous = language.language
        defer { language.language = previous }
        let photo = ProgressPhoto(
            id: UUID(), userID: UUID(), localDate: "2026-05-04", capturedAt: "2026-05-04T11:12:00Z", pose: "back",
            storagePath: "a", thumbnailPath: "b", width: 3, height: 4, aspectRatio: 0.75, cropX: 0.5, cropY: 0.5,
            cropScale: 1, referencePhotoID: nil, weightKG: nil, note: "", clientIdempotencyKey: "german-card")
        var journey = ProgressPhotoEngine.Journey(movedKG: 212_400, distanceKM: 86.2, sets: 1_240, reps: 9_870, waterML: 310_000)
        journey.gains = ["split": .init(name: "Bulgarian split squat", kg: 12.5), "bench": .init(name: "Bench press", kg: 7.5)]
        for reader in [AppLanguage.german, .japanese] {
            language.language = reader
            var card = input(detailed: true)
            card.beforeMoment = ProgressPhotoEngine.moment(photo, language: reader)
            card.afterMoment = card.beforeMoment
            card.beforePose = ProgressPhotoEngine.poseName(photo.pose, language: language).uppercased(with: reader.locale)
            card.afterPose = card.beforePose
            card.figures = journey.figures(.init(), language: language, days: 74)
            let image = ProgressPosterRenderer.render(card)
            try image.pngData()?.write(to: URL(fileURLWithPath: "/tmp/apex-poster-\(reader.rawValue).png"))
            guard reader == .german else { continue }
            let text = try words(on: image)
            let read = text.uppercased()
            for german in ["VORHER", "NACHHER", "FORTSCHRITT", "RÜCKEN", "KÖRPERGEWICHT", "GERÄT", "MAI"] {
                XCTAssertTrue(read.contains(german), "\(german) is not on the German card:\n\(text)")
            }
            for english in ["BEFORE", "AFTER", "PROGRESS", "BACK", "BODY WEIGHT", "CREATED", "MAY", " AT "] {
                XCTAssertFalse(read.contains(english), "\(english) is on the German card:\n\(text)")
            }
        }
    }

    /// Minimal must not leak the stats it exists to withhold.
    func testMinimalDropsTheStatsBlock() {
        let minimal = ProgressComparison.posterContent(.minimal)
        XCTAssertFalse(minimal.stats)
        XCTAssertFalse(minimal.athlete)
        XCTAssertFalse(minimal.pose)
        XCTAssertFalse(minimal.privateFooter)
        let detailed = ProgressComparison.posterContent(.detailed)
        XCTAssertTrue(detailed.stats)
        XCTAssertTrue(detailed.privateFooter)
    }

    /// The sensor's whole frame with a white band across its middle, or the
    /// rows of it that a photo keeps.
    private func banded(rows: Range<Int>) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 600, height: rows.count)
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.black.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 300 - rows.lowerBound, width: 600, height: 200))
        }
    }

    private func photo(key: String, aspectRatio: Double) -> ProgressPhoto {
        ProgressPhoto(
            id: UUID(), userID: UUID(), localDate: "2026-10-01", capturedAt: "2026-10-01T07:00:00Z",
            pose: "front", storagePath: "a", thumbnailPath: "b", width: 3, height: 4,
            aspectRatio: aspectRatio, cropX: 0.5, cropY: 0.5, cropScale: 1, referencePhotoID: nil,
            weightKG: nil, note: "", clientIdempotencyKey: key
        )
    }

    /// A torso photo taken before the camera cut its pictures is the sensor's
    /// whole frame. One taken since keeps the full width and gives up some
    /// height. Each filled into a pane, the newer came out 6.7 percent
    /// larger, so the card showed the same person at two sizes.
    func testTorsoPhotosFromBeforeAndAfterTheCutShowTheSamePersonAtTheSameSizeOnTheCard() throws {
        let uncutFrame = banded(rows: 0..<800), cutFrame = banded(rows: 25..<775)
        let uncut = photo(key: "framing:torso:uncut", aspectRatio: 0.75)
        let cut = photo(key: "framing:torso:cut", aspectRatio: 0.8)

        /// How many pixels of the band each pane shows down its middle.
        func bands(
            _ before: (ProgressPhoto, UIImage), _ after: (ProgressPhoto, UIImage)
        ) throws -> (before: Int, after: Int) {
            var card = input(detailed: false)
            card.before = before.1
            card.after = after.1
            /* Two torso photos, so the card has its shorter photo block:
               panes 1120 tall, where the whole frame's band is 280. */
            card.torsoLayout = true
            card.fit = ProgressPhotoEngine.comparisonFit(before.0, after.0)
            let cg = try XCTUnwrap(ProgressPosterRenderer.render(card).cgImage)
            let data = try XCTUnwrap(cg.dataProvider?.data)
            let bytes = try XCTUnwrap(CFDataGetBytePtr(data))
            func band(column: Int) -> Int {
                (400..<1000).filter { row in
                    let offset = row * cg.bytesPerRow + column * (cg.bitsPerPixel / 8)
                    return Int(bytes[offset]) + Int(bytes[offset + 1]) + Int(bytes[offset + 2]) > 384
                }.count
            }
            /* The panes are 504 wide, from x 36 and from x 540. */
            return (band(column: 36 + 252), band(column: 540 + 252))
        }

        for (before, after) in [((uncut, uncutFrame), (cut, cutFrame)), ((cut, cutFrame), (uncut, uncutFrame))] {
            let shown = try bands(before, after)
            XCTAssertEqual(shown.before, shown.after, accuracy: 2, "the same person is a different size on each side")
            XCTAssertEqual(shown.before, 280, accuracy: 2, "the pair is no longer at the size the whole frame fills the pane")
        }

        let older = try bands((uncut, uncutFrame), (uncut, uncutFrame))
        XCTAssertEqual(older.before, 280, accuracy: 2, "two photos from before the cut fill their panes as before")
        XCTAssertEqual(older.after, 280, accuracy: 2, "two photos from before the cut fill their panes as before")
        let newer = try bands((cut, cutFrame), (cut, cutFrame))
        XCTAssertEqual(newer.before, 299, accuracy: 2, "two photos taken since the cut fill their panes as before")
        XCTAssertEqual(newer.after, 299, accuracy: 2, "two photos taken since the cut fill their panes as before")
    }
}
