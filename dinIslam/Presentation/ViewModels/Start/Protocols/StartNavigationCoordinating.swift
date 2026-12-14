//
//  StartNavigationCoordinating.swift
//  dinIslam
//
//  Created by Saydulayev on 13.11.25.
//

import SwiftUI

protocol StartNavigationCoordinating: AnyObject {
    var navigationPath: NavigationPath { get set }
    
    func showQuiz()
    func showResult(_ snapshot: StartRoute.ResultSnapshot)
    func showAchievements()
    func showSettings()
    func showProfile()
    func showExam()
    func showExamHistory()
    func showTopics()
    func showBookmarks()
    func showMistakes()
    func resetNavigation()
    func finishExamSession()
    func showBankCompletion(totalQuestions: Int)
}

