//
//  LearningLoopTests.swift
//  dinIslamTests
//
//  Интервальное повторение ошибок, серия дней, напоминания, новые поля вопросов (тема, сложность).
//  Тесты помечены @MainActor: в приложении типы по умолчанию привязаны к главному потоку.
//

import XCTest
@testable import dinIslam

@MainActor
final class ReviewScheduleTests: XCTestCase {

    private var calendar: Calendar!
    private var day0: Date!

    override func setUp() {
        super.setUp()
        calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        day0 = calendar.date(from: DateComponents(year: 2026, month: 3, day: 1, hour: 15))!
    }

    private func day(_ offset: Int, hour: Int = 10) -> Date {
        let start = calendar.startOfDay(for: day0)
        return calendar.date(byAdding: DateComponents(day: offset, hour: hour), to: start)!
    }

    func testMistake_isDueNextMorning() {
        var schedule = ReviewSchedule()
        schedule.registerMistake("q1", at: day0, calendar: calendar)

        XCTAssertTrue(schedule.dueIds(at: day(0, hour: 23)).isEmpty)
        XCTAssertEqual(schedule.dueIds(at: day(1, hour: 0)), ["q1"])
    }

    func testCorrectAnswersOnTime_graduateAfterAllIntervals() {
        var schedule = ReviewSchedule()
        schedule.registerMistake("q1", at: day0, calendar: calendar)

        XCTAssertEqual(schedule.recordAnswer("q1", isCorrect: true, at: day(1), calendar: calendar), .advanced(nextDue: day(4, hour: 0)))
        XCTAssertEqual(schedule.recordAnswer("q1", isCorrect: true, at: day(4), calendar: calendar), .advanced(nextDue: day(11, hour: 0)))
        XCTAssertEqual(schedule.recordAnswer("q1", isCorrect: true, at: day(11), calendar: calendar), .advanced(nextDue: day(25, hour: 0)))
        XCTAssertEqual(schedule.recordAnswer("q1", isCorrect: true, at: day(25), calendar: calendar), .graduated)
        XCTAssertFalse(schedule.isTracked("q1"))
    }

    func testCorrectAnswerBeforeDue_doesNotAdvance() {
        var schedule = ReviewSchedule()
        schedule.registerMistake("q1", at: day0, calendar: calendar)

        XCTAssertEqual(schedule.recordAnswer("q1", isCorrect: true, at: day(0, hour: 20), calendar: calendar), .notDue)
        XCTAssertEqual(schedule.dueIds(at: day(1)), ["q1"])
    }

    func testWrongAnswer_resetsToTomorrow() {
        var schedule = ReviewSchedule()
        schedule.registerMistake("q1", at: day0, calendar: calendar)
        schedule.recordAnswer("q1", isCorrect: true, at: day(1), calendar: calendar)

        XCTAssertEqual(schedule.recordAnswer("q1", isCorrect: false, at: day(4), calendar: calendar), .reset(nextDue: day(5, hour: 0)))
        // Снова нужно пройти все этапы
        XCTAssertEqual(schedule.recordAnswer("q1", isCorrect: true, at: day(5), calendar: calendar), .advanced(nextDue: day(8, hour: 0)))
    }

    func testUntrackedQuestion_isIgnored() {
        var schedule = ReviewSchedule()
        XCTAssertEqual(schedule.recordAnswer("q1", isCorrect: true, at: day0, calendar: calendar), .notTracked)
        XCTAssertEqual(schedule.count, 0)
    }

    func testSync_addsLegacyMistakesAsDueNow_andDropsStaleItems() {
        var schedule = ReviewSchedule()
        schedule.registerMistake("stale", at: day0, calendar: calendar)

        schedule.sync(with: ["old1", "old2"], now: day0)

        XCTAssertEqual(schedule.dueIds(at: day0), ["old1", "old2"])
        XCTAssertFalse(schedule.isTracked("stale"))
    }

    func testNextDueDate_isEarliestFutureDate() {
        var schedule = ReviewSchedule()
        schedule.registerMistake("q1", at: day0, calendar: calendar)
        schedule.registerMistake("q2", at: day(2), calendar: calendar)

        XCTAssertEqual(schedule.nextDueDate(after: day0), day(1, hour: 0))
    }
}

@MainActor
final class DailyProgressTests: XCTestCase {

    private var calendar: Calendar!
    private var start: Date!

    override func setUp() {
        super.setUp()
        calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        start = calendar.date(from: DateComponents(year: 2026, month: 3, day: 1, hour: 9))!
    }

    private func day(_ offset: Int, hour: Int = 9) -> Date {
        calendar.date(byAdding: DateComponents(day: offset, hour: hour - 9), to: start)!
    }

    func testConsecutiveDays_growStreak_sameDayCountsOnce() {
        var progress = DailyProgress()
        progress.registerActivity(at: day(0), calendar: calendar)
        progress.registerActivity(at: day(0, hour: 22), calendar: calendar)
        progress.registerActivity(at: day(1), calendar: calendar)
        progress.registerActivity(at: day(2, hour: 23), calendar: calendar)

        XCTAssertEqual(progress.streak(at: day(2), calendar: calendar), 3)
        XCTAssertEqual(progress.longestStreak, 3)
    }

    func testStreak_survivesUntilEndOfNextDay_thenBreaks() {
        var progress = DailyProgress()
        progress.registerActivity(at: day(0), calendar: calendar)
        progress.registerActivity(at: day(1), calendar: calendar)

        XCTAssertEqual(progress.streak(at: day(2, hour: 23), calendar: calendar), 2, "Вчера занимались — серия ещё жива")
        XCTAssertEqual(progress.streak(at: day(3), calendar: calendar), 0, "Пропущен целый день — серия прервана")
    }

    func testGap_restartsStreak_keepsLongest() {
        var progress = DailyProgress()
        progress.registerActivity(at: day(0), calendar: calendar)
        progress.registerActivity(at: day(1), calendar: calendar)
        progress.registerActivity(at: day(5), calendar: calendar)

        XCTAssertEqual(progress.streak(at: day(5), calendar: calendar), 1)
        XCTAssertEqual(progress.longestStreak, 2)
    }

