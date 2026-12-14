//
//  ExamView.swift
//  dinIslam
//
//  Created by Saydulayev on 20.10.25.
//

import SwiftUI

struct ExamView: View {
    @Bindable var viewModel: ExamViewModel
    let onExit: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @Environment(\.scenePhase) private var scenePhase
    private static let scrollTopID = "examScrollTop"
    @State private var showingStopAlert = false
    @State private var showingResult = false
    
    init(viewModel: ExamViewModel, onExit: @escaping () -> Void) {
        _viewModel = Bindable(viewModel)
        self.onExit = onExit
    }
    
    private var currentAnswer: ExamAnswer? {
        guard let question = viewModel.currentQuestion else { return nil }
        return viewModel.answers[question.id]
    }
    
    var body: some View {
        ZStack {
            AppBackground()
            
            switch viewModel.state {
            case .idle, .active(.loading):
                LoadingCardView()
            case .error:
                ExamErrorView(
                    message: viewModel.errorMessage,
                    onRetry: { Task { await viewModel.retake() } },
                    onExit: onExit
                )
            default:
                examContent
            }
        }
        .navigationTitle("exam.title".localized)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .navigationDestination(isPresented: $showingResult) {
            if let result = viewModel.examResult {
                ExamResultView(
                    result: result,
                    viewModel: viewModel,
                    onRetake: {
                        showingResult = false
                        Task { await viewModel.retake() }
                    },
                    onBackToMenu: {
                        showingResult = false
                        onExit()
                    }
                )
            }
        }
        .alert("exam.finish.title".localized, isPresented: $showingStopAlert) {
            Button("exam.finish.cancel".localized, role: .cancel) { }
            Button("exam.finish.confirm".localized, role: .destructive) {
                viewModel.finishExam()
                showingResult = true
            }
        } message: {
            Text("exam.finish.message".localized)
        }
        .onAppear {
            viewModel.advancesAutomatically = !voiceOverEnabled
            // Экран не гаснет во время экзамена: за минуту на длинном вопросе срабатывала автоблокировка,
            // а время вопроса шло дальше
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
        }
        // Звонок, уведомление, переход в другое приложение — пауза, а не потерянный вопрос
        .onChange(of: scenePhase) { _, phase in
            viewModel.setAppActive(phase == .active)
        }
        .onChange(of: voiceOverEnabled) { _, isEnabled in
            // VoiceOver выключили, пока ждали «Далее», — идём дальше сами
            if !isEnabled { viewModel.continueToNextQuestion() }
            viewModel.advancesAutomatically = !isEnabled
        }
        .onChange(of: viewModel.state) { _, newState in
            switch newState {
            case .completed:
                showingResult = true
            case .active(.timeUp):
                AccessibilityNotification.Announcement("exam.timeUp".localized).post()
            case .active(.skippedPrompt):
                let count = viewModel.skippedQuestionIndices.count
                AccessibilityNotification.Announcement(
                    "exam.skippedPrompt.title".localized(count: count, arguments: count)
                ).post()
            default:
                break
            }
        }
    }
    
