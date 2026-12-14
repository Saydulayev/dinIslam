//
//  SessionReport.swift
//  dinIslam
//
//  Итог сессии для экрана результата: темы, ошибки, серия, повторение.
//

import Foundation

enum QuizSessionKind: Hashable {
    /// Обычная викторина (20 вопросов)
    case standard
    /// Ежедневная практика (5 вопросов)
    case daily
    /// Повторение ошибок
    case review
    /// Викторина по одной теме
    case topic(QuestionCategory)
    /// Сохранённые вопросы
    case bookmarks
}

/// Какие ошибки повторять
enum MistakesReviewScope: Hashable {
    /// Только те, у которых наступил срок
    case due
    /// Все ошибки
    case all
    /// Конкретные вопросы (например, ошибки только что завершённой сессии)
    case questions(Set<String>)
}

/// Вопрос сессии в разборе ответов: выбранный и правильный ответ — тексты, как их видел пользователь
struct AnsweredQuestion: Hashable, Identifiable {
    let id: String
    let text: String
    let selectedAnswer: String
    let correctAnswer: String
    let isCorrect: Bool
}

struct ReviewSessionSummary: Hashable {
    /// Вопросы, прошедшие все этапы повторения
    var graduated = 0
    /// Правильные ответы в срок: вопрос вернётся позже
    var advanced = 0
    /// Ошибки: вопрос вернётся завтра
    var reset = 0
    /// Правильные ответы раньше срока: расписание не изменилось
    var notDue = 0
    /// Сколько вопросов осталось в повторении
    var remaining = 0
    var nextDueDate: Date?
}

struct SessionReport: Hashable {
    struct TopicResult: Hashable, Identifiable {
        let categoryId: String
        let correct: Int
        let total: Int

        var id: String { categoryId }

        var accuracy: Double {
            total > 0 ? Double(correct) / Double(total) : 0
        }
    }

    let kind: QuizSessionKind
    let topicResults: [TopicResult]
    let mistakeIds: [String]
    let dayStreak: Int
    let review: ReviewSessionSummary?
    /// Ежедневная практика пройдена до конца и засчитана. При досрочном завершении — false
    var isDailyGoalCompleted = false
    /// Отвеченные вопросы в порядке сессии — для разбора ответов
    var answerReview: [AnsweredQuestion] = []

    /// Разбивка по темам имеет смысл, только если у вопросов указаны темы.
    /// В викторине по теме она повторяла бы общий результат
    var hasTopicBreakdown: Bool {
        if case .topic = kind { return false }
        return topicResults.contains { $0.categoryId != QuestionCategory.generalId }
    }

    static func topicResults(for outcomes: [QuizQuestionOutcome]) -> [TopicResult] {
        let grouped = Dictionary(grouping: outcomes) { (outcome: QuizQuestionOutcome) in outcome.category }
        let results: [TopicResult] = grouped.map { categoryId, items in
            TopicResult(
                categoryId: categoryId,
                correct: items.filter { $0.isCorrect }.count,
                total: items.count
            )
        }
        return results.sorted { lhs, rhs in
            if lhs.total != rhs.total { return lhs.total > rhs.total }
            return lhs.categoryId < rhs.categoryId
        }
    }
}