    func testDailyGoal_isPerDay_andCountsAsActivity() {
        var progress = DailyProgress()
        progress.registerDailyGoal(at: day(0), calendar: calendar)

        XCTAssertTrue(progress.isDailyGoalCompleted(on: day(0, hour: 23), calendar: calendar))
        XCTAssertFalse(progress.isDailyGoalCompleted(on: day(1), calendar: calendar))
        XCTAssertTrue(progress.isActive(on: day(0), calendar: calendar))
        XCTAssertEqual(progress.streak(at: day(0), calendar: calendar), 1)
    }

    // MARK: - Заморозки серии

    private func progress(activeDays: [Int]) -> DailyProgress {
        var progress = DailyProgress()
        for offset in activeDays {
            progress.registerActivity(at: day(offset), calendar: calendar)
        }
        return progress
    }

    func testFreezes_earnedEverySevenDays_upToTwo() {
        XCTAssertEqual(progress(activeDays: Array(0..<6)).streakFreezes, 0)
        XCTAssertEqual(progress(activeDays: Array(0..<7)).streakFreezes, 1)
        XCTAssertEqual(progress(activeDays: Array(0..<14)).streakFreezes, 2)
        XCTAssertEqual(progress(activeDays: Array(0..<21)).streakFreezes, 2, "В запасе не больше двух")
    }

    /// Пропущенный день закрывает заморозка: серия сохраняется, но не растёт
    func testFreeze_keepsStreakOverMissedDay_withoutAddingDay() {
        var progress = progress(activeDays: Array(0..<7))

        XCTAssertEqual(progress.streak(at: day(8), calendar: calendar), 7)
        XCTAssertEqual(progress.frozenDays(at: day(8), calendar: calendar), 1)
        XCTAssertEqual(progress.availableFreezes(at: day(8), calendar: calendar), 0)
        XCTAssertEqual(progress.frozenDays(at: day(7), calendar: calendar), 0, "Вчера занимались — заморозка не нужна")

        progress.registerActivity(at: day(8), calendar: calendar)

        XCTAssertEqual(progress.streak(at: day(8), calendar: calendar), 8)
        XCTAssertEqual(progress.streakFreezes, 0)
        XCTAssertEqual(progress.frozenDays(at: day(8), calendar: calendar), 0)
    }

    func testTwoFreezes_coverTwoMissedDays() {
        var progress = progress(activeDays: Array(0..<14))

        progress.registerActivity(at: day(16), calendar: calendar)

        XCTAssertEqual(progress.streak(at: day(16), calendar: calendar), 15)
        XCTAssertEqual(progress.streakFreezes, 0)
    }

    /// Если заморозок не хватает, серия прерывается, а заморозки не тратятся
    func testMissedDaysBeyondFreezes_breakStreak_keepFreezes() {
        var progress = progress(activeDays: Array(0..<7))

        XCTAssertEqual(progress.streak(at: day(9), calendar: calendar), 0)
        XCTAssertEqual(progress.frozenDays(at: day(9), calendar: calendar), 0)
        XCTAssertEqual(progress.availableFreezes(at: day(9), calendar: calendar), 1)

        progress.registerActivity(at: day(9), calendar: calendar)

        XCTAssertEqual(progress.streak(at: day(9), calendar: calendar), 1)
        XCTAssertEqual(progress.streakFreezes, 1)
        XCTAssertEqual(progress.longestStreak, 7)
    }

    /// Данные прежних версий читаются без заморозок, серия сохраняется
    func testDecoding_withoutFreezes_keepsStreak() throws {
        let progress = progress(activeDays: [0, 1, 2])
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(progress)) as? [String: Any])
        json.removeValue(forKey: "streakFreezes")

        let decoded = try JSONDecoder().decode(DailyProgress.self, from: JSONSerialization.data(withJSONObject: json))

        XCTAssertEqual(decoded.streakFreezes, 0)
        XCTAssertEqual(decoded.streak(at: day(2), calendar: calendar), 3)
    }

    /// Заморозка, потраченная на одном устройстве, не возвращается с другого
    func testMerge_freezesFromLaterDevice() {
        var phone = progress(activeDays: Array(0..<7))
        phone.registerActivity(at: day(8), calendar: calendar)
        let tablet = progress(activeDays: Array(0..<7))

        for merged in [DailyProgress.merged(phone, tablet), DailyProgress.merged(tablet, phone)] {
            XCTAssertEqual(merged.streakFreezes, 0)
            XCTAssertEqual(merged.streak(at: day(8), calendar: calendar), 8)
        }
    }
}

@MainActor
final class StatsManagerReviewTests: XCTestCase {

    private var defaults: UserDefaults!
    private var suiteName: String!
    private var now: Date!

