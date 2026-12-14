//
//  QuestionValidator.swift
//  dinIslam
//
//  Created by Saydulayev on 19.01.26.
//

import Foundation
import OSLog

// MARK: - Validation Error Types
enum ValidationError: Error, LocalizedError {
    case invalidCorrectIndex(questionId: String, index: Int, answersCount: Int)
    case emptyText(questionId: String)
    case insufficientAnswers(questionId: String, count: Int)
    case duplicateQuestionId(questionId: String)
    case emptyAnswerText(questionId: String, answerIndex: Int)
    case negativeCorrectIndex(questionId: String, index: Int)
    case duplicateAnswerId(questionId: String, answerId: String)
    case invalidId(questionId: String)
    case tooManyAnswers(questionId: String, count: Int)
    case textTooLong(questionId: String, length: Int)
    
    var errorDescription: String? {
        switch self {
        case .invalidCorrectIndex(let questionId, let index, let answersCount):
            return "Question '\(questionId)': correctIndex \(index) is out of bounds (answers count: \(answersCount))"
        case .emptyText(let questionId):
            return "Question '\(questionId)': text is empty"
        case .insufficientAnswers(let questionId, let count):
            return "Question '\(questionId)': insufficient answers (got \(count), need at least 2)"
        case .duplicateQuestionId(let questionId):
            return "Duplicate question ID found: '\(questionId)'"
        case .emptyAnswerText(let questionId, let answerIndex):
            return "Question '\(questionId)': answer at index \(answerIndex) has empty text"
        case .negativeCorrectIndex(let questionId, let index):
            return "Question '\(questionId)': correctIndex is negative (\(index))"
        case .duplicateAnswerId(let questionId, let answerId):
            return "Question '\(questionId)': duplicate answer ID '\(answerId)'"
        case .invalidId(let questionId):
            return "Question ID '\(questionId.prefix(QuestionValidator.Limits.maxIdLength))' is empty or too long"
        case .tooManyAnswers(let questionId, let count):
            return "Question '\(questionId)': too many answers (\(count), at most \(QuestionValidator.Limits.maxAnswers))"
        case .textTooLong(let questionId, let length):
            return "Question '\(questionId)': text is too long (\(length) characters)"
        }
    }
}

// MARK: - Question Validating Protocol
protocol QuestionValidating {
    func validate(_ questions: [Question]) throws
    func isValid(_ question: Question) -> Bool
}

// MARK: - Question Validator Implementation
class QuestionValidator: QuestionValidating {
    /// Пределы структуры вопроса. Банк скачивается из сети, и испорченный файл (ошибка при загрузке
    /// или чужая правка) не должен давать тысячи кнопок, мегабайтные тексты на экране и в iCloud-снимке.
    /// Сейчас в банке: до 8 ответов, вопрос до 411 символов, ответ до 150, id до 4 символов
    enum Limits {
        static let maxIdLength = 64
        static let maxAnswers = 12
        static let maxQuestionLength = 3000
        static let maxAnswerLength = 1000
    }

    /// Пробелы, переводы строк, управляющие и невидимые символы (U+200B, U+FEFF и т. п.):
    /// ответ только из них на экране выглядел бы пустой кнопкой
    static let invisibleCharacters: CharacterSet = CharacterSet.whitespacesAndNewlines
        .union(.controlCharacters)
        .union(CharacterSet(charactersIn: "\u{200B}\u{200C}\u{200D}\u{2060}\u{FEFF}"))

    static func isBlank(_ text: String) -> Bool {
        text.trimmingCharacters(in: invisibleCharacters).isEmpty
    }
    
    /// Validates an array of questions
    /// - Parameter questions: Array of questions to validate
    /// - Throws: ValidationError if validation fails
    func validate(_ questions: [Question]) throws {
        // Track question IDs to detect duplicates
        var seenIds = Set<String>()
        
        for (arrayIndex, question) in questions.enumerated() {
            // 1. Check for duplicate IDs
            if seenIds.contains(question.id) {
                AppLogger.error(
                    "Validation failed: Duplicate question ID '\(question.id)' at array index \(arrayIndex)",
                    category: AppLogger.data
                )
                throw ValidationError.duplicateQuestionId(questionId: question.id)
            }
            seenIds.insert(question.id)
            
            // 2. Validate individual question
            try validateSingleQuestion(question)
        }
        
        AppLogger.info("Successfully validated \(questions.count) questions", category: AppLogger.data)
    }
    
