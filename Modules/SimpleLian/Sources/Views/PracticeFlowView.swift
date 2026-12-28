import SwiftData
import SwiftUI
import StudyShell
import UIKit

struct PracticeFlowView: View {
    @Environment(\.modelContext) private var context
    @Bindable var session: PracticeSession
    let close: () -> Void
    @Environment(\.dailyFlow) private var flow
    @State private var errorMessage: String?
    @State private var retry: (() -> Void)?

    private var initialAttempts: [Attempt] { session.attempts.filter { $0.context != .correction }.sorted { $0.orderIndex < $1.orderIndex } }

    var body: some View {
        NavigationStack {
            Group {
                switch session.phase {
                case .answering:
                    AnsweringView(session: session, attempts: initialAttempts, save: save)
                case .marking:
                    MarkingView(session: session, attempts: initialAttempts, save: save)
                case .correction: CorrectionView(session: session)
                case .summary, .completed: SummaryView(session: session, finish: finish)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .toolbar {
                if session.phase != .summary && session.phase != .completed {
                    ToolbarItem(placement: .cancellationAction) { Button("稍后继续", action: pause) }
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if let errorMessage {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Label("无法保存练习", systemImage: "exclamationmark.triangle")
                                .font(.headline)
                            Text(errorMessage).font(.footnote)
                        }
                        Spacer()
                        Button("重试保存") { retry?() }.buttonStyle(.borderedProminent)
                    }
                    .padding()
                    .background(.regularMaterial)
                }
            }
        }
    }

    private func save(_ action: @escaping () throws -> Void) {
        do {
            try action()
            retry = nil
            errorMessage = nil
        } catch {
            retry = { save(action) }
            errorMessage = error.localizedDescription
        }
    }

    private func pause() {
        save { try context.save(); close() }
    }

    private func finish() {
        save {
            do { try PracticeService.complete(session, context: context) }
            catch { context.rollback(); throw error }
            if let flow { flow.advance() } else { close() }
        }
    }
}

private struct AnsweringView: View {
    @Environment(\.studyTheme) private var theme
    @Environment(\.modelContext) private var context
    @Bindable var session: PracticeSession
    let attempts: [Attempt]
    let save: (@escaping () throws -> Void) -> Void

    private var current: Attempt? { attempts.indices.contains(session.currentIndex) ? attempts[session.currentIndex] : nil }

    var body: some View {
        VStack(spacing: 0) {
            if let current, let question = current.question {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        Text(current.group?.title ?? "练习").font(.headline).foregroundStyle(.secondary)
                        MarkdownView(text: question.promptMarkdown).font(.title2)
                        Divider().padding(.vertical, 8)
                        Label("请在纸上完成，做完后再统一核对答案。", systemImage: "pencil.and.list.clipboard")
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: 760, alignment: .leading).padding(32).frame(maxWidth: .infinity)
                }
                .id(current.id)
                .onAppear { save { try PracticeService.markPresented(current, context: context) } }
            }
            HStack {
                Button("上一题") { move(to: session.currentIndex - 1) }.disabled(session.currentIndex == 0)
                Spacer()
                Text("\(min(session.currentIndex + 1, attempts.count)) / \(attempts.count)").foregroundStyle(.secondary)
                Spacer()
                if session.currentIndex + 1 < attempts.count {
                    Button("下一题") { move(to: session.currentIndex + 1) }.buttonStyle(.borderedProminent).foregroundStyle(theme.buttonForeground)
                } else {
                    Button("开始核对", action: beginMarking).buttonStyle(.borderedProminent).foregroundStyle(theme.buttonForeground)
                }
            }
            .padding(24).background(.bar)
        }
        .navigationTitle("做题")
    }
    private func move(to index: Int) {
        guard attempts.indices.contains(index) else { return }
        let attempt = attempts[index]
        save { try PracticeService.navigate(session, to: index, presenting: attempt, context: context) }
    }

    private func beginMarking() {
        save {
            session.phase = .marking
            do { try context.save() }
            catch { session.phase = .answering; throw error }
        }
    }
}

private struct MarkingView: View {
    @Environment(\.studyTheme) private var theme
    @Environment(\.modelContext) private var context
    @Bindable var session: PracticeSession
    let attempts: [Attempt]
    let save: (@escaping () throws -> Void) -> Void
    @State private var confirms = false

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 20) {
                ForEach(attempts) { attempt in
                    MarkingCard(attempt: attempt) { save { try context.save() } }
                }
                Button("确认判定结果") { confirms = true }
                    .buttonStyle(.borderedProminent).foregroundStyle(theme.buttonForeground).controlSize(.large)
                    .disabled(attempts.contains { $0.draftResult == nil })
                    .padding(.vertical, 20)
            }
            .frame(maxWidth: 850).padding(28).frame(maxWidth: .infinity)
        }
        .navigationTitle("核对答案")
        .confirmationDialog("确认后会更新复习安排", isPresented: $confirms, titleVisibility: .visible) {
            Button("确认并继续") { commit() }
        }
    }

    private func commit() {
        save {
            if context.hasChanges { try context.save() }
            do { try PracticeService.commitMarking(session: session, context: context) }
            catch { context.rollback(); throw error }
        }
    }
}

