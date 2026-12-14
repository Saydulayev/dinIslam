//
//  UnifiedProfileView.swift
//  dinIslam
//
//  Created by Saydulayev on 13.11.25.
//

import PhotosUI
import SwiftUI

struct UnifiedProfileView: View {
    @Environment(\.profileManager) private var profileManager
    @Environment(\.settingsManager) private var settingsManager
    @Environment(\.remoteQuestionsService) private var remoteService: EnhancedRemoteQuestionsService
    @Bindable var statsManager: StatsManager
    let examStatisticsManager: ExamStatisticsManager
    /// Повторение ошибок идёт в общем потоке викторины (StartViewModel.startReview)
    let onStartMistakesReview: () -> Void
    let onShowExamHistory: () -> Void
    let onStartTopicQuiz: (QuestionCategory) -> Void
    let onShowBookmarks: () -> Void
    let onShowMistakes: () -> Void
    let onStartBookmarksQuiz: () -> Void
    
    @State private var avatarPickerItem: PhotosPickerItem?
    @State private var showResetConfirmation = false
    @State private var isResettingProfile = false
    /// nil, пока количество вопросов загружается
    @State private var questionIds: Set<String>?
    @State private var statsRefreshTrigger: Int = 0
    @State private var isEditingDisplayName = false
    @State private var editingDisplayName = ""
    
    // Task cancellation
    @State private var updateTask: Task<Void, Never>?
    @State private var syncTask: Task<Void, Never>?
    @State private var loadQuestionsTask: Task<Void, Never>?
    
    init(
        statsManager: StatsManager,
        examStatisticsManager: ExamStatisticsManager,
        onStartMistakesReview: @escaping () -> Void,
        onShowExamHistory: @escaping () -> Void,
        onStartTopicQuiz: @escaping (QuestionCategory) -> Void,
        onShowBookmarks: @escaping () -> Void,
        onShowMistakes: @escaping () -> Void,
        onStartBookmarksQuiz: @escaping () -> Void
    ) {
        self._statsManager = Bindable(statsManager)
        self.examStatisticsManager = examStatisticsManager
        self.onStartMistakesReview = onStartMistakesReview
        self.onShowExamHistory = onShowExamHistory
        self.onStartTopicQuiz = onStartTopicQuiz
        self.onShowBookmarks = onShowBookmarks
        self.onShowMistakes = onShowMistakes
        self.onStartBookmarksQuiz = onStartBookmarksQuiz
    }
    
