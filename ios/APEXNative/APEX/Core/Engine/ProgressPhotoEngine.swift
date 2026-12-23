import Foundation
import ImageIO

/*
 * Port of the portable half of src/lib/progressPhoto.ts and
 * src/lib/progressComparison.ts.
 *
 * The web modules mix logic with browser rendering: canvas resizing, image
 * decoding and poster drawing. Those are not ported, because iOS has native
 * equivalents and a canvas port would be a worse version of Core Graphics.
 * What is ported is everything that decides an outcome rather than a pixel:
 * crop geometry, comparison framing, pose selection, storage paths, and the
 * strength delta between two photo dates.
 */
enum ProgressPhotoEngine {
    enum FramingMode: String, Sendable, CaseIterable {
        case full, torso, free
    }

    struct NormalizedCrop: Hashable, Sendable {
        let x: Double
        let y: Double
        let scale: Double
    }

    struct ComparisonView: Hashable, Sendable {
        var scale: Double
        var x: Double
        var y: Double
    }

    struct ComparisonViews: Hashable, Sendable {
        var left: ComparisonView
        var right: ComparisonView
    }

    enum Side: Sendable { case left, right }

    struct CoverCrop: Hashable, Sendable {
        let sx: Double
        let sy: Double
        let width: Double
        let height: Double
    }

    struct Fitted: Hashable, Sendable {
        let width: Int
        let height: Int
        let scale: Double
    }

    /// Largest size inside the bounds without ever enlarging the source.
    static func fitWithin(width: Double, height: Double, maxWidth: Double, maxHeight: Double) -> Fitted? {
        guard width > 0, height > 0 else { return nil }
        let scale = min(1, maxWidth / width, maxHeight / height)
        return Fitted(
            width: max(1, Int((width * scale).rounded())),
            height: max(1, Int((height * scale).rounded())),
            scale: scale
        )
    }

    static func normalizeCrop(x: Double, y: Double, scale: Double) -> NormalizedCrop {
        NormalizedCrop(
            x: max(0, min(1, x.isFinite ? x : 0.5)),
            y: max(0, min(1, y.isFinite ? y : 0.5)),
            scale: max(1, min(3, scale.isFinite ? scale : 1))
        )
    }

    /* Panning is only allowed once zoomed in, and the further in, the further
       it may travel, so a photo can never be dragged off its own frame. */
    static func normalizeComparisonView(_ view: ComparisonView) -> ComparisonView {
        let scale = max(1, min(4, view.scale.isFinite ? view.scale : 1))
        let limit = scale == 1 ? 0 : min(42, (scale - 1) * 22)
        if limit == 0 { return ComparisonView(scale: scale, x: 0, y: 0) }
        return ComparisonView(
            scale: scale,
            x: max(-limit, min(limit, view.x.isFinite ? view.x : 0)),
            y: max(-limit, min(limit, view.y.isFinite ? view.y : 0))
        )
    }

    static func zoom(_ view: ComparisonView, by delta: Double) -> ComparisonView {
        var next = view
        next.scale = view.scale + delta
        return normalizeComparisonView(next)
    }

    /// Synced panning moves both photos together, which is what makes a
    /// side-by-side actually comparable.
    static func updateViews(
        _ views: ComparisonViews,
        side: Side,
        view: ComparisonView,
        synced: Bool
    ) -> ComparisonViews {
        let normalized = normalizeComparisonView(view)
        if synced { return ComparisonViews(left: normalized, right: normalized) }
        var next = views
        switch side {
        case .left: next.left = normalized
        case .right: next.right = normalized
        }
        return next
    }

    /* A drag reports the finger's travel since it landed, so it is applied
       to where the photos were when the drag began, never to where the last
       report left them. The pan is kept as a percentage of the pane, the
       unit the web and the exported card use. */
    static func drag(
        from origin: ComparisonViews,
        side: Side,
        translation: CGSize,
        pane: CGSize,
        synced: Bool
    ) -> ComparisonViews {
        var next = side == .left ? origin.left : origin.right
        next.x += translation.width / max(1, pane.width) * 100
        next.y += translation.height / max(1, pane.height) * 100
        return updateViews(origin, side: side, view: next, synced: synced)
    }

