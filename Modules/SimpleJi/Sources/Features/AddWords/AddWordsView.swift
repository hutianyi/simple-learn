import CoreData
import SwiftUI
import StudyShell

struct AddWordsView: View {
    private enum Mode: String, CaseIterable, Identifiable {
        case single = "单个添加"
        case batch = "批量导入"

        var id: String { rawValue }
    }

    private enum Field {
        case singleEnglish
        case singleChinese
        case batch
    }

    @StateObject private var viewModel = AddWordsViewModel()
    @State private var mode: Mode = .batch
    @FocusState private var focusedField: Field?
    @State private var isShowingResultAlert = false
    @State private var isShowingErrorAlert = false
    private let repository: VocabularyRepository

    init(container: NSPersistentContainer) {
        repository = VocabularyRepository(container: container)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Picker("添加方式", selection: $mode) {
                    ForEach(Mode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                if mode == .single {
                    singleForm
                } else {
                    batchForm
                }
            }
            .frame(maxWidth: 760)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: mode) { _, _ in focusedField = nil }
        .background(AppPalette.background.ignoresSafeArea())
        .navigationTitle("添加单词")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if focusedField != nil {
                    Button("收起键盘") { focusedField = nil }
                        .accessibilityIdentifier("addWords.dismissKeyboard")
                }
            }
        }
        .alert("导入完成", isPresented: $isShowingResultAlert, presenting: viewModel.resultMessage) { _ in
            Button("好", role: .cancel) {}
        } message: { message in
            Text(message)
        }
        .alert("无法完成", isPresented: $isShowingErrorAlert, presenting: viewModel.errorMessage) { _ in
            Button("好", role: .cancel) {}
        } message: { message in
            Text(message)
        }
        .onChange(of: viewModel.resultMessage) { _, message in
            isShowingResultAlert = message != nil
        }
        .onChange(of: isShowingResultAlert) { _, isPresented in
            if !isPresented, viewModel.resultMessage != nil {
                viewModel.resultMessage = nil
            }
        }
        .onChange(of: viewModel.errorMessage) { _, message in
            isShowingErrorAlert = message != nil
        }
        .onChange(of: isShowingErrorAlert) { _, isPresented in
            if !isPresented, viewModel.errorMessage != nil {
                viewModel.errorMessage = nil
            }
        }
    }

    private var singleForm: some View {
        VStack(alignment: .leading, spacing: 18) {
            fieldLabel("英文")
            TextField("例如：apple", text: $viewModel.singleEnglish)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .textFieldStyle(.roundedBorder)
                .font(.title3)
                .focused($focusedField, equals: .singleEnglish)
                .accessibilityIdentifier("addWords.english")

            fieldLabel("中文")
            TextField("例如：n.苹果", text: $viewModel.singleChinese)
                .textFieldStyle(.roundedBorder)
                .font(.title3)
                .focused($focusedField, equals: .singleChinese)
                .accessibilityIdentifier("addWords.chinese")

            Button {
                focusedField = nil
                Task { await viewModel.addSingle(using: repository) }
            } label: {
                if viewModel.isWorking {
                    ProgressView().tint(StudyTheme.ji.buttonForeground)
                } else {
                    Text("添加")
                }
            }
            .buttonStyle(LargePrimaryButtonStyle())
            .accessibilityIdentifier("addWords.add")
            .disabled(
                viewModel.isWorking
                    || viewModel.singleEnglish.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || viewModel.singleChinese.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            )
        }
        .padding(22)
        .background(AppPalette.surface)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var batchForm: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Text("粘贴 Markdown 或纯文本总词库")
                    .font(.headline)
                Spacer(minLength: 8)
                PasteButton(payloadType: String.self) { values in
                    let pasted = values.joined(separator: "\n")
                    guard !pasted.isEmpty else { return }
                    focusedField = nil
                    viewModel.batchText = pasted
                }
                .buttonBorderShape(.capsule)
                .disabled(viewModel.isWorking)
                .accessibilityIdentifier("addWords.paste")

                if !viewModel.batchText.isEmpty {
                    Button("清空") {
                        focusedField = nil
                        viewModel.batchText = ""
                    }
                    .buttonStyle(.bordered)
                    .disabled(viewModel.isWorking)
                    .accessibilityIdentifier("addWords.clear")
                }
            }

            TextEditor(text: $viewModel.batchText)
                .font(.body.monospaced())
                .focused($focusedField, equals: .batch)
                .scrollContentBackground(.hidden)
                .frame(height: 260)
                .padding(10)
                .background(AppPalette.surface)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(alignment: .topLeading) {
                    if viewModel.batchText.isEmpty {
                        Text("点击右上角“粘贴”，或在此粘贴词表……")
                            .font(.body)
                            .foregroundStyle(AppPalette.textSecondary)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 18)
                            .allowsHitTesting(false)
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(AppPalette.textSecondary.opacity(0.22))
                )
                .accessibilityIdentifier("addWords.batchText")

            Text("支持标题、项目符号、Tab、空格、短横线，以及 ice cream 冰淇淋这类词组。可录入 conversation n.对话，词性随释义显示，不参与英文默写。分析前不会写入数据库。")
                .font(.footnote)
                .foregroundStyle(AppPalette.textSecondary)

            Button {
                focusedField = nil
                Task { await viewModel.analyzeBatch(using: repository.analyze) }
            } label: {
                if viewModel.isWorking {
                    ProgressView().tint(StudyTheme.ji.buttonForeground)
                } else {
                    Text("分析")
                }
            }
            .buttonStyle(LargePrimaryButtonStyle())
            .accessibilityIdentifier("addWords.analyze")
            .disabled(viewModel.isWorking || viewModel.batchText.isEmpty)

            if let analysis = viewModel.analysis {
                analysisView(analysis)
            }
        }
    }

    private func analysisView(_ analysis: ImportAnalysis) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("分析结果")
                .font(.title3.weight(.bold))

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), spacing: 10)], spacing: 10) {
                summaryTile("扫描", value: analysis.totalLineCount, tint: AppPalette.textSecondary)
                summaryTile("识别", value: analysis.recognizedCount, tint: AppPalette.accent)
                summaryTile("新增", value: analysis.additions.count, tint: .green)
                summaryTile("已存在", value: analysis.existing.count, tint: .secondary)
                summaryTile("冲突", value: analysis.conflicts.count, tint: .orange)
                summaryTile("无法识别", value: analysis.unrecognized.count, tint: .red)
            }

            if !analysis.additions.isEmpty {
                DisclosureGroup("查看新增（\(analysis.additions.count)）") {
                    entryRows(analysis.additions)
                }
            }

            if !analysis.conflicts.isEmpty || !analysis.unrecognized.isEmpty {
                DisclosureGroup("查看问题（\(analysis.conflicts.count + analysis.unrecognized.count)）") {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(analysis.conflicts) { conflict in
                            VStack(alignment: .leading, spacing: 3) {
                                Text("第 \(conflict.incoming.lineNumber) 行：\(conflict.incoming.english)")
                                    .font(.subheadline.weight(.semibold))
                                Text("已有：\(conflict.existingChinese)；导入：\(conflict.incoming.chinese)")
                                    .font(.footnote)
                                    .foregroundStyle(.orange)
                            }
                        }
                        ForEach(analysis.unrecognized) { issue in
                            VStack(alignment: .leading, spacing: 3) {
                                Text("第 \(issue.lineNumber) 行：\(issue.text)")
                                    .font(.subheadline.weight(.semibold))
                                Text(issue.reason)
                                    .font(.footnote)
                                    .foregroundStyle(.red)
                            }
                        }
                    }
                    .padding(.top, 8)
                }
            }

            Button {
                focusedField = nil
                Task { await viewModel.importAnalyzedAdditions(using: repository) }
            } label: {
                Text("导入 \(analysis.additions.count) 个新单词")
            }
            .buttonStyle(LargePrimaryButtonStyle())
            .disabled(viewModel.isWorking || !analysis.canImport)
        }
        .padding(20)
        .background(AppPalette.surface)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func entryRows(_ entries: [ParsedVocabularyEntry]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(entries) { entry in
                HStack(alignment: .firstTextBaseline) {
                    Text(entry.english).fontWeight(.semibold)
                    Spacer(minLength: 12)
                    Text(entry.chinese).foregroundStyle(AppPalette.textSecondary)
                }
                .padding(.vertical, 2)
            }
        }
        .padding(.top, 8)
    }

    private func summaryTile(_ title: String, value: Int, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(AppPalette.textSecondary)
            Text("\(value)")
                .font(.title2.weight(.bold).monospacedDigit())
                .foregroundStyle(tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(AppPalette.background)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func fieldLabel(_ value: String) -> some View {
        Text(value).font(.headline)
    }
}