    override func setUp() {
        super.setUp()
        suiteName = "StatsManagerReviewTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        now = Date()
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    private func makeManager() -> StatsManager {
        StatsManager(userDefaults: defaults, now: { [unowned self] in self.now })
    }

    private func summary(_ outcomes: [(String, Bool)], isComplete: Bool = true) -> QuizSessionSummary {
        let items = outcomes.map {
            QuizQuestionOutcome(questionId: $0.0, category: "fiqh", difficulty: .medium, isCorrect: $0.1)
        }
        let correct = items.filter(\.isCorrect).count
        return QuizSessionSummary(
            correctAnswers: correct,
            totalQuestions: items.count,
            percentage: Double(correct) / Double(items.count) * 100,
            duration: 60,
            completedAt: now,
            outcomes: items,
            isComplete: isComplete,
            extendsDayStreak: isComplete
        )
    }

    // MARK: - Achievements

    private func makeAchievementManager() -> AchievementManager {
        AchievementManager(userDefaults: defaults)
    }

    private func context(
        stats: UserStats? = nil,
        dayStreak: Int = 0,
        bank: BankProgress? = nil,
        examsPassed: Int? = nil
    ) -> AchievementContext {
        AchievementContext(stats: stats ?? UserStats(), dayStreak: dayStreak, bankProgress: bank, examsPassed: examsPassed)
    }

    private func isUnlocked(_ type: AchievementType, in manager: AchievementManager) -> Bool {
        manager.achievements.first { $0.type == type }?.isUnlocked ?? false
    }

    /// «Баракат» и «Быстрый ум» — только за викторину от 10 вопросов: один сохранённый вопрос
    /// или ежедневная практика их не дают
    func testResultAchievements_requireMinimumQuestions() {
        let short = makeAchievementManager()
        short.checkAchievements(context(), quizResult: QuizResult(totalQuestions: 1, correctAnswers: 1, percentage: 100, timeSpent: 5))
        XCTAssertFalse(isUnlocked(.perfectScore, in: short))
        XCTAssertFalse(isUnlocked(.speedRunner, in: short))

        let full = makeAchievementManager()
        full.checkAchievements(context(), quizResult: QuizResult(totalQuestions: 10, correctAnswers: 10, percentage: 100, timeSpent: 60))
        XCTAssertTrue(isUnlocked(.perfectScore, in: full))
        XCTAssertTrue(isUnlocked(.speedRunner, in: full))
    }

    /// Счёт идеальных результатов для «Успешного» — по тому же правилу
    func testShortPerfectQuiz_doesNotCountAsPerfectScore() {
        let manager = makeManager()
        manager.recordQuizSession(summary([("q1", true)]))
        XCTAssertEqual(manager.stats.perfectScores, 0)

        manager.recordQuizSession(summary((1...10).map { ("t\($0)", true) }))
        XCTAssertEqual(manager.stats.perfectScores, 1)
    }

    /// «Постоянный», «Неделя знаний» и «Стойкий» — по серии дней: 5, 7 и 30
    func testStreakAchievements_useDayStreak() {
        let manager = makeAchievementManager()

        manager.checkAchievements(context(dayStreak: 4))
        XCTAssertFalse(isUnlocked(.streak, in: manager))
        XCTAssertEqual(manager.getAchievementProgress(for: .streak, context: context(dayStreak: 4))?.currentProgress, 4)

        manager.checkAchievements(context(dayStreak: 7))
        XCTAssertTrue(isUnlocked(.streak, in: manager))
        XCTAssertTrue(isUnlocked(.streakWeek, in: manager))
        XCTAssertFalse(isUnlocked(.streakMonth, in: manager))

        manager.checkAchievements(context(dayStreak: 30))
        XCTAssertTrue(isUnlocked(.streakMonth, in: manager))
    }

    func testMistakeAchievements_useCorrectedMistakes() {
        let manager = makeAchievementManager()
        var stats = UserStats()
        stats.correctedMistakes = 10

        manager.checkAchievements(context(stats: stats))
        XCTAssertTrue(isUnlocked(.mistakesLearned, in: manager))
        XCTAssertFalse(isUnlocked(.mistakesMastered, in: manager))

        stats.correctedMistakes = 50
        manager.checkAchievements(context(stats: stats))
        XCTAssertTrue(isUnlocked(.mistakesMastered, in: manager))
    }

    /// «Ищущий знания» — половина банка, «Мудрый» — весь банк; требование растёт вместе с банком
    func testBankAchievements_followBankSize() {
        let manager = makeAchievementManager()

        manager.checkAchievements(context(bank: BankProgress(studied: 363, total: 727)))
        XCTAssertFalse(isUnlocked(.master, in: manager))
        XCTAssertEqual(manager.getAchievementProgress(for: .master, context: context(bank: BankProgress(studied: 363, total: 727)))?.requirement, 364)

        manager.checkAchievements(context(bank: BankProgress(studied: 364, total: 727)))
        XCTAssertTrue(isUnlocked(.master, in: manager))
        XCTAssertFalse(isUnlocked(.legend, in: manager))

        manager.checkAchievements(context(bank: BankProgress(studied: 727, total: 727)))
        XCTAssertTrue(isUnlocked(.legend, in: manager))
    }

    /// Неизвестный банк (экзамен) и неизвестные экзамены (викторина) достижения не открывают
    func testUnknownData_doesNotUnlock() {
        let manager = makeAchievementManager()

        manager.checkAchievements(context(bank: nil, examsPassed: nil))

        XCTAssertFalse(isUnlocked(.master, in: manager))
        XCTAssertFalse(isUnlocked(.legend, in: manager))
        XCTAssertFalse(isUnlocked(.examPassed, in: manager))
        XCTAssertNil(manager.getAchievementProgress(for: .legend, context: context(bank: nil)))
    }

    func testExamPassedAchievement() {
        let manager = makeAchievementManager()

        manager.checkAchievements(context(examsPassed: 0))
        XCTAssertFalse(isUnlocked(.examPassed, in: manager))

        manager.checkAchievements(context(examsPassed: 1))
        XCTAssertTrue(isUnlocked(.examPassed, in: manager))
    }

    func testRefreshCurrentDate_keepsValuesForCurrentDay() {
        let manager = makeManager()
        manager.recordQuizSession(summary([("q1", true)]))
        XCTAssertTrue(manager.isActiveToday)

        now = now.addingTimeInterval(3 * 86_400)
        manager.refreshCurrentDate()

        XCTAssertFalse(manager.isActiveToday)
        XCTAssertEqual(manager.dayStreak, 0)
    }

    func testQuizMistakes_areScheduledForTomorrow_andStreakStarts() {
        let manager = makeManager()
        manager.recordQuizSession(summary([("q1", false), ("q2", true)]))

        XCTAssertEqual(manager.stats.wrongQuestionIds, ["q1"])
        XCTAssertEqual(manager.dueReviewCount, 0)
        XCTAssertEqual(manager.dayStreak, 1)

        now = now.addingTimeInterval(2 * 86_400)
        XCTAssertEqual(manager.dueReviewCount, 1)
    }

    func testReviewCorrectBeforeDue_keepsMistake() {
        let manager = makeManager()
        manager.recordQuizSession(summary([("q1", false)]))

        let result = manager.recordReviewAnswers(["q1": true], extendsDayStreak: true)

        XCTAssertEqual(result.notDue, 1)
        XCTAssertEqual(manager.stats.wrongQuestionIds, ["q1"], "Вопрос выучен только после интервальных повторений")
    }

    func testReviewThroughAllStages_removesMistake_andCountsCorrection() {
        let manager = makeManager()
        manager.recordQuizSession(summary([("q1", false)]))

        for days in [1, 3, 7, 14] {
            now = now.addingTimeInterval(Double(days + 1) * 86_400)
            _ = manager.recordReviewAnswers(["q1": true], extendsDayStreak: true)
        }

        XCTAssertTrue(manager.stats.wrongQuestionIds.isEmpty)
        XCTAssertEqual(manager.stats.correctedMistakes, 1)
        XCTAssertEqual(manager.reviewSchedule.count, 0)
    }

    func testState_persistsBetweenLaunches() {
        let manager = makeManager()
        manager.recordQuizSession(summary([("q1", false)]))
        manager.registerDailyGoal()

        let relaunched = makeManager()
        XCTAssertTrue(relaunched.reviewSchedule.isTracked("q1"))
        XCTAssertTrue(relaunched.isDailyGoalCompletedToday)
        XCTAssertEqual(relaunched.dayStreak, 1)
    }

    func testLegacyMistakes_becomeDueImmediately() throws {
        var legacy = UserStats()
        legacy.wrongQuestionIds = ["old"]
        defaults.set(try JSONEncoder().encode(legacy), forKey: "UserStats")

        let manager = makeManager()

        XCTAssertEqual(manager.dueReviewCount, 1)
    }

    func testIncompleteQuiz_countsAnswers_butNotAsCompletedSession() {
        let manager = makeManager()
        manager.recordQuizSession(summary([("q1", true), ("q2", false)], isComplete: false))

        // Ответы учтены
        XCTAssertEqual(manager.stats.totalQuestionsStudied, 2)
        XCTAssertEqual(manager.stats.correctAnswers, 1)
        XCTAssertEqual(manager.stats.wrongQuestionIds, ["q2"])

        // Сессия не засчитана как пройденная викторина и не начинает серию
        XCTAssertEqual(manager.stats.totalQuizzesCompleted, 0)
        XCTAssertTrue(manager.stats.recentQuizResults.isEmpty)
        XCTAssertEqual(manager.dayStreak, 0)
        XCTAssertFalse(manager.isActiveToday)
    }

    /// Прерванное повторение продвигает вопросы по расписанию, но день в серию не засчитывает
    func testIncompleteReview_updatesScheduleButNotStreak() {
        let manager = makeManager()
        manager.recordQuizSession(summary([("q1", false)], isComplete: false))
        now = now.addingTimeInterval(2 * 86_400)

        let result = manager.recordReviewAnswers(["q1": true], extendsDayStreak: false)

        XCTAssertEqual(result.advanced, 1)
        XCTAssertEqual(manager.dayStreak, 0)
        XCTAssertFalse(manager.isActiveToday)
    }

    func testIncompletePerfectQuiz_doesNotCountAsPerfectScore() {
        let manager = makeManager()
        manager.recordQuizSession(summary([("q1", true)], isComplete: false))

        XCTAssertEqual(manager.stats.perfectScores, 0)
    }

    /// Сброс достижений обнуляет счётчик изученных вопросов, но точность считается по ответам и не превышает 100%
    func testAchievementReset_keepsAccuracyBasedOnAnswers() {
        let manager = makeManager()
        manager.recordQuizSession(summary([("q1", true), ("q2", true), ("q3", false), ("q4", true)]))

        manager.resetAchievementProgress()

        XCTAssertEqual(manager.stats.totalQuestionsStudied, 0)
        XCTAssertEqual(manager.stats.accuracyPercentage, 75, accuracy: 0.001)
    }

    func testReset_clearsScheduleAndStreak() {
        let manager = makeManager()
        manager.recordQuizSession(summary([("q1", false)]))

        manager.resetStats()

        XCTAssertEqual(manager.reviewSchedule.count, 0)
        XCTAssertEqual(manager.dayStreak, 0)
    }
}

@MainActor
final class QuestionFormatTests: XCTestCase {

