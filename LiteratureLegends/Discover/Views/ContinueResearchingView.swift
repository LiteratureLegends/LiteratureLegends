import SwiftUI

struct ContinueResearchingView: View {
    let viewModel: ContinueResearchingViewModel
    let findPaper: () -> Void

    var body: some View {
        Group {
            switch viewModel.state {
            case .idle, .loading:
                ProgressView("Loading your projects…")
            case .empty:
                ContentUnavailableView {
                    Label("Your first project starts with a paper", systemImage: "folder")
                } description: {
                    Text("Open a paper and choose Save to project to start a collection.")
                } actions: {
                    Button("Find your first paper", action: findPaper)
                        .buttonStyle(.borderedProminent)
                        .foregroundStyle(ProfileTheme.onAccent)
                }
            case .loaded(let projects):
                List {
                    Section("Recently updated") {
                        ForEach(projects) { project in
                            NavigationLink(value: project) {
                                HStack(spacing: 14) {
                                    Image(systemName: "folder").foregroundStyle(.tint)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(project.name).font(.headline)
                                        if let date = project.updatedAt {
                                            Text("Updated \(date, format: .relative(presentation: .named))")
                                                .font(.subheadline).foregroundStyle(.secondary)
                                        }
                                    }
                                }
                                .padding(.vertical, 5)
                            }
                        }
                    }
                }
                .refreshable { await viewModel.retry() }
            case .error(let error):
                ContentUnavailableView {
                    Label(error.title, systemImage: "exclamationmark.triangle")
                } description: {
                    Text(error.message)
                } actions: {
                    if error.isRetryable {
                        Button("Retry") { Task { await viewModel.retry() } }
                    }
                }
            }
        }
        .navigationDestination(for: ResearchProject.self) { ProjectWorkspaceView(project: $0) }
        .task { await viewModel.retry() }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemGroupedBackground))
    }
}
