import Foundation
import Observation
import SwiftUI

struct StoredConversation: Identifiable, Equatable, Sendable {
    let id: String
    let paperId: String?
    let title: String
    let updatedAt: Date?
}

struct StoredPaper: Identifiable, Equatable, Sendable {
    let id: String
    let paper: Paper
}

struct ProjectWorkspace: Equatable, Sendable {
    let papers: [StoredPaper]
    let conversations: [StoredConversation]

    func paper(for thread: StoredConversation) -> StoredPaper? {
        if let id = thread.paperId { return papers.first { $0.id == id } }
        // Older transcripts may only carry the paper title. Never guess between multiple matches.
        let matches = papers.filter { $0.paper.title == thread.title }
        return matches.count == 1 ? matches.first : nil
    }
}

struct ConversationHistory: Sendable {
    var messages: [ChatMessage] = []
    var nextSequenceNumber = 0
}

protocol ProjectWorkspaceServicing: Sendable {
    func savedPaper(_ paper: Paper, ownerId: String, projectId: String?) async throws -> SavedPaperDestination?
    func conversations(projectId: String, paperId: String?) async throws -> [StoredConversation]
    func persistence(for destination: SavedPaperDestination, conversationId: String?, nextSequenceNumber: Int) -> any ChatPersisting
    func workspace(projectId: String) async throws -> ProjectWorkspace
    func history(conversationId: String) async throws -> ConversationHistory
}

extension EnvironmentValues {
    @Entry var workspaceService: any ProjectWorkspaceServicing = ParseProjectWorkspaceService()
    @Entry var chatLimiter: DailyQuestionLimiter? = nil
    @Entry var paperChatService: any ChatService = GeminiChatService()
    @Entry var paperLookupService: (any PaperSearchService)? = nil
}

final class ParseProjectWorkspaceService: ProjectWorkspaceServicing {
    private let settings: ParseRESTSettings?
    private let session: URLSession
    private let sessionToken: @Sendable () -> String?

    init(
        settings: ParseRESTSettings? = .fromParseConfiguration(),
        session: URLSession = .shared,
        sessionToken: @escaping @Sendable () -> String? = { KeychainSessionStore().read() }
    ) {
        self.settings = settings
        self.session = session
        self.sessionToken = sessionToken
    }

    func persistence(for destination: SavedPaperDestination, conversationId: String?, nextSequenceNumber: Int) -> any ChatPersisting {
        ParseChatPersistenceService(destination: destination, conversationId: conversationId, nextSequenceNumber: nextSequenceNumber, settings: settings,
                                    session: session, sessionToken: sessionToken)
    }

    func savedPaper(_ paper: Paper, ownerId: String, projectId: String?) async throws -> SavedPaperDestination? {
        let paperQuery: [String: Any] = [
            "className": "Paper", "where": ["externalApiId": paper.externalApiId, "externalApiSource": paper.externalApiSource]
        ]
        var projectFilter: [String: String] = ["ownerId": ownerId]
        if let projectId { projectFilter["objectId"] = projectId }
        let projectQuery: [String: Any] = ["className": "Project", "where": projectFilter]
        let filter: [String: Any] = [
            "paperId": ["$select": ["query": paperQuery, "key": "objectId"]],
            "projectId": ["$select": ["query": projectQuery, "key": "objectId"]]
        ]
        do {
            let items: [ProjectItemRecord] = try await get(className: "ProjectItem", where: filter, order: "-addedAt", limit: 1)
            guard let item = items.first, let paperId = item.paperId, let id = item.projectId else { return nil }
            let projects: [WorkspaceProjectRecord] = try await get(className: "Project", where: ["objectId": id, "ownerId": ownerId], order: nil, limit: 1)
            guard let record = projects.first else { return nil }
            let project = ResearchProject(id: id, name: record.name ?? "Untitled project",
                                          updatedAt: record.updatedAt.flatMap(Self.parseDate), ownerId: ownerId)
            return SavedPaperDestination(project: project, paperId: paperId)
        } catch ProjectServiceError.backend(code: 101, message: _) {
            return nil
        }
    }

    func workspace(projectId: String) async throws -> ProjectWorkspace {
        async let conversations = conversations(projectId: projectId, paperId: nil)
        async let papers = fetchPapers(projectId: projectId)
        return try await ProjectWorkspace(papers: papers, conversations: conversations)
    }

    func history(conversationId: String) async throws -> ConversationHistory {
        let records: [MessageRecord] = try await get(
            className: "Message",
            where: ["conversationId": conversationId],
            order: "createdAt,sequenceNumber,objectId"
        )
        let messages: [ChatMessage] = records.compactMap { record in
            guard let role = ChatMessage.Role(rawValue: record.role) else { return nil }
            return ChatMessage(role: role, text: record.content)
        }
        let lastSequence = records.compactMap(\.sequenceNumber).max() ?? -1
        return ConversationHistory(messages: messages, nextSequenceNumber: max(lastSequence + 1, records.count))
    }

