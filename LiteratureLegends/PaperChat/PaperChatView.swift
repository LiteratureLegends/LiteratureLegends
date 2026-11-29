//
//  PaperChatView.swift
//  LiteratureLegends · PaperChat
//
//  "Ask about this…" research analysis from images/Wireframe2.jpeg: message bubbles, a thinking
//  indicator, the question field with a send button, and a "[1] Title (Year)" source footer.
//

import SwiftUI

struct PaperChatView: View {
    @State private var viewModel: PaperChatViewModel
    private let projectName: String?
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @FocusState private var isInputFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var typingMessageID: UUID?
    @State private var revealedText = AttributedString()
    @State private var followReply = true

    init(
        paper: Paper,
        service: any ChatService = GeminiChatService(),
        persistence: (any ChatPersisting)? = nil,
        documentText: String? = nil
    ) {
        projectName = nil
        _viewModel = State(
            initialValue: PaperChatViewModel(
                paper: paper,
                service: service,
                persistence: persistence,
                documentText: documentText
            )
        )
    }

    init(viewModel: PaperChatViewModel, projectName: String? = nil) {
        self.projectName = projectName
        _viewModel = State(initialValue: viewModel)
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        introCard
                        ForEach(viewModel.messages) { message in
                            MessageBubble(message: message,
                                          revealedText: message.id == typingMessageID ? revealedText : nil)
                                .id(message.id)
                                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _ in
                                    if followReply, typingMessageID == message.id {
                                        proxy.scrollTo(message.id, anchor: .top)
                                    }
                                }
                        }
                        if viewModel.isSending {
                            ThinkingBubble().id("thinking")
                        }
                    }
                    .padding()
                }
                .onAppear {
                    if let last = viewModel.messages.last { proxy.scrollTo(last.id, anchor: .bottom) }
                }
                .simultaneousGesture(DragGesture().onChanged { _ in followReply = false })
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: viewModel.messages.count) { previous, current in
                    guard current > previous, let message = viewModel.messages.last else { return }
                    typingMessageID = nil
                    if message.role == .user {
                        followReply = true
                        scrollToBottom(proxy)
                    } else {
                        if !reduceMotion {
                            revealedText = AttributedString()
                            typingMessageID = message.id
                        }
                        if followReply { proxy.scrollTo(message.id, anchor: .top) }
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if !followReply, !viewModel.messages.isEmpty {
                        Button("Latest", systemImage: "arrow.down") {
                            followReply = true
                            scrollToBottom(proxy)
                        }
                        .buttonStyle(.borderedProminent)
                        .foregroundStyle(ProfileTheme.onAccent)
                        .padding(8)
                    }
                }
            }

            Divider()
            if let projectName {
                Label(projectName, systemImage: "folder")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
                    .padding(.top, 8)
                    .accessibilityLabel("Project: \(projectName)")
            }
            sourceFooter
            inputBar
        }
        .task(id: typingMessageID) {
            guard let typingMessageID, let reply = viewModel.messages.last, reply.id == typingMessageID else { return }
            await reveal(reply)
        }
        .onChange(of: reduceMotion) { if reduceMotion { typingMessageID = nil } }
        .onDisappear { typingMessageID = nil }
        .navigationTitle("Research Analysis")
        .navigationBarTitleDisplayMode(.inline)
    }

    @MainActor
    private func reveal(_ reply: ChatMessage) async {
        // Parse once so emphasis and citations stay intact as the text appears.
        let formatted = MessageBubble.render(reply.text)
        let characters = formatted.characters
        let step = max(2, (characters.count + 119) / 120)
        var end = characters.startIndex
        while end < characters.endIndex {
            guard !Task.isCancelled, typingMessageID == reply.id else { return }
            end = characters.index(end, offsetBy: step, limitedBy: characters.endIndex) ?? characters.endIndex
            revealedText = AttributedString(formatted[..<end])
            if end < characters.endIndex {
                do { try await Task.sleep(for: .milliseconds(32)) } catch { return }
            }
        }
        typingMessageID = nil
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        withAnimation(reduceMotion ? nil : .default) {
            if viewModel.isSending {
                proxy.scrollTo("thinking", anchor: .bottom)
            } else if let last = viewModel.messages.last {
                proxy.scrollTo(last.id, anchor: .bottom)
            }
        }
    }

    private var introCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("AI response", systemImage: "sparkles")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.tint)
            Text(introText)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))
    }

    private var introText: String {
        let paper = viewModel.paper
        if paper.isScanOnly {
            return "Ask a question about this scanned document. Answers use only the text read from your scan (it may contain reading errors), and cite it as [1]."
        }
        if viewModel.documentText != nil {
            return "Ask a question about “\(paper.title)”. Answers use this paper's details and abstract [1] and the text read from your scan [2]."
        }
        return "Ask a question about “\(paper.title)”. Answers use only this paper's title, details, and abstract, and cite it as [1]."
    }

    @ViewBuilder
    private var sourceFooter: some View {
        HStack(spacing: 6) {
            Text("Sources")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            if let url = viewModel.paper.openURL {
                Link(destination: url) {
                    HStack(spacing: 4) {
                        Text(viewModel.sourceLabel).lineLimit(1)
                        Image(systemName: "arrow.up.right.square")
                    }
                }
                .font(.caption)
                .accessibilityHint("Opens the paper in Safari")
            } else {
                Text(viewModel.sourceLabel)
                    .font(.caption)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal)
        .padding(.top, 8)
    }

    private var inputBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !viewModel.pendingTurns.isEmpty && !viewModel.isSaving {
                HStack {
                    Text("Conversation changes haven’t been saved.")
                    Spacer()
                    Button("Retry saving") { Task { await viewModel.retrySaving() } }
                        .disabled(viewModel.isSending)
                }
                .font(.footnote)
            }
            if let problem = viewModel.errorMessage {
                VStack(alignment: .leading, spacing: 4) {
                    Text(viewModel.isConfigured ? problem : "Paper chat is currently unavailable.")
                    if viewModel.failedQuestion != nil {
                        Button("Retry question") { Task { await viewModel.retryQuestion() } }
                            .disabled(viewModel.isSending || viewModel.isSaving)
                    }
                }
                .font(.footnote)
            }
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Ask about this…", text: $viewModel.draft, axis: .vertical)
                    .lineLimit(1...(verticalSizeClass == .compact ? 3 : 7))
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)
                    .accessibilityIdentifier("chatComposer")
                    .focused($isInputFocused)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18))
                    .disabled(!viewModel.isConfigured || viewModel.hasReachedDailyLimit)

                Button {
                    Task { await viewModel.send() }
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 32))
                        .frame(width: 44, height: 44)
                }
                .disabled(!viewModel.canSend)
                .accessibilityLabel("Send question")
            }

            HStack {
                Text(viewModel.hasReachedDailyLimit
                     ? "Daily limit reached. Come back tomorrow."
                     : "\(viewModel.remainingToday) questions left today")
                Spacer()
                if viewModel.trimmedDraft.count > PaperChatViewModel.maxQuestionLength - 200 {
                    Text("\(viewModel.trimmedDraft.count)/\(PaperChatViewModel.maxQuestionLength)")
                        .foregroundStyle(viewModel.isDraftTooLong ? .red : .secondary)
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
    }
}

