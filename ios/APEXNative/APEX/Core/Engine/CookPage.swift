import Foundation

/// Cook along: one page of cards for someone who has never cooked. Everything is cut before anything can burn, what cooks by itself
/// runs alongside, and all hot parts end close together. `CookSteps` says what may be moved at all. No clock is read here: a time
/// counts from the tap "It's in the pan". The same as src/lib/cookbook/cook.ts.
struct CookPage: Sendable {
    struct Part: Sendable {
        let action: String
        /// The grams stand where a food comes up first, because that is where it is weighed.
        let foods: [(food: String, grams: Double?)]
        var water: Int?
        var minutes: Int?
        var degrees: Int?
    }

    struct Call: Sendable {
        enum Do: String, Sendable { case turn, next, check, off, out }

        /// Minutes after the tap that started it.
        let after: Int
        let what: Do
        /// The card it opens. Where that one has a clock of its own, starting it answers this call.
        var card: Int?
    }

    struct Start: Sendable {
        let place: String
        let minutes: Int
        /// From 1 to 9.
        let heat: Int?
        /// What it looks like when it is done.
        let look: String?
        /// Someone stands by it until then.
        let stay: Bool
        /// The clock starts when it bubbles.
        let bubbles: Bool
        /// The water is poured away in the end.
        let drains: Bool
        /// Nothing goes on in there afterwards, so it comes off the heat or out of the oven.
        let over: Bool
        /// What "Not yet" adds, and under which name this stove remembers it.
        let more: Int
        let key: String
        /// With none of them nobody has to tap: it ends by itself, or the eye decides.
        var calls: [Call]
    }

    struct Card: Sendable {
        var parts: [Part]
        var start: Start?
        /// The card whose call opens this one.
        var waits: Int?
        /// Belongs to the day before.
        var ahead = false
        /// Raw meat or fish was in the hands: wash them, the board and the knife.
        var wash = false
    }

    fileprivate(set) var cards: [Card] = []
    /// From the first card to the plate, without the day before.
    fileprivate(set) var minutes = 0
    /// Raw meat, fish or egg that no step cooks, after a swap for example.
    fileprivate(set) var uncooked: [String] = []
    /// Somewhere the recipe's own order stands, because nothing proves that two steps are free of each other.
    fileprivate(set) var unsure = false

    /// What "not yet" taught about this stove: minutes to add, by `Start.key`.
    typealias Learned = [String: Int]

    /// "Still pale": the next time the clock is longer from the start.
    static func learnMore(_ learned: Learned, _ start: Start) -> Learned { learned.merging([start.key: start.more], uniquingKeysWith: +) }

    // Every time in here is a whole number of tenths of a minute, so that the website counts the same.
    /// Two calls never come closer than this.
    fileprivate static let apart = 20
    /// Whoever is free this much too early gets a call instead.
    fileprivate static let early = 40
    /// So long nothing else is on that can burn, and there is time to cut something.
    fileprivate static let gap = 200
    fileprivate static let night = 300

    fileprivate struct Step {
        var plain: CookSteps.Step
        let how: Cooking.Action
        var about: [String] = []
        var hands: Int
        var alone: Int
        let key: String
        var more = 2
        var end: Call.Do?
        var look: String?
        var turn: Int?
        var clocked = false
        var stays = false

        var isNight: Bool { plain.action.hasSuffix("_overnight") || (how.kind == .stand && (plain.minutes ?? 0) >= night) }
    }