    func testShortKeys_categoryDifficulty() throws {
        let json = """
        [{"id": "q1", "q": "Вопрос?", "a": ["А", "Б"], "c": 1,
          "cat": "prophets", "d": "hard"}]
        """
        let question = try XCTUnwrap(QuestionsFile.decode(Data(json.utf8)).first)

        XCTAssertEqual(question.category, "prophets")
        XCTAssertEqual(question.difficulty, .hard)
    }

    func testOldFormat_withoutNewFields_stillLoads() throws {
        let json = """
        [{"id": "q1", "q": "Вопрос?", "a": ["А", "Б"], "c": 0}]
        """
        let question = try XCTUnwrap(QuestionsFile.decode(Data(json.utf8)).first)

        XCTAssertEqual(question.category, QuestionCategory.generalId)
        XCTAssertEqual(question.difficulty, .medium)
    }

    /// Индекс правильного ответа вне массива: вопрос отбрасывается, а не получает чужой правильный ответ
    func testCorrectIndexOutOfRange_questionIsSkipped() throws {
        let json = """
        [{"id": "q1", "q": "Вопрос?", "a": ["А", "Б"], "c": 0},
         {"id": "q2", "q": "Опечатка в c", "a": ["А", "Б", "В", "Г"], "c": 4}]
        """
        let questions = try QuestionsFile.decode(Data(json.utf8))

        XCTAssertEqual(questions.map(\.id), ["q1"])
    }

    func testCorrectIndexOnEmptyAnswer_questionIsSkipped() throws {
        let json = """
        [{"id": "q1", "q": "Вопрос?", "a": ["А", "Б"], "c": 0},
         {"id": "q2", "q": "Правильный ответ пустой", "a": ["А", "", "Б"], "c": 1}]
        """
        let questions = try QuestionsFile.decode(Data(json.utf8))

        XCTAssertEqual(questions.map(\.id), ["q1"])
    }