    var body: some View {
        @Bindable var manager = profileManager
        
        ZStack {
            AppBackground()
            
            ScrollView {
                VStack(spacing: DesignTokens.Spacing.xxxl) {
                    // Profile Card
                    ProfileCardView(
                        manager: manager,
                        avatarPickerItem: $avatarPickerItem,
                        isEditingDisplayName: $isEditingDisplayName,
                        editingDisplayName: $editingDisplayName,
                        hasAvatar: ProfileViewHelpers.avatarExists(for: manager)
                    )
                    
                    // Stats Section
                    ProfileStatsSectionView(
                        manager: manager,
                        statsManager: statsManager,
                        questionIds: questionIds,
                        isResettingProfile: isResettingProfile,
                        statsRefreshTrigger: statsRefreshTrigger
                    )
                    
                    // Knowledge by topic
                    ProfileKnowledgeSectionView(
                        statsManager: statsManager,
                        onStartTopicQuiz: onStartTopicQuiz
                    )
                    
                    // Wrong Questions Section
                    if !statsManager.stats.wrongQuestionIds.isEmpty {
                        ProfileWrongQuestionsSectionView(
                            statsManager: statsManager,
                            onStartMistakesReview: onStartMistakesReview,
                            onShowMistakes: onShowMistakes
                        )
                    }
                    
                    if !statsManager.bookmarks.isEmpty {
                        ProfileBookmarksSectionView(
                            statsManager: statsManager,
                            onShowBookmarks: onShowBookmarks,
                            onStartBookmarksQuiz: onStartBookmarksQuiz
                        )
                    }
                    
                    // Exams
                    if examStatisticsManager.statistics.totalExamsCompleted > 0 {
                        ProfileExamSectionView(
                            statistics: examStatisticsManager.statistics,
                            onShowHistory: onShowExamHistory
                        )
                    }
                    
                    // Sync Section
                    ProfileSyncSectionView(
                        manager: manager,
                        isResettingProfile: isResettingProfile,
                        onSyncQuestions: syncQuestions,
                        onCheckForUpdates: checkForUpdates
                    )
                    
                    // Разрушительное действие — внизу экрана, а не в верхней панели
                    MinimalButton(
                        icon: "arrow.counterclockwise",
                        title: "stats.reset".localized,
                        role: .destructive
                    ) {
                        showResetConfirmation = true
                    }
                    .disabled(isResettingProfile || manager.isLoading)
                }
                .padding(.horizontal, DesignTokens.Spacing.xxl)
                .padding(.top, DesignTokens.Spacing.lg)
                .padding(.bottom, DesignTokens.Spacing.xxxl)
            }
        }
        .navigationTitle("profile.title".localized)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .onAppear {
            manager.validateAvatar()
            loadQuestionIds()
            // Инициализируем editingDisplayName текущим значением
            if !isEditingDisplayName {
                let name = manager.editableDisplayName
                editingDisplayName = String(name.prefix(DesignTokens.Limits.maxDisplayNameLength))
            }
        }
        .onDisappear {
            // Cancel all pending tasks when view disappears
            updateTask?.cancel()
            syncTask?.cancel()
            loadQuestionsTask?.cancel()
        }
        .alert("profile.sync.reset.title".localized, isPresented: $showResetConfirmation) {
            Button("profile.sync.reset.confirm".localized, role: .destructive) {
                Task { @MainActor [manager] in
                    isResettingProfile = true
                    await manager.resetProfileData()
                    isResettingProfile = false
                    // Триггерим обновление статистики после сброса
                    statsRefreshTrigger += 1
                }
            }
            Button("profile.sync.reset.cancel".localized, role: .cancel) { }
        } message: {
            Text((manager.isSyncEnabled ? "profile.sync.reset.message" : "profile.sync.reset.message.local").localized)
        }
        .onChange(of: avatarPickerItem) { previous, current in
            guard let item = current, previous != current else { return }
            Task { @MainActor [manager] in
                if let data = try? await item.loadTransferable(type: Data.self) {
                    await manager.updateAvatar(with: data)
                }
                // Иначе повторный выбор того же фото (например, после удаления) не срабатывал бы
                avatarPickerItem = nil
            }
        }
    }
    
    // MARK: - Helper Methods
    private func loadQuestionIds() {
        loadQuestionsTask?.cancel()
        loadQuestionsTask = Task { @MainActor [settingsManager, remoteService] in
            // Same service as the quiz: fresh cache is used without a network request
            let questions = await remoteService.fetchQuestions(for: settingsManager.settings.language.resolved, manageLoadingState: false)
            questionIds = Set(questions.map(\.id))
        }
    }
    
    private func checkForUpdates() async {
        await remoteService.checkForUpdates(for: settingsManager.settings.language.resolved)
    }
    
    private func syncQuestions() async {
        let questions = await remoteService.forceSync(for: settingsManager.settings.language.resolved)
        
        questionIds = Set(questions.map(\.id))
    }
}

#Preview {
    let statsManager = StatsManager()
    let examStatsManager = ExamStatisticsManager()
    let profileManager = ProfileManager(
        statsManager: statsManager,
        examStatisticsManager: examStatsManager,
        achievementManager: AchievementManager()
    )
    return NavigationStack {
        UnifiedProfileView(
            statsManager: statsManager,
            examStatisticsManager: examStatsManager,
            onStartMistakesReview: {},
            onShowExamHistory: {},
            onStartTopicQuiz: { _ in },
            onShowBookmarks: {},
            onShowMistakes: {},
            onStartBookmarksQuiz: {}
        )
    }
    .environment(\.profileManager, profileManager)
    .environment(\.settingsManager, SettingsManager())
    .environment(\.remoteQuestionsService, EnhancedRemoteQuestionsService())
}
