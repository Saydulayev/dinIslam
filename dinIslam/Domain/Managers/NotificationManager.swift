//
//  NotificationManager.swift
//  dinIslam
//
//  Created by Saydulayev on 20.10.25.
//

import Foundation
import UserNotifications
import OSLog
import SwiftUI

/// Данные для ежедневного напоминания (StatsManager)
protocol DailyReminderContextProviding: AnyObject {
    /// Занятие сегодня уже было — сегодняшнее напоминание не нужно
    var isActiveToday: Bool { get }
    func dueReviewCount(at date: Date) -> Int
    /// Серия дней на указанный момент, если до него занятий не будет
    func dayStreak(at date: Date) -> Int
}

/// О чём напоминание. Без давления: одно напоминание в день, спокойный тон
enum ReminderMessage: Equatable {
    /// Ошибки, срок повторения которых наступил к этому дню
    case review(count: Int)
    /// Серия — только в ближайшем напоминании: к дальним дням она может измениться
    case streak(days: Int)
    /// Последнее из запланированных: приложение не открывали неделю, дальше напоминаний нет
    case farewell
    /// Обычные тексты по очереди, чтобы не повторялись каждый день
    case general(variant: Int)
}

/// @Observable: экраны получают менеджер через кастомный @Environment-ключ,
/// и SwiftUI отслеживает чтение свойств только у @Observable-объектов
@Observable
class NotificationManager {
    var isNotificationEnabled = false
    /// Время напоминания хранится как часы и минуты, а не как момент времени:
    /// после смены часового пояса напоминание приходит в те же 20:00 по местному времени
    private(set) var reminderHour = 20
    private(set) var reminderMinute = 0
    
    var reminderTime: Date {
        get {
            Calendar.current.date(bySettingHour: reminderHour, minute: reminderMinute, second: 0, of: Date()) ?? Date()
        }
        set {
            let time = Calendar.current.dateComponents([.hour, .minute], from: newValue)
            reminderHour = time.hour ?? 20
            reminderMinute = time.minute ?? 0
        }
    }
    var hasPermission = false
    /// Пользователь отказал: системный запрос больше не появится, включить можно только в Настройках
    var isPermissionDenied = false
    
    /// Откуда напоминание узнаёт о сегодняшних занятиях и ошибках к повторению
    @ObservationIgnored weak var reminderContext: DailyReminderContextProviding?
    
    @ObservationIgnored private let center = UNUserNotificationCenter.current()
    @ObservationIgnored private let localizationProvider: LocalizationProviding
    @ObservationIgnored private var dataChangeTask: Task<Void, Never>?
    @ObservationIgnored private var syncApplyTask: Task<Void, Never>?
    
    /// На сколько дней вперёд планируются напоминания. Каждый день — отдельный запрос:
    /// так текст учитывает ошибки к повторению на этот день, а сегодняшнее можно пропустить
    static let reminderDays = 7
    private static let reminderIds = (0..<reminderDays).map { "daily_reminder_\($0)" }
    /// Повторяющееся напоминание и напоминание о серии из прежних версий
    private static let legacyReminderIds = ["daily_reminder", "streak_reminder"]
    /// С какой длины серия упоминается в напоминании
    static let streakMessageMinimum = 3
    static let generalMessageCount = 4
    
    init(localizationProvider: LocalizationProviding? = nil) {
        self.localizationProvider = localizationProvider ?? LocalizationManager()
        checkNotificationPermission()
        loadSettings()
        
        // После занятия (и любого другого изменения данных) сегодняшнее напоминание уже не нужно
        dataChangeTask = Task { @MainActor [weak self] in
            for await _ in NotificationCenter.default.notifications(named: .syncedDataDidChange) {
                self?.scheduleDailyReminder()
            }
        }
        // Занятие на другом устройстве тоже делает сегодняшнее напоминание ненужным
        syncApplyTask = Task { @MainActor [weak self] in
            for await _ in NotificationCenter.default.notifications(named: .syncedDataDidApply) {
                self?.scheduleDailyReminder()
            }
        }
    }
    
