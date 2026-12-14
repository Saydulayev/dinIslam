//
//  DefaultStartNavigationCoordinator.swift
//  dinIslam
//
//  Created by Saydulayev on 13.11.25.
//

import SwiftUI

@MainActor
final class DefaultStartNavigationCoordinator: StartNavigationCoordinating {
    var navigationPath = NavigationPath()
    
    func showQuiz() {
        navigationPath.append(StartRoute.quiz)
    }
    
    func showResult(_ snapshot: StartRoute.ResultSnapshot) {
        navigationPath.append(StartRoute.result(snapshot))
    }
    
    func showAchievements() {
        navigationPath.append(StartRoute.achievements)
    }
    
    func showSettings() {
        navigationPath.append(StartRoute.settings)
    }
    
    func showProfile() {
        navigationPath.append(StartRoute.profile)
    }
    
    func showExam() {
        navigationPath.append(StartRoute.exam)
    }
    
    func showExamHistory() {
        navigationPath.append(StartRoute.examHistory)
    }

    func showTopics() {
        navigationPath.append(StartRoute.topics)
    }
    
    func showBookmarks() {
        navigationPath.append(StartRoute.bookmarks)
    }
    
    func showMistakes() {
        navigationPath.append(StartRoute.mistakes)
    }
    
    func resetNavigation() {
        navigationPath = NavigationPath()
    }
    
    func finishExamSession() {
        if !navigationPath.isEmpty {
            navigationPath.removeLast()
        }
    }
    
    func showBankCompletion(totalQuestions: Int) {
        navigationPath.append(StartRoute.bankCompletion(totalQuestions: totalQuestions))
    }
}

