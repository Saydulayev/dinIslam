//
//  WidgetUpdater.swift
//  dinIslam
//
//  Передаёт виджету серию дней и сроки повторения: при запуске, после изменения данных
//  на устройстве и данных из iCloud, при уходе в фон и при смене языка.
//

import Foundation
import WidgetKit

final class WidgetUpdater {
    private let statsManager: StatsManager
    private let settingsManager: SettingsManager
    private let store: WidgetSnapshotStore
    private var dataChangeTask: Task<Void, Never>?
    private var syncApplyTask: Task<Void, Never>?

    init(
        statsManager: StatsManager,
        settingsManager: SettingsManager,
        store: WidgetSnapshotStore = WidgetSnapshotStore()
    ) {
        self.statsManager = statsManager
        self.settingsManager = settingsManager
        self.store = store

        dataChangeTask = Task { @MainActor [weak self] in
            for await _ in NotificationCenter.default.notifications(named: .syncedDataDidChange) {
                self?.update()
            }
        }
        syncApplyTask = Task { @MainActor [weak self] in
            for await _ in NotificationCenter.default.notifications(named: .syncedDataDidApply) {
                self?.update()
            }
        }
    }

    deinit {
        dataChangeTask?.cancel()
        syncApplyTask?.cancel()
    }

    func update() {
        guard store.save(snapshot()) else { return }
        WidgetCenter.shared.reloadAllTimelines()
    }

    func snapshot() -> WidgetSnapshot {
        let dailyProgress = statsManager.dailyProgress
        return WidgetSnapshot(
            currentStreak: dailyProgress.currentStreak,
            lastActiveDay: dailyProgress.lastActiveDay,
            streakFreezes: dailyProgress.streakFreezes,
            reviewDueDates: statsManager.reviewSchedule.items.values.map(\.dueDate).sorted(),
            languageCode: settingsManager.settings.language.languageCode
        )
    }
}
