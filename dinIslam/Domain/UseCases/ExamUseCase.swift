//
//  ExamUseCase.swift
//  dinIslam
//
//  Created by Saydulayev on 20.10.25.
//

import Foundation

// MARK: - Exam Use Case Protocol
protocol ExamUseCaseProtocol {
    func startExam(configuration: ExamConfiguration, language: String) async throws -> [Question]
    func shuffleAnswers(for question: Question) -> Question
    func calculateExamResult(
        questions: [Question],
        answers: [String: ExamAnswer],
        configuration: ExamConfiguration,
        totalTimeSpent: TimeInterval
    ) -> ExamResult
    func loadExamQuestions(language: String, count: Int) async throws -> [Question]
}

// MARK: - Exam Answer
struct ExamAnswer: Codable, Equatable {
    let questionId: String
    let selectedAnswerIndex: Int?
    let correctAnswerIndex: Int?
    let isSkipped: Bool
    let timeSpent: TimeInterval
    let isTimeExpired: Bool
    
    init(
        questionId: String,
        selectedAnswerIndex: Int? = nil,
        correctAnswerIndex: Int? = nil,
        isSkipped: Bool = false,
        timeSpent: TimeInterval = 0,
        isTimeExpired: Bool = false
    ) {
        self.questionId = questionId
        self.selectedAnswerIndex = selectedAnswerIndex
        self.correctAnswerIndex = correctAnswerIndex
        self.isSkipped = isSkipped
        self.timeSpent = timeSpent
        self.isTimeExpired = isTimeExpired
    }
    
    var isCorrect: Bool {
        guard
            let selectedAnswerIndex,
            let correctAnswerIndex,
            !isSkipped,
            !isTimeExpired else {
            return false
        }
        return selectedAnswerIndex == correctAnswerIndex
    }
}

// MARK: - Supporting Protocols
protocol ExamStatisticsManaging {
    func updateStatistics(with result: ExamResult)
}

// MARK: - Exam Use Case Implementation
@MainActor
class ExamUseCase: ExamUseCaseProtocol {
    private let questionsRepository: QuestionsRepositoryProtocol
    private let examStatisticsManager: ExamStatisticsManaging
    /// Вопросы прошлой попытки: в следующий экзамен они не попадают, пока вопросов хватает.
    /// Иначе пересдача сразу после экзамена повторяла бы часть вопросов и подсказывала ответы
    private var previousExamQuestionIds: Set<String> = []
    
    init(questionsRepository: QuestionsRepositoryProtocol, examStatisticsManager: ExamStatisticsManaging) {
        self.questionsRepository = questionsRepository
        self.examStatisticsManager = examStatisticsManager
    }
    
    func startExam(configuration: ExamConfiguration, language: String) async throws -> [Question] {
        let questions = try await loadExamQuestions(language: language, count: configuration.totalQuestions)
        return questions.map { shuffleAnswers(for: $0) }
    }
    
    func shuffleAnswers(for question: Question) -> Question {
        question.withShuffledAnswers()
    }
    
    func calculateExamResult(
        questions: [Question],
        answers: [String: ExamAnswer],
        configuration: ExamConfiguration,
        totalTimeSpent: TimeInterval
    ) -> ExamResult {
        var answeredQuestions = 0
        var skippedQuestions = 0
        var correctAnswers = 0
        var incorrectAnswers = 0
        var timeExpiredQuestions = 0
        var totalQuestionTime: TimeInterval = 0
        
        for question in questions {
            guard let answer = answers[question.id] else {
                continue
            }
            
            totalQuestionTime += answer.timeSpent
            
            if answer.isSkipped {
                skippedQuestions += 1
            } else if answer.isTimeExpired {
                timeExpiredQuestions += 1
                answeredQuestions += 1
                incorrectAnswers += 1
            } else if let selectedIndex = answer.selectedAnswerIndex {
                answeredQuestions += 1
                let isAnswerCorrect = answer.correctAnswerIndex != nil ? answer.isCorrect : selectedIndex == question.correctIndex
                if isAnswerCorrect {
                    correctAnswers += 1
                } else {
                    incorrectAnswers += 1
                }
            } else {
                skippedQuestions += 1
            }
        }
        
        // Процент рассчитывается от общего количества вопросов
        let percentage = Double(correctAnswers) / Double(questions.count) * 100
        // Время записано и у пропущенных вопросов — делим на все вопросы со временем
        let timedQuestions = answeredQuestions + skippedQuestions
        let averageTimePerQuestion = timedQuestions > 0 ? totalQuestionTime / Double(timedQuestions) : 0
        
        return ExamResult(
            totalQuestions: questions.count,
            answeredQuestions: answeredQuestions,
            skippedQuestions: skippedQuestions,
            correctAnswers: correctAnswers,
            incorrectAnswers: incorrectAnswers,
            timeExpiredQuestions: timeExpiredQuestions,
            totalTimeSpent: totalTimeSpent,
            averageTimePerQuestion: averageTimePerQuestion,
            percentage: percentage,
            configuration: configuration,
            completedAt: Date()
        )
    }
    
    func loadExamQuestions(language: String, count: Int) async throws -> [Question] {
        let allQuestions = try await questionsRepository.loadQuestions(language: language)

        // Без вопросов прошлой попытки; если их без неё не хватает (маленький банк) — из всех
        let freshQuestions = allQuestions.filter { !previousExamQuestionIds.contains($0.id) }
        let candidates = freshQuestions.count >= count ? freshQuestions : allQuestions

        let selected = Self.selectExamQuestions(from: candidates, count: count)
        previousExamQuestionIds = Set(selected.map(\.id))
        return selected
    }

    private static func selectExamQuestions(from candidates: [Question], count: Int) -> [Question] {
        // Перемешиваем до отбора, иначе каждый экзамен состоит из первых вопросов файла
        let preferred = candidates.filter { $0.difficulty != .easy }.shuffled()
        guard preferred.count < count else {
            return Array(preferred.prefix(count))
        }

        // Вопросов средней и высокой сложности не хватает — добираем лёгкими
        let easy = candidates.filter { $0.difficulty == .easy }.shuffled()
        return (preferred + easy.prefix(count - preferred.count)).shuffled()
    }
}

// MARK: - Exam Statistics Manager
@MainActor
@Observable
class ExamStatisticsManager: ExamStatisticsManaging {
    var statistics: ExamStatistics
    private let userDefaults: UserDefaults
    private let statisticsKey = "ExamStatistics"
    
    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        self.statistics = userDefaults.decodeStored(ExamStatistics.self, forKey: statisticsKey) ?? ExamStatistics()
    }
    
    func updateStatistics(with result: ExamResult) {
        statistics.updateStatistics(with: result)
        saveStatistics()
        SyncedDataChange.post()
    }
    
    func resetStatistics() {
        statistics = ExamStatistics()
        saveStatistics()
        SyncedDataChange.post(resetSections: [.stats])
    }
    
    private func saveStatistics() {
        if let encoded = try? JSONEncoder().encode(statistics) {
            userDefaults.set(encoded, forKey: statisticsKey)
        }
    }
    
    // MARK: - Sync
    /// Данные из iCloud: записываются без уведомления о локальном изменении
    func applySyncedStatistics(_ statistics: ExamStatistics) {
        self.statistics = statistics
        saveStatistics()
    }
}