    /// `portions` holds what goes into the pot, one list for each plate and each box.
    init(_ dish: Cookbook.Dish, portions: [[MealPlan.Portion]], _ book: Cookbook, _ cooking: Cooking, learned: Learned = [:]) {
        var names: [String] = [], grams: [String: Double] = [:]
        for portion in portions.joined() {
            if grams[portion.food] == nil { names.append(portion.food) }
            grams[portion.food, default: 0] += portion.grams
        }
        let plain = CookSteps.of(Self.recipe(dish, names, plates: portions.count, book, cooking), book, cooking)
        var steps = Self.timed(plain, dish, grams, book, cooking, learned)
        steps = Self.warmUps(steps, cooking)

        var isAhead = steps.indices.map { at in steps[at].isNight || steps.indices.contains { steps[$0].isNight && Self.isOver(steps, $0, at) } }
        for at in steps.indices where isAhead[at] { if let goesOn = steps[at].plain.goesOn { isAhead[goesOn] = true } }
        var weighed: Set<String> = []
        for ahead in [true, false] {
            let mine = steps.indices.filter { isAhead[$0] == ahead }
            if mine.isEmpty { continue }
            var plan = Plan(steps, mine, cooking)
            let start = plan.starts()
            let order = mine.sorted { start[$0]! != start[$1]! ? start[$0]! > start[$1]! : $0 < $1 }
            let lasts = follow(steps, order, start, ahead: ahead) { weighed.insert($0).inserted ? grams[$0] : nil }
            if !ahead { minutes = lasts }
        }
        let cooked = steps.reduce(into: Set<String>()) { if $1.how.isHot { $0.formUnion($1.plain.holds) } }
        unsure = steps.contains(where: \.plain.unsure)
        uncooked = dish.raw == true ? [] : names.filter { food in
            let isEgg = book.foods[food].map { $0.state == "raw" && $0.tags.contains("egg") } ?? false
            return (CookSteps.isRaw(food, book.foods) || isEgg) && !cooked.contains(food)
        }
    }

    /// The steps name the new food in the place of the old one, but whoever took beans from a tin soaks none. A food that was taken off
    /// leaves its steps, and a step that has none left goes.
    private static func recipe(_ dish: Cookbook.Dish, _ names: [String], plates: Int, _ book: Cookbook, _ cooking: Cooking) -> [Cookbook.Step] {
        var recipe = PlanTools.steps(of: dish, book).compactMap { step -> Cookbook.Step? in
            let isSoaked = step.action == "soak_overnight" || step.action == "soak"
            var here: [String] = []
            for food in step.foods.map({ isSoaked ? $0 : dish.instead?[$0] ?? $0 }) where names.contains(food) && !here.contains(food) { here.append(food) }
            if !step.foods.isEmpty, here.isEmpty { return nil }
            return .init(action: step.action, foods: here, minutes: step.minutes.map { step.action == "add_water" ? $0 * plates : $0 }, degrees: step.degrees)
        }
        // What lies next to the dish has no step, and what a recipe only cuts has no place: both go onto the plate.
        let used = CookSteps.of(recipe, book, cooking).reduce(into: Set<String>()) { if cooking.how($1.action).kind != .board { $0.formUnion($1.holds) } }
        let beside = names.filter { !used.contains($0) }
        if beside.isEmpty { return recipe }
        let last = recipe.last?.action == "side" ? recipe.removeLast().foods : []
        return recipe + [.init(action: "side", foods: last + beside)]
    }

    private static func isOver(_ steps: [Step], _ step: Int, _ before: Int) -> Bool {
        steps[step].plain.after.contains { $0 == before || isOver(steps, $0, before) }
    }
}

// MARK: - What each step looks like when it is done, how long it holds the hands, and when it calls

private extension CookPage {
    /// Everything else switches itself off.
    static let byHand: Set = ["pan", "pot", "grill", "oven"]
    static let small: Set = ["cut", "slice", "chop", "shred", "grate", "mash"]

    static func isMince(_ food: String) -> Bool { ["mince", "sausage", "chorizo", "merguez"].contains { food.contains($0) } }

