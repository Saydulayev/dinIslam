//
//  QuizViewModelTests.swift
//  dinIslamTests
//
//  Завершение викторины: «Завершить» в верхней панели не должно записывать сессию дважды
//  и не должно превращать пройденную до конца викторину в «завершённую досрочно».
//

import XCTest
@testable import dinIslam

final class QuizViewModelTests: XCTestCase {

    private var recorder: QuizSpyStatisticsRecorder!
    private var sut: QuizViewModel!

    override func setUp() async throws {
        recorder = QuizSpyStatisticsRecorder()
        sut = QuizViewModel(
            quizUseCase: QuizStubUseCase(questionIds: ["q1", "q2"]),
            feedbackProvider: QuizSilentFeedback(),
            statisticsRecorder: recorder,
            achievementChecker: QuizStubAchievementChecker()
        )
        sut.advancesAutomatically = false
    }

    override func tearDown() async throws {
        sut = nil
        recorder = nil
    }

    /// «Завершить» после ответа на последний вопрос — это пройденная викторина: серия и ежедневная цель засчитываются
    @MainActor
    func testForceFinish_afterAllAnswered_countsAsComplete() async {
        await sut.startQuiz(language: "ru", kind: .daily)
        answerAll()

        sut.forceFinishQuiz()

        XCTAssertEqual(recorder.summaries.count, 1)
        XCTAssertEqual(recorder.summaries.first?.isComplete, true)
        XCTAssertEqual(recorder.summaries.first?.extendsDayStreak, true)
        XCTAssertEqual(recorder.dailyGoalCount, 1)
        XCTAssertNil(sut.quizResult?.plannedQuestions, "Не «завершено досрочно»")
    }

    /// Сессия уже завершилась сама (автопереход сработал под открытым подтверждением) — повторной записи нет
    @MainActor
    func testForceFinish_afterQuizFinished_doesNotRecordTwice() async {
        await sut.startQuiz(language: "ru", kind: .standard)
        answerAll()
        sut.nextQuestion()
        XCTAssertEqual(sut.state, .completed(.finished))

        sut.forceFinishQuiz()

        XCTAssertEqual(recorder.summaries.count, 1)
        XCTAssertEqual(sut.state, .completed(.finished))
    }

    /// Досрочное завершение по-прежнему учитывает только отвеченные вопросы и не засчитывает серию
    @MainActor
    func testForceFinish_midQuiz_recordsAnsweredOnly() async {
        await sut.startQuiz(language: "ru", kind: .daily)
        sut.selectAnswer(at: 0)

        sut.forceFinishQuiz()

        XCTAssertEqual(recorder.summaries.first?.totalQuestions, 1)
        XCTAssertEqual(recorder.summaries.first?.isComplete, false)
        XCTAssertEqual(recorder.summaries.first?.extendsDayStreak, false)
        XCTAssertEqual(recorder.dailyGoalCount, 0)
        XCTAssertEqual(sut.quizResult?.plannedQuestions, 2)
    }

    /// Во время загрузки «Завершить» ничего не записывает
    @MainActor
    func testForceFinish_whileIdle_doesNothing() {
        sut.forceFinishQuiz()

        XCTAssertTrue(recorder.summaries.isEmpty)
        XCTAssertEqual(sut.state, .idle)
    }

    /// Разбор ответов: вопросы в порядке сессии, выбранный и правильный ответ — тексты
    @MainActor
    func testReport_containsAnswerReview_inSessionOrder() async {
        await sut.startQuiz(language: "ru", kind: .standard)
        sut.selectAnswer(at: 0)
        sut.nextQuestion()
        sut.selectAnswer(at: 1)
        sut.nextQuestion()

        let review = sut.lastSessionReport?.answerReview ?? []
        XCTAssertEqual(review.map(\.id), ["q1", "q2"])
        XCTAssertEqual(review.map(\.isCorrect), [true, false])
        XCTAssertEqual(review.last?.selectedAnswer, "Нет")
        XCTAssertEqual(review.last?.correctAnswer, "Да")
    }

    /// При досрочном завершении в разборе только отвеченные вопросы
    @MainActor
    func testReport_afterFinishingEarly_reviewsAnsweredQuestionsOnly() async {
        await sut.startQuiz(language: "ru", kind: .standard)
        sut.selectAnswer(at: 1)

        sut.forceFinishQuiz()

        XCTAssertEqual(sut.lastSessionReport?.answerReview.map(\.id), ["q1"])
    }

    @MainActor
    private func answerAll() {
        while true {
            sut.selectAnswer(at: 0)
            if sut.isLastQuestion { break }
            sut.nextQuestion()
        }
    }
}

// MARK: - Test Doubles

private final class QuizStubUseCase: QuizUseCaseProtocol {
    let questions: [Question]

    init(questionIds: [String]) {
        questions = questionIds.map { id in
            Question(
                id: id,
                text: "Вопрос \(id)",
                answers: [Answer(id: "a1", text: "Да"), Answer(id: "a2", text: "Нет")],
                correctIndex: 0,
                category: "fiqh",
                difficulty: .easy
            )
        }
    }

    func startQuiz(language: String, sessionSize: Int) async throws -> [Question] { questions }
    func startDailyQuiz(language: String) async throws -> [Question] { questions }
    func startTopicQuiz(language: String, category: QuestionCategory) async throws -> [Question] { questions }
    func topicsProgress(language: String) async throws -> [TopicBankProgress] { [] }
    func loadAllQuestions(language: String) async throws -> [Question] { questions }
    func shuffleAnswers(for question: Question) -> Question { question }

    func calculateResult(correctAnswers: Int, totalQuestions: Int, timeSpent: TimeInterval) -> QuizResult {
        let percentage = totalQuestions > 0 ? Double(correctAnswers) / Double(totalQuestions) * 100 : 0
        return QuizResult(totalQuestions: totalQuestions, correctAnswers: correctAnswers, percentage: percentage, timeSpent: timeSpent)
    }

    func isBankCompleted(language: String) async throws -> (isCompleted: Bool, totalQuestions: Int, studiedCount: Int) {
        (false, questions.count, 0)
    }

    func markQuestionsUsed(_ questionIds: [String]) {}
    func bankProgress() -> BankProgress? { nil }
}

private final class QuizSpyStatisticsRecorder: QuizStatisticsRecording {
    private(set) var summaries: [QuizSessionSummary] = []
    private(set) var dailyGoalCount = 0
    var stats = UserStats()
    var dayStreak = 0

    func recordQuizSession(_ summary: QuizSessionSummary) {
        summaries.append(summary)
    }

    func registerDailyGoal() {
        dailyGoalCount += 1
    }

    func getWrongQuestions(from allQuestions: [Question], scope: MistakesReviewScope) -> [Question] { [] }
    func recordReviewAnswers(_ answers: [String: Bool], extendsDayStreak: Bool) -> ReviewSessionSummary { ReviewSessionSummary() }
    func isBookmarked(_ questionId: String) -> Bool { false }
    func toggleBookmark(_ questionId: String) {}
    func getBookmarkedQuestions(from allQuestions: [Question]) -> [Question] { [] }
}

private final class QuizStubAchievementChecker: QuizAchievementChecking {
    var newAchievements: [Achievement] = []
    func checkAchievements(_ context: AchievementContext, quizResult: QuizResult?) {}
    func clearNewAchievements() {}
}

private final class QuizSilentFeedback: QuizFeedbackProviding {
    func answerSelected(isCorrect: Bool) {}
    func quizCompleted(success: Bool) {}
    func selectionChanged() {}
    func questionSkipped() {}
    func questionPaused() {}
    func questionResumed() {}
}
