import CoreData
import Foundation
import StudyShell

final class StudyCompletionRepository {
    private let container: NSPersistentContainer
    private let calendar: Calendar

    init(container: NSPersistentContainer, calendar: Calendar = .current) {
        self.container = container
        self.calendar = calendar
    }

    static func overview(in context: NSManagedObjectContext, now: Date, baseline: BaselineCampaignSnapshot?,
                         masteredTerms: Set<String>, dictationLimit: Int = 20, calendar: Calendar = .current) throws -> String {
        try overviewStatus(in: context, now: now, baseline: baseline, masteredTerms: masteredTerms, dictationLimit: dictationLimit, calendar: calendar).text
    }

    static func overviewStatus(in context: NSManagedObjectContext, now: Date, baseline: BaselineCampaignSnapshot?,
                               masteredTerms: Set<String>, dictationLimit: Int = 20, calendar: Calendar = .current,
                               workload: ((Int, [DictationItem]) -> Void)? = nil) throws -> (text: String, isComplete: Bool) {
        if FreeDayStore.isUsedToday(now: now) { return ("免做卡 · 今日已完成，未完成内容留待之后学习", true) }
        if try isWeekendComplete(in: context, now: now, calendar: calendar) {
            return ("今日已完成", true)
        }
        let key = DictationEligibility.dayKey(for: now, calendar: calendar)
        let allWords = try context.fetch(WordEntity.fetchRequest())
        guard !allWords.isEmpty else { return ("还没有单词", false) }
        let cardRequest = ReviewStateEntity.fetchRequest()
        cardRequest.predicate = ReviewRepository.duePredicate(now: now, calendar: calendar)
        let cards = try context.count(for: cardRequest)
        let completion = try context.fetch(StudyCompletionDayEntity.fetchRequest()).first { $0.dayKey == key }
        let complete = try completion.map { try JSONDecoder().decode(StudyCompletionDay.self, from: $0.snapshotData).isComplete } ?? false
        let day = try DictationRepository.previewDay(in: context, limit: dictationLimit,
            campaign: baseline, masteredTerms: masteredTerms, now: now, calendar: calendar)
        let pending = day.items.filter {
            !StudyStreak.dictationFinished(phase: DictationPhase.complete.rawValue, items: [$0])
        }
        workload?(cards, pending)
        let pendingCount = Set(pending.map(\.wordID)).count
        if cards == 0 && pendingCount == 0 { return (complete ? "今日已完成" : "暂无到期任务", complete) }
        return ([cards > 0 ? "待复习 \(cards) 张" : nil, pendingCount > 0 ? "待默写 \(pendingCount) 个单词" : nil].compactMap { $0 }.joined(separator: " · "), false)
    }

    static func studyTime(in context: NSManagedObjectContext, now: Date, cards: Int,
                          pending: [DictationItem]) throws -> StudyTime {
        let calendar = Calendar.current
        let cutoff = now.addingTimeInterval(-28 * 86400) as NSDate
        let request = ReviewEventEntity.fetchRequest()
        request.predicate = NSPredicate(format: "reviewedAt >= %@ AND practiceMode == %@", cutoff, PracticeMode.scheduled.rawValue)
        request.sortDescriptors = [NSSortDescriptor(key: "reviewedAt", ascending: true)]
        var last: [UUID: Date] = [:]
        var samples: [Double] = []
        var spent = 0.0
        for event in try context.fetch(request) {
            let start = last.updateValue(event.reviewedAt, forKey: event.sessionID) ?? event.session.startedAt
            let delta = event.reviewedAt.timeIntervalSince(start)
            samples.append(delta)
            if calendar.isDate(event.reviewedAt, inSameDayAs: now), delta > 0, delta <= 60 { spent += delta }
        }
        let cardPace = StudyTime.pace(samples, limit: 60, fallback: 5)
        let dict = DictationEventEntity.fetchRequest()
        dict.predicate = NSPredicate(format: "submittedAt >= %@", cutoff)
        let events = try context.fetch(dict)
        let first = events.filter { ["formal", "baselineFormal", "repairFormal"].contains($0.kind) }
        let pace = StudyTime.pace(first.map { 30 - $0.remainingSeconds }, limit: 30, fallback: 18)
        let wrong = first.filter { $0.result == "incorrect" }.count
        let rate = first.isEmpty ? 0.15 : Double(wrong) / Double(first.count)
        let copies = events.filter { $0.kind.hasPrefix("remediationCopy") }
        // Copy events have no countdown. Only consecutive strokes of the same word give a usable interval.
        let ordered = copies.sorted { $0.submittedAt < $1.submittedAt }
        let intervals = zip(ordered, ordered.dropFirst()).compactMap { a, b in
            a.wordID == b.wordID ? b.submittedAt.timeIntervalSince(a.submittedAt) : nil
        }
        let copyPace = StudyTime.pace(intervals, limit: 45, fallback: 10)
        for event in first + copies + events.filter({ $0.kind == "retest" }) {
            guard calendar.isDate(event.submittedAt, inSameDayAs: now) else { continue }
            let duration = event.kind.hasPrefix("remediationCopy") ? copyPace : 30 - event.remainingSeconds
            spent += duration > 0 && duration <= 30 ? duration : (event.kind.hasPrefix("remediationCopy") ? copyPace : pace)
        }
        let remaining = pending.reduce(Double(cards) * cardPace) { total, item in
            if item.formalResult == false {
                return total + Double(max(0, 3 - item.remediationCopyCount)) * copyPace + pace
            }
            return total + pace + rate * (3 * copyPace + pace)
        }
        return StudyTime(spent: spent, remaining: remaining)
    }

