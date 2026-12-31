import CoreData
import XCTest
import StudyShell
@testable import WordMemoryCards

final class VocabularyRepositoryTests: XCTestCase {
    @MainActor
    func testBatchEditsInvalidatePendingAndFinishedAnalysis() async {
        let model = AddWordsViewModel()
        model.batchText = "apple 苹果"
        await model.analyzeBatch { parsed in
            model.batchText = "pear 梨"
            return ImportAnalyzer.analyze(parseResult: parsed, existingWords: [])
        }
        XCTAssertNil(model.analysis)
        await model.analyzeBatch { ImportAnalyzer.analyze(parseResult: $0, existingWords: []) }
        XCTAssertEqual(model.analysis?.additions.map(\.english), ["pear"])
        model.batchText = ""
        XCTAssertNil(model.analysis)
    }

    @MainActor
    func testImportsAfterDailyCompletionStayOutOfTodayAndBecomeDueTomorrow() async throws {
        let calendar = DictationEligibility.calendar(timeZone: TimeZone(identifier: "Asia/Shanghai")!)
        let morning = calendar.date(from: DateComponents(year: 2026, month: 10, day: 11, hour: 9))!
        let evening = calendar.date(from: DateComponents(year: 2026, month: 10, day: 11, hour: 23, minute: 59))!
        let tomorrow = DictationEligibility.nextDay(after: morning, calendar: calendar)
        let persistence = PersistenceController(inMemory: true)
        let vocabulary = VocabularyRepository(container: persistence.container, calendar: calendar)
        let review = ReviewRepository(container: persistence.container, calendar: calendar)
        let completion = StudyRepairRepository(container: persistence.container, calendar: calendar)
        _ = try await vocabulary.importAdditions(VocabularyParser.parse("apple 苹果").entries, now: morning)
        let originalCards = try await review.dueStates(today: morning)
        let session = try await review.startSession(mode: .scheduled, baseTaskCount: originalCards.count, startedAt: morning)
        for card in originalCards {
            _ = try await review.recordAnswer(stateID: card.id, sessionID: session, mode: .scheduled,
                answer: .known, isSameSessionRetry: false, reviewedAt: morning)
        }
        try await review.finishSession(id: session, completed: true, finishedAt: morning)
        let dictation = DictationRepository(container: persistence.container, calendar: calendar)
        let campaign = BaselineCampaignSnapshot(selectedWordIDs: [try XCTUnwrap(originalCards.first).wordID],
            activatedAt: morning)
        let dictationDay = try await dictation.loadOrCreateDay(limit: 20, campaign: campaign, now: morning)
        _ = try await dictation.submitFormal(dayID: dictationDay.id, wordID: campaign.selectedWordIDs[0],
            recognized: "apple", now: morning)
        let finished = try await completion.today(now: morning)
        XCTAssertTrue(finished.isComplete)

        _ = try await vocabulary.importAdditions(VocabularyParser.parse("banana 香蕉\npear 梨").entries, now: evening)
        _ = try await vocabulary.importAdditions(VocabularyParser.parse("orange 橙子").entries, now: evening)
        let stillFinished = try await completion.today(now: evening)
        XCTAssertTrue(stillFinished.isComplete)
        XCTAssertEqual(stillFinished.requiredCardIDs, finished.requiredCardIDs)
        XCTAssertEqual(stillFinished.completedAt, finished.completedAt)
        XCTAssertEqual(StudyStreak.count(completedDays: [stillFinished], now: evening, calendar: calendar), 2)
        let dueToday = try await review.dueStates(today: evening)
        XCTAssertFalse(dueToday.contains { $0.english != "apple" })

        let dueTomorrow = try await review.dueStates(today: tomorrow)
        let newCards = dueTomorrow.filter { $0.english != "apple" }
        XCTAssertEqual(newCards.count, 6)
        XCTAssertEqual(Set(newCards.map(\.english)), ["banana", "pear", "orange"])
        XCTAssertTrue(newCards.allSatisfy { $0.nextReviewDate == tomorrow })
        let nextDay = try await completion.today(now: tomorrow)
        XCTAssertFalse(nextDay.isComplete)
        XCTAssertTrue(Set(newCards.map(\.id)).isSubset(of: nextDay.requiredCardIDs))
        let states = try persistence.container.viewContext.fetch(ReviewStateEntity.fetchRequest())
        for state in states where newCards.contains(where: { $0.id == state.id }) {
            XCTAssertEqual(try SRSScheduler.decodeCard(XCTUnwrap(state.fsrsCardData)).due, tomorrow)
        }
    }