    deinit {
        dataChangeTask?.cancel()
        syncApplyTask?.cancel()
    }
    
    // MARK: - Permission Management
    
    func requestNotificationPermission() async -> Bool {
        do {
            let granted = try await center.requestAuthorization(options: [.alert, .badge, .sound])
            hasPermission = granted
            isPermissionDenied = !granted
            if granted {
                isNotificationEnabled = true
                scheduleDailyReminder()
            }
            return granted
        } catch {
            AppLogger.error("Error requesting notification permission", error: error, category: AppLogger.ui)
            return false
        }
    }
    
    /// Возврат в приложение: значок и доставленные напоминания убираются, разрешение перечитывается
    /// (его могли изменить в Настройках), напоминания планируются заново — например, после смены
    /// часового пояса или занятия на другом устройстве
    func appDidBecomeActive() {
        center.setBadgeCount(0) { _ in }
        center.removeAllDeliveredNotifications()
        center.getNotificationSettings { [weak self] settings in
            guard let self = self else { return }
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.hasPermission = settings.authorizationStatus == .authorized
                self.isPermissionDenied = settings.authorizationStatus == .denied
                self.scheduleDailyReminder()
            }
        }
    }
    
    /// Разрешение могли изменить в Настройках
    func checkNotificationPermission() {
        center.getNotificationSettings { [weak self] settings in
            guard let self = self else { return }
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.hasPermission = settings.authorizationStatus == .authorized
                self.isPermissionDenied = settings.authorizationStatus == .denied
            }
        }
    }
    
    // MARK: - Notification Scheduling
    
    /// Перепланирует напоминания на ближайшие дни: текст — на текущем языке,
    /// сегодня — только если занятий ещё не было. Вызывается при изменении данных,
    /// уходе приложения в фон и смене языка
    func scheduleDailyReminder() {
        // Без данных о занятиях (экземпляры для превью и запасные) не планируем:
        // иначе они перезаписали бы напоминания основного экземпляра
        guard hasPermission && isNotificationEnabled, let reminderContext else { return }
        
        cancelDailyReminder()
        
        let calendar = Calendar.current
        let dates = Self.reminderDates(
            now: Date(),
            reminderTime: reminderTime,
            isActiveToday: reminderContext.isActiveToday,
            calendar: calendar
        )
        
        let messages = Self.reminderMessages(
            dates: dates,
            dayStreak: dates.first.map { reminderContext.dayStreak(at: $0) } ?? 0,
            dueReviewCount: { reminderContext.dueReviewCount(at: $0) },
            calendar: calendar
        )
        
        for (identifier, (date, message)) in zip(Self.reminderIds, zip(dates, messages)) {
            let content = UNMutableNotificationContent()
            content.title = localizationProvider.localizedString(for: "notification.title")
            content.body = reminderBody(message)
            content.sound = .default
            content.badge = 1
            
            let trigger = UNCalendarNotificationTrigger(
                dateMatching: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date),
                repeats: false
            )
            
            center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)) { error in
                if let error = error {
                    AppLogger.error("Error scheduling notification", error: error, category: AppLogger.ui)
                }
            }
        }
    }
    
    func cancelDailyReminder() {
        center.removePendingNotificationRequests(withIdentifiers: Self.reminderIds + Self.legacyReminderIds)
    }
    
    /// Даты напоминаний: сегодня — если занятий ещё не было и время не прошло, затем следующие дни
    static func reminderDates(
        now: Date,
        reminderTime: Date,
        isActiveToday: Bool,
        days: Int = reminderDays,
        calendar: Calendar = .current
    ) -> [Date] {
        let time = calendar.dateComponents([.hour, .minute], from: reminderTime)
        let today = calendar.startOfDay(for: now)
        
        var result: [Date] = []
        var offset = 0
        while result.count < days {
            defer { offset += 1 }
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  let date = calendar.date(bySettingHour: time.hour ?? 20, minute: time.minute ?? 0, second: 0, of: day) else {
                break
            }
            if offset == 0 && (isActiveToday || date <= now) {
                continue
            }
            result.append(date)
        }
        return result
    }
    
    /// Тексты напоминаний на все запланированные дни: последнее — прощальное; ближайшее — про серию
    /// от трёх дней (её легко потерять, повторение подождёт день); ошибки к повторению — не два дня подряд,
    /// между ними обычный текст дня. Иначе при неповторённых ошибках всю неделю приходил бы один текст.
    /// `dayStreak` — серия к ближайшему напоминанию
    static func reminderMessages(
        dates: [Date],
        dayStreak: Int,
        dueReviewCount: (Date) -> Int,
        calendar: Calendar = .current
    ) -> [ReminderMessage] {
        var previousWasReview = false
        return dates.enumerated().map { index, date in
            let message: ReminderMessage
            if dates.count > 1 && index == dates.count - 1 {
                message = .farewell
            } else if index == 0 && dayStreak >= streakMessageMinimum {
                message = .streak(days: dayStreak)
            } else if !previousWasReview, case let count = dueReviewCount(date), count > 0 {
                message = .review(count: count)
            } else {
                let dayOfYear = calendar.ordinality(of: .day, in: .year, for: date) ?? 0
                message = .general(variant: dayOfYear % generalMessageCount)
            }
            if case .review = message { previousWasReview = true } else { previousWasReview = false }
            return message
        }
    }
    
    private func reminderBody(_ message: ReminderMessage) -> String {
        switch message {
        case .review(let count):
            return pluralText("notification.body.review", count: count)
        case .streak(let days):
            return pluralText("notification.body.streak", count: days)
        case .farewell:
            return localizationProvider.localizedString(for: "notification.body.farewell")
        case .general(let variant):
            if variant == 0 {
                return pluralText("notification.body.daily", count: DailyProgress.dailyGoalQuestions)
            }
            return localizationProvider.localizedString(for: "notification.body.general.\(variant)")
        }
    }
    
    private func pluralText(_ key: String, count: Int) -> String {
        let key = PluralRules.key(for: key, count: count, language: localizationProvider.currentLanguage)
        return String(format: localizationProvider.localizedString(for: key), count)
    }
    
    // MARK: - Settings Management
    
    private func loadSettings() {
        let defaults = UserDefaults.standard
        isNotificationEnabled = defaults.bool(forKey: "notification_enabled")
        
        // По умолчанию — 20:00
        if defaults.object(forKey: "reminder_hour") != nil {
            reminderHour = min(max(defaults.integer(forKey: "reminder_hour"), 0), 23)
            reminderMinute = min(max(defaults.integer(forKey: "reminder_minute"), 0), 59)
        } else if let savedTime = defaults.object(forKey: "reminder_time") as? Date {
            // Прежние версии хранили момент времени
            reminderTime = savedTime
        }
        
        // Schedule notifications if enabled and permission is granted
        // Check permission asynchronously and schedule if needed
        center.getNotificationSettings { [weak self] settings in
            guard let self = self else { return }
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.hasPermission = settings.authorizationStatus == .authorized
                self.isPermissionDenied = settings.authorizationStatus == .denied
                if self.hasPermission && self.isNotificationEnabled {
                    self.scheduleDailyReminder()
                }
            }
        }
    }
    
    func saveSettings() {
        let defaults = UserDefaults.standard
        defaults.set(isNotificationEnabled, forKey: "notification_enabled")
        defaults.set(reminderHour, forKey: "reminder_hour")
        defaults.set(reminderMinute, forKey: "reminder_minute")
        defaults.removeObject(forKey: "reminder_time")
        
        if isNotificationEnabled {
            scheduleDailyReminder()
        } else {
            cancelDailyReminder()
        }
    }
    
    func updateReminderTime(_ newTime: Date) {
        reminderTime = newTime
        saveSettings()
    }
    
    func toggleNotifications(_ enabled: Bool) {
        isNotificationEnabled = enabled
        saveSettings()
    }
}