/// Opens the chosen thread, or the most recent thread belonging to this saved paper.
struct ProjectConversationView: View {
    let paper: Paper
    let destination: SavedPaperDestination
    var conversation: StoredConversation?
    @Environment(\.workspaceService) private var workspace
    @Environment(\.paperChatService) private var chatService
    @Environment(\.chatLimiter) private var limiter
    @State private var model: PaperChatViewModel?
    @State private var error: ProjectServiceError?

    var body: some View {
        Group {
            if let model {
                PaperChatView(viewModel: model, projectName: destination.project.name)
            } else if let error {
                ContentUnavailableView {
                    Label("Couldn’t open conversation", systemImage: "bubble.left")
                } description: {
                    Text(error.message)
                } actions: {
                    Button("Retry") { Task { await openThread() } }
                    if case .backend(code: 119, message: _) = error, conversation == nil {
                        Button("Start a new conversation") { start(history: ConversationHistory(), thread: nil) }
                    }
                }
            } else {
                ProgressView("Opening conversation…")
            }
        }
        .task { if model == nil { await openThread() } }
    }

    private func openThread() async {
        error = nil
        do {
            var thread = conversation
            if thread == nil {
                thread = try await workspace.conversations(projectId: destination.project.id, paperId: destination.paperId).first
            }
            var history = ConversationHistory()
            if let thread { history = try await workspace.history(conversationId: thread.id) }
            start(history: history, thread: thread)
        } catch is CancellationError {
        } catch {
            self.error = ProjectServiceError(error)
        }
    }

    private func start(history: ConversationHistory, thread: StoredConversation?) {
        let store = workspace.persistence(for: destination, conversationId: thread?.id, nextSequenceNumber: history.nextSequenceNumber)
        model = PaperChatViewModel(paper: paper, service: chatService, limiter: limiter, history: history.messages, persistence: store)
    }
}

struct MessageBubble: View {
    let message: ChatMessage
    let revealedText: AttributedString?

    private var isUser: Bool { message.role == .user }

    var body: some View {
        HStack {
            if isUser { Spacer(minLength: 40) }
            Text(revealedText ?? Self.render(message.text))
                .textSelection(.enabled)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .foregroundStyle(isUser ? ProfileTheme.onAccent : Color.primary)
                .background(isUser ? AnyShapeStyle(.tint) : AnyShapeStyle(.background.secondary),
                            in: RoundedRectangle(cornerRadius: 18))
            if !isUser { Spacer(minLength: 40) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(isUser ? "You: \(message.text)" : "Assistant: \(message.text)")
    }

    /// Renders simple Markdown (bold, italics) from the model; falls back to plain text.
    static func render(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text,
                               options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }
}

private struct ThinkingBubble: View {
    var body: some View {
        HStack(spacing: 8) {
            ProgressView()
            Text("Thinking…").foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 18))
        .accessibilityLabel("Assistant is thinking")
    }
}

#Preview("Conversation") {
    NavigationStack {
        PaperChatView(paper: MockPaperSearchService.sample, service: MockChatService())
    }
}

#Preview("Missing key") {
    NavigationStack {
        PaperChatView(paper: MockPaperSearchService.sample, service: MockChatService(isConfigured: false))
    }
}

#Preview("Quota error") {
    NavigationStack {
        PaperChatView(paper: MockPaperSearchService.sample, service: MockChatService(behavior: .failure(.quotaExceeded)))
    }
}
