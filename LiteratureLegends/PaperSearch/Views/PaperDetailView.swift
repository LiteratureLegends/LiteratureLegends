//
//  PaperDetailView.swift
//  LiteratureLegends · PaperSearch
//
//  Drill-down for one search result (#15), with "Ask about this paper" (AI chat).
//  Supports creating a project from a paper or adding it to an existing project.
//

import SwiftUI

struct PaperDetailView: View {
    @State private var viewModel: PaperDetailViewModel
    @Environment(ContinueResearchingViewModel.self) private var projects: ContinueResearchingViewModel?
    @State private var isAddingToProject = false
    @Environment(\.workspaceService) private var workspace
    @State private var destination: SavedPaperDestination?
    @State private var existingConversation: StoredConversation?
    @State private var openChatAfterSaving = false
    @State private var didSaveForChat = false
    @State private var showingChat = false
    private let openedFromProject: Bool
    private let ownerId: String?
    private let projectService: (any ProjectService)?

    init(
        paper: Paper,
        service: (any PaperSearchService)?,
        ownerId: String? = nil,
        projectService: (any ProjectService)? = nil,
        savedDestination: SavedPaperDestination? = nil,
        knownConversation: StoredConversation? = nil
    ) {
        _viewModel = State(initialValue: PaperDetailViewModel(paper: paper, service: service))
        _destination = State(initialValue: savedDestination)
        _existingConversation = State(initialValue: knownConversation)
        openedFromProject = savedDestination != nil
        self.ownerId = ownerId
        self.projectService = projectService
    }

    private var paper: Paper { viewModel.paper }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text(paper.title)
                    .font(.title2.bold())
                    .textSelection(.enabled)

                authorsSection
                projectSection
                askSection
                metadataSection
                abstractSection

