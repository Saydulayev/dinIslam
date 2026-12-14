//
//  QuizViewModel.swift
//  dinIslam
//
//  Created by Saydulayev on 20.10.25.
//

import Foundation
import Observation
import UIKit
import AudioToolbox
import OSLog

@Observable
class QuizViewModel {
    // MARK: - Properties
    private let quizUseCase: QuizUseCaseProtocol
    private let feedbackProvider: QuizFeedbackProviding
    private let statisticsRecorder: QuizStatisticsRecording
    private let achievementChecker: QuizAchievementChecking
    private let localizationProvider: LocalizationProviding
    
    var state: QuizState = .idle
    var questions: [Question] = []
    var currentQuestionIndex: Int = 0
    var correctAnswers: Int = 0
    var selectedAnswerIndex: Int?
    var isAnswerSelected: Bool = false
    var showResult: Bool = false
    var quizResult: QuizResult?
    var errorMessage: String?
    var isLoading: Bool = false
    var sessionKind: QuizSessionKind = .standard
    /// Итог последней завершённой сессии (для экрана результата)
    var lastSessionReport: SessionReport?
    
    // MARK: - Achievement Properties
    var newAchievements: [Achievement] {
        achievementChecker.newAchievements
    }
    
    private var startTime: Date?
    private var questionResults: [String: Bool] = [:] // ID вопроса -> правильный ли ответ
    /// ID вопроса → индекс выбранного ответа (в порядке, в котором ответы были показаны)
    private var selectedAnswers: [String: Int] = [:]
    private var nextQuestionTask: Task<Void, Never>?

    // MARK: - Computed Properties
    var currentQuestion: Question? {
        guard currentQuestionIndex < questions.count else { return nil }
        return questions[currentQuestionIndex]
    }

    /// Доля отвеченных вопросов: после ответа на последний полоса заполнена до конца
    var progress: Double {
        guard !questions.isEmpty else { return 0 }
        let answered = currentQuestionIndex + (isAnswerSelected ? 1 : 0)
        return Double(answered) / Double(questions.count)
    }
    
    var isLastQuestion: Bool {
        return currentQuestionIndex == questions.count - 1
    }
    
    var isCurrentQuestionBookmarked: Bool {
        guard let currentQuestion else { return false }
        return statisticsRecorder.isBookmarked(currentQuestion.id)
    }
    
    /// Переходить к следующему вопросу автоматически; экран выключает это при включённом VoiceOver
    var advancesAutomatically = true
    
    // MARK: - Initialization
    init(
        quizUseCase: QuizUseCaseProtocol,
        feedbackProvider: QuizFeedbackProviding? = nil,
        statisticsRecorder: QuizStatisticsRecording? = nil,
        achievementChecker: QuizAchievementChecking? = nil,
        statsManager: StatsManager? = nil,
        settingsManager: SettingsManager? = nil,
        localizationProvider: LocalizationProviding? = nil
    ) {
        self.quizUseCase = quizUseCase
        
        // Initialize localization provider
        self.localizationProvider = localizationProvider ?? LocalizationManager()
        
        // Initialize statistics recorder - must have either statisticsRecorder or statsManager
        if let statisticsRecorder = statisticsRecorder {
            self.statisticsRecorder = statisticsRecorder
        } else if let statsManager = statsManager {
            self.statisticsRecorder = DefaultQuizStatisticsRecorder(statsManager: statsManager)
        } else {
            // Fallback: create a default StatsManager if nothing provided
            // This should not happen in production, but provides backward compatibility
            let defaultStatsManager = StatsManager()
            self.statisticsRecorder = DefaultQuizStatisticsRecorder(statsManager: defaultStatsManager)
        }
        
        // Initialize feedback provider
        if let feedbackProvider = feedbackProvider {
            self.feedbackProvider = feedbackProvider
        } else if let settingsManager = settingsManager {
            let hapticManager = HapticManager(settingsManager: settingsManager)
            let soundManager = SoundManager(settingsManager: settingsManager)
            self.feedbackProvider = DefaultQuizFeedbackProvider(
                hapticManager: hapticManager,
                soundManager: soundManager
            )
        } else {
            // Fallback: create defaults without settings manager
            self.feedbackProvider = DefaultQuizFeedbackProvider(
                hapticManager: HapticManager(),
                soundManager: SoundManager()
            )
        }
        
        // Achievement checker requires AchievementManager
        if let achievementChecker = achievementChecker {
            self.achievementChecker = achievementChecker
        } else {
            // Fallback: create default achievement manager for backward compatibility
            self.achievementChecker = DefaultQuizAchievementChecker(
                achievementManager: AchievementManager()
            )
        }
    }
    