    /* The drags in progress on a comparison, from one report of a finger's
       travel to the next. Each photo has its own: two fingers, one on each
       photo, report in turn, and with one drag remembered for both every
       report looked like a new drag and the photos ran to their limits. */
    struct ComparisonDrags: Sendable {
        /// Where each finger landed, and where its photo was at that moment.
        private var inProgress: [Side: (start: CGPoint, origin: ComparisonView)] = [:]

        /// Where the photos are once a drag on one of them has travelled
        /// this far from where it started.
        mutating func moved(
            _ side: Side,
            from start: CGPoint,
            by translation: CGSize,
            pane: CGSize,
            views: ComparisonViews,
            synced: Bool
        ) -> ComparisonViews {
            /* A new drag is told by where it started as well as by the last
               one ending, because a drag the system interrupts never reports
               its end. */
            var began = side == .left ? views.left : views.right
            if let drag = inProgress[side], drag.start == start {
                began = drag.origin
            } else {
                inProgress[side] = (start, began)
            }
            var origin = views
            switch side {
            case .left: origin.left = began
            case .right: origin.right = began
            }
            return ProgressPhotoEngine.drag(
                from: origin, side: side, translation: translation, pane: pane, synced: synced
            )
        }

        mutating func ended(_ side: Side) {
            inProgress[side] = nil
        }
    }

    /// Where a pan puts a photo inside a pane of this size, on screen or on
    /// the exported card.
    static func panOffset(_ view: ComparisonView, in pane: CGSize) -> CGSize {
        CGSize(width: view.x / 100 * pane.width, height: view.y / 100 * pane.height)
    }

    static func zoom(_ views: ComparisonViews, side: Side, by delta: Double, synced: Bool) -> ComparisonViews {
        let current = side == .left ? views.left : views.right
        return updateViews(views, side: side, view: zoom(current, by: delta), synced: synced)
    }

    /* The source rectangle matching an object-cover preview, so the saved
       image is the one the user aligned against on screen. */
    static func coverCrop(width: Double, height: Double, targetAspectRatio: Double) -> CoverCrop? {
        guard width > 0, height > 0, targetAspectRatio.isFinite, targetAspectRatio > 0 else { return nil }
        let sourceRatio = width / height
        if sourceRatio > targetAspectRatio {
            let cropWidth = height * targetAspectRatio
            return CoverCrop(sx: (width - cropWidth) / 2, sy: 0, width: cropWidth, height: height)
        }
        let cropHeight = width / targetAspectRatio
        return CoverCrop(sx: 0, sy: (height - cropHeight) / 2, width: width, height: cropHeight)
    }

    /// The narrower of the two, so neither photo is cropped to fit the other.
    static func comparisonAspectRatio(_ a: ProgressPhoto, _ b: ProgressPhoto) -> Double {
        let ratios = [a.aspectRatio, b.aspectRatio].filter { $0.isFinite && $0 > 0 }
        return ratios.min() ?? (2.0 / 3.0)
    }

    /* Framing is read out of the idempotency key. The web type declares a
       framing_mode column, but production has never had one, so the key
       encoding is what every existing photo actually carries. */
    static func framingMode(_ photo: ProgressPhoto) -> FramingMode {
        framingMode(idempotencyKey: photo.clientIdempotencyKey)
    }

    static func framingMode(idempotencyKey key: String) -> FramingMode {
        guard key.range(of: "^framing:(full|torso|free):", options: [.regularExpression, .caseInsensitive]) != nil
        else { return .full }
        let encoded = key.split(separator: ":").dropFirst().first.map { String($0).lowercased() }
        if encoded == "torso" { return .torso }
        if encoded == "free" { return .free }
        return .full
    }

    static func idempotencyKey(_ mode: FramingMode, id: UUID = UUID()) -> String {
        "framing:\(mode.rawValue):\(id.uuidString.lowercased())"
    }

    /* A torso photo is cut wider than the sensor frame, so it keeps the full
       width and loses a little height. Drawn to fill the screen its ghost
       would sit larger than the live picture, so it is drawn this much
       smaller. Every other photo fills the preview as it was taken. */
    static func ghostScale(_ photo: ProgressPhoto, sensorAspectRatio: Double = 3.0 / 4.0) -> Double {
        guard framingMode(photo) == .torso, photo.aspectRatio > sensorAspectRatio else { return 1 }
        return sensorAspectRatio / photo.aspectRatio
    }