                if let url = paper.openURL {
                    Link(destination: url) {
                        Label("Open source", systemImage: "safari")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                }
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Paper")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            async let details: Void = viewModel.loadDetailsIfNeeded()
            if destination == nil, let ownerId {
                let previous = try? await workspace.savedPaper(paper, ownerId: ownerId, projectId: nil)
                if destination == nil { destination = previous }
            }
            if let destination,
               let latest = try? await workspace.conversations(projectId: destination.project.id, paperId: destination.paperId).first {
                existingConversation = latest
            }
            await details
        }
        .navigationDestination(isPresented: $showingChat) {
            if let destination {
                ProjectConversationView(paper: paper, destination: destination, conversation: existingConversation)
            } else {
                PaperChatView(paper: paper)
            }
        }
        .sheet(isPresented: $isAddingToProject, onDismiss: {
            if didSaveForChat { showingChat = true }
            didSaveForChat = false
            openChatAfterSaving = false
        }) {
            if let ownerId, let projectService {
                AddToProjectView(
                    paper: paper,
                    ownerId: ownerId,
                    service: projectService,
                    forChat: openChatAfterSaving
                ) { saved in
                    didSaveForChat = openChatAfterSaving
                    destination = saved
                    existingConversation = nil
                    Task { await projects?.retry() }
                }
            }
        }
    }

    private var authorsSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            sectionTitle(paper.authors.count == 1 ? "Author" : "Authors (\(paper.authors.count))")
            Text(paper.authors.isEmpty ? "Unknown authors" : paper.authors.joined(separator: ", "))
                .foregroundStyle(paper.authors.isEmpty ? .secondary : .primary)
                .textSelection(.enabled)
        }
    }

    private var metadataSection: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 8) {
            metadataRow("Venue", value: paper.venue)
            metadataRow(paper.publicationDate == nil ? "Year" : "Published", value: paper.displayDate)
            metadataRow("Citations", value: paper.citationCount.map { $0.formatted() })
            GridRow {
                Text("DOI").foregroundStyle(.secondary)
                if let doi = paper.doi, let url = paper.doiURL {
                    Link(doi, destination: url)
                        .lineLimit(2)
                } else {
                    Text("Not available").foregroundStyle(.secondary)
                }
            }
        }
        .font(.subheadline)
    }

    private func metadataRow(_ label: String, value: String?) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            Text(value ?? "Not available")
                .foregroundStyle(value == nil ? .secondary : .primary)
                .textSelection(.enabled)
        }
    }

    @ViewBuilder
    private var abstractSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionTitle("Abstract")
            if let abstract = paper.abstract {
                Text(abstract)
                    .textSelection(.enabled)
            } else if viewModel.isLoadingDetails {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Loading full record…").foregroundStyle(.secondary)
                }
            } else {
                Text("Abstract not available")
                    .foregroundStyle(.secondary)
                    .italic()
            }

            if let error = viewModel.detailError {
                HStack(alignment: .firstTextBaseline) {
                    Label(error.message, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if error.isRetryable {
                        Button("Retry") { Task { await viewModel.retry() } }
                            .font(.footnote)
                    }
                }
            }
        }
    }

    /// The AI answers only from the paper's information, so it needs at least an abstract.
    private var askSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                if destination == nil && ownerId != nil && projectService != nil {
                    openChatAfterSaving = true
                    isAddingToProject = true
                } else {
                    showingChat = true
                }
            } label: {
                Label(existingConversation == nil ? "Ask about this paper" : "Continue conversation",
                      systemImage: "bubble.left.and.text.bubble.right")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .disabled(paper.abstract == nil && existingConversation == nil)

            if paper.abstract == nil && existingConversation == nil {
                Text(viewModel.isLoadingDetails
                     ? "Loading the abstract…"
                     : "Not available: this paper has no abstract for the AI to read.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var projectSection: some View {
        if !openedFromProject, let destination {
            HStack {
                Label("Saved to \(destination.project.name)", systemImage: "checkmark")
                    .font(.subheadline)
                Spacer()
                NavigationLink("View project") { ProjectWorkspaceView(project: destination.project) }
                    .font(.subheadline.weight(.semibold))
            }
            if projectService != nil {
                Button("Save to another project") { isAddingToProject = true }
                    .font(.subheadline)
            }
        } else if !openedFromProject, ownerId != nil, projectService != nil {
            Button {
                isAddingToProject = true
            } label: {
                Label("Save to project", systemImage: "folder.badge.plus")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .foregroundStyle(ProfileTheme.onAccent)
            .controlSize(.large)
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.headline)
    }
}

private struct AddToProjectView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var isCreating = false
    @State private var projects: [ResearchProject] = []
    @State private var isLoading = true
    @State private var isSaving = false
    @State private var name = ""
    @State private var error: ProjectServiceError?
    @State private var loadFailed = false

    let paper: Paper
    let ownerId: String
    let service: any ProjectService
    let forChat: Bool
    let onAdded: (SavedPaperDestination) -> Void

    private var creating: Bool { isCreating || (!isLoading && !loadFailed && projects.isEmpty) }
    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                if isLoading {
                    ProgressView("Loading projects…")
                } else if creating {
                    Section {
                        TextField("Project name", text: $name)
                            .textInputAutocapitalization(.sentences)
                    } header: {
                        Text("Project name")
                    } footer: {
                        if trimmedName != paper.title { Label(paper.title, systemImage: "doc.text") }
                    }
                    Button(forChat ? "Create and chat" : "Create and save") { Task { await save() } }
                        .disabled(trimmedName.isEmpty || isSaving)
                    if !projects.isEmpty {
                        Button("Choose existing project") { isCreating = false; error = nil }
                    }
                } else if !loadFailed {
                    Button { isCreating = true } label: {
                        Label("New project", systemImage: "folder.badge.plus")
                    }
                    Section("Your projects") {
                        ForEach(projects) { project in
                            Button { Task { await save(to: project) } } label: {
                                Label(project.name, systemImage: "folder")
                            }
                        }
                    }
                }
                if let error {
                    Section {
                        Text(error.message)
                        if loadFailed { Button("Retry") { Task { await loadProjects() } } }
                    }
                }
                if isSaving { ProgressView("Saving paper…") }
            }
            .disabled(isSaving)
            .navigationTitle(forChat ? "Choose a project for chat" : "Save to project")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(isSaving)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(isSaving)
                }
            }
            .task {
                name = paper.title
                await loadProjects()
            }
        }
    }

    private func loadProjects() async {
        isLoading = true
        error = nil
        defer { isLoading = false }
        do {
            projects = try await service.recentProjects(ownerId: ownerId, limit: .max)
            loadFailed = false
        } catch {
            self.error = ProjectServiceError(error)
            loadFailed = true
        }
    }

    private func save(to project: ResearchProject? = nil) async {
        guard !isSaving else { return }
        isSaving = true
        error = nil
        defer { isSaving = false }
        do {
            let saved: SavedPaperDestination
            if let project {
                saved = try await service.add(paper: paper, to: project, ownerId: ownerId)
            } else {
                saved = try await service.createProject(name: trimmedName, ownerId: ownerId, paper: paper)
            }
            onAdded(saved)
            dismiss()
        } catch {
            self.error = ProjectServiceError(error)
        }
    }
}

#Preview("Complete") {
    NavigationStack {
        PaperDetailView(paper: MockPaperSearchService.sample, service: MockPaperSearchService())
    }
}

#Preview("Fills in missing fields") {
    NavigationStack {
        PaperDetailView(
            paper: Paper(externalApiId: "W2741809807", title: "The state of OA", authors: ["Heather Piwowar"], sourceUrl: "https://openalex.org/W2741809807"),
            service: MockPaperSearchService(delay: .seconds(1))
        )
    }
}

#Preview("Details unavailable") {
    NavigationStack {
        PaperDetailView(
            paper: Paper(externalApiId: "W1", title: "A paper with little metadata", sourceUrl: "https://openalex.org/W1"),
            service: MockPaperSearchService(behavior: .failure(.offline))
        )
    }
}