    func testEmptyAnswerBeforeCorrect_correctAnswerIsKept() throws {
        let json = """
        [{"id": "q1", "q": "Вопрос?", "a": ["А", "", "Б"], "c": 2}]
        """
        let question = try XCTUnwrap(QuestionsFile.decode(Data(json.utf8)).first)

        XCTAssertEqual(question.answers.map(\.text), ["А", "Б"])
        XCTAssertEqual(question.answers[question.correctIndex].text, "Б")
    }

    func testShuffle_keepsCategory() {
        let question = Question(
            id: "q1",
            text: "?",
            answers: [Answer(id: "a1", text: "A"), Answer(id: "a2", text: "B"), Answer(id: "a3", text: "C")],
            correctIndex: 2,
            category: "fiqh",
            difficulty: .easy
        )

        let shuffled = question.withAnswers(question.answers.reversed(), correctIndex: 0)

        XCTAssertEqual(shuffled.category, "fiqh")
        XCTAssertEqual(shuffled.answers[shuffled.correctIndex].id, "a3")
    }

    func testRefersToOtherAnswers_recognizesBothLanguages() {
        let aggregate = [
            "Всё перечисленное", "Все вышеперечисленное", "Всё выше перечисленное обозначает книгу Аллаха",
            "Всеми перечисленными названиями обозначается Книга Аллаха", "Оба варианта", "На обоих",
            "Ни один из перечисленных", "All of the above", "All of the listed names designate the Book of Allah",
            "Both", "None of the above",
            "Всё это является сунной", "Все три варианта относятся к сунне", "Во всех трёх значениях",
            "Все версии возможны", "Принимается свидетельство всех категорий", "All of this is sunnah",
            "All three options are sunnah", "In all three meanings", "All versions are possible",
            "The testimony of all categories is accepted"
        ]
        let ordinary = [
            "Аиша", "Всевышний Аллах", "Все пророки", "Allah", "All prophets", "Bothaina",
            "Все виды охоты дозволены", "All types of hunting are permitted", "Это сунна", "This is sunnah"
        ]

        for text in aggregate {
            XCTAssertTrue(Answer(id: "a", text: text).refersToOtherAnswers, text)
        }
        for text in ordinary {
            XCTAssertFalse(Answer(id: "a", text: text).refersToOtherAnswers, text)
        }
    }

    /// В обоих встроенных банках «Всё перечисленное» распознаётся в одних и тех же вопросах
    func testBundledQuestions_fixedLastAnswerMatchesInBothLanguages() throws {
        let russian = try QuestionsFile.loadBundled(for: .russian)
        let english = try QuestionsFile.loadBundled(for: .english)
        let fixedRussian = Set(russian.filter(\.isLastAnswerFixed).map(\.id))
        let fixedEnglish = Set(english.filter(\.isLastAnswerFixed).map(\.id))

        XCTAssertFalse(fixedRussian.isEmpty)
        XCTAssertEqual(fixedRussian, fixedEnglish)
    }

    /// «Всё перечисленное» всегда последний, остальные ответы перемешиваются, правильный ответ не теряется
    func testShuffle_fixedLastAnswer_staysLast() {
        let question = Question(
            id: "q1",
            text: "?",
            answers: (1...3).map { Answer(id: "a\($0)", text: "\($0)") } + [Answer(id: "a4", text: "Всё перечисленное")],
            correctIndex: 1,
            category: "fiqh",
            difficulty: .easy
        )

        var firstThreeOrders = Set<[String]>()
        for _ in 0..<200 {
            let shuffled = question.withShuffledAnswers()
            XCTAssertEqual(shuffled.answers.last?.id, "a4")
            XCTAssertEqual(shuffled.answers[shuffled.correctIndex].id, "a2")
            XCTAssertTrue(shuffled.isLastAnswerFixed)
            firstThreeOrders.insert(shuffled.answers.dropLast().map(\.id))
        }
        XCTAssertGreaterThan(firstThreeOrders.count, 1, "Остальные ответы должны перемешиваться")
    }

    func testShuffle_ordinaryLastAnswer_moves() {
        let question = Question(
            id: "q1",
            text: "?",
            answers: (1...4).map { Answer(id: "a\($0)", text: "\($0)") },
            correctIndex: 3,
            category: "fiqh",
            difficulty: .easy
        )

        let lastIds = Set((0..<200).map { _ in question.withShuffledAnswers().answers.last?.id })
        XCTAssertGreaterThan(lastIds.count, 1)
    }

    func testTopicResults_groupAndSortByVolume() {
        let outcomes = [
            QuizQuestionOutcome(questionId: "1", category: "fiqh", difficulty: .easy, isCorrect: true),
            QuizQuestionOutcome(questionId: "2", category: "seerah", difficulty: .easy, isCorrect: false),
            QuizQuestionOutcome(questionId: "3", category: "seerah", difficulty: .easy, isCorrect: true)
        ]

        let results = SessionReport.topicResults(for: outcomes)

        XCTAssertEqual(results.map(\.categoryId), ["seerah", "fiqh"])
        XCTAssertEqual(results.first?.correct, 1)
        XCTAssertEqual(results.first?.total, 2)
    }

    /// В викторине по теме разбивка по темам повторяла бы общий результат
    func testTopicSession_hasNoTopicBreakdown() {
        let topicResults = [SessionReport.TopicResult(categoryId: "fiqh", correct: 3, total: 5)]

        let topicReport = SessionReport(kind: .topic(.fiqh), topicResults: topicResults, mistakeIds: [], dayStreak: 1, review: nil)
        let standardReport = SessionReport(kind: .standard, topicResults: topicResults, mistakeIds: [], dayStreak: 1, review: nil)

        XCTAssertFalse(topicReport.hasTopicBreakdown)
        XCTAssertTrue(standardReport.hasTopicBreakdown)
    }

    func testTopicStat_isWeak_onlyWithEnoughAnswers() {
        var stat = TopicStat()
        stat.totalAnswers = 4
        stat.correctAnswers = 0
        XCTAssertFalse(stat.isWeak)

        stat.totalAnswers = 10
        stat.correctAnswers = 6
        XCTAssertTrue(stat.isWeak)

        stat.correctAnswers = 7
        XCTAssertFalse(stat.isWeak)
    }