    static func timed(_ plain: [CookSteps.Step], _ dish: Cookbook.Dish, _ grams: [String: Double], _ book: Cookbook, _ cooking: Cooking,
                      _ learned: Learned) -> [Step] {
        let foods = book.foods, checked = checks(plain, dish, grams, book, cooking)
        func mass(_ food: String) -> Double { (grams[food] ?? 0) * (foods[food]?.state == "dry" ? 2.5 : 1) }
        var form: [String: String] = [:]
        var steps = plain.enumerated().map { at, step -> Step in
            let how = cooking.how(step.action), named = step.foods.isEmpty ? step.holds : step.foods
            // The foods it is about, the largest amount first.
            let heavy = named.filter { ![.taste, .fat].contains(foods[$0]?.kind) }
            let about = (heavy.isEmpty ? named : heavy).sorted { mass($0) != mass($1) ? mass($0) > mass($1) : PlanNumbers.inOrder($0, $1) }
            let food = about.first ?? "", isLast = !plain.contains { $0.goesOn == at }
            let look = step.minutes == nil || !how.isHot ? nil : checked.contains(at) ? "no_pink" : Self.look(step, how, food, grams, book, cooking)
            let key = "\(step.action) \(look ?? how.kind.rawValue)"
            var step = step
            if let minutes = step.minutes, how.isHot { step.minutes = minutes + max(0, min(learned[key] ?? 0, (minutes + 1) / 2)) }
            let minutes = step.minutes ?? 0, time = step.minutes.map { $0 * 10 } ?? (how.isHot ? 20 : 0)
            let isWhole = !small.contains(form[food] ?? "") && (form[food] == "shape" || (foods[food]?.kind == .protein && !food.contains("mince")))
            if let into = how.form { for each in named { form[each] = into } }

            let turn = how.turns == true && isWhole && minutes >= 8 && (look == "no_pink" || isLast) ? minutes / 2 : nil
            // Someone stands at a pan the whole time, as long as that is short. What is turned once is left alone in between.
            let stays = how.kind == .pan ? time <= 100 && turn == nil : how.kind == .pot && time < 30
            var made = Step(plain: step, how: how, about: about, hands: stays ? time : how.hands, alone: stays ? 0 : time, key: key,
                            more: time >= 400 ? 10 : 2, look: look, turn: turn, stays: stays)
            // What is over in a moment, or needs someone at the pan anyway, has no clock: the card says how it should look.
            made.clocked = minutes > 0 && (look == "no_pink" || turn != nil || hasClock(how.kind, minutes, look))
            if made.clocked, how.isHot, look == "no_pink" || isLast { made.end = look == "no_pink" ? .check : how.kind == .oven ? .out : .off }
            return made
        }
        // The minutes of the dish say how long its cutting and mixing really take.
        let isPrep = steps.map { $0.how.kind == .board || $0.how.kind == .bowl }
        let prep = steps.indices.filter { isPrep[$0] }.reduce(0) { $0 + steps[$1].hands }
        let left = dish.work * 10 - steps.indices.filter { !isPrep[$0] }.reduce(0) { $0 + steps[$1].hands }
        let takes = min(prep * 3, max(left, prep / 2))
        for at in steps.indices where isPrep[at] { steps[at].hands = max(2, steps[at].hands * takes / prep) }
        return steps
    }

    static func hasClock(_ kind: Cooking.Kind, _ minutes: Int, _ look: String?) -> Bool {
        switch kind {
        case .pan: minutes > 10
        case .pot: minutes > 5 || look == "peel"
        case .stand: minutes >= 15 && minutes < night
        case .oven: true
        default: false
        }
    }

    /// Poultry, minced meat and pork are looked at inside when the last step that surely cooks them is over.
    static func checks(_ plain: [CookSteps.Step], _ dish: Cookbook.Dish, _ grams: [String: Double], _ book: Cookbook, _ cooking: Cooking) -> Set<Int> {
        var checked: Set<Int> = []
        let cooks = plain.map { book.actions[$0.action]?.cooks == true }
        for food in dish.raw == true ? [] : Array(grams.keys) {
            let tags = book.foods[food]?.tags ?? []
            let isPink = !tags.contains("red") || isMince(food) || (tags.contains("pork") && !tags.contains("processed"))
            guard CookSteps.isRaw(food, book.foods), tags.contains("meat"), isPink else { continue }
            let named = plain.indices.last { at in
                cooks[at] && plain[at].minutes != nil && (plain[at].foods.contains(food) || (plain[at].foods.isEmpty && plain[at].holds.contains(food)))
            }
            guard var at = named ?? plain.indices.last(where: { cooks[$0] && plain[$0].minutes != nil && plain[$0].holds.contains(food) }) else { continue }
            // Whoever pulls the chicken into strips must know that it is done, so it is looked at before.
            let whole = plain.indices.prefix(at).first { each in
                cooks[each] && (plain[each].minutes ?? 0) >= 12 && plain[each].holds.contains(food)
                    && plain.contains { cooking.how($0.action).kind == .board && $0.after.contains(each) && $0.foods.contains(food) }
            }
            if let whole { checked.insert(whole); continue }
            var next = plain.firstIndex { $0.goesOn == at }
            while let each = next, !plain[each].unsure {
                if cooks[each], plain[each].minutes != nil { at = each }
                next = plain.firstIndex { $0.goesOn == each }
            }
            checked.insert(at)
        }
        return checked
    }

