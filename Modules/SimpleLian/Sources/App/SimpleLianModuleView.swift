import SwiftData
import SwiftUI
import StudyShell

enum AppSchema {
    static let schema = Schema([ImportBatch.self, ProblemGroup.self, Question.self, ReviewState.self,
        PracticeSession.self, Attempt.self, SessionGroupProgress.self])
}

@MainActor
private final class LianStorage: ObservableObject {
    let container: ModelContainer?
    let error: String?
    init() {
        do {
            let url = try ModuleStorage.directory("SimpleLian").appendingPathComponent("SimpleLian.store")
            let config = ModelConfiguration("SimpleLian", schema: AppSchema.schema, url: url, cloudKitDatabase: .none)
            container = try ModelContainer(for: AppSchema.schema, configurations: config)
            error = nil
        } catch { container = nil; self.error = error.localizedDescription }
    }
}

public struct SimpleLianModuleView: View {
    @StateObject private var storage = LianStorage()
    public init() {}
    public var body: some View {
        if let container = storage.container { RootView().modelContainer(container) }
        else {
            ContentUnavailableView("无法打开简单练题库", systemImage: "externaldrive.badge.exclamationmark",
                description: Text(storage.error ?? "请保留现有数据。"))
        }
    }
}

@MainActor
public enum SimpleLianBackupTransfer {
    private static func open() throws -> ModelContainer {
        let storage = LianStorage()
        guard let container = storage.container else {
            throw WholeBackupError.message(storage.error ?? "简单练数据库无法打开。")
        }
        return container
    }
    public static func exportData() throws -> Data {
        let container = try open()
        return try BackupService.exportData(context: container.mainContext)
    }
    public static func homeLearningOverview(now: Date) throws -> ModuleLearningOverview {
        let container = try open()
        return try withExtendedLifetime(container) {
            let context = container.mainContext
            let day = DayKey.make(from: now)
            let status = try PracticeService.overviewStatus(context: context, day: day)
            var overview = ModuleLearningOverview(text: status.text, isComplete: status.isComplete)
            let cutoff = now.addingTimeInterval(-28 * 86400)
            let sessions = try context.fetch(FetchDescriptor<PracticeSession>())
            var spent = 0.0
            var samples: [Double] = []
            for session in sessions {
                guard let end = session.completedAt, end >= cutoff, end <= now else { continue }
                // Answers are marked together, so individual commit times overlap.
                let starts = session.attempts.compactMap(\.presentedAt).sorted()
                for (start, finish) in zip(starts, starts.dropFirst() + [end]) {
                    let seconds = finish.timeIntervalSince(start)
                    guard seconds > 0, seconds <= 600 else { continue }
                    samples.append(seconds)
                    if DayKey.make(from: start) == day { spent += seconds }
                }
            }
            var count = 0
            if !overview.isComplete {
                if let active = try PracticeService.activeSession(context: context),
                   !active.attempts.isEmpty || !active.groupProgress.isEmpty {
                    count = max(1, active.attempts.filter { $0.result == nil }.count)
                } else {
                    let groups = try context.fetch(FetchDescriptor<ProblemGroup>())
                    count = PracticeService.dailyGroups(in: groups, day: day).count
                    count += groups.filter { !$0.isArchived && $0.reviewState?.status == .pendingCorrection }.count
                }
            }
            let pace = StudyTime.pace(samples, limit: 600, fallback: 120)
            overview.time = StudyTime(spent: spent, remaining: Double(count) * pace)
            return overview
        }
    }

    public static func learningOverview(now: Date = Date()) throws -> String {
        try learningOverviewStatus(now: now).text
    }
    public static func learningOverviewStatus(now: Date = Date()) throws -> (text: String, isComplete: Bool) {
        let container = try open()
        return try PracticeService.overviewStatus(context: container.mainContext, day: DayKey.make(from: now))
    }
    public static func backupSummary() throws -> String {
        let container = try open()
        return try withExtendedLifetime(container) {
            let context = container.mainContext
            let questions = try context.fetchCount(FetchDescriptor<Question>())
            let sessions = try context.fetchCount(FetchDescriptor<PracticeSession>())
            return "题目 \(questions) 道 · 练习会话 \(sessions) 次"
        }
    }
    public static func validate(_ data: Data) throws -> String {
        let backup = try BackupService.validate(data)
        return "题目 \(backup.questions.count) 道 · 练习会话 \(backup.sessions.count) 次"
    }
    public static func restore(_ data: Data) throws {
        let backup = try BackupService.validate(data)
        let container = try open()
        try BackupService.restore(backup, context: container.mainContext)
    }
}
