import SwiftUI
import StudyShell

public struct SimpleSuanModuleView: View {
    @StateObject private var store = AppDataStore()
    public init() {}
    public var body: some View {
        VStack(spacing: 0) {
            if let error = store.loadError {
                Text("历史记录读取失败，请保留数据：\(error)")
                    .font(.footnote).foregroundStyle(.red).padding()
            }
            ContentView().environmentObject(store)
        }
    }
}

@MainActor
public enum SimpleSuanBackupTransfer {
    public static func learningOverview(now: Date = Date()) throws -> String {
        try learningOverviewStatus(now: now).text
    }
    public static func learningOverviewStatus(now: Date = Date()) throws -> (text: String, isComplete: Bool) {
        let status = try homeLearningOverview(now: now)
        return (status.text, status.isComplete)
    }
    public static func homeLearningOverview(now: Date = Date()) throws -> ModuleLearningOverview {
        let data = try PersistenceService.shared.load()
        let activity = PracticeActivity(sessions: data.sessions, now: now)
        let status = activity.overviewStatus
        let hasFreeDay = FreeDayStore.isUsedToday(now: now)
        var overview = ModuleLearningOverview(text: hasFreeDay ? "免做卡 · 今日已完成" : status.text,
            isComplete: hasFreeDay || status.isComplete, reward: activity.rewardProgress,
            isRewardEligibleToday: hasFreeDay || activity.isComplete(activity.today))
        let questions = data.sessions.filter { $0.isPartial != true && $0.completedAt >= now.addingTimeInterval(-28 * 86400) }
            .flatMap(\.questions)
        let pace = StudyTime.pace(questions.map(\.durationSeconds), limit: 90, fallback: 7) + 1 // One second of feedback per answer.
        let today = questions.filter { Calendar.current.isDate($0.answeredAt, inSameDayAs: now) }
        let remaining = overview.isComplete ? 0 : max(0, PracticeActivity.dailyGoal - activity.todayCount)
        overview.time = StudyTime(spent: today.reduce(0) { $0 + $1.durationSeconds + 1 }, remaining: Double(remaining) * pace)
        return overview
    }
    public static func exportData() throws -> Data {
        try SuanBackup.encode(PersistenceService.shared.load())
    }
    public static func backupSummary() throws -> String { summary(try PersistenceService.shared.load()) }
    public static func validate(_ data: Data) throws -> String { summary(try SuanBackup.decode(data)) }
    private static func summary(_ backup: AppData) -> String {
        "练习 \(backup.sessions.count) 次 · 作答 \(backup.sessions.reduce(0) { $0 + $1.questions.count }) 题"
    }
    public static func restore(_ data: Data) throws {
        try PersistenceService.shared.save(SuanBackup.decode(data))
    }
}
