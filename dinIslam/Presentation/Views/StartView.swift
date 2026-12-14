//
//  StartView.swift
//  dinIslam
//
//  Created by Saydulayev on 20.10.25.
//

import Combine
import SwiftUI
import Observation
#if os(iOS)
import UIKit
#endif

enum StartRoute: Hashable {
    case quiz
    case result(ResultSnapshot)
    case achievements
    case settings
    case profile
    case exam
    case examHistory
    case topics
    case bookmarks
    case mistakes
    case bankCompletion(totalQuestions: Int)
    
    struct ResultSnapshot: Hashable {
        let totalQuestions: Int
        let correctAnswers: Int
        let percentage: Double
        let timeSpent: Double
        let plannedQuestions: Int?
        let report: SessionReport?
        /// Какой была сессия: «Продолжить» после викторины по теме продолжает ту же тему
        let kind: QuizSessionKind
        
        init(from result: QuizResult, report: SessionReport? = nil, kind: QuizSessionKind = .standard) {
            totalQuestions = result.totalQuestions
            correctAnswers = result.correctAnswers
            percentage = result.percentage
            timeSpent = result.timeSpent
            plannedQuestions = result.plannedQuestions
            self.report = report
            self.kind = kind
        }
        
        func makeQuizResult() -> QuizResult {
            QuizResult(
                totalQuestions: totalQuestions,
                correctAnswers: correctAnswers,
                percentage: percentage,
                timeSpent: timeSpent,
                plannedQuestions: plannedQuestions
            )
        }
    }
}

struct StartView: View {
    @State private var model: StartViewModel
    @Environment(\.scenePhase) private var scenePhase
    
    init(model: StartViewModel) {
        _model = State(initialValue: model)
    }
    
    init(
        quizUseCase: QuizUseCaseProtocol,
        statsManager: StatsManager,
        settingsManager: SettingsManager,
        profileManager: ProfileManager,
        examUseCase: ExamUseCaseProtocol,
        examStatisticsManager: ExamStatisticsManager,
        questionsRepository: EnhancedQuestionsRepositoryProtocol,
        achievementManager: AchievementManager,
        questionPoolProgressManager: QuestionPoolProgressManaging
    ) {
        let quizViewModel = QuizViewModel(
            quizUseCase: quizUseCase,
            statsManager: statsManager,
            settingsManager: settingsManager,
            achievementManager: achievementManager
        )
        let questionsPreloading = DefaultQuestionsPreloadingService(
            questionsRepository: questionsRepository
        )
        _model = State(
            initialValue: StartViewModel(
                quizViewModel: quizViewModel,
                statsManager: statsManager,
                settingsManager: settingsManager,
                profileManager: profileManager,
                examUseCase: examUseCase,
                examStatisticsManager: examStatisticsManager,
                achievementManager: achievementManager,
                questionsPreloading: questionsPreloading,
                questionPoolProgressManager: questionPoolProgressManager,
                quizUseCase: quizUseCase
            )
        )
    }
    
    var body: some View {
        navigationContent(bindingModel: $model)
            .id(model.settingsManager.settings.language)
    }