    convenience init(
        quizUseCase: QuizUseCaseProtocol,
        statsManager: StatsManager,
        settingsManager: SettingsManager,
        achievementManager: AchievementManager
    ) {
        // Create default services
        let hapticManager = HapticManager(settingsManager: settingsManager)
        let soundManager = SoundManager(settingsManager: settingsManager)
        let feedbackProvider = DefaultQuizFeedbackProvider(
            hapticManager: hapticManager,
            soundManager: soundManager
        )
        let statisticsRecorder = DefaultQuizStatisticsRecorder(statsManager: statsManager)
        let achievementChecker = DefaultQuizAchievementChecker(
            achievementManager: achievementManager
        )
        
        self.init(
            quizUseCase: quizUseCase,
            feedbackProvider: feedbackProvider,
            statisticsRecorder: statisticsRecorder,
            achievementChecker: achievementChecker
        )
    }
    
    // MARK: - Public Methods
    @MainActor
    func startQuiz(language: String, kind: QuizSessionKind = .standard) async {
        state = .active(.loading)
        isLoading = true
        errorMessage = nil
        sessionKind = kind
        resetSessionTracking()
        
        do {
            let loadedQuestions: [Question]
            switch kind {
            case .daily:
                loadedQuestions = try await quizUseCase.startDailyQuiz(language: language)
            case .topic(let category):
                loadedQuestions = try await quizUseCase.startTopicQuiz(language: language, category: category)
            case .bookmarks:
                let bookmarked = statisticsRecorder.getBookmarkedQuestions(
                    from: try await quizUseCase.loadAllQuestions(language: language)
                )
                loadedQuestions = Array(bookmarked.shuffled().prefix(QuizUseCase.standardSessionSize))
            case .standard, .review:
                loadedQuestions = try await quizUseCase.startQuiz(
                    language: language,
                    sessionSize: QuizUseCase.standardSessionSize
                )
            }
            // Запуск отменён (уже начата другая сессия): её состояние не трогаем
            guard !Task.isCancelled else { return }

            // Проверяем, что вопросы действительно получены
            guard !loadedQuestions.isEmpty else {
                // Если банк завершён, это должно быть обработано в StartViewModel,
                // но на случай если проверка не сработала, показываем ошибку
                let messageKey = switch kind {
                case .topic: "topic.noQuestions"
                case .bookmarks: "bookmarks.empty"
                default: "quiz.bankCompleted"
                }
                errorMessage = localizationProvider.localizedString(for: messageKey)
                state = .idle
                isLoading = false
                return
            }
            
            // Shuffle answers (simple CPU work; safe to do on main actor for small arrays)
            let processedQuestions = loadedQuestions.map { quizUseCase.shuffleAnswers(for: $0) }
            
            questions = processedQuestions
            currentQuestionIndex = 0
            correctAnswers = 0
            selectedAnswerIndex = nil
            isAnswerSelected = false
            showResult = false
            startTime = Date()
            state = .active(.playing)
            isLoading = false
        } catch {
            guard !Task.isCancelled else { return }
            AppLogger.error("Failed to start quiz", error: error, category: AppLogger.network)
            errorMessage = error.localizedDescription
            state = .error(.networkError)
            isLoading = false
        }
    }
    