    func conversations(projectId: String, paperId: String?) async throws -> [StoredConversation] {
        var filter = ["projectId": projectId]
        if let paperId { filter["paperId"] = paperId }
        let records: [ConversationRecord]
        do {
            records = try await get(
                className: "Conversation",
                where: filter,
                order: "-updatedAt"
            )
        } catch ProjectServiceError.backend(code: 101, message: _) {
            // Parse reports a missing class until its first object is created.
            return []
        } catch ProjectServiceError.backend(code: 119, message: _) where paperId == nil {
            // Conversations are optional on the project page. Some Back4App
            // configurations deny find access until conversation data exists.
            return []
        }
        let conversationIds = records.map(\.objectId)
        let messageRecords: [MessageRecord] = conversationIds.isEmpty ? [] : try await get(
            className: "Message",
            where: [
                "conversationId": ["$in": conversationIds],
                "role": ChatMessage.Role.user.rawValue,
            ],
            order: "sequenceNumber"
        )
        let firstQuestionsByConversation = messageRecords.reduce(into: [String: String]()) { questions, message in
            guard let conversationId = message.conversationId,
                  questions[conversationId] == nil else { return }
            let question = message.content.trimmingCharacters(in: .whitespacesAndNewlines)
            if !question.isEmpty {
                questions[conversationId] = question
            }
        }

        return records.map {
            let savedTitle = $0.title.trimmingCharacters(in: .whitespacesAndNewlines)
            return StoredConversation(
                id: $0.objectId,
                paperId: $0.paperId,
                title: firstQuestionsByConversation[$0.objectId]
                    ?? (savedTitle.isEmpty ? "Untitled conversation" : savedTitle),
                updatedAt: $0.updatedAt.flatMap(Self.parseDate)
            )
        }
    }

    private func fetchPapers(projectId: String) async throws -> [StoredPaper] {
        let items: [ProjectItemRecord] = try await get(
            className: "ProjectItem",
            where: ["projectId": projectId],
            order: "-addedAt"
        )
        let paperIds = items.compactMap(\.paperId)
        guard !paperIds.isEmpty else { return [] }
        let records: [PaperRecord] = try await get(
            className: "Paper",
            where: ["objectId": ["$in": paperIds]],
            order: nil
        )
        let papersById = Dictionary(
            uniqueKeysWithValues: records.map { ($0.objectId, StoredPaper(id: $0.objectId, paper: $0.paper)) }
        )
        return paperIds.compactMap { papersById[$0] }
    }

    private func get<Record: Decodable>(
        className: String,
        where whereObject: [String: Any],
        order: String?,
        limit: Int = .max
    ) async throws -> [Record] {
        guard let settings else { throw ProjectServiceError.notConfigured }
        guard let token = sessionToken(), !token.isEmpty else { throw ProjectServiceError.notLoggedIn }
        let whereData = try JSONSerialization.data(withJSONObject: whereObject, options: [.sortedKeys])
        var components = URLComponents(
            url: settings.baseURL.appendingPathComponent("classes/\(className)"),
            resolvingAgainstBaseURL: false
        )
        var queryItems = [
            URLQueryItem(name: "where", value: String(decoding: whereData, as: UTF8.self)),
            URLQueryItem(name: "limit", value: String(min(limit, 1000))),
        ]
        if let order {
            queryItems.append(URLQueryItem(name: "order", value: order))
        }
        components?.queryItems = queryItems
        guard let url = components?.url else { throw ProjectServiceError.notConfigured }

        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(settings.applicationID, forHTTPHeaderField: "X-Parse-Application-Id")
        request.setValue(settings.restAPIKey, forHTTPHeaderField: "X-Parse-REST-API-Key")
        request.setValue(token, forHTTPHeaderField: "X-Parse-Session-Token")
        var results: [Record] = []
        while results.count < limit {
            var page = request
            components?.queryItems = queryItems + [URLQueryItem(name: "skip", value: String(results.count))]
            page.url = components?.url
            let batch: [Record] = try await fetchPage(page, className: className)
            results.append(contentsOf: batch)
            if batch.count < min(limit, 1000) { break }
        }
        return Array(results.prefix(limit))
    }

    private func fetchPage<Record: Decodable>(_ request: URLRequest, className: String) async throws -> [Record] {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ProjectServiceError.unexpectedResponse }
        guard (200...299).contains(http.statusCode) else {
            #if DEBUG
            print("[ParseProjectWorkspaceService] \(className) HTTP \(http.statusCode): \(String(decoding: data, as: UTF8.self))")
            #endif
            if let parseError = try? JSONDecoder().decode(WorkspaceParseError.self, from: data) {
                if parseError.code == 209 {
                    throw ProjectServiceError.sessionExpired
                }
                throw ProjectServiceError.backend(code: parseError.code, message: parseError.error)
            }
            throw ProjectServiceError.server(statusCode: http.statusCode)
        }
        do {
            return try JSONDecoder().decode(ParseListResponse<Record>.self, from: data).results
        } catch {
            #if DEBUG
            print("""
            [ParseProjectWorkspaceService] Could not decode \(className)
              error: \(error)
              response: \(String(decoding: data, as: UTF8.self))
            """)
            #endif
            throw ProjectServiceError.unexpectedResponse
        }
    }

    private static func parseDate(_ value: String) -> Date? {
        (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(value))
            ?? (try? Date.ISO8601FormatStyle().parse(value))
    }
}

