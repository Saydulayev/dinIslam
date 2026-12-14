//
//  ProfileViewHelpers.swift
//  dinIslam
//
//  Created by Saydulayev on 13.11.25.
//

import SwiftUI

#if os(iOS)
import UIKit
#endif

enum ProfileViewHelpers {
    static func syncIcon(for state: ProfileManager.SyncState) -> String {
        switch state {
        case .idle:
            return "checkmark.circle.fill"
        case .syncing:
            return "arrow.triangle.2.circlepath.circle.fill"
        case .failed:
            return "exclamationmark.triangle.fill"
        }
    }

    static func syncColor(for state: ProfileManager.SyncState) -> Color {
        switch state {
        case .idle:
            return DesignTokens.Colors.success
        case .syncing:
            return DesignTokens.Colors.iconBlue
        case .failed:
            return DesignTokens.Colors.warning
        }
    }

    static func syncMessage(
        for manager: ProfileManager,
        settingsManager: SettingsManager
    ) -> String {
        switch manager.syncState {
        case .idle:
            if let date = manager.profile.metadata.lastSyncedAt {
                let formatter = RelativeDateTimeFormatter()
                // Локаль по языку приложения, а не системы
                formatter.locale = Locale(identifier: settingsManager.settings.language.resolved == .english ? "en_US" : "ru_RU")
                
                // Синхронизация меньше минуты назад — «только что». Время записи бывает на доли секунды
                // позже текущего, и форматтер писал «через 0 секунд»
                let now = Date()
                let relativeTime = now.timeIntervalSince(date) < 60
                    ? "profile.sync.justNow".localized
                    : formatter.localizedString(for: date, relativeTo: now)
                let formatString = "profile.sync.lastSync".localized
                return String(format: formatString, relativeTime)
            }
            return "profile.sync.never".localized
        case .syncing:
            return "profile.sync.inProgress".localized
        case .failed(let message):
            // Message is already user-friendly, no need to format
            return message
        }
    }

    static func iCloudStatusMessage(for status: ProfileManager.ICloudStatus) -> String {
        switch status {
        case .checking:
            return "profile.icloud.checking".localized
        case .available:
            return "profile.sync.never".localized
        case .noAccount:
            return "profile.icloud.noAccount".localized
        case .restricted:
            return "profile.icloud.restricted".localized
        case .unavailable:
            return "profile.icloud.unavailable".localized
        }
    }

    static func avatarExists(for manager: ProfileManager) -> Bool {
        guard let url = manager.profile.avatarURL else { return false }
        let fileManager = FileManager.default
        return fileManager.fileExists(atPath: url.path)
    }

    #if os(iOS)
    /// Чтение и декодирование файла уходит с главного потока; изображение уменьшается
    /// до размера, достаточного для показа (фото могло прийти из iCloud любого размера)
    static func loadAvatarImage(from url: URL?) async -> Image? {
        guard let url else { return nil }
        let uiImage = await Task.detached(priority: .userInitiated) {
            AvatarImageProcessor.thumbnail(atFileURL: url, maxPixelSize: 1024).map { UIImage(cgImage: $0) }
        }.value
        return uiImage.map { Image(uiImage: $0) }
    }
    #endif
}

