//
//  MockProjectService.swift
//  LiteratureLegends · Discover
//
//  In-memory ProjectService for SwiftUI previews and tests. No networking.
//

import Foundation

actor MockProjectService: ProjectService {
    enum Behavior: Sendable {
        case projects([ResearchProject])
        case failure(ProjectServiceError)
    }

    private var behavior: Behavior
    private let delay: Duration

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

    func createProject(name: String, ownerId: String, paper: Paper) async throws -> ResearchProject {
        if delay > .zero { try await Task.sleep(for: delay) }
        if case .failure(let error) = behavior { throw error }
        let project = ResearchProject(id: UUID().uuidString, name: name, updatedAt: .now, ownerId: ownerId)
        if case .projects(let projects) = behavior { behavior = .projects([project] + projects) }
        return project
    }

    func add(paper: Paper, to project: ResearchProject, ownerId: String) async throws {
        if delay > .zero { try await Task.sleep(for: delay) }
        if case .failure(let error) = behavior { throw error }
    }

    static let samples: [ResearchProject] = [
        ResearchProject(id: "p1", name: "Climate migration essay", updatedAt: .now.addingTimeInterval(-3_600), ownerId: "preview"),
        ResearchProject(id: "p2", name: "Graph neural networks survey", updatedAt: .now.addingTimeInterval(-86_400 * 2), ownerId: "preview"),
        ResearchProject(id: "p3", name: "History 201: Industrial Revolution", updatedAt: .now.addingTimeInterval(-86_400 * 9), ownerId: "preview"),
    ]
}