    private func navigationContent(bindingModel: Binding<StartViewModel>) -> some View {
        let model = bindingModel.wrappedValue
        return NavigationStack(path: bindingModel.navigationPath) {
            ZStack {
                AppBackground()
                
                GeometryReader { proxy in
                    ScrollView {
                        VStack(spacing: DesignTokens.Spacing.xxl) {
                            heroSection(model: model)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, DesignTokens.Spacing.xxxl)
                            summarySection(model: model)
                                .padding(.horizontal, DesignTokens.Spacing.xxl)
                        }
                        .padding(.bottom, DesignTokens.Spacing.xxxl)
                        .frame(minHeight: proxy.size.height, alignment: .bottom)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
            }
            .navigationDestination(for: StartRoute.self) { route in
                @Bindable var quizViewModel = model.quizViewModel
                switch route {
                case .quiz:
                    QuizView(viewModel: quizViewModel)
                case .result(let snapshot):
                    ResultView(
                        result: snapshot.makeQuizResult(),
                        newAchievements: quizViewModel.newAchievements,
                        onPlayAgain: {
                            model.playAgain(after: snapshot.kind)
                        },
                        onBackToStart: {
                            model.resetQuiz()
                        },
                        onAchievementsCleared: {
                            model.clearNewAchievements()
                        },
                        report: snapshot.report,
                        sessionKind: snapshot.kind,
                        onRepeatMistakes: { mistakeIds in
                            model.startReview(scope: .questions(Set(mistakeIds)))
                        }
                    )
                case .achievements:
                    AchievementsView(examStatisticsManager: model.examStatisticsManager)
                case .settings:
                    SettingsViewWithDependencies(settingsManager: model.settingsManager)
                case .profile:
                    UnifiedProfileView(
                        statsManager: model.statsManager,
                        examStatisticsManager: model.examStatisticsManager,
                        onStartMistakesReview: {
                            model.startReview(scope: .all)
                        },
                        onShowExamHistory: {
                            model.showExamHistory()
                        },
                        onStartTopicQuiz: { category in
                            model.startTopicQuiz(category)
                        },
                        onShowBookmarks: {
                            model.showBookmarks()
                        },
                        onShowMistakes: {
                            model.showMistakes()
                        },
                        onStartBookmarksQuiz: {
                            model.startBookmarksQuiz()
                        }
                    )
                case .exam:
                    if let examViewModel = model.examViewModel {
                        ExamView(viewModel: examViewModel) {
                            model.finishExamSession()
                        }
                    }
                case .examHistory:
                    ExamHistoryView(examStatisticsManager: model.examStatisticsManager)
                case .topics:
                    TopicsView(
                        statsManager: model.statsManager,
                        loadTopics: {
                            try await model.topicsProgress()
                        },
                        onSelectTopic: { category in
                            model.startTopicQuiz(category)
                        }
                    )
                case .bookmarks:
                    BookmarksView(
                        statsManager: model.statsManager,
                        loadQuestions: {
                            try await model.loadAllQuestions()
                        },
                        onStartQuiz: {
                            model.startBookmarksQuiz()
                        }
                    )
                case .mistakes:
                    MistakesListView(
                        statsManager: model.statsManager,
                        loadQuestions: {
                            try await model.loadAllQuestions()
                        },
                        onStartReview: {
                            model.startReview(scope: .all)
                        }
                    )
                case .bankCompletion(let totalQuestions):
                    BankCompletionView(
                        totalQuestions: totalQuestions,
                        onStartOver: {
                            model.resetQuestionPool()
                            model.resetQuiz()
                        },
                        onStartReview: {
                            model.enableReviewMode()
                            model.resetQuiz()
                            model.startQuiz()
                        }
                    )
                }
            }
            .sheet(isPresented: bindingModel.showingExamSettings) {
                ExamSettingsView { configuration in
                    model.startExam(with: configuration)
                }
                .environment(\.settingsManager, model.settingsManager)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button(action: {
                            model.showProfile()
                        }) {
                            Label("start.menu.profile".localized, systemImage: "person.crop.circle")
                        }
                        
                        Divider()
                        
                        Button(action: {
                            model.showAchievements()
                        }) {
                            Label("start.menu.achievements".localized, systemImage: "trophy.fill")
                        }
                        
                        Divider()
                        
                        Button(action: {
                            model.showSettings()
                        }) {
                            Label("start.menu.settings".localized, systemImage: "gearshape.fill")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .foregroundStyle(DesignTokens.Colors.textPrimary)
                    }
                    .accessibilityLabel("accessibility.menu".localized)
                }
            }
            .alert(
                "error.title".localized,
                isPresented: Binding(
                    get: { model.quizViewModel.errorMessage != nil },
                    set: { newValue in
                        if !newValue {
                            model.quizViewModel.errorMessage = nil
                        }
                    }
                )
            ) {
                Button("error.ok".localized) {
                    model.quizViewModel.errorMessage = nil
                }
            } message: {
                Text(model.quizViewModel.errorMessage ?? "")
            }
            .onAppear {
                model.onAppear()
            }
        }
        .onDisappear {
            model.onDisappear()
        }
        .onChange(of: model.settingsManager.settings.language) { _, _ in
            model.onLanguageChange()
        }
        .onChange(of: model.quizViewModel.state) { _, newValue in
            model.onQuizStateChange(newValue)
        }
        // Серия, цель дня и повторение зависят от даты: пересчитываем при возврате в приложение и в полночь
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                model.statsManager.refreshCurrentDate()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
            model.statsManager.refreshCurrentDate()
        }
        .onOpenURL { url in
            model.openWidgetLink(url)
        }
    }
    
    // MARK: - View Sections
    private func heroSection(model: StartViewModel) -> some View {
        VStack(spacing: DesignTokens.Spacing.lg) {
            // Используем новый оптимизированный компонент логотипа
            LogoView(glowIntensity: model.logoGlowIntensity)
            
            VStack(spacing: DesignTokens.Spacing.sm) {
                LocalizedText("app.name")
                    .font(DesignTokens.Typography.h1)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                
                LocalizedText("start.description")
                    .font(DesignTokens.Typography.bodyRegular)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, DesignTokens.Spacing.xl)
            }
        }
    }
    
    private func summarySection(model: StartViewModel) -> some View {
        VStack(spacing: DesignTokens.Spacing.xl) {
            statsCard(model: model)
            
            Divider()
                .overlay(Color.white.opacity(0.1))
            
            actionsSection(model: model)
        }
        .padding(DesignTokens.Spacing.xxl)
        .glowBorder(cornerRadius: DesignTokens.CornerRadius.xlarge)
    }
    
    private func statsCard(model: StartViewModel) -> some View {
        HStack(spacing: DesignTokens.Spacing.md) {
            streakTile(model: model)
            averageScoreTile(model: model)
        }
        // Обе плитки по высоте более высокой — при крупном шрифте рамки остаются ровными
        .fixedSize(horizontal: false, vertical: true)
    }
    
    private func streakTile(model: StartViewModel) -> some View {
        let streak = model.statsManager.dayStreak
        let isActiveToday = model.statsManager.isActiveToday
        let isHeldByFreeze = !isActiveToday && model.statsManager.isStreakHeldByFreeze
        let caption: String
        if isActiveToday {
            caption = "start.streak.activeToday".localized
        } else if isHeldByFreeze {
            // Вчера пропущен день: показывается, пока сегодня не позанимались
            caption = "start.streak.frozen".localized
        } else if streak > 0 {
            caption = "start.streak.keepGoing".localized
        } else {
            caption = "start.streak.start".localized
        }
        
        return VStack(spacing: DesignTokens.Spacing.xs) {
            HStack(spacing: DesignTokens.Spacing.xs) {
                Image(systemName: "flame.fill")
                    .foregroundStyle(streak > 0 ? DesignTokens.Colors.iconOrange : DesignTokens.Colors.textTertiary)
                Text("\(streak)")
                    .font(DesignTokens.Typography.h1)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
            }
            Text("streak.days".localized(count: streak))
                .font(DesignTokens.Typography.label)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            Text(caption)
                .font(DesignTokens.Typography.label)
                .foregroundStyle(captionColor(isActiveToday: isActiveToday, isHeldByFreeze: isHeldByFreeze))
                .multilineTextAlignment(.center)
        }
        .padding(DesignTokens.Spacing.md)
        .frame(maxWidth: .infinity, minHeight: 96, maxHeight: .infinity)
        .cardStyle(fillColor: Color.white.opacity(0.04), borderColor: Color.white.opacity(0.08), shadowColor: .clear)
        .accessibilityElement(children: .combine)
    }
    
    private func captionColor(isActiveToday: Bool, isHeldByFreeze: Bool) -> Color {
        if isActiveToday {
            return DesignTokens.Colors.statusGreen
        }
        return isHeldByFreeze ? DesignTokens.Colors.iconBlueLight : DesignTokens.Colors.textTertiary
    }
    
    private func averageScoreTile(model: StartViewModel) -> some View {
        let hasGames = model.statsManager.hasRecentGames()
        return VStack(spacing: DesignTokens.Spacing.xs) {
            Text(hasGames ? model.statsManager.getAverageRecentScore().displayScore : "—")
                .font(DesignTokens.Typography.h1)
                .foregroundStyle(hasGames ? DesignTokens.Colors.iconBlueLight : DesignTokens.Colors.textTertiary)
            LocalizedText(hasGames ? "start.averageScore" : "start.noGamesYet")
                .font(DesignTokens.Typography.label)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            if hasGames {
                Text("start.basedOnGames".localized(count: model.statsManager.getRecentGamesCount(), arguments: model.statsManager.getRecentGamesCount()))
                    .font(DesignTokens.Typography.label)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
            }
        }
        .padding(DesignTokens.Spacing.md)
        .frame(maxWidth: .infinity, minHeight: 96, maxHeight: .infinity)
        .cardStyle(fillColor: Color.white.opacity(0.04), borderColor: Color.white.opacity(0.08), shadowColor: .clear)
        .accessibilityElement(children: .combine)
    }
    
    private func actionsSection(model: StartViewModel) -> some View {
        VStack(spacing: DesignTokens.Spacing.md) {
            dailyButton(model: model)
            if model.statsManager.dueReviewCount > 0 {
                reviewButton(model: model)
            }
            quizButton(model: model)
            topicsButton(model: model)
            examButton(model: model)
        }
    }
    
    private func dailyButton(model: StartViewModel) -> some View {
        let isCompleted = model.statsManager.isDailyGoalCompletedToday
        return GradientActionButton(
            icon: isCompleted ? "checkmark.circle.fill" : "sun.max.fill",
            title: "start.daily.title".localized,
            subtitle: (isCompleted ? "start.daily.completed" : "start.daily.subtitle").localized(arguments: DailyProgress.dailyGoalQuestions),
            gradient: [DesignTokens.Colors.greenGradientStart, DesignTokens.Colors.greenGradientEnd],
            isLoading: model.quizViewModel.isLoading && model.quizViewModel.sessionKind == .daily
        ) {
            model.startDailyPractice()
        }
        .disabled(model.quizViewModel.isLoading)
    }
    
    private func reviewButton(model: StartViewModel) -> some View {
        GradientActionButton(
            icon: "arrow.triangle.2.circlepath",
            title: "start.review.title".localized,
            subtitle: "start.review.subtitle".localized,
            badge: "\(model.statsManager.dueReviewCount)",
            gradient: [DesignTokens.Colors.amberGradientStart, DesignTokens.Colors.amberGradientEnd],
            isLoading: model.quizViewModel.isLoading && model.quizViewModel.sessionKind == .review
        ) {
            model.startReview(scope: .due)
        }
        .disabled(model.quizViewModel.isLoading)
    }
    
    private func quizButton(model: StartViewModel) -> some View {
        GradientActionButton(
            icon: "play.fill",
            title: "start.begin".localized,
            subtitle: "start.quiz.subtitle".localized(arguments: QuizUseCase.standardSessionSize),
            gradient: [DesignTokens.Colors.quizButtonGradientStart, DesignTokens.Colors.quizButtonGradientEnd],
            isLoading: model.quizViewModel.isLoading && model.quizViewModel.sessionKind == .standard
        ) {
            model.startQuiz()
        }
        .disabled(model.quizViewModel.isLoading)
    }
    
    private func topicsButton(model: StartViewModel) -> some View {
        GradientActionButton(
            icon: "square.grid.2x2.fill",
            title: "start.topics.title".localized,
            subtitle: "start.topics.subtitle".localized(arguments: QuizUseCase.topicSessionSize),
            gradient: [DesignTokens.Colors.purpleGradientStart, DesignTokens.Colors.purpleGradientEnd]
        ) {
            model.showTopics()
        }
        .disabled(model.quizViewModel.isLoading)
    }
    
    private func examButton(model: StartViewModel) -> some View {
        GradientActionButton(
            icon: "timer",
            title: "start.examMode".localized,
            gradient: [DesignTokens.Colors.examButtonGradientStart, DesignTokens.Colors.examButtonGradientEnd]
        ) {
            model.showingExamSettings = true
        }
    }
    
}