    @MainActor
    func selectAnswer(at index: Int) {
        guard !isAnswerSelected else { return }
        
        selectedAnswerIndex = index
        isAnswerSelected = true
        
        // Check if answer is correct
        if let currentQuestion = currentQuestion {
            let isCorrect = index == currentQuestion.correctIndex
            questionResults[currentQuestion.id] = isCorrect
            selectedAnswers[currentQuestion.id] = index
            
            if isCorrect {
                correctAnswers += 1
            }
            
            // Один сигнал на ответ: звук и вибрация «верно/неверно»
            feedbackProvider.answerSelected(isCorrect: isCorrect)
        }
        
        // С VoiceOver переход только по кнопке «Далее»: 1,5 с не хватает, чтобы дослушать результат
        nextQuestionTask?.cancel()
        guard advancesAutomatically else { return }
        
        // Show result briefly before moving to next question
        nextQuestionTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000) // 1.5 seconds
            // try? глушит CancellationError, поэтому отмену проверяем явно
            guard !Task.isCancelled else { return }
            self?.nextQuestion()
        }
    }
    
    /// Закладку можно поставить и снять в любой момент вопроса — и до ответа, и после
    @MainActor
    func toggleBookmarkForCurrentQuestion() {
        guard let currentQuestion else { return }
        statisticsRecorder.toggleBookmark(currentQuestion.id)
    }
    
    @MainActor
    func nextQuestion() {
        if isLastQuestion {
            switch state {
            case .active(.playing):
                finishQuiz()
            case .active(.mistakesReview):
                finishMistakesReview()
            default:
                break
            }
        } else {
            nextQuestionTask?.cancel()
            currentQuestionIndex += 1
            selectedAnswerIndex = nil
            isAnswerSelected = false
        }
    }
    
    @MainActor
    func finishQuiz(isComplete: Bool = true) {
        let timeSpent = Date().timeIntervalSince(startTime ?? Date())
        
        // При досрочном завершении учитываем только отвеченные вопросы
        let sessionQuestions = isComplete
            ? questions
            : questions.filter { questionResults[$0.id] != nil }
        
        var result = quizUseCase.calculateResult(
            correctAnswers: correctAnswers,
            totalQuestions: sessionQuestions.count,
            timeSpent: timeSpent
        )
        if !isComplete {
            result.plannedQuestions = questions.count
        }
        quizResult = result
        
        if !sessionQuestions.isEmpty {
            let outcomes = sessionQuestions.map { question in
                QuizQuestionOutcome(
                    questionId: question.id,
                    category: question.category,
                    difficulty: question.difficulty,
                    isCorrect: questionResults[question.id] ?? false
                )
            }

            let summary = QuizSessionSummary(
                correctAnswers: correctAnswers,
                totalQuestions: sessionQuestions.count,
                percentage: result.percentage,
                duration: timeSpent,
                completedAt: Date(),
                outcomes: outcomes,
                isComplete: isComplete,
                extendsDayStreak: isComplete
            )
            
            statisticsRecorder.recordQuizSession(summary)
            let isDailyGoalCompleted = isComplete && sessionKind == .daily
            if isDailyGoalCompleted {
                statisticsRecorder.registerDailyGoal()
            }

            lastSessionReport = SessionReport(
                kind: sessionKind,
                topicResults: SessionReport.topicResults(for: outcomes),
                mistakeIds: outcomes.filter { !$0.isCorrect }.map(\.questionId),
                dayStreak: statisticsRecorder.dayStreak,
                review: nil,
                isDailyGoalCompleted: isDailyGoalCompleted,
                answerReview: answerReview(for: sessionQuestions)
            )
            
            // Достижения за результат сессии (идеальный, быстрый) — только за пройденную до конца викторину
            // Неотвеченные вопросы остаются в пуле и попадутся снова
            quizUseCase.markQuestionsUsed(sessionQuestions.map(\.id))
            
            // После отметки пройденных: «Ищущий знания» и «Мудрый» считаются по изученной части банка
            achievementChecker.checkAchievements(achievementContext(), quizResult: isComplete ? result : nil)
        }
        
        state = .completed(.finished)
        
        // Provide completion feedback - same as in exam mode
        feedbackProvider.quizCompleted(success: (quizResult?.percentage ?? 0) > 0)
    }
    
    /// «Завершить» в верхней панели. Сессия могла уже завершиться сама: автопереход после последнего ответа
    /// срабатывает и под открытым подтверждением — тогда повторная запись удвоила бы статистику.
    /// Ответ на все вопросы — это пройденная сессия (серия, ежедневная цель, достижения), а не досрочное завершение
    @MainActor
    func forceFinishQuiz() {
        nextQuestionTask?.cancel()
        switch state {
        case .active(.mistakesReview):
            // В повторении сохраняем ответы, которые уже даны
            finishMistakesReview()
        case .active(.playing):
            // Досрочное завершение: сохраняем ответы, которые уже даны
            finishQuiz(isComplete: questionResults.count == questions.count)
        default:
            break
        }
    }
    
    /// Разбор: отвеченные вопросы в порядке сессии с выбранным и правильным ответом
    private func answerReview(for questions: [Question]) -> [AnsweredQuestion] {
        questions.compactMap { question in
            guard let selected = selectedAnswers[question.id],
                  question.answers.indices.contains(selected),
                  question.answers.indices.contains(question.correctIndex) else {
                return nil
            }
            return AnsweredQuestion(
                id: question.id,
                text: question.text,
                selectedAnswer: question.answers[selected].text,
                correctAnswer: question.answers[question.correctIndex].text,
                isCorrect: selected == question.correctIndex
            )
        }
    }
    
    private func resetSessionTracking() {
        lastSessionReport = nil
        questionResults.removeAll()
        selectedAnswers.removeAll()
        nextQuestionTask?.cancel()
    }
    
    @MainActor
    func restartQuiz() {
        state = .idle
        questions = []
        currentQuestionIndex = 0
        correctAnswers = 0
        selectedAnswerIndex = nil
        isAnswerSelected = false
        showResult = false
        quizResult = nil
        errorMessage = nil
        lastSessionReport = nil
        sessionKind = .standard
        questionResults.removeAll()
        selectedAnswers.removeAll()
        nextQuestionTask?.cancel()
        nextQuestionTask = nil
    }
    
    // MARK: - Mistakes Review Methods
    @MainActor
    func startMistakesReview(language: String, scope: MistakesReviewScope = .all) async {
        state = .active(.loading)
        isLoading = true
        errorMessage = nil
        sessionKind = .review
        resetSessionTracking()
        
        do {
            // Get all questions to find the wrong ones
            let allQuestions = try await quizUseCase.loadAllQuestions(language: language)
            // Запуск отменён (уже начата другая сессия): её состояние не трогаем
            guard !Task.isCancelled else { return }
            
            // Filter only wrong questions
            let wrongQuestions = statisticsRecorder.getWrongQuestions(from: allQuestions, scope: scope)
            
            guard !wrongQuestions.isEmpty else {
                errorMessage = localizationProvider.localizedString(
                    for: scope == .due ? "review.nothingDue" : "mistakes.noWrongQuestions"
                )
                state = .idle
                isLoading = false
                return
            }
            
            // Shuffle wrong questions
            questions = wrongQuestions.shuffled().map { quizUseCase.shuffleAnswers(for: $0) }
            currentQuestionIndex = 0
            correctAnswers = 0
            selectedAnswerIndex = nil
            isAnswerSelected = false
            showResult = false
            startTime = Date()
            state = .active(.mistakesReview)
        } catch {
            guard !Task.isCancelled else { return }
            AppLogger.error("Failed to start mistakes review", error: error, category: AppLogger.data)
            errorMessage = error.localizedDescription
            state = .idle
        }
        
        isLoading = false
    }
    
    @MainActor
    func finishMistakesReview() {
        let timeSpent = Date().timeIntervalSince(startTime ?? Date())
        // При досрочном завершении процент считается от отвеченных вопросов, как в обычной викторине
        var result = quizUseCase.calculateResult(
            correctAnswers: correctAnswers,
            totalQuestions: questionResults.count,
            timeSpent: timeSpent
        )
        if questionResults.count < questions.count {
            result.plannedQuestions = questions.count
        }
        quizResult = result

        // Продвигаем вопросы по расписанию повторения; выученные уходят из списка ошибок.
        // День в серию — только если повторение пройдено до конца
        let reviewSummary = statisticsRecorder.recordReviewAnswers(
            questionResults,
            extendsDayStreak: questionResults.count == questions.count
        )
        // Повторение тоже продлевает серию дней — «Постоянный» может открыться и здесь
        if !questionResults.isEmpty {
            achievementChecker.checkAchievements(achievementContext(), quizResult: nil)
        }
        let outcomes = questions.compactMap { question -> QuizQuestionOutcome? in
            guard let isCorrect = questionResults[question.id] else { return nil }
            return QuizQuestionOutcome(
                questionId: question.id,
                category: question.category,
                difficulty: question.difficulty,
                isCorrect: isCorrect
            )
        }
        lastSessionReport = SessionReport(
            kind: .review,
            topicResults: SessionReport.topicResults(for: outcomes),
            mistakeIds: outcomes.filter { !$0.isCorrect }.map(\.questionId),
            dayStreak: statisticsRecorder.dayStreak,
            review: reviewSummary,
            answerReview: answerReview(for: questions)
        )
        
        state = .completed(.mistakesFinished)
        
        // Provide completion feedback - same as in exam mode
        feedbackProvider.quizCompleted(success: true)
    }
    
    // MARK: - Achievement Methods
    /// Экзамены сдаются в другом экране: достижение за экзамен здесь не проверяется
    private func achievementContext() -> AchievementContext {
        AchievementContext(
            stats: statisticsRecorder.stats,
            dayStreak: statisticsRecorder.dayStreak,
            bankProgress: quizUseCase.bankProgress(),
            examsPassed: nil
        )
    }
    
    func clearNewAchievements() {
        achievementChecker.clearNewAchievements()
    }

    deinit {
        nextQuestionTask?.cancel()
    }
}