    static func isEgg(_ food: String, _ book: Cookbook) -> Bool {
        book.foods[food]?.state == "raw" && (food.hasSuffix("egg") || food.hasSuffix("egg_white"))
    }

    /// A cake or a tart, not a pie brushed with egg: a tenth of it is egg.
    static func isEggy(_ step: CookSteps.Step, _ grams: [String: Double], _ book: Cookbook) -> Bool {
        let eggs = step.holds.filter { isEgg($0, book) }
        func weigh(_ foods: [String]) -> Double { foods.reduce(0) { $0 + (grams[$1] ?? 0) } }
        return !eggs.isEmpty && weigh(eggs) * 10 >= weigh(step.holds)
    }

    static func look(_ step: CookSteps.Step, _ how: Cooking.Action, _ food: String, _ grams: [String: Double], _ book: Cookbook,
                     _ cooking: Cooking) -> String {
        let raw = step.foods.filter { CookSteps.isRaw($0, book.foods) }
        func has(_ tag: String) -> Bool { raw.contains { book.foods[$0]?.tags.contains(tag) == true } }
        if raw.contains(where: cooking.shells.contains) { return "open" }
        if has("fish") { return "flakes" }
        if has("crustacean") || has("mollusc") { return "firm" }
        if step.action == "bake", isEggy(step, grams, book) { return "clean" }
        if let look = how.look { return look }
        let state = book.foods[food]?.state, tags = book.foods[food]?.tags ?? []
        if isEgg(food, book) { return step.action == "boil" ? "peel" : "set" }
        if cooking.noodles.contains(food) { return "bite" }
        if tags.contains("red"), state == "raw", (step.minutes ?? 0) >= 40 { return "tender" }
        return (state == "raw" || state == "dry") && book.foods[food]?.kind != .other ? "soft" : "hot"
    }

    /// The oven, the pot of water and the kettle want to be hot first. Each is a step of its own, at the end of the list, and what it is
    /// for goes on from there.
    static func warmUps(_ steps: [Step], _ cooking: Cooking) -> [Step] {
        var all = steps
        for (at, step) in steps.enumerated() {
            let isOven = step.how.kind == .oven, plain = step.plain
            let hasLiquid = plain.water != nil || plain.goesOn != nil || plain.foods.contains(where: cooking.liquid.contains)
            let action = isOven ? "oven_on" : step.how.place == "kettle" ? "kettle_on" : step.how.boils == true && !hasLiquid ? "water_on" : nil
            guard let action else { continue }
            let before = isOven ? steps.indices.filter { steps[$0].how.kind == .oven && isOver(steps, at, $0) } : []
            if before.contains(where: { steps[$0].plain.degrees == plain.degrees }) { continue }
            // What is in the oven already only needs it hotter, nobody waits for that.
            let how = cooking.how(action), minutes = before.isEmpty ? how.minutes : nil
            let warm = CookSteps.Step(action: action, foods: isOven ? [] : plain.foods, minutes: minutes, degrees: plain.degrees,
                                      after: before.isEmpty ? [] : plain.after, cold: plain.cold)
            all.append(Step(plain: warm, how: how, hands: how.hands, alone: (minutes ?? 0) * 10, key: action))
            all[at].plain.goesOn = all.count - 1
        }
        return all
    }
}

// MARK: - When each step starts

private extension CookPage {
    /// Counted back from the plate. Every row of steps is put as late as it can be: what does not keep warm first, then what does,
    /// then the cutting before all of it.
    struct Plan {
        private struct Use { let place: String, from: Int, to: Int, degrees: Int?, covered: Bool, counts: Bool }
        private typealias Span = (from: Int, to: Int)