    /* How much smaller than filling its pane each photo of a comparison is
       drawn, on screen and on the exported card, so the same person is the
       same size on both sides. It is the ghost's rule, between two photos:
       a torso photo beside one that has the sensor's whole height is drawn
       as much smaller as its ghost is. Two torso photos, or two that are
       not, fill their panes as they always have. */
    static func comparisonFit(_ before: ProgressPhoto, _ after: ProgressPhoto) -> (before: Double, after: Double) {
        let scales = (before: ghostScale(before), after: ghostScale(after))
        let larger = max(scales.before, scales.after)
        return (scales.before / larger, scales.after / larger)
    }

    /* Full and free keep the camera preview crop from before framing modes
       existed. Torso deliberately saves a wider 4:5 source, for room around
       the shoulders and arms in a side-by-side. */
    static func captureAspectRatio(_ mode: FramingMode, previewAspectRatio: Double) -> Double {
        mode == .torso ? 4.0 / 5.0 : previewAspectRatio
    }

    /* When an imported picture was taken, read from the file itself, as the
       wall-clock time the camera stamped. Nil when the file does not say or
       names a moment that has not happened yet, and the photo is then filed
       under today. */
    static func takenAt(imageData: Data, now: Date = .now) -> Date? {
        takenAt(CGImageSourceCreateWithData(imageData as CFData, nil), now: now)
    }

    /// The same, read from the file where it lies. Only what the file says
    /// about itself is read, not the picture.
    static func takenAt(fileURL: URL, now: Date = .now) -> Date? {
        takenAt(CGImageSourceCreateWithURL(fileURL as CFURL, nil), now: now)
    }

