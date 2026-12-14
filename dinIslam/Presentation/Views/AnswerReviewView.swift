//
//  AnswerReviewView.swift
//  dinIslam
//
//  Разбор ответов после сессии: вопрос, ответ пользователя и правильный ответ.
//

import SwiftUI

struct AnswerReviewView: View {
    let items: [AnsweredQuestion]

    @Environment(\.dismiss) private var dismiss
    @State private var showsOnlyMistakes = false

    /// Номер вопроса — его место в сессии, а не в отфильтрованном списке
    private var visibleItems: [(number: Int, item: AnsweredQuestion)] {
        items.enumerated()
            .map { (number: $0.offset + 1, item: $0.element) }
            .filter { !showsOnlyMistakes || !$0.item.isCorrect }
    }

    private var hasMistakes: Bool {
        items.contains { !$0.isCorrect }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()

                ScrollView {
                    LazyVStack(spacing: DesignTokens.Spacing.lg) {
                        if hasMistakes {
                            Picker("answerReview.title".localized, selection: $showsOnlyMistakes) {
                                Text("answerReview.filter.all".localized).tag(false)
                                Text("answerReview.filter.mistakes".localized).tag(true)
                            }
                            .pickerStyle(.segmented)
                        }

                        ForEach(visibleItems, id: \.item.id) { entry in
                            AnsweredQuestionRow(number: entry.number, item: entry.item)
                        }
                    }
                    .padding(DesignTokens.Spacing.xxl)
                }
            }
            .navigationTitle("answerReview.title".localized)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("settings.done".localized) {
                        dismiss()
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

private struct AnsweredQuestionRow: View {
    let number: Int
    let item: AnsweredQuestion

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.md) {
            HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.sm) {
                Image(systemName: item.isCorrect ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .foregroundStyle(item.isCorrect ? DesignTokens.Colors.success : DesignTokens.Colors.iconRed)
                    .accessibilityLabel((item.isCorrect ? "answerReview.correct" : "answerReview.incorrect").localized)
                Text(verbatim: "\(number). \(item.text)")
                    .font(DesignTokens.Typography.secondarySemibold)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            answerLine(
                title: "answerReview.yourAnswer".localized,
                text: item.selectedAnswer,
                color: item.isCorrect ? DesignTokens.Colors.success : DesignTokens.Colors.iconRed
            )
            if !item.isCorrect {
                answerLine(
                    title: "answerReview.correctAnswer".localized,
                    text: item.correctAnswer,
                    color: DesignTokens.Colors.success
                )
            }
        }
        .padding(DesignTokens.Spacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glowBorder()
        .accessibilityElement(children: .combine)
    }

    private func answerLine(title: String, text: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: title)
                .font(DesignTokens.Typography.label)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            Text(verbatim: text)
                .font(DesignTokens.Typography.secondaryRegular)
                .foregroundStyle(color)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

#Preview {
    AnswerReviewView(items: [
        AnsweredQuestion(id: "1", text: "Текст вопроса", selectedAnswer: "Ответ А", correctAnswer: "Ответ А", isCorrect: true),
        AnsweredQuestion(id: "2", text: "Текст другого вопроса", selectedAnswer: "Ответ Б", correctAnswer: "Ответ В", isCorrect: false)
    ])
}