        private let steps: [Step], mine: [Int], cooking: Cooking
        private var start: [Int: Int] = [:]
        private var users: [Int: [Int]]
        private var goesTo: [Int: Int] = [:]
        private var busy: [Span] = []
        private var used: [Use] = []

        init(_ steps: [Step], _ mine: [Int], _ cooking: Cooking) {
            (self.steps, self.mine, self.cooking) = (steps, mine, cooking)
            users = Dictionary(uniqueKeysWithValues: mine.map { ($0, []) })
            for at in mine {
                for before in steps[at].plain.after { users[before]?.append(at) }
                if let goesOn = steps[at].plain.goesOn, users[goesOn] != nil { goesTo[goesOn] = at }
            }
            // What is eaten as it is comes onto the board before raw meat and fish do.
            for raw in mine where steps[raw].plain.raw {
                for at in mine where steps[at].how.kind == .board && !steps[at].plain.raw && staysCold(at) && !isOver(steps, at, raw) { users[at]?.append(raw) }
            }
        }

        private func isHot(_ at: Int) -> Bool { steps[at].how.isHot }
        private func staysCold(_ at: Int) -> Bool { steps[at].plain.cold && !mine.contains { isHot($0) && isOver(steps, $0, at) } }
        private func isQuick(_ at: Int) -> Bool {
            steps[at].how.kind == .pan || (steps[at].how.kind == .pot && steps[at].how.covered != true && steps[at].alone < 120)
        }
        private func coolsFast(_ at: Int) -> Bool { steps[at].how.kind == .pan || ["flakes", "firm", "open", "bite"].contains(steps[at].look) }

        mutating func starts() -> [Int: Int] {
            var isLate: Set<Int> = [], isLast: Set<Int> = []
            for at in mine {
                let plain = steps[at].plain, wilts = plain.action == "dress" && (plain.after.count > 1 || plain.foods.contains(where: cooking.wilts.contains))
                if !plain.cold || steps[at].how.kind == .plate || plain.after.contains(where: isLate.contains)
                    || (staysCold(at) && (steps[at].how.empties == true || wilts)) { isLate.insert(at) }
            }
            for at in mine.reversed() where steps[at].how.kind == .plate && users[at]!.allSatisfy(isLast.contains) { isLast.insert(at) }

            let follows = Set(goesTo.values)
            let rows = mine.filter { !follows.contains($0) }.map { [goesTo] at in Array(sequence(first: at) { goesTo[$0] }) }
            place(rows.filter { isLast.contains($0[0]) }, from: 0) { _ in 0 }
            let served = max(0, start.values.max() ?? 0)
            place(rows.filter { $0.contains(where: isLate.contains) && !isLast.contains($0[0]) }, from: served) { [self] row in
                let last = row[row.count - 1], first = steps[row[0]].plain.after
                let isUrgent = coolsFast(last) || (!isHot(row[0]) && first.contains { users[$0] != nil && coolsFast($0) })
                return isUrgent ? 0 : isQuick(last) ? 1 : 2
            }
            // Nothing is cut while something can burn, nor in a short break between two such things.
            var closed: [Span] = [(0, served)]
            let burning = mine.filter { start[$0] != nil && isQuick($0) && steps[$0].plain.action != "water_on" }
                .map { Span(start[$0]! - steps[$0].hands - steps[$0].alone, start[$0]!) }.sorted { $0.from < $1.from }
            for span in burning {
                if span.from - closed[closed.count - 1].to < gap { closed[closed.count - 1].to = max(closed[closed.count - 1].to, span.to) }
                else { closed.append(span) }
            }
            place(rows.filter { row in !row.contains { isLate.contains($0) || isLast.contains($0) } }, from: served, closed: closed) { [steps] in
                steps[$0[0]].plain.raw ? 0 : 1
            }
            return start
        }