    static func isWeekendComplete(in context: NSManagedObjectContext, now: Date,
                                  calendar: Calendar = .current) throws -> Bool {
        guard [1, 7].contains(calendar.component(.weekday, from: now)) else { return false }
        let records = try context.fetch(StudyCompletionDayEntity.fetchRequest()).map {
            try JSONDecoder().decode(StudyCompletionDay.self, from: $0.snapshotData)
        }
        let keys = try StudyRepairRepository.completedKeys(in: context, records: records, now: now, calendar: calendar)
        return WeekendStreak.isWeekendComplete(completedKeys: keys, now: now, calendar: calendar)
    }

    func refresh(scope: StudyCompletionScope, now: Date = Date()) async throws {
        let context = container.newBackgroundContext()
        context.mergePolicy = NSErrorMergePolicy
        let calendar = self.calendar
        try await context.perform {
            try Self.refresh(in: context, now: now, calendar: calendar, scope: scope)
            if context.hasChanges { try context.save() }
        }
    }

    // Capture all due cards, including any omitted from a single session's queue.
    // Call before rating a card so advancing its due date cannot hide unfinished work.
    static func refresh(in context: NSManagedObjectContext, now: Date,
                        calendar: Calendar = .current, scope: StudyCompletionScope? = nil) throws {
        let key = DictationEligibility.dayKey(for: now, calendar: calendar)
        let start = calendar.startOfDay(for: now)
        let window = WeekendStreak.combinedStudyWindow(containing: now, calendar: calendar)
        let windowKey = DictationEligibility.dayKey(for: window.start, calendar: calendar)
        let request = StudyCompletionDayEntity.fetchRequest()
        request.predicate = NSPredicate(format: "dayKey == %@", key)
        let existing = try context.fetch(request).first
        let entity = existing ?? StudyCompletionDayEntity(context: context)
        let previous = try existing.map { try JSONDecoder().decode(StudyCompletionDay.self, from: $0.snapshotData) }
        var day = previous ?? StudyCompletionDay(dayKey: key, timeZoneID: calendar.timeZone.identifier)
        if let scope { day.scope = scope }

        let cards = try context.fetch(ReviewStateEntity.fetchRequest())
        let duePredicate = ReviewRepository.duePredicate(now: now, calendar: calendar)
        let events = try context.fetch(ReviewEventEntity.fetchRequest()).filter {
            $0.reviewedAt >= start && $0.reviewedAt <= now
        }
        day.answeredCardIDs = Set(events.filter {
            $0.practiceMode == PracticeMode.scheduled.rawValue && !$0.isSameSessionRetry
        }.map { $0.reviewState.id })
        day.requiredCardIDs.formUnion(cards.filter {
            duePredicate.evaluate(with: $0) && !day.answeredCardIDs.contains($0.id)
        }.map(\.id))
        day.requiredCardIDs.formUnion(day.answeredCardIDs)
        day.requiredCardIDs.formIntersection(Set(cards.map(\.id)))

        let allDictationDays = try context.fetch(DictationDayEntity.fetchRequest())
        let dictationDays = allDictationDays.filter { $0.dayKey <= key && !$0.dayKey.hasSuffix("#repair") }
        let unfinished = try dictationDays.contains { entity in
            let items = try JSONDecoder().decode([DictationItem].self, from: entity.tasksData)
            return !StudyStreak.dictationFinished(phase: entity.phase, items: items)
        }
        let words = try context.fetch(WordEntity.fetchRequest()).filter {
            !day.scope.masteredTerms.contains(EnglishNormalizer.normalize($0.english))
        }
        let pendingRegularWords = words.filter { word in
            guard let state = word.dictationState else { return false }
            return state.englishVersion == DictationAnswerMatcher.normalize(word.english)
                && (state.initialCopyCompletedAt != nil || state.totalFormal > 0)
                && (state.nextReviewDate.map { $0 < window.end } ?? false)
                && (state.formalNotBefore ?? .distantPast) <= now
                && (state.lastFormalDay.map { $0 < windowKey || $0 > key } ?? true)
        }
        // Only a requested streak repair requires clearing overdue words outside today's queue.
        let repairHasOverdueWords = day.repair?.status == .accepted && pendingRegularWords.contains {
            ($0.dictationState?.nextReviewDate ?? .distantFuture) < start
        }
        let newWordsPending = words.contains { word in
            !(day.scope.baselineWordIDs?.contains(word.id) ?? (word.createdAt < start))
                && DictationEligibility.canStartDirectly(word: word, now: now, calendar: calendar)
        }
        if unfinished || repairHasOverdueWords {
            day.dictationComplete = false
        } else if let today = dictationDays.first(where: { $0.dayKey == key }) {
            let items = try JSONDecoder().decode([DictationItem].self, from: today.tasksData)
            day.dictationComplete = !items.isEmpty || previous?.isComplete == true || !newWordsPending
        } else {
            let dictationEvents = try context.fetch(DictationEventEntity.fetchRequest())
            let tested = Set(dictationEvents.filter { $0.kind == "baselineFormal" }.map(\.wordID))
            let baselinePending = words.contains { word in
                let selected = day.scope.baselineWordIDs?.contains(word.id) ?? (word.createdAt < start)
                return selected && !tested.contains(word.id) && (word.dictationState?.totalFormal ?? 0) == 0
            }
            let priorWeekendItems = try dictationDays.filter { $0.dayKey >= windowKey && $0.dayKey < key }
                .flatMap { try JSONDecoder().decode([DictationItem].self, from: $0.tasksData) }
            let weekendLimit = day.scope.dailyDictationLimit.map { dailyLimit in
                baselinePending && dailyLimit == 0 ? 100 : dailyLimit * 2
            } ?? 0
            let weekendAllowanceUsed = weekendLimit > 0
                && priorWeekendItems.filter { $0.formalResult != nil }.count >= weekendLimit
            day.dictationComplete = weekendAllowanceUsed || (!baselinePending && pendingRegularWords.isEmpty
                && (previous?.isComplete == true || !newWordsPending))
        }
        let dictationEvents = try context.fetch(DictationEventEntity.fetchRequest())
        day.hasActivity = !events.isEmpty || dictationEvents.contains {
            $0.submittedAt >= start && $0.submittedAt <= now
                && ($0.result == "correct" || $0.result == "incorrect")
        }
        if var repair = day.repair, repair.status == .accepted {
            if let id = repair.dictationDayID, let entity = allDictationDays.first(where: { $0.id == id }) {
                let items = try JSONDecoder().decode([DictationItem].self, from: entity.tasksData)
                repair.dictationComplete = StudyStreak.dictationFinished(phase: entity.phase, items: items)
            }
            if day.normalTasksComplete && repair.cardsComplete && repair.dictationComplete {
                repair.status = .completed
                repair.restoredAt = now
            }
            day.repair = repair
        }
        day.completedAt = day.isComplete ? (day.completedAt ?? now) : nil
        guard day != previous else { return }
        entity.dayKey = key
        entity.snapshotData = try JSONEncoder().encode(day)
    }

