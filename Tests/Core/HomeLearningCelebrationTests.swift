import XCTest
@testable import StudyShell

final class HomeLearningCelebrationTests: XCTestCase {
    func testDailyOrderSkipsFinishedAndReturnsToSkippedModule() {
        let order = ["ji", "suan", "lian"]
        for mask in 0..<8 {
            var records: [String: ModuleLearningOverview] = [:]
            for (i, key) in order.enumerated() {
                var value = status(mask & (1 << i) == 0, 0)
                value.time = StudyTime(remaining: 60)
                records[key] = value
            }
            let expected = order.enumerated().filter { mask & (1 << $0.offset) != 0 }.map(\.element)
            XCTAssertEqual(ModuleLearningOverview.next(in: order, overview: records), expected.first)
            for current in order {
                XCTAssertEqual(ModuleLearningOverview.next(in: order, overview: records, excluding: current),
                               expected.first { $0 != current })
            }
        }
    }

    func testEmptyAndUnavailableAreSkippedWithoutGrantingAttendance() {
        let unavailable = ModuleLearningOverview(text: "缺题", isComplete: false)
        let empty = ModuleLearningOverview(text: "暂无到期任务", isComplete: false)
        XCTAssertNil(ModuleLearningOverview.next(in: [1, 2, 3], overview: [1: unavailable, 2: empty]))
        XCTAssertFalse(empty.isRewardEligibleToday)
    }

    func testPaceAndProgressUseTimeAndIgnoreLongInterruptions() {
        XCTAssertEqual(StudyTime.pace([1, 2, 3, -1, 3600, .nan], limit: 60, fallback: 9), 2)
        XCTAssertEqual(StudyTime.pace([1, 2], limit: 60, fallback: 9), 9)
        let total = StudyTime(total: [.init(spent: 60), .init(remaining: 100), .init(remaining: 80)])
        XCTAssertEqual(total.fraction, 0.25)
        XCTAssertEqual(total.minutes, 3)
        XCTAssertEqual(StudyTime(remaining: 1).minutes, 1)
        XCTAssertEqual(StudyTime().fraction, 0)
    }

    private func status(_ complete: Bool, _ streak: Int, previous: Int? = nil) -> ModuleLearningOverview {
        ModuleLearningOverview(text: "", isComplete: complete,
            reward: StreakRewardProgress(streak: streak, previousStreak: previous))
    }

    func testEveryTaskCompletionCombinationKeepsRewardsIndependent() {
        for jiComplete in [false, true] {
            for suanComplete in [false, true] {
                for lianComplete in [false, true] {
                    let summary = HomeLearningCelebration(ji: status(jiComplete, 7), suan: status(suanComplete, 14),
                        lian: status(lianComplete, 0))
                    XCTAssertEqual(summary.allComplete, jiComplete && suanComplete && lianComplete)
                    XCTAssertEqual(summary.hasReward, jiComplete || suanComplete)
                    XCTAssertEqual(summary.rewardedEntries.count, [jiComplete, suanComplete].filter { $0 }.count)
                    XCTAssertEqual(summary.isVisible, jiComplete || suanComplete)
                }
            }
        }
    }

    func testAllCompleteShowsSeparateCountdownsAndNoReward() {
        let summary = HomeLearningCelebration(ji: status(true, 5), suan: status(true, 10), lian: status(true, 0))
        XCTAssertTrue(summary.isVisible)
        XCTAssertFalse(summary.hasReward)
        XCTAssertEqual(summary.title, "今天的学习全部完成！")
        XCTAssertEqual(summary.entries.map { $0.progress.daysRemaining }, [2, 4])
    }

    func testSingleRewardAndOtherCountdownWhenAllComplete() {
        let summary = HomeLearningCelebration(ji: status(true, 7), suan: status(true, 5), lian: status(true, 0))
        XCTAssertEqual(summary.entries.count, 2)
        XCTAssertEqual(summary.rewardedEntries.map(\.moduleName), ["简单记"])
        XCTAssertTrue(summary.title.contains("简单记七天打卡成功"))
    }

    func testPartialCompletionDoesNotShowUnfinishedModulesRetainedReward() {
        let summary = HomeLearningCelebration(ji: status(false, 7), suan: status(true, 5), lian: status(false, 0))
        XCTAssertFalse(summary.isVisible)
        XCTAssertTrue(summary.entries.isEmpty)
        let earned = HomeLearningCelebration(ji: status(true, 7), suan: status(false, 7), lian: nil)
        XCTAssertFalse(earned.allComplete)
        XCTAssertEqual(earned.entries.map(\.moduleName), ["简单记"])
    }

