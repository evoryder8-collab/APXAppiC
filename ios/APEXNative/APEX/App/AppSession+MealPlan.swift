import Foundation

/// The plan of the account on screen, as the phone keeps it.
struct MealPlanMemory {
    let owner: UUID
    /// Nil until the file was read.
    let record: PlanRecord?
    let shown: StoredPlan?

    init(owner: UUID, record: PlanRecord?) {
        self.owner = owner
        self.record = record
        shown = record?.shown
    }
}

extension AppSession {
    /// Nil until the phone has read its copy.
    var mealPlan: StoredPlan? { mealPlanMemory?.shown }

    /// The meals of the plan for one tap. Nil until the phone has read the plan and the cookbook, and wherever the plan's card is
    /// not shown either. While the plan is closed for this account, the days after today are too.
    var planMenu: PlanMenu? {
        guard let stored = mealPlan, let planBook, var plan = shownPlan(planBook.book), coachClientPolicy.canUseNutrition,
              data.nutritionTargets(on: data.accountDay())?.isPublishable == true else { return nil }
        if !stored.allowed { plan.days = plan.days.filter { $0.key <= data.accountDay() } }
        return PlanMenu(plan: plan, book: planBook.book, words: planBook.words, others: planFoods, nameless: LanguageState.shared.text("Your recipe"),
                        mayCook: stored.allowed, notAgain: potsNotAgain)
    }

    /// Waits for the two files. An answer from outside may be what started the app.
    func readPlanMenu() async {
        if let memory = mealPlanMemory, memory.record == nil, let operation = accountOperationLease() {
            try? await updateMealPlan(operation) { $0 }
        }
        await readCookbook()
    }

    func readCookbook() async {
        let language = LanguageState.shared.language
        guard mealPlan?.plan != nil, planBook?.language != language, let (book, words) = await Cookbook.open(in: language),
              language == LanguageState.shared.language else { return }
        planBook = (language, book, words)
        showPlanOutside()
        tendMealPlanSoon()
    }

    func mealPlanChanged() {
        CookStove.shared.recount(mealPlan?.plan?.batches ?? [])
        showPlanOutside()
        Task { await readCookbook() }
    }

    private func showPlanOutside() {
        planRevision += 1
        updateWidgets()
        refreshNudges()
    }