    // MARK: - Exam Content
    private var examContent: some View {
        VStack(spacing: 0) {
            // Header with timer and progress
            ExamHeaderView(viewModel: viewModel)
            
            // Main content
            // Прокрутка вопроса не переходит на следующий вопрос и в пересдачу:
            // иначе длинный вопрос при крупном шрифте открывался бы с середины
            ScrollViewReader { scrollProxy in
                ScrollView {
                    VStack(spacing: DesignTokens.Spacing.xxl) {
                        if viewModel.state == .active(.paused) {
                            // На паузе вопрос скрыт: таймер стоит, отвечать нельзя
                            ExamPausedView(onResume: viewModel.resumeExam)
                        } else if viewModel.state == .active(.skippedPrompt) {
                            ExamSkippedPromptView(
                                skippedCount: viewModel.skippedQuestionIndices.count,
                                onReturn: viewModel.returnToSkipped,
                                onFinish: viewModel.finishExam
                            )
                        } else if let question = viewModel.currentQuestion {
                            VStack(spacing: DesignTokens.Spacing.lg) {
                                Text(question.text)
                                    .font(DesignTokens.Typography.h2)
                                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                                    .multilineTextAlignment(.center)
                                    .padding(DesignTokens.Spacing.xxl)
                                    .frame(maxWidth: .infinity)
                                    .glowBorder()
                                    .accessibilityAddTraits(.isHeader)
                            
                                // Category
                                if question.category != QuestionCategory.generalId {
                                    HStack {
                                        Label(
                                            QuestionCategory.displayName(for: question.category),
                                            systemImage: QuestionCategory.icon(for: question.category)
                                        )
                                        .font(DesignTokens.Typography.label)
                                        .foregroundStyle(DesignTokens.Colors.textSecondary)

                                        Spacer()
                                    }
                                    .padding(.horizontal, DesignTokens.Spacing.sm)
                                }
                            }
                        
                            if viewModel.state == .active(.timeUp) {
                                Label("exam.timeUp".localized, systemImage: "timer")
                                    .font(DesignTokens.Typography.secondarySemibold)
                                    .foregroundStyle(DesignTokens.Colors.error)
                                    .padding(.horizontal, DesignTokens.Spacing.lg)
                                    .padding(.vertical, DesignTokens.Spacing.sm)
                                    .background(
                                        Capsule()
                                            .fill(DesignTokens.Colors.error.opacity(0.15))
                                    )
                                    .transition(.opacity)
                            }
                        
                            // Answer options
                            VStack(spacing: DesignTokens.Spacing.md) {
                                ForEach(Array(question.answers.enumerated()), id: \.element.id) { index, answer in
                                    let isAnswered = viewModel.answers[question.id] != nil
                                    let isSelected = viewModel.answers[question.id]?.selectedAnswerIndex == index
                                
                                    AnswerButton(
                                        answer: answer,
                                        index: index,
                                        isSelected: isSelected,
                                        isCorrect: index == question.correctIndex,
                                        isAnswerSelected: isAnswered,
                                        action: {
                                            viewModel.selectAnswer(at: index)
                                        }
                                    )
                                }
                            }

                            // С VoiceOver вопрос не сменяется сам — переход по кнопке
                            if viewModel.isWaitingForNextQuestion {
                                Button(action: viewModel.continueToNextQuestion) {
                                    Label("quiz.next".localized, systemImage: "arrow.right")
                                        .font(DesignTokens.Typography.secondarySemibold)
                                }
                                .buttonStyle(DSButtonStyle())
                            }
                        }
                    }
                    .padding(DesignTokens.Spacing.xxl)
                    .id(Self.scrollTopID)
                }
                .onChange(of: currentAnswer) { _, answer in
                    guard let answer,
                          let selectedIndex = answer.selectedAnswerIndex,
                          let question = viewModel.currentQuestion,
                          question.id == answer.questionId else { return }
                    AnswerAnnouncement.post(for: question, selectedIndex: selectedIndex)
                }
                .onChange(of: viewModel.currentQuestion?.id) { _, _ in
                    scrollProxy.scrollTo(Self.scrollTopID, anchor: .top)
                }
                // Пересдача начинается с экрана результата: к его показу прокрутка уже сброшена
                .onChange(of: showingResult) { _, isShown in
                    if isShown { scrollProxy.scrollTo(Self.scrollTopID, anchor: .top) }
                }
            }
            
            // Fixed action buttons at the bottom (при выборе после последнего вопроса кнопки — в самом блоке)
            if viewModel.state != .active(.skippedPrompt) {
                actionBar
            }
        }
    }
    
    /// При крупном шрифте три кнопки в ряд не помещаются: ставим их друг под другом,
    /// а значок — рядом с текстом, чтобы панель занимала меньше высоты
    private var isStackedActionBar: Bool {
        dynamicTypeSize.isAccessibilitySize
    }
    
    private var actionBarLayout: AnyLayout {
        isStackedActionBar
            ? AnyLayout(VStackLayout(spacing: DesignTokens.Spacing.sm))
            : AnyLayout(HStackLayout(spacing: DesignTokens.Spacing.md))
    }
    
    private var actionLabelLayout: AnyLayout {
        isStackedActionBar
            ? AnyLayout(HStackLayout(spacing: DesignTokens.Spacing.sm))
            : AnyLayout(VStackLayout(spacing: DesignTokens.Spacing.xs))
    }
    
