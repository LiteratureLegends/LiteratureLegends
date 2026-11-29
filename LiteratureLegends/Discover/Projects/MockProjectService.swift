//
//  MockProjectService.swift
//  LiteratureLegends · Discover
//
//  In-memory ProjectService for SwiftUI previews and tests. No networking.
//

import Foundation

actor MockProjectService: ProjectService, ProjectWorkspaceServicing {
    enum Behavior: Sendable {
        case projects([ResearchProject])
        case failure(ProjectServiceError)
    }

    private var behavior: Behavior
    private let delay: Duration
    private var papers: [String: [StoredPaper]] = [:]
    private var threads: [String: [StoredConversation]] = [:]
    private var transcripts: [String: [ChatMessage]] = [:]

    init(behavior: Behavior = .projects(MockProjectService.samples), delay: Duration = .milliseconds(300)) {
        self.behavior = behavior
        self.delay = delay
    }

    func recentProjects(ownerId: String, limit: Int) async throws -> [ResearchProject] {
        if delay > .zero { try await Task.sleep(for: delay) }
        switch behavior {
        case .projects(let projects): return Array(projects.prefix(limit))
        case .failure(let error): throw error
        }
    }

    func createProject(name: String, ownerId: String, paper: Paper) async throws -> SavedPaperDestination {
        let project = ResearchProject(id: UUID().uuidString, name: name, updatedAt: .now, ownerId: ownerId)
        return try await add(paper: paper, to: project, ownerId: ownerId)
    }

    func add(paper: Paper, to project: ResearchProject, ownerId: String) async throws -> SavedPaperDestination {
        if delay > .zero { try await Task.sleep(for: delay) }
        if case .failure(let error) = behavior { throw error }
        if let saved = papers[project.id]?.first(where: { $0.paper.id == paper.id }) {
            return SavedPaperDestination(project: project, paperId: saved.id)
        }
        let stored = StoredPaper(id: UUID().uuidString, paper: paper)
        papers[project.id, default: []].append(stored)
        touch(project)
        return SavedPaperDestination(project: project, paperId: stored.id)
    }

    private func touch(_ project: ResearchProject) {
        let updated = ResearchProject(id: project.id, name: project.name, updatedAt: .now, ownerId: project.ownerId)
        if case .projects(let all) = behavior { behavior = .projects([updated] + all.filter { $0.id != updated.id }) }
    }

    func savedPaper(_ paper: Paper, ownerId: String, projectId: String?) async throws -> SavedPaperDestination? {
        for project in try await recentProjects(ownerId: ownerId, limit: .max) where projectId == nil || project.id == projectId {
            if let stored = papers[project.id]?.first(where: { $0.paper.id == paper.id }) {
                return SavedPaperDestination(project: project, paperId: stored.id)
            }
        }
        return nil
    }

    func workspace(projectId: String) -> ProjectWorkspace {
        ProjectWorkspace(papers: papers[projectId] ?? [], conversations: threads[projectId] ?? [])
    }

    func conversations(projectId: String, paperId: String?) -> [StoredConversation] {
        (threads[projectId] ?? []).filter { paperId == nil || $0.paperId == paperId }
    }

    func history(conversationId: String) -> ConversationHistory {
        let messages = transcripts[conversationId] ?? []
        return ConversationHistory(messages: messages, nextSequenceNumber: messages.count)
    }

    nonisolated func persistence(for destination: SavedPaperDestination, conversationId: String?, nextSequenceNumber: Int) -> any ChatPersisting {
        MockConversationStore(workspace: self, destination: destination, id: conversationId ?? UUID().uuidString)
    }

    fileprivate func save(_ messages: [ChatMessage], title: String, id: String, destination: SavedPaperDestination) {
        let project = destination.project
        let thread = StoredConversation(id: id, paperId: destination.paperId, title: title, updatedAt: .now)
        threads[project.id] = [thread] + (threads[project.id] ?? []).filter { $0.id != id }
        transcripts[id, default: []].append(contentsOf: messages)
        touch(project)
    }

    static let samples: [ResearchProject] = [
        ResearchProject(id: "p1", name: "Climate migration essay", updatedAt: .now.addingTimeInterval(-3_600), ownerId: "preview"),
        ResearchProject(id: "p2", name: "Graph neural networks survey", updatedAt: .now.addingTimeInterval(-86_400 * 2), ownerId: "preview"),
        ResearchProject(id: "p3", name: "History 201: Industrial Revolution", updatedAt: .now.addingTimeInterval(-86_400 * 9), ownerId: "preview"),
    ]
}

private struct MockConversationStore: ChatPersisting {
    let workspace: MockProjectService
    let destination: SavedPaperDestination
    let id: String

    func prepare(paperTitle: String) async throws {}
    func saveTurn(userMessage: ChatMessage, assistantMessage: ChatMessage, paperTitle: String) async throws {
        await workspace.save([userMessage, assistantMessage], title: paperTitle, id: id, destination: destination)
    }
}