    /// Returns only valid questions, skipping invalid ones and repeated IDs (the first occurrence is kept)
    /// - Parameter questions: Array of questions to filter
    /// - Returns: Valid questions in the original order
    func validQuestions(from questions: [Question]) -> [Question] {
        var seenIds = Set<String>()
        let valid = questions.filter { question in
            guard isValid(question) else { return false }
            guard seenIds.insert(question.id).inserted else {
                AppLogger.error("Skipped duplicate question ID '\(question.id)'", category: AppLogger.data)
                return false
            }
            return true
        }

        if valid.count < questions.count {
            AppLogger.warning("Skipped \(questions.count - valid.count) invalid question(s), kept \(valid.count)", category: AppLogger.data)
        }
        return valid
    }

    /// Checks if a single question is valid without throwing
    /// - Parameter question: Question to check
    /// - Returns: true if valid, false otherwise
    func isValid(_ question: Question) -> Bool {
        do {
            try validateSingleQuestion(question)
            return true
        } catch {
            return false
        }
    }
    
    // MARK: - Private Methods
    
    private func validateSingleQuestion(_ question: Question) throws {
        // 0. id: по нему хранится прогресс и закладки (и в iCloud)
        guard !Self.isBlank(question.id), question.id.count <= Limits.maxIdLength else {
            AppLogger.error("Validation failed: question ID is empty or too long", category: AppLogger.data)
            throw ValidationError.invalidId(questionId: question.id)
        }
        
        // 1. Validate correctIndex is non-negative
        guard question.correctIndex >= 0 else {
            AppLogger.error(
                "Validation failed: Question '\(question.id)' has negative correctIndex: \(question.correctIndex)",
                category: AppLogger.data
            )
            throw ValidationError.negativeCorrectIndex(
                questionId: question.id,
                index: question.correctIndex
            )
        }
        
        // 2. Validate correctIndex is within bounds
        guard question.correctIndex < question.answers.count else {
            AppLogger.error(
                "Validation failed: Question '\(question.id)' correctIndex \(question.correctIndex) >= answers.count \(question.answers.count)",
                category: AppLogger.data
            )
            throw ValidationError.invalidCorrectIndex(
                questionId: question.id,
                index: question.correctIndex,
                answersCount: question.answers.count
            )
        }
        
        // 3. Validate question text is not empty
        guard !Self.isBlank(question.text) else {
            AppLogger.error(
                "Validation failed: Question '\(question.id)' has empty text",
                category: AppLogger.data
            )
            throw ValidationError.emptyText(questionId: question.id)
        }
        
        // 4. Validate minimum number of answers (at least 2)
        guard question.answers.count >= 2 else {
            AppLogger.error(
                "Validation failed: Question '\(question.id)' has only \(question.answers.count) answer(s)",
                category: AppLogger.data
            )
            throw ValidationError.insufficientAnswers(
                questionId: question.id,
                count: question.answers.count
            )
        }
        
        // 4a. Upper limits (see Limits)
        guard question.answers.count <= Limits.maxAnswers else {
            AppLogger.error(
                "Validation failed: Question '\(question.id)' has \(question.answers.count) answers",
                category: AppLogger.data
            )
            throw ValidationError.tooManyAnswers(questionId: question.id, count: question.answers.count)
        }
        let longestAnswer = question.answers.map(\.text.count).max() ?? 0
        guard question.text.count <= Limits.maxQuestionLength, longestAnswer <= Limits.maxAnswerLength else {
            AppLogger.error("Validation failed: Question '\(question.id)' has too long text", category: AppLogger.data)
            throw ValidationError.textTooLong(
                questionId: question.id,
                length: max(question.text.count, longestAnswer)
            )
        }
        
        // 5. Validate all answers have non-empty text
        for (index, answer) in question.answers.enumerated() {
            guard !Self.isBlank(answer.text) else {
                AppLogger.error(
                    "Validation failed: Question '\(question.id)' has empty answer text at index \(index)",
                    category: AppLogger.data
                )
                throw ValidationError.emptyAnswerText(
                    questionId: question.id,
                    answerIndex: index
                )
            }
        }
        
        // 6. Validate answer IDs are unique (the quiz screen identifies answers by ID)
        var seenAnswerIds = Set<String>()
        for answer in question.answers where !seenAnswerIds.insert(answer.id).inserted {
            AppLogger.error(
                "Validation failed: Question '\(question.id)' has duplicate answer ID '\(answer.id)'",
                category: AppLogger.data
            )
            throw ValidationError.duplicateAnswerId(questionId: question.id, answerId: answer.id)
        }
    }
}
