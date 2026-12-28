import SwiftUI
import StudyShell

struct ContentView: View {
    private enum Page: Hashable { case practice, statistics }
    @State private var selectedPage: Page = .practice

    var body: some View {
        TabView(selection: $selectedPage) {
            NavigationStack { StartPracticeView() }
                .toolbarVisibility(.hidden, for: .tabBar)
                .tabItem { Label("练习", systemImage: "plus.forwardslash.minus") }
                .tag(Page.practice)
            NavigationStack { StatisticsView() }
                .toolbarVisibility(.hidden, for: .tabBar)
                .tabItem { Label("统计", systemImage: "chart.line.uptrend.xyaxis") }
                .tag(Page.statistics)
        }
        .studyBottomBar {
            HStack(spacing: 30) {
                StudyNavigationButton("练习", symbol: "plus.forwardslash.minus", isSelected: selectedPage == .practice) {
                    selectedPage = .practice
                }
                .accessibilityIdentifier("suan.page.practice")
                StudyNavigationButton("统计", symbol: "chart.line.uptrend.xyaxis", isSelected: selectedPage == .statistics) {
                    selectedPage = .statistics
                }
                .accessibilityIdentifier("suan.page.statistics")
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 28)
            .padding(.top, 12)
            .padding(.bottom, 24)
            .background(StudyAppearance.background)
        }
    }
}

struct StartPracticeView: View {
    @Environment(\.studyTheme) private var theme
    @EnvironmentObject private var store: AppDataStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dailyFlow) private var flow
    @State private var advancing = false
    @State private var attemptedStart = false
    @State private var mode: PracticeMode = .mixed
    @State private var mixedOperations = Set(OperationType.allCases)
    @State private var questionCount = PracticeActivity.dailyGoal
    @State private var practice: PracticeViewModel?
    @State private var repairOffer: OneDayStreakRepair.Offer?
    @State private var repairError: String?
    @State private var checkedDayKey = ""
    @State private var now = Date()
    var body: some View {
        let activity = PracticeActivity(sessions: store.sessions, now: now)
        let showCompletion = activity.hasCompletedDailyGoal
        VStack(spacing: 28) {
            Spacer()
            if !showCompletion {
                Text("今天的心算练习").font(StudyAppearance.title)
            }
            if showCompletion {
                StudyCompletionCard("今天的计算已完成")
                    .accessibilityIdentifier("suan.studyComplete")
            } else if activity.isWeekendComplete {
                Label("周末已完成", systemImage: "checkmark.circle.fill")
                    .font(.title2.bold()).foregroundStyle(theme.accent)
            } else {
                let prompt = activity.todayCount > 0 ? activity.overviewStatus.text : "选择题型和题目数量，开始心算练习。"
                Text(FreeDayStore.isUsedToday(now: now) ? "免做卡 · 今天已打卡，也可以自愿练习。" : prompt)
                    .font(.title3).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                VStack(alignment: .leading, spacing: 12) {
                    Text("题型").font(.headline)
                    Picker("题型", selection: $mode) { ForEach(PracticeMode.allCases) { Text($0.title).tag($0) } }
                        .pickerStyle(.segmented)
                }
                .frame(maxWidth: 600)
                if mode == .mixed {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("混合题型").font(.headline)
                        Text("至少选择两种题型；题目会在已选类型间尽量均衡。")
                            .font(.subheadline).foregroundStyle(.secondary)
                        HStack(spacing: 10) {
                            ForEach(OperationType.allCases) { operation in
                                Button(operation.title) { toggle(operation) }
                                    .buttonStyle(.borderedProminent)
                                    .tint(mixedOperations.contains(operation) ? theme.accent : .gray)
                                    .foregroundStyle(mixedOperations.contains(operation) ? theme.buttonForeground : Color.white)
                            }
                        }
                    }.frame(maxWidth: 600, alignment: .leading)
                }
                VStack(alignment: .leading, spacing: 12) {
                    Text("题目数量").font(.headline)
                    HStack { ForEach([10, 20, 30, 40], id: \.self) { count in Button("\(count)题") { questionCount = count }.buttonStyle(.borderedProminent).tint(questionCount == count ? theme.accent : .gray).foregroundStyle(questionCount == count ? theme.buttonForeground : Color.white) }
                        Stepper("\(questionCount) 题", value: $questionCount, in: 1...100).font(.title3).padding(.leading, 12) }
                }.frame(maxWidth: 600)
                Button { practice = PracticeViewModel(mode: mode, questionCount: questionCount, selectedOperations: mixedOperations) } label: { Text("开始练习") }
                    .buttonStyle(StudyPrimaryButtonStyle()).frame(maxWidth: 600)
                    .disabled(mode == .mixed && mixedOperations.count < 2)
            }
            Spacer()
        }.padding(StudyAppearance.pagePadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(StudyAppearance.background)
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(item: $practice, onDismiss: {
            if advancing {
                advancing = false
                flow?.advance()
            } else { checkRepair() }
        }) { model in
            PracticeFlowView(viewModel: model, advance: { advancing = true; practice = nil })
                .interactiveDismissDisabled()
        }
        .onAppear(perform: checkRepair)
        .onReceive(Timer.publish(every: 30, on: .main, in: .common).autoconnect()) { now = $0 }
        .onChange(of: scenePhase) { _, phase in if phase == .active { checkRepair() } }
        .alert("补上打卡，接回连续记录？", isPresented: Binding(
            get: { repairOffer != nil }, set: { if !$0 { repairOffer = nil } }), presenting: repairOffer) { offer in
            Button("补上打卡") { decideRepair(offer, accepted: true) }
            Button("放弃连续记录", role: .cancel) { decideRepair(offer, accepted: false) }
        } message: { offer in
            Text("你之前已经连续完成了 \(offer.previousStreak) 天！\n上次漏做了一天。补漏做那天 \(questionCount) 题，加今天 \(questionCount) 题，共 \(questionCount * 2) 题，接着一次做完就能恢复连续记录。\n主动结束或过了今天，这次机会就结束。")
        }
        .alert("无法准备补学", isPresented: Binding(get: { repairError != nil }, set: { if !$0 { repairError = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(repairError ?? "发生未知错误。") }
    }

    private func checkRepair() {
        now = Date()
        let key = OneDayStreakRepair.dayKey(Date())
        guard practice == nil, key != checkedDayKey else { return }
        checkedDayKey = key
        repairOffer = store.repairOffer()
        if repairOffer == nil { startDailyStudy() }
    }

    private func startDailyStudy() {
        guard !attemptedStart, flow?.quickStart == true, store.loadError == nil else { return }
        attemptedStart = true
        let activity = PracticeActivity(sessions: store.sessions, now: Date())
        guard !activity.overviewStatus.isComplete, !FreeDayStore.isUsedToday() else { return }
        practice = PracticeViewModel(mode: .mixed, questionCount: PracticeActivity.dailyGoal - activity.todayCount,
                                     selectedOperations: Set(OperationType.allCases))
    }

    private func decideRepair(_ offer: OneDayStreakRepair.Offer, accepted: Bool) {
        do {
            try store.handleRepair(offer)
            if accepted {
                practice = PracticeViewModel(mode: mode, questionCount: questionCount * 2,
                    selectedOperations: mixedOperations, repairDayKey: offer.yesterdayKey)
            } else { startDailyStudy() }
        } catch { repairError = error.localizedDescription }
    }

    private func toggle(_ operation: OperationType) {
        if mixedOperations.contains(operation) {
            mixedOperations.remove(operation)
        } else {
            mixedOperations.insert(operation)
        }
    }
}