    func testBalancedByTopic_takesFromEveryTopicBeforeRepeating() {
        let questions = (0..<10).map { index in
            Question(
                id: "q\(index)",
                text: "?",
                answers: [Answer(id: "a", text: "A"), Answer(id: "b", text: "B")],
                correctIndex: 0,
                category: index < 8 ? "fiqh" : (index == 8 ? "seerah" : "quran"),
                difficulty: .medium
            )
        }

        let selected = AdaptiveLearningEngine.balancedByTopic(questions, count: 5)

        XCTAssertEqual(selected.count, 5)
        XCTAssertEqual(Set(selected.map(\.category)), ["fiqh", "seerah", "quran"])
        XCTAssertEqual(Set(selected.map(\.id)).count, 5)
    }

    func testBundledQuestions_useKnownCategoriesAndDifficulties() throws {
        for language in [AppLanguage.russian, .english] {
            let questions = try QuestionsFile.loadBundled(for: language)
            XCTAssertFalse(questions.isEmpty)
            let known = Set(QuestionCategory.allCases.map(\.rawValue)).union([QuestionCategory.generalId])
            for question in questions {
                XCTAssertTrue(known.contains(question.category), "\(question.id): неизвестная тема \(question.category)")
            }
        }
    }
}

// MARK: - Даты ежедневных напоминаний: сегодня — только если занятий не было и время не прошло

@MainActor
final class DailyReminderTests: XCTestCase {

    private var calendar: Calendar!

    override func setUp() {
        super.setUp()
        calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
    }

    private func date(day: Int, hour: Int, minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour, minute: minute))!
    }

    func testNotStudiedToday_beforeReminderTime_startsToday() {
        let dates = NotificationManager.reminderDates(
            now: date(day: 1, hour: 10),
            reminderTime: date(day: 1, hour: 20, minute: 30),
            isActiveToday: false,
            calendar: calendar
        )

        XCTAssertEqual(dates.count, NotificationManager.reminderDays)
        XCTAssertEqual(dates.first, date(day: 1, hour: 20, minute: 30))
        XCTAssertEqual(dates.last, date(day: 7, hour: 20, minute: 30))
    }

    /// После занятия сегодняшнее напоминание не приходит
    func testStudiedToday_startsTomorrow() {
        let dates = NotificationManager.reminderDates(
            now: date(day: 1, hour: 10),
            reminderTime: date(day: 1, hour: 20),
            isActiveToday: true,
            calendar: calendar
        )

        XCTAssertEqual(dates.count, NotificationManager.reminderDays)
        XCTAssertEqual(dates.first, date(day: 2, hour: 20))
    }

    func testReminderTimePassed_startsTomorrow() {
        let dates = NotificationManager.reminderDates(
            now: date(day: 1, hour: 21),
            reminderTime: date(day: 1, hour: 20),
            isActiveToday: false,
            calendar: calendar
        )

        XCTAssertEqual(dates.first, date(day: 2, hour: 20))
    }

    /// Время берётся из сохранённой даты любого дня
    func testReminderTimeFromOtherDay_usesOnlyHourAndMinute() {
        let dates = NotificationManager.reminderDates(
            now: date(day: 10, hour: 8),
            reminderTime: date(day: 1, hour: 9, minute: 15),
            isActiveToday: false,
            days: 2,
            calendar: calendar
        )

        XCTAssertEqual(dates, [date(day: 10, hour: 9, minute: 15), date(day: 11, hour: 9, minute: 15)])
    }

    // MARK: - Текст напоминания

    /// Тексты на `count` дней подряд, начиная с 1 марта; ошибки к повторению — с дня `reviewFromDay`
    private func messages(count: Int = 7, review: Int = 0, reviewFromDay: Int = 1, streak: Int = 0) -> [ReminderMessage] {
        NotificationManager.reminderMessages(
            dates: (1...count).map { date(day: $0, hour: 20) },
            dayStreak: streak,
            dueReviewCount: { [calendar] date in
                calendar!.component(.day, from: date) >= reviewFromDay ? review : 0
            },
            calendar: calendar
        )
    }

    private func message(index: Int, count: Int = 7, review: Int = 0, streak: Int = 0) -> ReminderMessage {
        messages(count: count, review: review, streak: streak)[index]
    }

    private func isReview(_ message: ReminderMessage) -> Bool {
        if case .review = message { return true }
        return false
    }

    /// Последнее запланированное — мягкое, без упоминания ошибок и серии
    func testLastReminder_isFarewell() {
        XCTAssertEqual(message(index: 6, review: 3, streak: 10), .farewell)
        XCTAssertNotEqual(message(index: 0, count: 1), .farewell, "Единственное напоминание — не прощальное")
    }

    /// Серия в ближайшем напоминании важнее ошибок: её легко потерять, а повторение подождёт день
    func testStreakComesBeforeReview() {
        XCTAssertEqual(message(index: 0, review: 3, streak: 10), .streak(days: 10))
        XCTAssertEqual(message(index: 0, review: 3), .review(count: 3))
    }

    /// Ошибки — не два дня подряд, между ними обычные тексты: неделя не состоит из одного напоминания
    func testReviewReminders_alternateWithGeneral() {
        let withoutStreak = messages(review: 3)
        XCTAssertEqual(withoutStreak.map(isReview), [true, false, true, false, true, false, false])
        XCTAssertEqual(withoutStreak.last, .farewell)

        // После напоминания про серию ошибки — со следующего дня
        let withStreak = messages(review: 3, streak: 10)
        XCTAssertEqual(withStreak.first, .streak(days: 10))
        XCTAssertEqual(withStreak.map(isReview), [false, true, false, true, false, true, false])

        // Срок ошибок наступает не сразу — чередование начинается с этого дня
        XCTAssertEqual(messages(review: 3, reviewFromDay: 2).map(isReview), [false, true, false, true, false, true, false])
    }

    /// Серия — только в ближайшем напоминании и от трёх дней
    func testStreak_onlyInNearestReminder_fromThreeDays() {
        XCTAssertEqual(message(index: 0, streak: 3), .streak(days: 3))
        guard case .general = message(index: 0, streak: 2) else { return XCTFail("Короткая серия не упоминается") }
        guard case .general = message(index: 1, streak: 10) else { return XCTFail("К дальним дням серия может измениться") }
    }

    /// Обычные тексты меняются день ото дня
    func testGeneralMessages_rotateByDay() {
        let variants = messages(count: NotificationManager.generalMessageCount + 1).dropLast()

        XCTAssertEqual(Set(variants.map { "\($0)" }).count, NotificationManager.generalMessageCount)
    }
}