#Preview {
    let statsManager = StatsManager()
    let settingsManager = SettingsManager()
    let examStatsManager = ExamStatisticsManager()
    let adaptiveEngine = AdaptiveLearningEngine()
    let achievementManager = AchievementManager(
        localizationProvider: LocalizationManager()
    )
    let profileManager = ProfileManager(
        statsManager: statsManager,
        examStatisticsManager: examStatsManager,
        achievementManager: achievementManager
    )
    let adaptiveStrategy = AdaptiveQuestionSelectionStrategy(adaptiveEngine: adaptiveEngine)
    let fallbackStrategy = FallbackQuestionSelectionStrategy()
    let questionPoolProgressManager = DefaultQuestionPoolProgressManager()
    let questionsRepository = EnhancedQuestionsRepository()
    let quizUseCase = QuizUseCase(
        questionsRepository: questionsRepository,
        topicStatsProvider: statsManager,
        questionSelectionStrategy: adaptiveStrategy,
        fallbackStrategy: fallbackStrategy,
        questionPoolProgressManager: questionPoolProgressManager
    )
    let examUseCase = ExamUseCase(
        questionsRepository: questionsRepository,
        examStatisticsManager: examStatsManager
    )

    StartView(
        quizUseCase: quizUseCase,
        statsManager: statsManager,
        settingsManager: settingsManager,
        profileManager: profileManager,
        examUseCase: examUseCase,
        examStatisticsManager: examStatsManager,
        questionsRepository: questionsRepository,
        achievementManager: achievementManager,
        questionPoolProgressManager: questionPoolProgressManager
    )
    .environment(\.settingsManager, settingsManager)
    .environment(\.statsManager, statsManager)
    .environment(\.profileManager, profileManager)
    .environment(\.achievementManager, achievementManager)
}

