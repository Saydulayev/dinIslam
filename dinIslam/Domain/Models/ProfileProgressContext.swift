//
//  ProfileProgressContext.swift
//  dinIslam
//
//  Created by Saydulayev on 12.01.26.
//

import Foundation

struct QuizQuestionOutcome: Codable, Equatable {
    let questionId: String
    let category: String
    let difficulty: Difficulty
    let isCorrect: Bool
}

struct QuizSessionSummary: Codable, Equatable {
    let correctAnswers: Int
    let totalQuestions: Int
    let percentage: Double
    let duration: TimeInterval
    let completedAt: Date
    let outcomes: [QuizQuestionOutcome]
    /// false — викторину завершили досрочно или это экзамен: ответы учитываются,
    /// но сессия не считается пройденной викториной (серии, история, достижения)
    var isComplete: Bool = true
    /// Сессия пройдена до конца и засчитывает день в серию. Прерванная — нет,
    /// даже если ответы учтены. У экзамена isComplete всегда false, а день засчитывается
    var extendsDayStreak: Bool = true

    var incorrectAnswers: Int {
        return totalQuestions - correctAnswers
    }

    var topicBreakdown: [String: Int] {
        outcomes.reduce(into: [:]) { partialResult, outcome in
            guard !outcome.isCorrect else { return }
            partialResult[outcome.category, default: 0] += 1
        }
    }

    var difficultyBreakdown: [Difficulty: Int] {
        outcomes.reduce(into: [:]) { partialResult, outcome in
            partialResult[outcome.difficulty, default: 0] += 1
        }
    }
}

struct ExamSessionSummary: Codable, Equatable {
    let result: ExamResult
    let duration: TimeInterval
    let completedAt: Date

    var percentage: Double {
        result.percentage
    }

    var correctAnswers: Int {
        result.correctAnswers
    }

    var totalQuestions: Int {
        result.totalQuestions
    }

    var passed: Bool {
        result.isPassed
    }
}