    @MainActor
    func testImportBeforeDailyCompletionStillAddsTodayTasks() async throws {
        let calendar = DictationEligibility.calendar(timeZone: TimeZone(identifier: "Asia/Shanghai")!)
        let now = calendar.date(from: DateComponents(year: 2026, month: 10, day: 11, hour: 12))!
        let persistence = PersistenceController(inMemory: true)
        let vocabulary = VocabularyRepository(container: persistence.container, calendar: calendar)
        let review = ReviewRepository(container: persistence.container, calendar: calendar)
        _ = try await vocabulary.importAdditions(VocabularyParser.parse("apple 苹果").entries, now: now)
        let cards = try await review.dueStates(today: now)
        XCTAssertEqual(cards.count, 2)
        let session = try await review.startSession(mode: .scheduled, baseTaskCount: 2, startedAt: now)
        _ = try await review.recordAnswer(stateID: cards[0].id, sessionID: session, mode: .scheduled,
            answer: .known, isSameSessionRetry: false, reviewedAt: now)
        _ = try await vocabulary.importAdditions(VocabularyParser.parse("banana 香蕉").entries, now: now)
        let due = try await review.dueStates(today: now)
        XCTAssertEqual(due.filter { $0.english == "banana" }.count, 2)
        let day = try await StudyRepairRepository(container: persistence.container, calendar: calendar).today(now: now)
        XCTAssertFalse(day.isComplete)
        XCTAssertEqual(day.requiredCardIDs.count, 4)
    }

    @MainActor
    func testNewestBatchFirstAndInputOrderWithinEachBatch() async throws {
        let persistence = PersistenceController(inMemory: true)
        let repository = VocabularyRepository(container: persistence.container)
        let first = try await repository.analyze(VocabularyParser.parse("zebra 斑马\napple 苹果"))
        _ = try await repository.importAdditions(first.additions, now: Date(timeIntervalSince1970: 1000))
        let second = try await repository.analyze(VocabularyParser.parse("yellow 黄色\napple 苹果\nbanana 香蕉"))
        _ = try await repository.importAdditions(second.additions, now: Date(timeIntervalSince1970: 2000))
        let request = WordEntity.fetchRequest()
        request.sortDescriptors = [
            NSSortDescriptor(keyPath: \WordEntity.createdAt, ascending: false),
            NSSortDescriptor(keyPath: \WordEntity.importPosition, ascending: true),
            NSSortDescriptor(keyPath: \WordEntity.normalizedEnglish, ascending: true)
        ]
        let words = try persistence.container.viewContext.fetch(request)
        XCTAssertEqual(words.map(\.english), ["yellow", "banana", "zebra", "apple"])
        XCTAssertEqual(words.map(\.importPosition), [0, 1, 0, 1])
    }

    @MainActor
    func testImportCreatesOneWordAndTwoReviewStatesWithoutResettingOnRepeat() async throws {
        let persistence = PersistenceController(inMemory: true)
        let repository = VocabularyRepository(container: persistence.container)
        let parseResult = VocabularyParser.parse("apple 苹果")
        let firstAnalysis = try await repository.analyze(parseResult)

        let first = try await repository.importAdditions(firstAnalysis.additions)
        XCTAssertEqual(first.insertedWords, 1)
        XCTAssertEqual(first.createdReviewStates, 2)

        let secondAnalysis = try await repository.analyze(parseResult)
        XCTAssertTrue(secondAnalysis.additions.isEmpty)
        XCTAssertEqual(secondAnalysis.existing.count, 1)

        let context = persistence.container.viewContext
        let words = try context.fetch(WordEntity.fetchRequest())
        let states = try context.fetch(ReviewStateEntity.fetchRequest())
        XCTAssertEqual(words.count, 1)
        XCTAssertEqual(states.count, 2)
    }