        private mutating func place(_ rows: [[Int]], from floor: Int, closed: [Span] = [], rank: ([Int]) -> Int) {
            var left = rows
            while !left.isEmpty {
                let ready = left.filter { row in row.allSatisfy { at in users[at]!.allSatisfy { row.contains($0) || start[$0] != nil } } }
                guard let next = ready.min(by: { rank($0) != rank($1) ? rank($0) < rank($1) : $0[0] > $1[0] }) else { return }
                left.removeAll { $0[0] == next[0] }
                put(next, floor, closed)
            }
        }

        /// What a row holds when it is over at `end`: the hands, and places.
        private mutating func lay(_ row: [Int], _ end: Int) -> (holds: [Span], uses: [Use]) {
            var holds: [Span] = [], uses: [Use] = [], back = end
            for at in row.reversed() {
                let step = steps[at], over = back
                if step.end != nil { holds.append((back, back + apart)); back += apart }
                let begin = back + step.alone + step.hands
                if let turn = step.turn { holds.append((begin - turn * 10 - apart / 2, begin - turn * 10 + apart / 2)) }
                back = begin
                holds.append((back - step.hands, back))
                if let place = step.how.place, step.how.kind != .stand {
                    uses.append(Use(place: place == "pan" || place == "grill" ? "pot" : place, from: over, to: back, degrees: step.plain.degrees,
                                    covered: step.how.covered == true || step.plain.action == "water_on", counts: step.plain.action != "oven_on"))
                }
                start[at] = back
            }
            return (holds, uses)
        }

        /// Three on the stove, two of them without a lid. One temperature in the oven. One microwave, one kettle.
        private func isFull(_ use: Use, _ beside: [Use]) -> Bool {
            switch use.place {
            case "pot": beside.count >= 3 || (!use.covered && beside.count { !$0.covered } >= 2)
            case "oven": beside.contains { $0.degrees != use.degrees } || (use.counts && beside.count(where: \.counts) >= 2)
            default: !beside.isEmpty
            }
        }

        private mutating func put(_ row: [Int], _ floor: Int, _ closed: [Span]) {
            // Every step in a row is over before the first one starts that needs it.
            _ = lay(row, 0)
            var end = floor
            for (at, each) in row.enumerated() {
                let after = at + 1 < row.count ? start[row[at + 1]]! : 0
                for user in users[each]! where !row.contains(user) { end = max(end, start[user]! - after) }
            }
            while true {
                let (holds, uses) = lay(row, end)
                var move = 0
                for hold in holds { for span in busy + closed where hold.from < span.to && span.from < hold.to { move = max(move, span.to - hold.from) } }
                for use in move == 0 ? uses : [] {
                    let near = used.filter { $0.place == use.place && use.from < $0.to && $0.from < use.to }
                    for at in [use.from] + near.map(\.from).filter({ $0 > use.from }) {
                        let beside = near.filter { $0.from <= at && at < $0.to }
                        if isFull(use, beside), let free = beside.map(\.to).min() { move = max(move, free - use.from) }
                    }
                }
                if move == 0 { busy += holds; used += uses; return }
                end += move
            }
        }
    }
}

// MARK: - The cards

private extension CookPage {
    private struct Clock { let card: Int, from: Int, to: Int, ends: Bool }