    private static func takenAt(_ source: CGImageSource?, now: Date) -> Date? {
        guard let source,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any],
              let stamp = exif[kCGImagePropertyExifDateTimeOriginal] as? String else { return nil }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        guard let date = formatter.date(from: stamp), date <= now else { return nil }
        return date
    }

    /// The row a new photo is stored as.
    static func checkpoint(
        id: UUID,
        userID: UUID,
        takenAt: Date,
        pose: String,
        framing: FramingMode,
        width: Int,
        height: Int,
        referencePhotoID: UUID?,
        weightKG: Double?,
        note: String
    ) -> ProgressPhoto {
        let owner = userID.uuidString.lowercased()
        let month = String(takenAt.apexDateKey.prefix(7))
        let stem = id.uuidString.lowercased()
        return ProgressPhoto(
            id: id,
            userID: userID,
            localDate: takenAt.apexDateKey,
            capturedAt: takenAt.ISO8601Format(),
            pose: pose,
            storagePath: "\(owner)/\(month)/\(stem)-original.jpg",
            thumbnailPath: "\(owner)/\(month)/\(stem)-thumb.jpg",
            width: width,
            height: height,
            aspectRatio: Double(width) / Double(max(height, 1)),
            cropX: 0.5,
            cropY: 0.5,
            cropScale: 1,
            referencePhotoID: referencePhotoID,
            weightKG: weightKG,
            note: note.trimmingCharacters(in: .whitespacesAndNewlines),
            clientIdempotencyKey: idempotencyKey(framing, id: id)
        )
    }

    /* Parity: formatProgressPhotoMoment. "19 Aug 2026 at 06:37", from the
       capture timestamp, falling back to midday on the local date when that
       timestamp is unreadable. A raw ISO date is not a moment. Written in the
       person's language: the same locales as the website for English, Romanian
       and Thai, and German dates on a German card rather than English ones. */
    static func moment(_ photo: ProgressPhoto, language: AppLanguage) -> String {
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let captured = parser.date(from: photo.capturedAt)
            ?? ISO8601DateFormatter().date(from: photo.capturedAt)
            ?? APEXDateMath.date(from: photo.localDate)
        guard let captured else { return photo.localDate }

        let formatter = DateFormatter()
        formatter.locale = language.locale
        formatter.setLocalizedDateFormatFromTemplate("d MMM yyyy HH:mm")
        return formatter.string(from: captured)
    }

    /// A pose's name in the person's language, by the words the capture guide shows ("FRONT", "SIDE", "BACK"),
    /// so "back" is never read as the word for going back. Capitalised for a screen; a card uppercases it.
    @MainActor static func poseName(_ pose: String, language: LanguageState) -> String {
        language.text(pose.uppercased()).capitalized(with: language.language.locale)
    }

    /// What it took to get to a photo: the work one person recorded up to and including its day.
    struct Journey: Equatable, Sendable {
        struct Gain: Equatable, Sendable {
            let name: String
            var kg: Double
        }

        var movedKG = 0.0
        var distanceKM = 0.0
        var sets = 0
        var reps = 0
        var waterML = 0
        /// Finished workouts as Workout insights counts them, a Watch recording on its own included.
        var workouts = 0
        /// Each lift's best working load minus its first, keyed as the strength history keys it.
        var gains: [String: Gain] = [:]

        var strengthAddedKG: Double { gains.values.reduce(0) { $0 + $1.kg } }
        var liftsGained: Int { gains.values.count { $0.kg > 0 } }
        var biggestGain: Gain? {
            gains.values.filter { $0.kg > 0 }.max { ($0.kg, $1.name) < ($1.kg, $0.name) }
        }

        /// What happened between two photos: each total of the later one minus the earlier one's.
        static func - (later: Self, earlier: Self) -> Self {
            var gains = later.gains
            for (key, gain) in earlier.gains {
                gains[key, default: Gain(name: gain.name, kg: 0)].kg -= gain.kg
            }
            return Journey(
                movedKG: later.movedKG - earlier.movedKG,
                distanceKM: later.distanceKM - earlier.distanceKM,
                sets: later.sets - earlier.sets,
                reps: later.reps - earlier.reps,
                waterML: later.waterML - earlier.waterML,
                workouts: later.workouts - earlier.workouts,
                gains: gains
            )
        }

        struct Units: Equatable, Sendable {
            var weight: WeightUnit = .kilograms
            var miles = false
            var gallons = false
        }

        struct Figure: Equatable, Sendable {
            enum Kind: String, Sendable { case moved, strength, distance, sets, reps, water, days }
            let kind: Kind
            let value: String
            let caption: String
            var detail: String?
            let spoken: String
        }

        /// What a photo shows, the work first and `days` before it on a comparison. A total that rounds to nothing is left out.
        @MainActor
        func figures(_ units: Units, language: LanguageState, days: Int? = nil) -> [Figure] {
            let locale = language.language.locale
            /// One decimal below 100, none above; pounds are always whole, as every other screen shows them.
            func quantity(_ value: Double, _ symbol: String, _ unit: Dimension, whole: Bool = false) -> (shown: String, spoken: String)? {
                let style = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...(whole || value >= 99.95 ? 0 : 1)))
                guard value.isFinite, value >= (whole ? 0.5 : 0.05) else { return nil }
                return (value.formatted(style.locale(locale)) + "\u{00A0}" + symbol,
                        Measurement(value: value, unit: unit).formatted(.measurement(
                            width: .wide, usage: .asProvided, numberFormatStyle: style).locale(locale)))
            }
            func weight(_ kg: Double) -> (shown: String, spoken: String)? {
                units.weight == .pounds
                    ? quantity(units.weight.value(fromKilograms: kg), "lb", UnitMass.pounds, whole: true)
                    : quantity(kg, "kg", UnitMass.kilograms)
            }
            func figure(_ kind: Figure.Kind, _ amount: (shown: String, spoken: String)?, caption: String,
                        sign: String = "", detail: (shown: String, spoken: String)? = nil) -> Figure? {
                amount.map {
                    Figure(kind: kind, value: sign + $0.shown, caption: caption, detail: detail?.shown,
                           spoken: [sign + $0.spoken + " " + caption, detail?.spoken].compactMap { $0 }.joined(separator: ". "))
                }
            }
            func count(_ value: Int, _ kind: Figure.Kind, one: String, many: String) -> Figure? {
                guard value > 0 else { return nil }
                let shown = value.formatted(.number.locale(locale))
                return Figure(kind: kind, value: shown, caption: language.text(value == 1 ? one : many),
                              spoken: shown + " " + locale.noun(language.text(value == 1 ? one : many), after: shown))
            }

            let moved = units.weight == .kilograms && movedKG >= 999.5
                ? quantity(movedKG / 1_000, "t", UnitMass.metricTons) : weight(movedKG)
            let strength: Figure? = biggestGain.flatMap { biggest in
                let name = language.text(biggest.name)
                guard liftsGained > 1 else { return figure(.strength, weight(strengthAddedKG), caption: name, sign: "+") }
                let top = weight(biggest.kg).map { (language.format("Biggest: %@ %@", name, "+" + $0.shown),
                                                    language.format("Biggest: %@ %@", name, "+" + $0.spoken)) }
                return figure(.strength, weight(strengthAddedKG), caption: language.format("across %d lifts", liftsGained),
                              sign: "+", detail: top)
            }
            return [
                days.flatMap { count($0, .days, one: "day", many: "days") },
                figure(.moved, moved, caption: language.text("lifted")),
                strength,
                figure(.distance, units.miles ? quantity(distanceKM / 1.609_344, "mi", UnitLength.miles)
                                              : quantity(distanceKM, "km", UnitLength.kilometers), caption: language.text("covered")),
                count(sets, .sets, one: "set", many: "sets"),
                count(reps, .reps, one: "rep", many: "reps"),
                figure(.water, units.gallons ? quantity(Double(waterML) / 3_785.411_784, "gal", UnitVolume.gallons)
                                             : quantity(Double(waterML) / 1_000, locale.litre, UnitVolume.liters), caption: language.text("water")),
            ].compactMap { $0 }
        }
    }

    /// Everything one person recorded up to and including `day`, read through the rules every other total uses:
    /// Workout insights for the work and the distance, the strength panel for each lift, the nutrition report for water.
    static func journey(ownerID: UUID, through day: String, data: DashboardData) -> Journey {
        // Health hands over years of recordings on the first sync; only those from the day the person joined are their journey.
        // What they logged in the app, an Orbit run's stand-in included, is theirs whatever its date.
        let joined = data.joinDay(of: ownerID) ?? ""
        let standIns = TrainingProfile90.orbitStandIns(of: data.orbitRuns, ownerID: ownerID)
        let insights = WorkoutInsights.summarize(
            ownerID: ownerID, from: "0000-01-01", to: day,
            sessions: data.workoutSessions, logs: data.workoutLogs,
            importedActivities: data.importedActivities.filter { $0.date >= joined || standIns[$0.id] != nil },
            orbitRuns: data.orbitRuns, exercises: data.exercises,
            separations: WearableWorkoutLinking.separations(in: data.settings, ownerID: ownerID)
        )
        var gains: [String: Journey.Gain] = [:]
        let lifts = StrengthProgress.exerciseHistory(
            ownerID: ownerID, sessions: data.workoutSessions.filter { $0.date <= day }, logs: data.workoutLogs,
            exercises: data.exercises
        )
        for lift in lifts {
            let loads = lift.workingLoads
            guard let first = loads.first,
                  let best = StrengthProgress.recordIndex(loads.map { ($0.kg, $0.reps) }).map({ loads[$0].kg }) else { continue }
            gains[lift.key] = Journey.Gain(name: lift.name, kg: best - first.kg)
        }

        var legacyLitres: [String: Double] = [:]
        for log in data.dailyLogs where log.userID == ownerID && log.date <= day && legacyLitres[log.date] == nil {
            legacyLitres[log.date] = log.waterL
        }
        var events: [String: [HydrationEvent]] = [:]
        for event in data.hydrationEvents ?? [] where event.userID == ownerID && event.localDate <= day {
            events[event.localDate, default: []].append(event)
        }
        let waterML = Set(legacyLitres.keys).union(events.keys).reduce(0) { total, date in
            total + HydrationLedger.resolve(ownerID: ownerID, date: date, events: events[date] ?? [],
                                            legacyDrinkLiters: legacyLitres[date] ?? 0).drinkML
        }

        return Journey(
            movedKG: insights.volumeKG ?? 0,
            distanceKM: insights.distanceKM ?? 0,
            sets: insights.sets,
            reps: insights.reps,
            waterML: waterML,
            workouts: insights.workouts,
            gains: gains
        )
    }

    /// What happened between two of one person's photos: the later photo's totals minus the earlier one's, so the
    /// earlier photo's own day is left out. Every figure a comparison shows, its workout count included, is read here.
    static func between(ownerID: UUID, _ first: ProgressPhoto, _ second: ProgressPhoto, data: DashboardData) -> Journey? {
        guard first.userID == ownerID, second.userID == ownerID else { return nil }
        let (earlier, later) = first.localDate <= second.localDate ? (first, second) : (second, first)
        return journey(ownerID: ownerID, through: later.localDate, data: data)
            - journey(ownerID: ownerID, through: earlier.localDate, data: data)
    }

    static func daysBetween(_ a: ProgressPhoto, _ b: ProgressPhoto) -> Int {
        guard let first = APEXDateMath.date(from: a.localDate),
              let second = APEXDateMath.date(from: b.localDate) else { return 0 }
        return Int((abs(second.timeIntervalSince(first)) / 86_400).rounded())
    }

    /* The photo ghosted under the live preview: the most recent one in the
       same pose, taken with the same framing when there is one. Another pose
       is never a stand-in, because a ghost that cannot be lined up with is
       worse than none. */
    static func reference(
        pose: String,
        framing: FramingMode,
        photos: [ProgressPhoto],
        ownerID: UUID
    ) -> ProgressPhoto? {
        let samePose = photos
            .filter { $0.userID == ownerID && $0.pose == pose }
            .sorted { $0.localDate > $1.localDate }
        return samePose.first { framingMode($0) == framing } ?? samePose.first
    }

    /// How many photos the dashboard brings on open, and each later page adds.
    static let pageSize = 120

    /* The day the first page reaches back to: that of its last photo. Read
       off the newest page-worth rather than the oldest photo present,
       because an old baseline imported since sits far below the page and is
       not where it ends. */
    static func firstPageReach(_ firstPage: [ProgressPhoto], pageSize: Int = pageSize) -> String? {
        firstPage.map(\.localDate).sorted(by: >).prefix(pageSize).last
    }

    /* One further page of older photos, as the server returned it. It is
       asked for by date, from the oldest day the pages so far reach back to.
       Asked for by position instead, a photo saved or deleted since the
       first page would shift every row and one would be repeated or skipped.
       The answer starts with photos already loaded from that day on, so the
       limit is widened by their number and a page always brings a full page
       of new ones. `timeline` drops the repeats. */
    static func earlierPage(
        firstPage: [ProgressPhoto],
        earlier: [ProgressPhoto],
        pageSize: Int = pageSize,
        fetch: (_ onOrBefore: String, _ limit: Int) async throws -> [ProgressPhoto]
    ) async rethrows -> (photos: [ProgressPhoto], reachedEnd: Bool) {
        guard let day = earlier.map(\.localDate).min() ?? firstPageReach(firstPage, pageSize: pageSize)
        else { return ([], true) }
        let limit = pageSize + timeline(firstPage, earlier: earlier).count { $0.localDate <= day }
        let rows = try await fetch(day, limit)
        return (rows, rows.count < limit)
    }

    /// Every photo loaded so far, each once, newest first.
    static func timeline(_ firstPage: [ProgressPhoto], earlier: [ProgressPhoto]) -> [ProgressPhoto] {
        var seen = Set<UUID>()
        return (firstPage + earlier)
            .filter { seen.insert($0.id).inserted }
            .sorted { ($0.localDate, $0.capturedAt) > ($1.localDate, $1.capturedAt) }
    }

    /* A signed link to a private photo is good for an hour. A timeline row
       keeps the one it has until ten minutes before that. Signed again each
       time the row scrolled back into view, the link was a new address and
       the picture was downloaded again with it. */
    static func keepsSignedLink(signedAt: Date, now: Date = .now) -> Bool {
        (0..<3_000).contains(now.timeIntervalSince(signedAt))
    }

    /// Same pose first, then most recent: the comparison a person means.
    static func preferSamePose(reference: ProgressPhoto, photos: [ProgressPhoto]) -> [ProgressPhoto] {
        photos.sorted { left, right in
            let leftMatches = left.pose == reference.pose
            let rightMatches = right.pose == reference.pose
            if leftMatches != rightMatches { return leftMatches }
            return left.localDate > right.localDate
        }
    }

    /* A comparison must never borrow a future score for an older photo: use
       the latest snapshot at or before capture, or report no history. */
    static func snapshot(for date: String, snapshots: [RPGSnapshot]) -> RPGSnapshot? {
        snapshots.filter { $0.date <= date }.max { $0.date < $1.date }
    }

    /// Must match the web byte for byte or the two clients write a photo to
    /// different places and neither can find the other's.
    static func storagePaths(userID: UUID, photoID: UUID) -> (full: String, thumbnail: String)? {
        let owner = userID.uuidString.lowercased()
        let photo = photoID.uuidString.lowercased()
        guard isSafePathPart(owner), isSafePathPart(photo) else { return nil }
        return ("\(owner)/\(photo)/photo.webp", "\(owner)/\(photo)/thumbnail.webp")
    }

    private static func isSafePathPart(_ value: String) -> Bool {
        !value.isEmpty && value.range(of: "^[a-zA-Z0-9-]+$", options: .regularExpression) != nil
    }
}