private struct MarkingCard: View {
    @Environment(\.studyTheme) private var theme
    @Bindable var attempt: Attempt
    let save: () -> Void
    @State private var showsExplanation = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(attempt.group?.title ?? "题目").font(.headline).foregroundStyle(.secondary)
            if let question = attempt.question {
                MarkdownView(text: question.promptMarkdown)
                Divider()
                Text("参考答案").font(.caption.bold()).foregroundStyle(.secondary)
                MarkdownView(text: question.answerMarkdown)
                if !question.explanationMarkdown.isEmpty {
                    DisclosureGroup("查看解析", isExpanded: $showsExplanation) { MarkdownView(text: question.explanationMarkdown).padding(.top, 8) }
                }
            }
            HStack {
                ForEach(AttemptResult.allCases, id: \.self) { result in
                    Button {
                        attempt.draftResult = result
                        save()
                    } label: {
                        Label(result.label, systemImage: result == attempt.draftResult ? "checkmark.circle.fill" : "circle")
                    }
                    .buttonStyle(.bordered)
                    .tint(tint(for: result))
                }
            }
            if attempt.draftResult == .wrong, let question = attempt.question {
                ChatGPTHelpButton(question: question)
            }
        }
        .padding(20).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    private func tint(for result: AttemptResult) -> Color {
        switch result {
        case .correct: theme.accent
        case .wrong: .orange
        case .excluded: .gray
        }
    }
}

private struct CorrectionView: View {
    @Environment(\.studyTheme) private var theme
    @Environment(\.modelContext) private var context
    @Bindable var session: PracticeSession
    @State private var errorMessage: String?

    private var current: SessionGroupProgress? {
        session.currentCorrectionProgress
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let progress = current, let group = progress.group {
                    Text(group.title).font(StudyAppearance.title)
                    switch progress.stage {
                    case .pendingReview:
                        Text("先看懂刚才的错误").font(.title2.bold())
                        ForEach(wrongAttempts(for: group)) { attempt in
                            if let question = attempt.question {
                                VStack(alignment: .leading, spacing: 10) {
                                    MarkdownView(text: question.promptMarkdown)
                                    Divider()
                                    MarkdownView(text: question.answerMarkdown)
                                    if !question.explanationMarkdown.isEmpty { MarkdownView(text: question.explanationMarkdown).foregroundStyle(.secondary) }
                                    ChatGPTHelpButton(question: question)
                                }.padding(18).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
                            }
                        }
                        Button("我已订正，做一道同类题") { prepare(progress) }.buttonStyle(.borderedProminent).foregroundStyle(theme.buttonForeground).controlSize(.large)
                    case .pendingFollowup:
                        if let attempt = openCorrectionAttempt(for: group), let question = attempt.question {
                            Text("订正跟进题").font(.title2.bold())
                            MarkdownView(text: question.promptMarkdown).font(.title3)
                            Label("请先在纸上完成，再查看答案。", systemImage: "doc.text") .foregroundStyle(.secondary)
                            Button("查看答案") { showAnswer(for: attempt, progress: progress) }
                                .buttonStyle(.borderedProminent).foregroundStyle(theme.buttonForeground)
                        }
                    case .awaitingGrade:
                        if let attempt = openCorrectionAttempt(for: group), let question = attempt.question {
                            MarkdownView(text: question.promptMarkdown)
                            Divider()
                            Text("参考答案").font(.caption.bold()).foregroundStyle(.secondary)
                            MarkdownView(text: question.answerMarkdown)
                            if !question.explanationMarkdown.isEmpty { MarkdownView(text: question.explanationMarkdown).foregroundStyle(.secondary) }
                            HStack {
                                Button("做对了") { grade(.correct, progress) }.buttonStyle(.borderedProminent).foregroundStyle(theme.buttonForeground)
                                Button("做错了") { grade(.wrong, progress) }.buttonStyle(.bordered).tint(.orange)
                                Button("题目有问题") { grade(.excluded, progress) }.buttonStyle(.bordered).tint(.gray)
                            }
                        }
                    default: EmptyView()
                    }
                } else {
                    ProgressView().task { session.phase = .summary; save() }
                }
            }
            .frame(maxWidth: 760, alignment: .leading).padding(32).frame(maxWidth: .infinity)
        }
        .navigationTitle("订正")
        .alert("订正遇到问题", isPresented: .constant(errorMessage != nil), presenting: errorMessage) { _ in Button("好") { errorMessage = nil } } message: { Text($0) }
    }

    private func showAnswer(for attempt: Attempt, progress: SessionGroupProgress) {
        let previousPresentation = attempt.presentedAt
        progress.stage = .awaitingGrade
        if attempt.presentedAt == nil { attempt.presentedAt = .now }
        do { try context.save() }
        catch {
            attempt.presentedAt = previousPresentation
            progress.stage = .pendingFollowup
            errorMessage = error.localizedDescription
        }
    }

    private func wrongAttempts(for group: ProblemGroup) -> [Attempt] {
        session.attempts.filter { $0.group?.id == group.id && $0.result == .wrong }.sorted { $0.orderIndex < $1.orderIndex }
    }
    private func openCorrectionAttempt(for group: ProblemGroup) -> Attempt? {
        session.attempts.filter { $0.group?.id == group.id && $0.context == .correction && $0.result == nil }.max { $0.orderIndex < $1.orderIndex }
    }
    private func prepare(_ progress: SessionGroupProgress) {
        do { _ = try PracticeService.makeCorrectionAttempt(for: progress, context: context) }
        catch { errorMessage = error.localizedDescription }
    }
    private func grade(_ result: AttemptResult, _ progress: SessionGroupProgress) {
        do { try PracticeService.gradeCorrection(result, progress: progress, context: context) }
        catch { errorMessage = error.localizedDescription }
    }
    private func save() { do { try context.save() } catch { errorMessage = error.localizedDescription } }
}