    static func repairSaturdayDeferredImports(in context: NSManagedObjectContext,
                                              calendar: Calendar = .current) throws {
        let request = ReviewStateEntity.fetchRequest()
        request.predicate = NSPredicate(format: "totalReviews == 0 AND lastReviewDate == nil")
        let unreviewed = try context.fetch(request)
        let triggers = unreviewed.filter { state in
            calendar.component(.weekday, from: state.createdAt) == 7
                && WeekendStreak.usesCombinedStudyWindow(on: state.createdAt, calendar: calendar)
                && state.nextReviewDate == DictationEligibility.nextDay(after: state.createdAt, calendar: calendar)
        }
        guard !triggers.isEmpty else { return }

        let groupedTriggers = Dictionary(grouping: triggers) {
            DictationEligibility.dayKey(for: $0.createdAt, calendar: calendar)
        }
        for (saturdayKey, dayTriggers) in groupedTriggers {
            guard let earliestCutoff = dayTriggers.map(\.createdAt).min() else { continue }
            let saturdayStart = calendar.startOfDay(for: earliestCutoff)
            let sundayStart = DictationEligibility.nextDay(after: saturdayStart, calendar: calendar)
            let sundayKey = DictationEligibility.dayKey(for: sundayStart, calendar: calendar)
            let mondayStart = WeekendStreak.nextStudyDayStart(after: saturdayStart, calendar: calendar)

            var movedCardIDs = Set<UUID>()
            for card in unreviewed where card.createdAt >= earliestCutoff
                && card.createdAt < mondayStart
                && card.nextReviewDate < mondayStart {
                card.nextReviewDate = mondayStart
                card.fsrsCardData = try SRSScheduler.encodeCard(SRSScheduler.emptyCard(due: mondayStart))
                card.fsrsMigrationVersion = SRSScheduler.migrationVersion
                movedCardIDs.insert(card.id)
            }
            guard !movedCardIDs.isEmpty else { continue }

            let completionRequest = StudyCompletionDayEntity.fetchRequest()
            completionRequest.predicate = NSPredicate(format: "dayKey IN %@", [saturdayKey, sundayKey])
            let entities = try context.fetch(completionRequest)

            if let sundayEntity = entities.first(where: { $0.dayKey == sundayKey }) {
                var day = try JSONDecoder().decode(StudyCompletionDay.self, from: sundayEntity.snapshotData)
                let original = day
                day.requiredCardIDs.subtract(movedCardIDs)
                if day != original {
                    sundayEntity.snapshotData = try JSONEncoder().encode(day)
                }
            }

            if let saturdayEntity = entities.first(where: { $0.dayKey == saturdayKey }) {
                var day = try JSONDecoder().decode(StudyCompletionDay.self, from: saturdayEntity.snapshotData)
                let original = day
                day.requiredCardIDs.subtract(movedCardIDs)
                if day.isComplete && day.completedAt == nil {
                    let reviewRequest = ReviewEventEntity.fetchRequest()
                    reviewRequest.predicate = NSPredicate(
                        format: "reviewedAt >= %@ AND reviewedAt < %@ AND practiceMode == %@ AND isSameSessionRetry == NO",
                        saturdayStart as NSDate, sundayStart as NSDate, PracticeMode.scheduled.rawValue
                    )
                    let latestReview = try context.fetch(reviewRequest).map(\.reviewedAt).max()

                    let dictationRequest = DictationEventEntity.fetchRequest()
                    dictationRequest.predicate = NSPredicate(
                        format: "submittedAt >= %@ AND submittedAt < %@ AND (result == %@ OR result == %@)",
                        saturdayStart as NSDate, sundayStart as NSDate, "correct", "incorrect"
                    )
                    let latestDictation = try context.fetch(dictationRequest).map(\.submittedAt).max()

                    day.completedAt = [latestReview, latestDictation].compactMap { $0 }.max() ?? earliestCutoff
                }
                if day != original {
                    saturdayEntity.snapshotData = try JSONEncoder().encode(day)
                }
            }
        }
        if context.hasChanges { try context.save() }
    }
}