@MainActor
final class WidgetSnapshotTests: XCTestCase {

    private var calendar: Calendar!
    private var start: Date!
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        start = calendar.date(from: DateComponents(year: 2026, month: 3, day: 1, hour: 9))!
        suiteName = "WidgetSnapshotTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    private func day(_ offset: Int, hour: Int = 9) -> Date {
        calendar.date(byAdding: DateComponents(day: offset, hour: hour - 9), to: start)!
    }

    private func snapshot(_ progress: DailyProgress, dueDates: [Date] = []) -> WidgetSnapshot {
        WidgetSnapshot(
            currentStreak: progress.currentStreak,
            lastActiveDay: progress.lastActiveDay,
            streakFreezes: progress.streakFreezes,
            reviewDueDates: dueDates,
            languageCode: "ru"
        )
    }

    /// Виджет считает серию по тем же правилам, что приложение: в том числе обрыв через день без занятий
    func testStreak_matchesDailyProgress() {
        var progress = DailyProgress()
        progress.registerActivity(at: day(0), calendar: calendar)
        progress.registerActivity(at: day(1), calendar: calendar)
        let snapshot = snapshot(progress)

        for offset in 0...4 {
            for hour in [0, 23] {
                let date = day(offset, hour: hour)
                XCTAssertEqual(snapshot.streak(at: date, calendar: calendar), progress.streak(at: date, calendar: calendar))
                XCTAssertEqual(snapshot.isActive(on: date, calendar: calendar), progress.isActive(on: date, calendar: calendar))
            }
        }
        XCTAssertEqual(snapshot.streak(at: day(2, hour: 23), calendar: calendar), 2)
        XCTAssertEqual(snapshot.streak(at: day(3, hour: 0), calendar: calendar), 0)
    }

    /// Заморозка держит серию в виджете так же, как в приложении
    func testStreakWithFreeze_matchesDailyProgress() {
        var progress = DailyProgress()
        for offset in 0..<7 {
            progress.registerActivity(at: day(offset), calendar: calendar)
        }
        let snapshot = snapshot(progress)

        for offset in 6...10 {
            let date = day(offset)
            XCTAssertEqual(snapshot.streak(at: date, calendar: calendar), progress.streak(at: date, calendar: calendar))
            XCTAssertEqual(
                snapshot.isHeldByFreeze(at: date, calendar: calendar),
                progress.frozenDays(at: date, calendar: calendar) > 0
            )
        }
        XCTAssertEqual(snapshot.streak(at: day(8), calendar: calendar), 7)
        XCTAssertTrue(snapshot.isHeldByFreeze(at: day(8), calendar: calendar))
        XCTAssertEqual(snapshot.streak(at: day(9), calendar: calendar), 0)
    }

    /// Снимок прежней версии приложения читается без заморозок
    func testDecoding_withoutFreezes() throws {
        let old = #"{"currentStreak":3,"reviewDueDates":[],"languageCode":"ru"}"#

        let snapshot = try JSONDecoder().decode(WidgetSnapshot.self, from: Data(old.utf8))

        XCTAssertEqual(snapshot.streakFreezes, 0)
        XCTAssertEqual(snapshot.currentStreak, 3)
    }

    func testDueReviewCount_countsReachedDates() {
        let snapshot = snapshot(DailyProgress(), dueDates: [day(0, hour: 0), day(1, hour: 0), day(3, hour: 0)])

        XCTAssertEqual(snapshot.dueReviewCount(at: day(0)), 1)
        XCTAssertEqual(snapshot.dueReviewCount(at: day(1, hour: 0)), 2)
        XCTAssertEqual(snapshot.dueReviewCount(at: day(5)), 3)
    }

    /// Лента виджета: каждая полночь и сроки повторения внутри периода, без повторов и прошедших дат
    func testChangeDates_midnightsAndDueDates() {
        let dueDates = [day(-1), day(2, hour: 0), day(2, hour: 14), day(30)]
        let snapshot = snapshot(DailyProgress(), dueDates: dueDates)

        let dates = snapshot.changeDates(after: day(0), days: 3, calendar: calendar)

        XCTAssertEqual(dates, [day(1, hour: 0), day(2, hour: 0), day(2, hour: 14), day(3, hour: 0)])
    }

    func testStore_savesOnlyChanges() {
        let store = WidgetSnapshotStore(defaults: defaults)
        let first = WidgetSnapshot.empty(languageCode: "ru")
        var second = first
        second.currentStreak = 3

        XCTAssertNil(store.load())
        XCTAssertTrue(store.save(first))
        XCTAssertFalse(store.save(first), "Без изменений виджет не обновляется")
        XCTAssertTrue(store.save(second))
        XCTAssertEqual(store.load(), second)
    }

    func testStore_withoutAppGroup_doesNothing() {
        let store = WidgetSnapshotStore(defaults: nil)

        XCTAssertFalse(store.save(.empty(languageCode: "en")))
        XCTAssertNil(store.load())
    }

    /// Снимок берёт серию и сроки повторения из статистики, язык — из настроек приложения
    func testUpdater_buildsSnapshotFromStats() {
        let now = Date()
        let statsManager = StatsManager(userDefaults: defaults, now: { now })
        statsManager.recordReviewAnswers(["q1": false, "q2": false], extendsDayStreak: true)
        let settingsManager = SettingsManager(userDefaults: defaults)
        let updater = WidgetUpdater(
            statsManager: statsManager,
            settingsManager: settingsManager,
            store: WidgetSnapshotStore(defaults: defaults)
        )

        let snapshot = updater.snapshot()

        XCTAssertEqual(snapshot.streak(at: now), 1)
        XCTAssertTrue(snapshot.isActive(on: now))
        XCTAssertEqual(snapshot.reviewDueDates.count, 2)
        XCTAssertEqual(snapshot.dueReviewCount(at: now), statsManager.dueReviewCount)
        XCTAssertEqual(snapshot.languageCode, settingsManager.settings.language.languageCode)
    }
}