// MARK: - Haptic Feedback Manager
class HapticManager {
    private var settingsManager: SettingsManager?
    
    init(settingsManager: SettingsManager? = nil) {
        self.settingsManager = settingsManager
    }
    
    func setSettingsManager(_ settingsManager: SettingsManager) {
        self.settingsManager = settingsManager
    }
    
    private func isHapticEnabled() -> Bool {
        return settingsManager?.settings.hapticEnabled ?? true
    }
    
    func selectionChanged() {
        guard isHapticEnabled() else { return }
        let impactFeedback = UIImpactFeedbackGenerator(style: .light)
        impactFeedback.impactOccurred()
    }
    
    func success() {
        guard isHapticEnabled() else { return }
        let notificationFeedback = UINotificationFeedbackGenerator()
        notificationFeedback.notificationOccurred(.success)
    }
    
    func error() {
        guard isHapticEnabled() else { return }
        let notificationFeedback = UINotificationFeedbackGenerator()
        notificationFeedback.notificationOccurred(.error)
    }
    
    func warning() {
        guard isHapticEnabled() else { return }
        let notificationFeedback = UINotificationFeedbackGenerator()
        notificationFeedback.notificationOccurred(.warning)
    }
}

// MARK: - Sound Manager
class SoundManager {
    private var settingsManager: SettingsManager?
    
    init(settingsManager: SettingsManager? = nil) {
        self.settingsManager = settingsManager
    }
    
    func setSettingsManager(_ settingsManager: SettingsManager) {
        self.settingsManager = settingsManager
    }
    
    private func isSoundEnabled() -> Bool {
        return settingsManager?.settings.soundEnabled ?? true
    }
    
    func playSuccessSound() {
        guard isSoundEnabled() else { return }
        playSystemSound(1103) // Success sound
    }
    
    func playErrorSound() {
        guard isSoundEnabled() else { return }
        playSystemSound(1104) // Error sound
    }
    
    func playSelectionSound() {
        guard isSoundEnabled() else { return }
        playSystemSound(1105) // Selection sound
    }
    
    private func playSystemSound(_ soundID: SystemSoundID) {
        AudioServicesPlaySystemSound(soundID)
    }
}
