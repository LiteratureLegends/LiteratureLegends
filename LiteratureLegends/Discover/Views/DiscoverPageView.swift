//
//  DiscoverPageView.swift
//  LiteratureLegends · Discover
//
//  Home resumes the latest project and provides shortcuts into search and scanning.
//

import SwiftUI

struct DiscoverPageView: View {
    let user: AuthUser
    let searchService: (any PaperSearchService)?
    let projectService: any ProjectService
    let projects: ContinueResearchingViewModel
    let findPaper: () -> Void
    let allProjects: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if case .loaded(let items) = projects.state, let recent = items.first {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("Continue researching").font(.headline)
                            Spacer()
                            Button("All projects", action: allProjects)
                                .font(.subheadline)
                        }
                        NavigationLink {
                            ProjectWorkspaceView(project: recent)
                        } label: {
                            VStack(alignment: .leading, spacing: 16) {
                                Image(systemName: "folder").font(.title2).foregroundStyle(.tint)
                                Text(recent.name)
                                    .font(.system(.title, design: .serif, weight: .semibold))
                                    .fixedSize(horizontal: false, vertical: true)
                                HStack {
                                    if let date = recent.updatedAt {
                                        Text("Updated \(date, format: .relative(presentation: .named))")
                                            .font(.subheadline).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "arrow.right").foregroundStyle(.tint)
                                }
                            }
                            .padding(20)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(ProfileTheme.accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 18))
                        }
                        .buttonStyle(.plain)
                    }
                }
                VStack(alignment: .leading, spacing: 12) {
                    Text("Start researching")
                        .font(.headline)
                    VStack(spacing: 0) {
                        Button(action: findPaper) {
                            ResearchActionRow(title: firstVisit ? "Find your first paper" : "Find a paper",
                                              detail: "Search by title, author, topic, or DOI.",
                                              icon: "magnifyingglass")
                        }
                        .buttonStyle(.plain)
                        Divider().padding(.leading, 60)
                        ScanBannerView(searchService: searchService, ownerId: user.id, projectService: projectService)
                    }
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
                }
                if case .error(let error) = projects.state {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(error.title).font(.headline)
                        Text(error.message).font(.subheadline).foregroundStyle(.secondary)
                        if error.isRetryable {
                            Button("Retry") { Task { await projects.retry() } }
                        }
                    }
                } else if case .loading = projects.state {
                    ProgressView("Loading your projects…")
                }
            }
            .padding(20)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .modifier(TabChrome(title: "Home", user: user))
        .task { await projects.retry() }
        .refreshable { await projects.retry() }
    }

    private var firstVisit: Bool {
        if case .empty = projects.state { return true }
        return false
    }
}

/// Circle with the user's initials, like the "AB" badge in the wireframe.
struct InitialsBadge: View {
    let name: String

    var initials: String {
        let letters = name.split(separator: " ").prefix(2).compactMap(\.first)
        return letters.isEmpty ? "?" : String(letters).uppercased()
    }

    var body: some View {
        Text(initials)
            .font(.caption.weight(.semibold))
            .frame(width: 32, height: 32)
            .background(Circle().strokeBorder(.tint, lineWidth: 1.5))
    }
}