private struct ChatGPTHelpButton: View {
    let question: Question
    @State private var showsCopiedAlert = false

    var body: some View {
        Button {
            UIPasteboard.general.string = helpPrompt
            showsCopiedAlert = true
        } label: {
            Label("求助 ChatGPT", systemImage: "doc.on.clipboard")
        }
        .buttonStyle(.bordered)
        .accessibilityHint("复制这道题和逐步引导的提示词，供粘贴到 ChatGPT")
        .accessibilityIdentifier("lian.chatGPTHelp.\(question.id.uuidString)")
        .alert("已复制到剪贴板", isPresented: $showsCopiedAlert) {
            Button("好", role: .cancel) { }
        } message: {
            Text("题目和引导提示词已复制。请打开 ChatGPT，粘贴并发送，让孩子跟着提示一步步思考。")
        }
    }

    private var helpPrompt: String {
        """
        你是一位耐心、善于启发孩子的老师。下面是一道孩子做错的题，请直接和孩子对话，帮助孩子自己想明白并解出这道题。

        请遵守这些要求：
        1. 使用孩子容易理解的语言，语气温和，不责备；根据孩子的回答调整讲解难度。
        2. 每次只问一个小问题，然后停下来等待孩子回答，再决定下一步。不要一次列出所有问题或步骤。
        3. 先了解孩子对题意的理解和原来的想法，再逐步引导孩子找出已知条件、要求的问题和解题方法。
        4. 不要直接给出最终答案、完整解法，或替孩子完成关键计算。孩子卡住时，先给一点提示，仍不理解时再把问题拆小。
        5. 孩子答错时，帮助孩子检查思路，让孩子再试一次；答对时，简短肯定并请孩子说说理由。解出后，引导孩子检查结果，并用自己的话总结方法。
        6. 如果题目缺少图片、条件或有歧义，请先让孩子补充，不要猜测。

        现在请从一个帮助孩子理解题意的小问题开始。

        【原题】
        \(question.promptMarkdown)
        【原题结束】
        """
    }
}

private struct SummaryView: View {
    @Environment(\.dailyFlow) private var flow
    @Environment(\.studyTheme) private var theme
    let session: PracticeSession
    let finish: () -> Void
    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 72)).foregroundStyle(theme.accent)
            Text("这次练习完成了").font(StudyAppearance.title)
            let correct = session.attempts.filter { $0.result == .correct }.count
            let wrong = session.attempts.filter { $0.result == .wrong }.count
            Text("做对 \(correct) 道，做错 \(wrong) 道。后续题目会按掌握情况自动安排。")
                .foregroundStyle(.secondary).multilineTextAlignment(.center)
            if session.groupProgress.contains(where: { $0.stage == .needsExplanation }) {
                Label("有题型连续订正三次未通过，已放到“需要讲解”。", systemImage: "person.wave.2.fill").foregroundStyle(.orange)
            }
            if session.groupProgress.contains(where: { $0.stage == .materialShortage }) {
                Label("有题型缺少可用近似题，请补充题库。", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            Group {
                if let flow { DailyContinuationButton(flow: flow, action: finish) }
                else { Button("完成", action: finish) }
            }
            .buttonStyle(.borderedProminent).foregroundStyle(theme.buttonForeground).controlSize(.large)
        }
        .frame(maxWidth: 640).padding(40).navigationTitle("完成")
    }
}