// MARK: - Закладки: отметка и снятие, слияние двух устройств, хранение, сброс статистики, чтение снимков без закладок

@MainActor
final class QuestionBookmarksTests: XCTestCase {

    private let day = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func at(_ seconds: Double) -> Date {
        day.addingTimeInterval(seconds)
    }

    func testSetAndRemove_newestFirst() {
        var bookmarks = QuestionBookmarks()
        bookmarks.set("q1", isBookmarked: true, at: at(0))
        bookmarks.set("q2", isBookmarked: true, at: at(10))
        bookmarks.set("q3", isBookmarked: true, at: at(20))
        bookmarks.set("q2", isBookmarked: false, at: at(30))

        XCTAssertEqual(bookmarks.orderedIds, ["q3", "q1"])
        XCTAssertEqual(bookmarks.count, 2)
        XCTAssertFalse(bookmarks.contains("q2"))
        XCTAssertNotNil(bookmarks.entries["q2"], "Снятая закладка хранится, чтобы не вернулась при синхронизации")
    }

    /// Повторная отметка не меняет время: место в списке сохраняется
    func testSettingSameState_keepsDate() {
        var bookmarks = QuestionBookmarks()
        bookmarks.set("q1", isBookmarked: true, at: at(0))
        bookmarks.set("q1", isBookmarked: true, at: at(100))

        XCTAssertEqual(bookmarks.entries["q1"]?.updatedAt, at(0))
    }

    func testMerge_laterChangeWins_inAnyOrder() {
        var phone = QuestionBookmarks()
        phone.set("q1", isBookmarked: true, at: at(0))
        phone.set("q1", isBookmarked: false, at: at(50))
        phone.set("q2", isBookmarked: true, at: at(0))
        var tablet = QuestionBookmarks()
        tablet.set("q1", isBookmarked: true, at: at(0))
        tablet.set("q3", isBookmarked: true, at: at(60))

        let merged = QuestionBookmarks.merged(phone, tablet)

        XCTAssertEqual(merged, QuestionBookmarks.merged(tablet, phone))
        XCTAssertEqual(merged.ids, ["q2", "q3"])
    }

    func testMerge_sameTime_keepsBookmark() {
        let added = QuestionBookmarks(entries: ["q1": BookmarkEntry(isBookmarked: true, updatedAt: at(0))])
        let removed = QuestionBookmarks(entries: ["q1": BookmarkEntry(isBookmarked: false, updatedAt: at(0))])

        XCTAssertTrue(QuestionBookmarks.merged(added, removed).contains("q1"))
        XCTAssertTrue(QuestionBookmarks.merged(removed, added).contains("q1"))
    }

    /// Снимок без закладок (записан до их появления) читается целиком
    func testSnapshot_withoutBookmarks_decodes() throws {
        var snapshot = SyncSnapshot()
        snapshot.questionPool.usedIds = ["q1"]
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: snapshot.encoded()) as? [String: Any])
        json.removeValue(forKey: "bookmarks")

        let decoded = try SyncSnapshot.decoded(from: JSONSerialization.data(withJSONObject: json))

        XCTAssertEqual(decoded.questionPool.usedIds, ["q1"])
        XCTAssertTrue(decoded.bookmarks.bookmarks.isEmpty)
    }

    func testSyncMerger_newerGeneration_replacesBookmarks() {
        var local = SyncSnapshot()
        local.bookmarks.bookmarks.set("q1", isBookmarked: true, at: at(0))
        var remote = SyncSnapshot()
        remote.bookmarks.epoch = SyncEpoch(id: "deleted", date: at(10))

        let merged = SyncMerger.merge(local: local, remote: remote, reviewBase: [:], deviceId: "me")

        XCTAssertTrue(merged.bookmarks.bookmarks.isEmpty)
        XCTAssertEqual(merged.bookmarks.epoch, remote.bookmarks.epoch)
    }
}

@MainActor
final class StatsManagerBookmarksTests: XCTestCase {

    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "StatsManagerBookmarksTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    private func question(_ id: String) -> Question {
        Question(
            id: id,
            text: "Вопрос \(id)",
            answers: [Answer(id: "a", text: "А"), Answer(id: "b", text: "Б")],
            correctIndex: 0,
            category: "fiqh",
            difficulty: .medium
        )
    }

    func testToggle_isStored_andSurvivesStatsReset() {
        let manager = StatsManager(userDefaults: defaults)
        manager.toggleBookmark("q1")
        manager.toggleBookmark("q2")
        manager.toggleBookmark("q2")

        manager.resetStats()

        let reloaded = StatsManager(userDefaults: defaults)
        XCTAssertEqual(reloaded.bookmarks.ids, ["q1"])
    }

    /// Только вопросы текущего банка, отмеченные последними — первыми
    func testBookmarkedQuestions_fromCurrentBank_newestFirst() {
        var now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let manager = StatsManager(userDefaults: defaults, now: { now })
        for id in ["q1", "removed", "q3"] {
            manager.toggleBookmark(id)
            now += 60
        }

        let questions = manager.getBookmarkedQuestions(from: [question("q1"), question("q2"), question("q3")])

        XCTAssertEqual(questions.map(\.id), ["q3", "q1"])
    }

    func testToggle_postsSyncedDataChange() {
        let manager = StatsManager(userDefaults: defaults)
        let posted = expectation(forNotification: .syncedDataDidChange, object: nil)

        manager.toggleBookmark("q1")

        wait(for: [posted], timeout: 1)
    }
}