    /// Goes through the steps in their order and makes the cards. Whoever cooks this way never waits without knowing what for: a clock
    /// that is running calls when the next thing is due. Returns the minutes it takes.
    mutating func follow(_ steps: [Step], _ order: [Int], _ back: [Int: Int], ahead: Bool, weigh: (String) -> Double?) -> Int {
        let total = order.first.flatMap { back[$0] } ?? 0
        var cardOf: [Int: Int] = [:], over: [Int: Int] = [:], clocks: [Clock] = []
        var now = 0, saved = 0, degrees: Int?, was: Step?
        for at in order {
            let step = steps[at], plain = step.plain, how = step.how, isWarmUp = plain.action.hasSuffix("_on")
            if plain.action == "oven_on" {
                if plain.degrees == degrees { over[at] = now; continue }
                degrees = plain.degrees
            }
            let needs = (plain.after + [plain.goesOn].compactMap { $0 }).filter { over[$0] != nil }
            let ready = max(now, needs.compactMap { over[$0] }.max() ?? 0), planned = total - back[at]! - saved
            let running = clocks.filter { $0.to > now }
            var from = how.isHot && !running.isEmpty && planned - ready >= (isWarmUp ? Self.gap : Self.early) ? planned : ready
            // Two calls within three minutes are one: what is due a little earlier waits for the pot that is.
            let near = from > ready ? running.first { $0.to >= from && $0.to - from <= 30 } : nil
            if let near { from = near.to + (near.ends ? Self.apart : 0) }
            // With nothing on, the clock of the plan starts anew here.
            if how.isHot || step.clocked, !isWarmUp, running.isEmpty { saved += planned - from }

            let named = plain.foods.isEmpty ? step.about : plain.foods, isWeighed = !isWarmUp && !plain.foods.isEmpty
            let part = Part(action: plain.action, foods: named.map { ($0, isWeighed ? weigh($0) : nil) }, water: plain.water,
                            minutes: plain.minutes, degrees: plain.degrees)
            if let was, let last = cards.last, !plain.raw, !last.wash, belongs(step, on: last, after: was) { cards[cards.count - 1].parts.append(part) }
            else { cards.append(Card(parts: [part], ahead: ahead, wash: plain.raw)) }
            let card = cards.count - 1
            cardOf[at] = card
            was = step
            if let place = how.place {
                var calls = step.turn.map { [Call(after: $0, what: .turn)] } ?? []
                if let end = step.end { calls.append(Call(after: plain.minutes ?? 0, what: end)) }
                let next = steps.first { $0.plain.goesOn == at }
                cards[card].start = Start(place: place, minutes: plain.minutes ?? 2, heat: how.heat, look: step.look, stay: step.stays,
                                          bubbles: plain.water != nil && how.kind == .pot && plain.goesOn == nil,
                                          drains: plain.drains && next?.plain.drains != true,
                                          over: next?.how.isHot != true && Self.byHand.contains(place), more: step.more, key: step.key, calls: calls)
            }

            // Who opens this card: the pot it goes on in, something it needs that is just over, or else any clock that is still running.
            let pot = plain.goesOn.flatMap { cardOf[$0] }
            let own = near ?? clocks.first { $0.card == pot } ?? clocks.first { clock in clock.to == from && needs.contains { cardOf[$0] == clock.card } }
            if let caller = own ?? (from - now >= Self.early ? running.last { $0.to >= from } : nil) {
                cards[card].waits = caller.card
                let after = (min(from, caller.to) - caller.from) / 10
                if cards[caller.card].start?.calls.contains(where: { $0.after == after && $0.what != .turn }) == false {
                    cards[caller.card].start?.calls.append(Call(after: after, what: .next, card: card))
                }
            }
            let starts = from + step.hands, ends = starts + step.alone
            now = max(now, starts)
            over[at] = ends
            if step.clocked { clocks.append(Clock(card: card, from: step.stays ? from : starts, to: ends, ends: step.end != nil)) }
        }
        for at in cards.indices {
            if let calls = cards[at].start?.calls.enumerated() {
                cards[at].start?.calls = calls.sorted { ($0.element.after, $0.offset) < ($1.element.after, $1.offset) }.map(\.element)
            }
            // The hands stay in the meat, so they are washed once.
            if cards[at].wash, at + 1 < cards.count, cards[at + 1].wash { cards[at].wash = false }
        }
        return (max(now, over.values.max() ?? 0) + 9) / 10
    }

    /// One card may hold several foods for the knife, two pots of water, or what goes onto the plate at the end.
    private func belongs(_ step: Step, on last: Card, after was: Step) -> Bool {
        let action = step.plain.action
        if action == "water_on" { return was.plain.action == action }
        if last.start != nil { return false }
        switch step.how.kind {
        case .board:
            return was.how.kind == .board && (step.how.form == nil) == (was.how.form == nil) && last.parts.reduce(step.plain.foods.count) { $0 + $1.foods.count } <= 4
        case .plate: return was.how.kind == .plate || was.plain.action == "season"
        default: return action == "season" && was.how.kind == .bowl
        }
    }
}