    /// Whatever is eaten bends the rest of the day, also when it was logged without opening the plan. Several changes in a row
    /// are looked at once, and the work itself runs off the main actor. An older copy waits for the server first: the merge takes
    /// this phone's save as the later one, so a day filled here would replace the dinner chosen on the website.
    func tendMealPlanSoon() {
        guard planTending == nil, hasServerCopy, mealPlan?.plan != nil, planBook != nil else { return }
        planTending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard let self else { return }
            planTending = nil
            // The app may have left the screen meanwhile.
            if hasServerCopy { await tendMealPlanNow() }
        }
    }

    func tendMealPlanNow() async {
        guard let book = planBook?.book.knowing(planFoods, in: mealPlan?.plan), let facts = await planFacts(book) else { return }
        _ = try? await tendMealPlan(facts, book)
    }

    /// `edit` gets the plan as it stands now, or nil when none is running. When it answers nothing, nothing changes. The change is
    /// on the phone when this returns, and reaches the server with the next connection. It throws when the phone could not keep it.
    func changeMealPlan(_ edit: @escaping @MainActor @Sendable (MealPlan?) -> MealPlan?) async throws {
        let today = data.accountDay()
        try await updateAndSend { now in
            let next = now.changed(today: today, edit)
            if next != now { self.isPlanHeard = false }
            return next
        }
    }

    func endMealPlan() async throws {
        try await updateAndSend { $0.ended() }
    }

    /// The tools of the plan before this one, so whoever comes back finds their answer. Nil for the first plan and without a connection.
    func lastTools() async -> [String]? {
        guard let operation = accountOperationLease(), !isDeveloperSandbox, !APEXRuntimeEnvironment.usesLocalUITestFixture(),
              let had = try? await service.lastPlanTools(ownerID: operation.ownerID), accountOperationIsCurrent(operation) else { return nil }
        return Cookbook.appliances.filter(had.contains)
    }

    private func updateAndSend(_ change: @escaping @MainActor @Sendable (PlanRecord) -> PlanRecord) async throws {
        guard let operation = accountOperationLease() else { throw CancellationError() }
        try await updateMealPlan(operation, change)
        guard !isDeveloperSandbox, !APEXRuntimeEnvironment.usesLocalUITestFixture() else { return }
        Task { await sendWaitingChanges(for: operation.ownerID) }
    }

    /// The plan comes and goes with the rest of the account's data.
    func openMealPlan() {
        (planTendedWith, isPlanHeard) = (nil, false)
        guard let owner = data.profile?.userID else { return mealPlanMemory = nil }
        mealPlanMemory = MealPlanMemory(owner: owner, record: nil)
        guard let operation = accountOperationLease(), operation.ownerID == owner else { return }
        // Without a server there is nobody to ask.
        let isAlone = isDeveloperSandbox || APEXRuntimeEnvironment.usesLocalUITestFixture()
        Task {
            try? await updateMealPlan(operation) { found in
                var record = found
                if isAlone { record.isKnown = true }
                return record
            }
        }
    }

    func planRecord(for owner: UUID) async throws -> PlanRecord {
        if let memory = mealPlanMemory, memory.owner == owner, let record = memory.record { return record }
        return isDeveloperSandbox ? PlanRecord() : try await offlineStore.loadMealPlan(for: owner)
    }

    /// One change after another, each on the phone before it is shown.
    private func updateMealPlan(
        _ operation: AccountOperationLease, _ change: @escaping @MainActor @Sendable (PlanRecord) -> PlanRecord
    ) async throws {
        try await mealPlanQueue.enqueue(requireCurrent: { try self.requireCurrentAccountOperation(operation) }) {
            let now = try await self.planRecord(for: operation.ownerID)
            try self.requireCurrentAccountOperation(operation)
            let next = change(now)
            if next != now, !self.isDeveloperSandbox { try await self.offlineStore.saveMealPlan(next, for: operation.ownerID) }
            try self.requireCurrentAccountOperation(operation)
            self.mealPlanMemory = MealPlanMemory(owner: operation.ownerID, record: next)
        }.value
    }

    func adoptMealPlan(_ found: FoundMealPlan, before: PlanRow?, ownerID: UUID) async {
        guard let operation = accountOperationLease(), operation.ownerID == ownerID else { return }
        try? await updateMealPlan(operation) { now in
            let next = now.adopting(found, before: before)
            if next.row != now.row { self.isPlanHeard = true }
            return next
        }
    }

    /// Runs at the end of every drain, so one at a time and whenever the queue is sent. An error leaves everything waiting for the next one.
    func sendMealPlan(_ operation: AccountOperationLease) async {
        guard !APEXRuntimeEnvironment.usesLocalUITestFixture() else { return }
        for _ in 0..<8 {
            guard let record = try? await planRecord(for: operation.ownerID), accountOperationIsCurrent(operation) else { return }
            do {
                if let id = record.ending.first {
                    try await service.endMealPlan(id)
                    try await updateMealPlan(operation) { $0.confirmed(ended: id) }
                } else if record.isSettled {
                    try await updateMealPlan(operation) { now in
                        var next = now
                        if now.isSettled { next.unsent = nil }
                        return next
                    }
                } else if let sent = record.unsent {
                    let reply = try await service.saveMealPlan(sent, revision: record.row?.id == sent.id ? record.row?.revision ?? 0 : 0)
                    let book: Cookbook? = if case .refused(_?) = reply { await Task.detached { Cookbook.shared }.value } else { nil }
                    try await updateMealPlan(operation) { $0.answered(reply, to: sent, book: book) }
                    if reply == .closed || mealPlanMemory?.record?.ahead != nil { return }
                } else {
                    return
                }
            } catch {
                return
            }
        }
    }
}
