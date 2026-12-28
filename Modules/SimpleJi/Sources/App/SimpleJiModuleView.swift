import SwiftUI
import StudyShell

public struct SimpleJiModuleView: View {
    @StateObject private var persistence = PersistenceController()
    @StateObject private var settings = SettingsStore(defaults: UserDefaults(suiteName: "com.hutianyi.SimpleXue.SimpleJi")!)
    @StateObject private var speech = SpeechService()
    @StateObject private var router = AppRouter()
    @EnvironmentObject private var session: ModuleSession
    @State private var revision = UUID()

    public init() {}
    public var body: some View {
        RootView(settings: settings, speech: speech)
            .id(revision)
            .environment(\.managedObjectContext, persistence.container.viewContext)
            .environmentObject(persistence).environmentObject(settings)
            .environmentObject(router).environmentObject(speech)
            .onChange(of: router.path, initial: true) { _, path in
                session.setBusy(path.contains(.review) || path.contains(.dictation) || path.contains(.extraPractice), reason: "ji.study")
            }
            .onReceive(NotificationCenter.default.publisher(for: .simpleJiDidRestore)) { _ in
                speech.stop(); router.reset(); revision = UUID()
            }
            .onDisappear { speech.stop(); session.setBusy(false, reason: "ji.study") }
    }
}

extension Notification.Name {
    static let simpleJiDidRestore = Notification.Name("SimpleXue.SimpleJi.didRestore")
}

// Logical export/restore keeps the database model and migration rules inside this module.
@MainActor
public enum SimpleJiBackupTransfer {
    private static func open() async throws -> PersistenceController {
        let persistence = PersistenceController()
        for _ in 0..<1000 {
            if let error = persistence.loadErrorMessage { throw WholeBackupError.message(error) }
            if persistence.isReady { return persistence }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        throw WholeBackupError.message("简单记数据库打开超时，未继续备份或恢复。")
    }
    public static func exportData() async throws -> Data {
        let persistence = try await open()
        let settings = SettingsStore(defaults: UserDefaults(suiteName: "com.hutianyi.SimpleXue.SimpleJi")!)
        let model = BackupViewModel(container: persistence.container, settings: settings)
        var envelope = try await BackupService.makeEnvelope(container: persistence.container,
            settings: model.settingsSnapshot,
            appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
        envelope.lastCelebratedCompletionDay = UserDefaults.standard.string(forKey: "simpleJi.lastCelebratedCompletionDay") ?? ""
        return try BackupService.encode(envelope)
    }
    public static func learningOverview(now: Date = Date()) async throws -> String {
        try await learningOverviewStatus(now: now).text
    }
    public static func learningOverviewStatus(now: Date = Date()) async throws -> (text: String, isComplete: Bool) {
        let status = try await homeLearningOverview(now: now)
        return (status.text, status.isComplete)
    }
    public static func homeLearningOverview(now: Date = Date()) async throws -> ModuleLearningOverview {
        let persistence = try await open()
        let settings = SettingsStore(defaults: UserDefaults(suiteName: "com.hutianyi.SimpleXue.SimpleJi")!)
        let baseline = settings.baselineCampaign
        let mastered = settings.masteredDictationTerms
        let dictationLimit = settings.dictationLimit.rawValue
        let context = persistence.newBackgroundContext()
        return try await context.perform {
            var cards = 0
            var pending: [DictationItem] = []
            let status = try StudyCompletionRepository.overviewStatus(in: context, now: now, baseline: baseline,
                masteredTerms: mastered, dictationLimit: dictationLimit) {
                cards = $0
                pending = $1
            }
            let records = try context.fetch(StudyCompletionDayEntity.fetchRequest()).map {
                try JSONDecoder().decode(StudyCompletionDay.self, from: $0.snapshotData)
            }
            let historical = try StudyRepairRepository.historicalKeys(in: context, records: records, now: now, calendar: .current)
            let reward = StudyStreak.rewardProgress(completedDays: records, historicalKeys: historical, now: now)
            var overview = ModuleLearningOverview(text: status.text, isComplete: status.isComplete, reward: reward)
            overview.time = try StudyCompletionRepository.studyTime(in: context, now: now, cards: cards, pending: pending)
            return overview
        }
    }
    public static func checkFreeDayEligibility(now: Date = Date()) async throws {
        let persistence = try await open()
        let context = persistence.newBackgroundContext()
        try await context.perform {
            let key = DictationEligibility.dayKey(for: now, calendar: .current)
            let records = try context.fetch(StudyCompletionDayEntity.fetchRequest())
            if let entity = records.first(where: { $0.dayKey == key }),
               try JSONDecoder().decode(StudyCompletionDay.self, from: entity.snapshotData).repair?.status == .accepted {
                throw WholeBackupError.message("请先完成或结束简单记当前的补学，再使用免做卡。")
            }
        }
    }
    public static func backupSummary() async throws -> String {
        let context = try await open().newBackgroundContext()
        return try await context.perform {
            let words = try context.count(for: WordEntity.fetchRequest())
            let sessions = try context.count(for: StudySessionEntity.fetchRequest())
            return "单词 \(words) 个 · 学习会话 \(sessions) 次"
        }
    }
    public static func validate(_ data: Data) throws -> String {
        let backup = try BackupService.decodeAndValidate(data)
        return "单词 \(backup.data.words.count) 个 · 学习会话 \(backup.data.studySessions.count) 次"
    }
    public static func restore(_ data: Data) async throws {
        let backup = try BackupService.decodeAndValidate(data)
        let persistence = try await open()
        try await BackupService.restore(backup, into: persistence.container)
        let settings = SettingsStore(defaults: UserDefaults(suiteName: "com.hutianyi.SimpleXue.SimpleJi")!)
        BackupViewModel(container: persistence.container, settings: settings).apply(backup.data.settings)
        UserDefaults.standard.set(backup.lastCelebratedCompletionDay ?? "", forKey: "simpleJi.lastCelebratedCompletionDay")
    }
}
