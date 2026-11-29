//
//  PaperChatViewModel.swift
//  LiteratureLegends · PaperChat
//
//  Manages question history, daily allowance, and pending conversation saves.

import Foundation
import Observation

@MainActor
@Observable
final class PaperChatViewModel {
    static let maxQuestionLength = 1_000
    static let truncationNote = "\n\n_(Answer shortened to stay within the length limit.)_"

    let paper: Paper
    /// OCR text of a scanned document, sent to the model as an extra source.
    let documentText: String?
    var draft = ""
    private(set) var messages: [ChatMessage] = []
    private(set) var isSending = false
    private(set) var failedQuestion: String?
    private(set) var pendingTurns: [(question: ChatMessage, answer: ChatMessage)] = []
    private(set) var isSaving = false
    private(set) var errorMessage: String? {
        didSet {
            if let errorMessage {
                Self.logError(errorMessage)
            }
        }
    }
    /// Questions left today; copied from the limiter so the view observes changes.
    private(set) var remainingToday: Int

    private let service: any ChatService
    private let limiter: DailyQuestionLimiter
    private let persistence: (any ChatPersisting)?

    /// `limiter` defaults to a UserDefaults-backed limit of 20 questions per day.
    init(
        paper: Paper,
        service: any ChatService,
        limiter: DailyQuestionLimiter? = nil,
        history: [ChatMessage] = [],
        persistence: (any ChatPersisting)? = nil,
        documentText: String? = nil
    ) {
        let limiter = limiter ?? DailyQuestionLimiter()
        self.paper = paper
        self.documentText = documentText
        self.messages = history
        self.service = service
        self.limiter = limiter
        self.persistence = persistence
        self.remainingToday = limiter.remainingToday
        if !service.isConfigured {
            errorMessage = ChatError.missingAPIKey.message
            Self.logError(ChatError.missingAPIKey.message)
        }
    }

    private static func logError(_ message: String) {
        NSLog("[PaperChat] %@", message)
    }

    var isConfigured: Bool { service.isConfigured }
    var trimmedDraft: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }
    var isDraftTooLong: Bool { trimmedDraft.count > Self.maxQuestionLength }
    var hasReachedDailyLimit: Bool { remainingToday == 0 }

    var canSend: Bool {
        isConfigured && !isSending && !isSaving && !trimmedDraft.isEmpty && !isDraftTooLong && !hasReachedDailyLimit
    }

    /// "[1] Title (Year)" for the source footer.
    var sourceLabel: String {
        if paper.isScanOnly { return "[1] Scanned document" }
        let base = paper.displayYear.map { "[1] \(paper.title) (\($0))" } ?? "[1] \(paper.title)"
        let hasScan = !(documentText?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        return hasScan ? base + "  [2] Scanned pages" : base
    }

    func retrySaving() async {
        guard !isSending else { return }
        await savePendingTurns()
    }

    private func savePendingTurns() async {
        guard let persistence, !isSaving else { return }
        isSaving = true
        defer { isSaving = false }
        do {
            while let turn = pendingTurns.first {
                try await persistence.saveTurn(userMessage: turn.question, assistantMessage: turn.answer, paperTitle: paper.title)
                pendingTurns.removeFirst()
            }
        } catch {
            Self.logError(ProjectServiceError(error).message)
        }
    }

    func send() async {
        await send(trimmedDraft)
    }

    func retryQuestion() async {
        if let failedQuestion { await send(failedQuestion) }
    }

    private func send(_ question: String) async {
        guard !isSending, !isSaving else { return }
        guard isConfigured else { errorMessage = ChatError.missingAPIKey.message; return }
        guard !question.isEmpty else { return }
        guard question.count <= Self.maxQuestionLength else {
            errorMessage = "Questions can be up to \(Self.maxQuestionLength.formatted()) characters."
            return
        }
        guard limiter.canAsk else {
            errorMessage = "You've reached today's limit of \(limiter.limit) questions. Come back tomorrow!"
            return
        }

        let history = messages
        let userMessage = ChatMessage(role: .user, text: question)
        messages.append(userMessage)
        if trimmedDraft == question { draft = "" }
        failedQuestion = nil
        errorMessage = nil
        isSending = true
        defer { isSending = false }

        do {
            let reply = try await service.answer(
                question: question,
                about: paper,
                documentText: documentText,
                history: history
            )
            let assistantMessage = ChatMessage(
                role: .assistant,
                text: reply.text + (reply.isTruncated ? Self.truncationNote : "")
            )
            messages.append(assistantMessage)
            limiter.recordQuestion()
            remainingToday = limiter.remainingToday
            if persistence != nil {
                pendingTurns.append((userMessage, assistantMessage))
                await savePendingTurns()
            }
        } catch {
            // Drop the unanswered question so history stays in user/model pairs; restore it for a retry.
            messages.removeAll { $0.id == userMessage.id }
            if draft.isEmpty { draft = question }
            if !(error is CancellationError) { failedQuestion = question }
            errorMessage = error is CancellationError ? nil : ChatError(error).message
        }
    }
}