    func testAttendanceRewardCanAppearBeforeTheDailyQuestionGoal() {
        let suan = ModuleLearningOverview(text: "还差 30 题", isComplete: false,
            reward: StreakRewardProgress(streak: 7), isRewardEligibleToday: true)
        let celebration = HomeLearningCelebration(ji: status(true, 2), suan: suan, lian: status(true, 0))
        XCTAssertFalse(celebration.allComplete)
        XCTAssertEqual(celebration.rewardedEntries.map(\.moduleName), ["简单算"])
    }

    func testCrossedMilestoneRepeatedVisitAndNextDay() {
        let crossed = status(true, 9, previous: 6)
        for _ in 0..<2 {
            let summary = HomeLearningCelebration(ji: crossed, suan: status(false, 0), lian: nil)
            XCTAssertTrue(summary.hasReward)
            XCTAssertEqual(summary.entries.first?.progress.rewardMilestone, 7)
            XCTAssertEqual(summary.entries.first?.progress.streak, 9)
        }
        let nextDay = HomeLearningCelebration(ji: status(true, 10, previous: 9), suan: status(true, 4), lian: status(true, 0))
        XCTAssertFalse(nextDay.hasReward)
        XCTAssertEqual(nextDay.entries.first?.progress.daysRemaining, 4)
    }

    func testMissingRecordsDoNotInventRewardsOrAllComplete() {
        let failed = ModuleLearningOverview(text: "读取失败", isComplete: false)
        let summary = HomeLearningCelebration(ji: failed, suan: status(true, 7), lian: nil)
        XCTAssertTrue(summary.hasReward)
        XCTAssertFalse(summary.allComplete)
        XCTAssertEqual(summary.entries.map(\.moduleName), ["简单算"])
        let empty = HomeLearningCelebration(ji: nil, suan: nil, lian: nil)
        XCTAssertFalse(empty.isVisible)
    }

    func testCompletionHidesDailyPanelAndCarriesElapsedTimeIntoCelebration() {
        func timedStatus(_ complete: Bool, _ streak: Int, spent: Double) -> ModuleLearningOverview {
            var value = status(complete, streak)
            value.time = StudyTime(spent: spent)
            return value
        }

        let completedWithTime = HomeLearningCelebration(
            ji: timedStatus(true, 5, spent: 600),
            suan: timedStatus(true, 10, spent: 480),
            lian: timedStatus(true, 0, spent: 120)
        )
        XCTAssertFalse(completedWithTime.showsDailyPanel)
        XCTAssertTrue(completedWithTime.isVisible)
        XCTAssertEqual(completedWithTime.elapsedTimeLabel, "约 20 分钟")

        let completedUnderMinute = HomeLearningCelebration(
            ji: timedStatus(true, 3, spent: 30),
            suan: timedStatus(true, 4, spent: 0),
            lian: timedStatus(true, 0, spent: 0)
        )
        XCTAssertFalse(completedUnderMinute.showsDailyPanel)
        XCTAssertEqual(completedUnderMinute.elapsedTimeLabel, "不到 1 分钟")

        let completedWithReward = HomeLearningCelebration(
            ji: timedStatus(true, 7, spent: 300),
            suan: timedStatus(true, 5, spent: 240),
            lian: timedStatus(true, 0, spent: 60)
        )
        XCTAssertFalse(completedWithReward.showsDailyPanel)
        XCTAssertTrue(completedWithReward.isVisible)
        XCTAssertTrue(completedWithReward.hasReward)
        XCTAssertEqual(completedWithReward.elapsedTimeLabel, "约 10 分钟")

        let completedWithoutTime = HomeLearningCelebration(
            ji: timedStatus(true, 5, spent: 0),
            suan: timedStatus(true, 10, spent: 0),
            lian: timedStatus(true, 0, spent: 0)
        )
        XCTAssertFalse(completedWithoutTime.showsDailyPanel)
        XCTAssertTrue(completedWithoutTime.isVisible)
        XCTAssertNil(completedWithoutTime.elapsedTimeLabel)

        let incompleteWithoutReward = HomeLearningCelebration(
            ji: timedStatus(true, 5, spent: 300),
            suan: timedStatus(false, 4, spent: 60),
            lian: timedStatus(false, 0, spent: 0)
        )
        XCTAssertTrue(incompleteWithoutReward.showsDailyPanel)
        XCTAssertNil(incompleteWithoutReward.elapsedTimeLabel)

        let incompleteWithReward = HomeLearningCelebration(
            ji: timedStatus(true, 7, spent: 300),
            suan: timedStatus(false, 4, spent: 60),
            lian: timedStatus(false, 0, spent: 0)
        )
        XCTAssertTrue(incompleteWithReward.showsDailyPanel)
        XCTAssertTrue(incompleteWithReward.hasReward)
        XCTAssertNil(incompleteWithReward.elapsedTimeLabel)
    }
}