    private var actionBar: some View {
            VStack(spacing: 0) {
                Divider()
                    .overlay(DesignTokens.Colors.borderSubtle)
                
                actionBarLayout {
                    // Skip button
                    if viewModel.canSkipQuestion {
                        Button(action: {
                            viewModel.skipQuestion()
                        }) {
                            actionLabelLayout {
                                Image(systemName: "forward.fill")
                                    .font(.system(size: DesignTokens.Sizes.iconMedium))
                                Text("exam.skip".localized)
                                    .font(DesignTokens.Typography.label)
                            }
                        }
                        .buttonStyle(DSButtonStyle(role: .warning))
                        .disabled(!viewModel.canSkipCurrentQuestion)
                    }
                    
                    // Pause/Resume button
                    Button(action: {
                        // Пауза без подтверждения: она ничего не теряет, а пока открыт вопрос «Пауза?»,
                        // таймер шёл и мог перейти к следующему вопросу
                        if viewModel.state == .active(.paused) {
                            viewModel.resumeExam()
                        } else {
                            viewModel.pauseExam()
                        }
                    }) {
                        actionLabelLayout {
                            Image(systemName: viewModel.state == .active(.paused) ? "play.fill" : "pause.fill")
                                .font(.system(size: DesignTokens.Sizes.iconMedium))
                            Text(viewModel.state == .active(.paused) ? "exam.resume".localized : "exam.pause".localized)
                                .font(DesignTokens.Typography.label)
                        }
                    }
                    .buttonStyle(DSButtonStyle())
                    .disabled(viewModel.state != .active(.paused) && !viewModel.canPause)

                    // Finish button
                    Button(action: {
                        showingStopAlert = true
                    }) {
                        actionLabelLayout {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: DesignTokens.Sizes.iconMedium))
                            Text("quiz.finish".localized)
                                .font(DesignTokens.Typography.label)
                        }
                    }
                    .buttonStyle(DSButtonStyle(role: .success))
                }
                .padding(.horizontal, DesignTokens.Spacing.xxl)
                .padding(.vertical, DesignTokens.Spacing.lg)
                // Убираем фон, чтобы был виден градиент как на главном экране
            }
    }
}

// MARK: - Exam Header View
struct ExamHeaderView: View {
    let viewModel: ExamViewModel
    
    var body: some View {
        VStack(spacing: DesignTokens.Spacing.lg) {
            // Progress bar
            ProgressView(value: viewModel.progress)
                .progressViewStyle(LinearProgressViewStyle(tint: DesignTokens.Colors.iconBlue))
                .scaleEffect(x: 1, y: 2)
            
            HStack {
                // Question counter
                // Счётчик мельче текста вопроса, как в викторине
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
                    Text("\(viewModel.currentQuestionIndex + 1) / \(viewModel.questions.count)")
                        .font(DesignTokens.Typography.secondarySemibold)
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                    
                    if viewModel.isReturningToSkipped && viewModel.state != .active(.skippedPrompt) {
                        Text("exam.returningToSkipped".localized)
                            .font(DesignTokens.Typography.label)
                            .foregroundStyle(DesignTokens.Colors.iconOrange)
                    }
                }
                
                Spacer()
                
                // Timer (при выборе после последнего вопроса время не идёт)
                if viewModel.configuration.showTimer && viewModel.state != .active(.skippedPrompt) {
                    if let deadline = viewModel.questionDeadline {
                        // Кадры — ровно на смене секунды: отсчёт от момента окончания с шагом в секунду
                        TimelineView(.periodic(from: timerScheduleStart(deadline: deadline), by: 1)) { context in
                            timerLabel(at: context.date)
                        }
                    } else {
                        timerLabel(at: Date())
                    }
                }
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.xxl)
        .padding(.vertical, DesignTokens.Spacing.lg)
        // Убираем фон, чтобы был виден градиент как на главном экране
    }
    
    /// Начало расписания отстоит от момента окончания на целое число секунд и уже прошло
    private func timerScheduleStart(deadline: Date) -> Date {
        deadline.addingTimeInterval(-(viewModel.configuration.timePerQuestion.rounded(.up) + 1))
    }
    
    private func timerLabel(at date: Date) -> some View {
        let color = timerColor(viewModel.timerUrgency(at: date))
        return HStack(spacing: DesignTokens.Spacing.sm) {
            Image(systemName: viewModel.state == .active(.paused) ? "pause.fill" : "timer")
                .font(.system(size: DesignTokens.Sizes.iconSmall))
                .foregroundStyle(color)

            Text(viewModel.timeRemainingFormatted(at: date))
                .font(DesignTokens.Typography.secondarySemibold)
                .foregroundStyle(color)
                .monospacedDigit()
        }
        .padding(.horizontal, DesignTokens.Spacing.md)
        .padding(.vertical, DesignTokens.Spacing.sm)
        .background(
            RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.small)
                .fill(color.opacity(0.15))
        )
        // VoiceOver читает «осталось 28 секунд», а не «00:28»
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(timerAccessibilityLabel(at: date))
    }
    
    private func timerAccessibilityLabel(at date: Date) -> String {
        let seconds = viewModel.timeRemainingSeconds(at: date)
        let remaining = "exam.timer.accessibility".localized(count: seconds, arguments: seconds)
        guard viewModel.state == .active(.paused) else { return remaining }
        return "exam.pause".localized + ", " + remaining
    }
    
    private func timerColor(_ urgency: ExamTimerUrgency) -> Color {
        switch urgency {
        case .critical:
            return DesignTokens.Colors.error
        case .warning:
            return DesignTokens.Colors.warning
        case .normal:
            return DesignTokens.Colors.iconBlue
        }
    }
}