    @MainActor
    func testCombinedWeekendCompletedSaturdayAndSundayImportsWaitUntilMonday() async throws {
        let calendar = DictationEligibility.calendar(timeZone: TimeZone(identifier: "Asia/Shanghai")!)
        let saturdayMorning = calendar.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 9))!
        let saturdayEvening = calendar.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 20))!
        let sundayMorning = calendar.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 8))!
        let mondayStart = calendar.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 0))!
        let persistence = PersistenceController(inMemory: true)
        let vocabulary = VocabularyRepository(container: persistence.container, calendar: calendar)
        let review = ReviewRepository(container: persistence.container, calendar: calendar)
        let completion = StudyRepairRepository(container: persistence.container, calendar: calendar)

        _ = try await vocabulary.importAdditions(VocabularyParser.parse("apple 苹果").entries,
            now: saturdayMorning, freeDayUsed: false)
        let originalCards = try await review.dueStates(today: saturdayMorning)
        let session = try await review.startSession(mode: .scheduled, baseTaskCount: originalCards.count, startedAt: saturdayMorning)
        for card in originalCards {
            _ = try await review.recordAnswer(stateID: card.id, sessionID: session, mode: .scheduled,
                answer: .known, isSameSessionRetry: false, reviewedAt: saturdayMorning)
        }
        try await review.finishSession(id: session, completed: true, finishedAt: saturdayMorning)
        let dictation = DictationRepository(container: persistence.container, calendar: calendar)
        let campaign = BaselineCampaignSnapshot(selectedWordIDs: [try XCTUnwrap(originalCards.first).wordID],
            activatedAt: saturdayMorning)
        let dictationDay = try await dictation.loadOrCreateDay(limit: 20, campaign: campaign, now: saturdayMorning)
        _ = try await dictation.submitFormal(dayID: dictationDay.id, wordID: campaign.selectedWordIDs[0],
            recognized: "apple", now: saturdayMorning)
        let finishedSaturday = try await completion.today(now: saturdayMorning)
        XCTAssertTrue(finishedSaturday.isComplete)

        _ = try await vocabulary.importAdditions(VocabularyParser.parse("banana 香蕉\npear 梨").entries,
            now: saturdayEvening, freeDayUsed: false)
        let refreshedSaturday = try await completion.today(now: saturdayEvening)
        XCTAssertTrue(refreshedSaturday.isComplete)
        XCTAssertEqual(refreshedSaturday.completedAt, finishedSaturday.completedAt)
        XCTAssertEqual(refreshedSaturday.requiredCardIDs, finishedSaturday.requiredCardIDs)

        let context = persistence.container.viewContext
        XCTAssertTrue(try StudyCompletionRepository.isWeekendComplete(in: context, now: sundayMorning, calendar: calendar))
        let sundayOverview = try StudyCompletionRepository.overviewStatus(in: context, now: sundayMorning,
            baseline: campaign, masteredTerms: [], calendar: calendar)
        XCTAssertEqual(sundayOverview.text, "今日已完成")
        XCTAssertTrue(sundayOverview.isComplete)
        let sundayDueBefore = try await review.dueStates(today: sundayMorning)
        XCTAssertTrue(sundayDueBefore.isEmpty)

        _ = try await vocabulary.importAdditions(VocabularyParser.parse("orange 橙子").entries,
            now: sundayMorning, freeDayUsed: false)
        XCTAssertTrue(try StudyCompletionRepository.isWeekendComplete(in: context, now: sundayMorning, calendar: calendar))
        let sundayOverviewAfter = try StudyCompletionRepository.overviewStatus(in: context, now: sundayMorning,
            baseline: campaign, masteredTerms: [], calendar: calendar)
        XCTAssertTrue(sundayOverviewAfter.isComplete)
        let sundayDueAfter = try await review.dueStates(today: sundayMorning)
        XCTAssertTrue(sundayDueAfter.isEmpty)

        let allStates = try context.fetch(ReviewStateEntity.fetchRequest())
        let deferredStates = allStates.filter { $0.word?.english != "apple" }
        XCTAssertEqual(deferredStates.count, 6)
        for state in deferredStates {
            XCTAssertEqual(state.nextReviewDate, mondayStart)
            XCTAssertEqual(try SRSScheduler.decodeCard(XCTUnwrap(state.fsrsCardData)).due, mondayStart)
        }

        let mondayDue = try await review.dueStates(today: mondayStart)
        XCTAssertEqual(Set(mondayDue.filter { $0.english != "apple" }.map(\.english)), ["banana", "pear", "orange"])
    }

    @MainActor
    func testWeekendImportBeforeCompletionStaysInWeekendQueue() async throws {
        let calendar = DictationEligibility.calendar(timeZone: TimeZone(identifier: "Asia/Shanghai")!)
        let saturdayStart = calendar.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 0))!
        let saturdayNoon = calendar.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 12))!
        let persistence = PersistenceController(inMemory: true)
        let vocabulary = VocabularyRepository(container: persistence.container, calendar: calendar)
        let review = ReviewRepository(container: persistence.container, calendar: calendar)

        _ = try await vocabulary.importAdditions(VocabularyParser.parse("apple 苹果").entries,
            now: saturdayNoon, freeDayUsed: false)
        let cards = try await review.dueStates(today: saturdayNoon)
        XCTAssertEqual(cards.count, 2)
        XCTAssertTrue(cards.allSatisfy { $0.nextReviewDate == saturdayStart })
        let session = try await review.startSession(mode: .scheduled, baseTaskCount: 2, startedAt: saturdayNoon)
        _ = try await review.recordAnswer(stateID: cards[0].id, sessionID: session, mode: .scheduled,
            answer: .known, isSameSessionRetry: false, reviewedAt: saturdayNoon)

        _ = try await vocabulary.importAdditions(VocabularyParser.parse("banana 香蕉").entries,
            now: saturdayNoon, freeDayUsed: false)
        let updatedDue = try await review.dueStates(today: saturdayNoon)
        let bananaCards = updatedDue.filter { $0.english == "banana" }
        XCTAssertEqual(bananaCards.count, 2)
        XCTAssertTrue(bananaCards.allSatisfy { $0.nextReviewDate == saturdayStart })
    }

    @MainActor
    func testFreeDayImportDefersToNextStudyDay() async throws {
        let calendar = DictationEligibility.calendar(timeZone: TimeZone(identifier: "Asia/Shanghai")!)
        let friday = calendar.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 10))!
        let saturdayStart = calendar.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 0))!
        let wednesday = calendar.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 10))!
        let thursdayStart = calendar.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 0))!

        let persistence = PersistenceController(inMemory: true)
        let vocabulary = VocabularyRepository(container: persistence.container, calendar: calendar)
        let review = ReviewRepository(container: persistence.container, calendar: calendar)

        _ = try await vocabulary.importAdditions(VocabularyParser.parse("friday 星期五").entries,
            now: friday, freeDayUsed: true)
        let friDue = try await review.dueStates(today: friday)
        XCTAssertTrue(friDue.isEmpty)
        let satDue = try await review.dueStates(today: saturdayStart)
        XCTAssertEqual(satDue.count, 2)
        XCTAssertTrue(satDue.allSatisfy { $0.nextReviewDate == saturdayStart })

        let persistence2 = PersistenceController(inMemory: true)
        let vocabulary2 = VocabularyRepository(container: persistence2.container, calendar: calendar)
        let review2 = ReviewRepository(container: persistence2.container, calendar: calendar)
        _ = try await vocabulary2.importAdditions(VocabularyParser.parse("wednesday 星期三").entries,
            now: wednesday, freeDayUsed: true)
        let wedDue = try await review2.dueStates(today: wednesday)
        XCTAssertTrue(wedDue.isEmpty)
        let thuDue = try await review2.dueStates(today: thursdayStart)
        XCTAssertEqual(thuDue.count, 2)
        XCTAssertTrue(thuDue.allSatisfy { $0.nextReviewDate == thursdayStart })
    }

    @MainActor
    func testRepairSaturdayDeferredImportsRestoresCompletionAndMovesCardsToMonday() async throws {
        let calendar = DictationEligibility.calendar(timeZone: TimeZone(identifier: "Asia/Shanghai")!)
        let saturdayMorning = calendar.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 9))!
        let saturdayAfternoon = calendar.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 15))!
        let saturdayEvening = calendar.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 18))!
        let saturdayStart = calendar.startOfDay(for: saturdayMorning)
        let sundayStart = calendar.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 0))!
        let sundayMorning = calendar.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 8))!
        let mondayStart = calendar.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 0))!

        let persistence = PersistenceController(inMemory: true)
        let context = persistence.container.viewContext

        func makeWord(_ english: String, createdAt: Date, due: Date) throws -> (WordEntity, [ReviewStateEntity]) {
            let word = WordEntity(context: context)
            word.id = UUID(); word.english = english; word.normalizedEnglish = english
            word.chinese = "中文"; word.createdAt = createdAt; word.updatedAt = createdAt
            let cards = try ReviewDirection.allCases.map { direction -> ReviewStateEntity in
                let state = ReviewStateEntity(context: context)
                state.id = UUID(); state.word = word; state.direction = direction.rawValue
                state.nextReviewDate = due
                state.fsrsCardData = try SRSScheduler.encodeCard(SRSScheduler.emptyCard(due: due))
                state.fsrsMigrationVersion = SRSScheduler.migrationVersion
                state.createdAt = createdAt; state.updatedAt = createdAt
                return state
            }
            return (word, cards)
        }

        // Unfinished original Saturday word (reviewed in the morning)
        let (doneWord, doneCards) = try makeWord("done", createdAt: saturdayStart.addingTimeInterval(-86_400), due: mondayStart)
        let session = StudySessionEntity(context: context)
        session.id = UUID(); session.mode = PracticeMode.scheduled.rawValue
        session.startedAt = saturdayMorning; session.finishedAt = saturdayMorning; session.completed = true
        session.baseTaskCount = 2; session.formalAnswered = 2; session.formalKnown = 2
        for card in doneCards {
            card.totalReviews = 1; card.knownCount = 1; card.lastReviewDate = saturdayMorning
            let event = ReviewEventEntity(context: context)
            event.id = UUID(); event.word = doneWord; event.reviewState = card; event.session = session
            event.sessionID = session.id; event.reviewedAt = saturdayMorning; event.direction = card.direction
            event.result = ReviewResult.known.rawValue; event.practiceMode = PracticeMode.scheduled.rawValue
            event.wordEnglishSnapshot = doneWord.english; event.wordChineseSnapshot = doneWord.chinese
        }

        // Trigger batch 1 added Saturday afternoon with buggy nextReviewDate == Sunday 00:00
        let (_, batch1Cards) = try makeWord("batchone", createdAt: saturdayAfternoon, due: sundayStart)
        // Batch 2 added later Saturday evening with nextReviewDate == Saturday 00:00
        let (_, batch2Cards) = try makeWord("batchtwo", createdAt: saturdayEvening, due: saturdayStart)
        let movedIDs = Set((batch1Cards + batch2Cards).map(\.id))

        var saturdayRecord = StudyCompletionDay(dayKey: "2026-12-26", timeZoneID: calendar.timeZone.identifier)
        saturdayRecord.hasActivity = true
        saturdayRecord.dictationComplete = true
        saturdayRecord.answeredCardIDs = Set(doneCards.map(\.id))
        saturdayRecord.requiredCardIDs = Set(doneCards.map(\.id)).union(movedIDs)
        saturdayRecord.completedAt = nil
        let satEntity = StudyCompletionDayEntity(context: context)
        satEntity.dayKey = saturdayRecord.dayKey
        satEntity.snapshotData = try JSONEncoder().encode(saturdayRecord)

        var sundayRecord = StudyCompletionDay(dayKey: "2026-12-27", timeZoneID: calendar.timeZone.identifier)
        sundayRecord.requiredCardIDs = movedIDs
        let sunEntity = StudyCompletionDayEntity(context: context)
        sunEntity.dayKey = sundayRecord.dayKey
        sunEntity.snapshotData = try JSONEncoder().encode(sundayRecord)
        try context.save()

        // Snapshot backup BEFORE repair to confirm BackupService.restore also repairs it.
        let settings = BackupSettings(sessionLimit: 30, englishVoiceIdentifier: nil, chineseVoiceIdentifier: nil,
            englishSpeechRate: 0.46, chineseSpeechRate: 0.46, autoSpeakFront: true, autoSpeakBack: true,
            hapticsEnabled: true, extraPracticeScope: "weakest20")
        let preRepairBackup = try BackupService.decodeAndValidate(
            BackupService.encode(try await BackupService.makeEnvelope(container: persistence.container,
                settings: settings, appVersion: "test"))
        )

        // Verify repair runs cleanly and fixes both batches and completion records.
        try StudyCompletionRepository.repairSaturdayDeferredImports(in: context, calendar: calendar)
        for card in batch1Cards + batch2Cards {
            XCTAssertEqual(card.nextReviewDate, mondayStart)
            XCTAssertEqual(try SRSScheduler.decodeCard(XCTUnwrap(card.fsrsCardData)).due, mondayStart)
        }
        let repairedSat = try JSONDecoder().decode(StudyCompletionDay.self, from: satEntity.snapshotData)
        XCTAssertTrue(repairedSat.isComplete)
        XCTAssertEqual(repairedSat.completedAt, saturdayMorning)
        XCTAssertEqual(repairedSat.requiredCardIDs, Set(doneCards.map(\.id)))
        let repairedSun = try JSONDecoder().decode(StudyCompletionDay.self, from: sunEntity.snapshotData)
        XCTAssertTrue(repairedSun.requiredCardIDs.isEmpty)

        let campaign = BaselineCampaignSnapshot(selectedWordIDs: [], activatedAt: saturdayMorning)
        let sundayOverview = try StudyCompletionRepository.overviewStatus(in: context, now: sundayMorning,
            baseline: campaign, masteredTerms: [], calendar: calendar)
        XCTAssertEqual(sundayOverview.text, "今日已完成")
        XCTAssertTrue(sundayOverview.isComplete)
        XCTAssertEqual(StudyStreak.count(completedDays: [repairedSat, repairedSun], now: sundayMorning,
            calendar: calendar, freeDayKeys: []), 2)

        // Idempotent second run
        let savedSatData = satEntity.snapshotData
        try StudyCompletionRepository.repairSaturdayDeferredImports(in: context, calendar: calendar)
        XCTAssertEqual(satEntity.snapshotData, savedSatData)

        // BackupService.restore also triggers repair automatically
        let restored = PersistenceController(inMemory: true)
        try await BackupService.restore(preRepairBackup, into: restored.container)
        let restoredContext = restored.container.viewContext
        let restoredMoved = try restoredContext.fetch(ReviewStateEntity.fetchRequest())
            .filter { $0.word?.english == "batchone" || $0.word?.english == "batchtwo" }
        XCTAssertEqual(restoredMoved.count, 4)
        XCTAssertTrue(restoredMoved.allSatisfy { $0.nextReviewDate == mondayStart })
        let restoredSatEntity = try XCTUnwrap(try restoredContext.fetch(StudyCompletionDayEntity.fetchRequest())
            .first { $0.dayKey == "2026-12-26" })
        let restoredSat = try JSONDecoder().decode(StudyCompletionDay.self, from: restoredSatEntity.snapshotData)
        XCTAssertTrue(restoredSat.isComplete)
        XCTAssertEqual(restoredSat.completedAt, saturdayMorning)

        // Unrelated unfinished Saturday with NO trigger card (only Saturday 00:00 due) must NOT be touched.
        let untouched = PersistenceController(inMemory: true)
        let untouchedContext = untouched.container.viewContext
        let uWord = WordEntity(context: untouchedContext)
        uWord.id = UUID(); uWord.english = "stay"; uWord.normalizedEnglish = "stay"
        uWord.chinese = "留"; uWord.createdAt = saturdayAfternoon; uWord.updatedAt = saturdayAfternoon
        let uState = ReviewStateEntity(context: untouchedContext)
        uState.id = UUID(); uState.word = uWord; uState.direction = ReviewDirection.englishToChinese.rawValue
        uState.nextReviewDate = saturdayStart
        uState.fsrsCardData = try SRSScheduler.encodeCard(SRSScheduler.emptyCard(due: saturdayStart))
        uState.fsrsMigrationVersion = SRSScheduler.migrationVersion
        uState.createdAt = saturdayAfternoon; uState.updatedAt = saturdayAfternoon
        try untouchedContext.save()
        try StudyCompletionRepository.repairSaturdayDeferredImports(in: untouchedContext, calendar: calendar)
        XCTAssertEqual(uState.nextReviewDate, saturdayStart)
    }
}