private struct ParseListResponse<Record: Decodable>: Decodable {
    let results: [Record]
}

private struct WorkspaceParseError: Decodable {
    let code: Int
    let error: String
}

private struct WorkspaceProjectRecord: Decodable {
    let name: String?
    let updatedAt: String?
}

private struct ProjectItemRecord: Decodable {
    let projectId: String?
    let paperId: String?
}

private struct ConversationRecord: Decodable {
    let paperId: String?
    let objectId: String
    let title: String
    let updatedAt: String?
}

private struct MessageRecord: Decodable {
    let sequenceNumber: Int?
    let conversationId: String?
    let role: String
    let content: String
}

private struct PaperRecord: Decodable {
    let objectId: String
    let externalApiId: String
    let externalApiSource: String
    let title: String
    let authors: [String]
    let doi: String?
    let publicationDate: ParseDateValue?
    let publicationYear: Int?
    let venue: String?
    let abstract: String?
    let citationCount: Int?
    let sourceUrl: String
    let retrievedAt: ParseDateValue?

    var paper: Paper {
        Paper(
            externalApiId: externalApiId,
            externalApiSource: externalApiSource,
            title: title,
            authors: authors,
            doi: doi,
            publicationDate: publicationDate?.date,
            publicationYear: publicationYear,
            venue: venue,
            abstract: abstract,
            citationCount: citationCount,
            sourceUrl: sourceUrl,
            retrievedAt: retrievedAt?.date ?? .now
        )
    }
}

private struct ParseDateValue: Decodable {
    let iso: String

    var date: Date? {
        (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(iso))
            ?? (try? Date.ISO8601FormatStyle().parse(iso))
    }
}

struct ProjectWorkspaceView: View {
    let project: ResearchProject
    @Environment(\.workspaceService) private var service
    @Environment(\.paperLookupService) private var searchService
    @State private var workspace: ProjectWorkspace?
    @State private var error: ProjectServiceError?

    private func load() async {
        do {
            workspace = try await service.workspace(projectId: project.id)
            error = nil
        } catch is CancellationError {
        } catch {
            self.error = ProjectServiceError(error)
        }
    }

    var body: some View {
        Group {
            if let error {
                ContentUnavailableView {
                    Label(error.title, systemImage: "exclamationmark.triangle")
                } description: {
                    Text(error.message)
                } actions: {
                    Button("Retry") { Task { await load() } }
                }
            } else if let workspace {
                List {
                    Section("Papers") {
                        if workspace.papers.isEmpty {
                            Text("No papers saved to this project.")
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(workspace.papers) { storedPaper in
                                NavigationLink {
                                    PaperDetailView(
                                        paper: storedPaper.paper, service: searchService,
                                        savedDestination: SavedPaperDestination(project: project, paperId: storedPaper.id),
                                        knownConversation: workspace.conversations.first { workspace.paper(for: $0)?.id == storedPaper.id }
                                    )
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(storedPaper.paper.title)
                                        Text(storedPaper.paper.shortAuthorList)
                                            .font(.footnote)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }

                    Section("Conversations") {
                        if workspace.conversations.isEmpty {
                            Text("No conversations saved to this project.")
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(workspace.conversations) { conversation in
                                NavigationLink {
                                    if let paper = workspace.paper(for: conversation) {
                                        ProjectConversationView(paper: paper.paper,
                                            destination: SavedPaperDestination(project: project, paperId: paper.id),
                                            conversation: conversation)
                                    } else {
                                        StoredConversationView(conversation: conversation)
                                    }
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(conversation.title)
                                        if let updatedAt = conversation.updatedAt {
                                            Text(updatedAt, format: .relative(presentation: .named))
                                                .font(.footnote)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                .refreshable { await load() }
            } else {
                ProgressView("Loading project…")
            }
        }
        .navigationTitle(project.name)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }
}

private struct StoredConversationView: View {
    let conversation: StoredConversation
    @State private var messages: [ChatMessage]?
    @State private var error: ProjectServiceError?
    @Environment(\.workspaceService) private var service

    var body: some View {
        ScrollView {
            Text("The original paper is unavailable. You can still read this conversation.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal)
            if let messages {
                if messages.isEmpty {
                    ContentUnavailableView("No messages", systemImage: "bubble.left.and.bubble.right")
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(messages) { message in
                            MessageBubble(message: message, revealedText: nil)
                        }
                    }
                    .padding()
                }
            } else if let error {
                ContentUnavailableView(
                    "Couldn't load conversation",
                    systemImage: "exclamationmark.triangle",
                    description: Text(error.message)
                )
            } else {
                ProgressView("Loading conversation…")
            }
        }
        .navigationTitle(conversation.title)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do {
                messages = try await service.history(conversationId: conversation.id).messages
            } catch {
                self.error = ProjectServiceError(error)
            }
        }
    }
}
