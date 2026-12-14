//
//  MistakesListView.swift
//  dinIslam
//
//  Мои ошибки: вопрос, правильный ответ, этап интервального повторения и дата следующего повторения.
//  Сначала — вопросы, срок повторения которых наступил.
//

import SwiftUI

struct MistakesListView: View {
    @Bindable var statsManager: StatsManager
    let loadQuestions: () async throws -> [Question]
    let onStartReview: () -> Void

    private enum LoadState {
        case loading
        case loaded([Question])
        case failed
    }

    @State private var loadState = LoadState.loading

    var body: some View {
        ZStack {
            AppBackground()

            switch loadState {
            case .loading:
                ProgressView()
                    .tint(DesignTokens.Colors.textPrimary)
            case .loaded(let questions):
                let tracked = sortedMistakes(questions)
                if tracked.isEmpty {
                    ContentUnavailableView(
                        "mistakes.emptyTitle".localized,
                        systemImage: "checkmark.seal",
                        description: Text("mistakes.emptyHint".localized)
                    )
                } else {
                    list(tracked)
                }
            case .failed:
                ContentUnavailableView {
                    Label("bookmarks.loadError".localized, systemImage: "exclamationmark.triangle")
                } actions: {
                    Button("exam.error.retry".localized, action: retry)
                        .buttonStyle(DSButtonStyle())
                }
            }
        }
        .navigationTitle("mistakes.title".localized)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .task {
            await load()
        }
    }

    /// Выученные во время показа экрана вопросы уходят из списка сразу (расписание — наблюдаемое)
    private func sortedMistakes(_ questions: [Question]) -> [(question: Question, item: ReviewItem)] {
        let items = statsManager.reviewSchedule.items
        return questions
            .compactMap { question in items[question.id].map { (question: question, item: $0) } }
            .sorted { lhs, rhs in
                lhs.item.dueDate != rhs.item.dueDate ? lhs.item.dueDate < rhs.item.dueDate : lhs.question.id < rhs.question.id
            }
    }

    private func list(_ mistakes: [(question: Question, item: ReviewItem)]) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: DesignTokens.Spacing.md) {
                GradientActionButton(
                    icon: "exclamationmark.arrow.circlepath",
                    title: "stats.repeatMistakes".localized,
                    subtitle: "mistakes.count".localized(count: mistakes.count, arguments: mistakes.count),
                    gradient: [DesignTokens.Colors.amberGradientStart, DesignTokens.Colors.amberGradientEnd],
                    action: onStartReview
                )
                .padding(.bottom, DesignTokens.Spacing.xs)

                ForEach(mistakes, id: \.question.id) { entry in
                    MistakeRow(question: entry.question, item: entry.item)
                }
            }
            .padding(.horizontal, DesignTokens.Spacing.xxl)
            .padding(.top, DesignTokens.Spacing.lg)
            .padding(.bottom, DesignTokens.Spacing.xxxl)
        }
    }

    private func retry() {
        Task { await load() }
    }

    private func load() async {
        if case .failed = loadState {
            loadState = .loading
        }
        do {
            loadState = .loaded(try await loadQuestions())
        } catch is CancellationError {
            return
        } catch {
            AppLogger.error("Failed to load questions for mistakes list", error: error, category: AppLogger.data)
            loadState = .failed
        }
    }
}

private struct MistakeRow: View {
    let question: Question
    let item: ReviewItem

    private var correctAnswer: String? {
        question.answers.indices.contains(question.correctIndex) ? question.answers[question.correctIndex].text : nil
    }

    private var stageText: String {
        let total = ReviewSchedule.intervalsInDays.count
        return "mistakes.stage".localized(arguments: min(item.stage, total), total)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            Text(question.text)
                .font(DesignTokens.Typography.bodyRegular)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            if let correctAnswer {
                Label(correctAnswer, systemImage: "checkmark.circle.fill")
                    .font(DesignTokens.Typography.secondaryRegular)
                    .foregroundStyle(DesignTokens.Colors.success)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: DesignTokens.Spacing.md) {
                if let next = ReviewDateText.nextReview(item.dueDate) {
                    Label(next, systemImage: "calendar")
                }
                Spacer(minLength: 0)
                Text(stageText)
            }
            .font(DesignTokens.Typography.label)
            .foregroundStyle(DesignTokens.Colors.textTertiary)
        }
        .padding(DesignTokens.Spacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glowBorder()
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    NavigationStack {
        MistakesListView(
            statsManager: StatsManager(),
            loadQuestions: { [] },
            onStartReview: {}
        )
    }
}