// MARK: - Exam Paused View
struct ExamPausedView: View {
    let onResume: () -> Void
    
    var body: some View {
        VStack(spacing: DesignTokens.Spacing.lg) {
            Image(systemName: "pause.circle.fill")
                .font(.system(size: DesignTokens.Sizes.iconDisplay))
                .foregroundStyle(DesignTokens.Colors.iconBlue)
                .accessibilityHidden(true)
            
            Text("exam.paused.title".localized)
                .font(DesignTokens.Typography.h2)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            
            Text("exam.paused.message".localized)
                .font(DesignTokens.Typography.bodyRegular)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .multilineTextAlignment(.center)
            
            Button(action: onResume) {
                Label("exam.resume".localized, systemImage: "play.fill")
                    .font(DesignTokens.Typography.secondarySemibold)
            }
            .buttonStyle(DSButtonStyle())
        }
        .padding(DesignTokens.Spacing.xxl)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.medium)
                .stroke(DesignTokens.Colors.iconPurpleLight.opacity(0.35), lineWidth: 1.5)
        )
    }
}

// MARK: - Exam Skipped Prompt View
/// Вопросы закончились, а пропущенные остались: вернуться к ним или завершить экзамен
struct ExamSkippedPromptView: View {
    let skippedCount: Int
    let onReturn: () -> Void
    let onFinish: () -> Void
    
    var body: some View {
        VStack(spacing: DesignTokens.Spacing.lg) {
            Image(systemName: "arrow.uturn.backward.circle.fill")
                .font(.system(size: DesignTokens.Sizes.iconDisplay))
                .foregroundStyle(DesignTokens.Colors.iconOrange)
                .accessibilityHidden(true)
            
            Text("exam.skippedPrompt.title".localized(count: skippedCount, arguments: skippedCount))
                .font(DesignTokens.Typography.h2)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            
            Text("exam.skippedPrompt.message".localized)
                .font(DesignTokens.Typography.bodyRegular)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            
            Button(action: onReturn) {
                Label("exam.skippedPrompt.return".localized, systemImage: "arrow.uturn.backward")
                    .font(DesignTokens.Typography.secondarySemibold)
            }
            .buttonStyle(DSButtonStyle(role: .warning))
            
            Button(action: onFinish) {
                Label("exam.skippedPrompt.finish".localized, systemImage: "checkmark.circle.fill")
                    .font(DesignTokens.Typography.secondarySemibold)
            }
            .buttonStyle(DSButtonStyle(role: .success))
        }
        .padding(DesignTokens.Spacing.xxl)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.medium)
                .stroke(DesignTokens.Colors.iconOrange.opacity(0.35), lineWidth: 1.5)
        )
    }
}

// MARK: - Exam Error View
struct ExamErrorView: View {
    let message: String?
    let onRetry: () -> Void
    let onExit: () -> Void
    
    var body: some View {
        VStack(spacing: DesignTokens.Spacing.xl) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.largeTitle)
                .foregroundStyle(DesignTokens.Colors.warning)
                .accessibilityHidden(true)
            
            VStack(spacing: DesignTokens.Spacing.sm) {
                Text("exam.error.title".localized)
                    .font(DesignTokens.Typography.h2)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                
                if let message, !message.isEmpty {
                    Text(message)
                        .font(DesignTokens.Typography.bodyRegular)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .multilineTextAlignment(.center)
                }
            }
            
            VStack(spacing: DesignTokens.Spacing.md) {
                Button(action: onRetry) {
                    Label("exam.error.retry".localized, systemImage: "arrow.clockwise")
                        .font(DesignTokens.Typography.secondarySemibold)
                }
                .buttonStyle(DSButtonStyle())
                
                Button(action: onExit) {
                    Label("result.backToStart".localized, systemImage: "house.fill")
                        .font(DesignTokens.Typography.secondarySemibold)
                        .frame(maxWidth: .infinity)
                        .frame(height: 56)
                }
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
        }
        .padding(DesignTokens.Spacing.xxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

#Preview {
    ExamView(viewModel: ExamViewModel(
        examUseCase: ExamUseCase(
            questionsRepository: EnhancedQuestionsRepository(),
            examStatisticsManager: ExamStatisticsManager()
        ),
        examStatisticsManager: ExamStatisticsManager(),
        statisticsRecorder: DefaultQuizStatisticsRecorder(statsManager: StatsManager()),
        achievementChecker: DefaultQuizAchievementChecker(
            achievementManager: AchievementManager()
        ),
        settingsManager: SettingsManager()
    ), onExit: {})
}

