
import SwiftUI

struct AuthRootView: View {
    @StateObject private var auth: AuthManager
    private let searchService: (any PaperSearchService)?
    private let projectService: (any ProjectService)?
    private let isRunningInPreview = ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"

    init(
        authService: AuthServicing = ParseAuthService(),
        searchService: (any PaperSearchService)? = nil,
        projectService: (any ProjectService)? = nil
    ) {
        _auth = StateObject(wrappedValue: AuthManager(service: authService))
        self.searchService = searchService
        self.projectService = projectService
    }

    var body: some View {
        Group {
            if auth.isCheckingSession {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Checking your account…")
                        .foregroundStyle(.secondary)
                }
            } else if let user = auth.currentUser {
                AuthenticatedHomeView(
                    auth: auth,
                    user: user,
                    searchService: searchService,
                    projectService: projectService
                )
            } else {
                AuthEntryView(auth: auth)
            }
        }
        .tint(ProfileTheme.accent)
        .onAppear {
            guard !isRunningInPreview else { return }
            Task {
                await auth.restoreSession()
            }
        }
    }
}

// Login and registration navigation
private struct AuthEntryView: View {
    @ObservedObject var auth: AuthManager
    @State private var showingRegistration = false

    var body: some View {
        NavigationStack {
            Group {
                if showingRegistration {
                    RegisterView(auth: auth) {
                        auth.clearError()
                        showingRegistration = false
                    }
                } else {
                    LoginView(auth: auth) {
                        auth.clearError()
                        showingRegistration = true
                    }
                }
            }
            .navigationTitle(
                showingRegistration ? "Create account" : "Log in"
            )
        }
    }
}

// Screen displayed after successful login
private enum ResearchTab { case home, search, projects }

private struct AuthenticatedHomeView: View {
    @ObservedObject var auth: AuthManager
    let user: AuthUser
    private let searchService: (any PaperSearchService)?
    private let projectService: any ProjectService

    @State private var tab = ResearchTab.home
    @State private var searchPath = NavigationPath()
    @State private var projectsPath = NavigationPath()
    @State private var focusSearch = false
    @State private var projects: ContinueResearchingViewModel

    init(
        auth: AuthManager,
        user: AuthUser,
        searchService: (any PaperSearchService)? = nil,
        projectService: (any ProjectService)? = nil
    ) {
        self.auth = auth
        self.user = user
        if let searchService {
            self.searchService = searchService
        } else if let apiKey = AppConfig.openAlexAPIKey {
            self.searchService = OpenAlexService(apiKey: apiKey)
        } else {
            self.searchService = nil
        }
        let service = projectService ?? ParseProjectService()
        self.projectService = service
        _projects = State(initialValue: ContinueResearchingViewModel(ownerId: user.id, service: service))
    }

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack {
                DiscoverPageView(
                    user: user,
                    searchService: searchService,
                    projectService: projectService,
                    projects: projects,
                    findPaper: openSearch,
                    allProjects: {
                        projectsPath = NavigationPath()
                        tab = .projects
                    }
                )
            }
            .tag(ResearchTab.home)
            .tabItem {
                Label("Home", systemImage: "house")
            }

            NavigationStack(path: $searchPath) {
                SearchTabView(
                    focusSearch: $focusSearch,
                    user: user,
                    searchService: searchService,
                    projectService: projectService
                )
            }
            .tag(ResearchTab.search)
            .tabItem {
                Label("Search", systemImage: "magnifyingglass")
            }

            NavigationStack(path: $projectsPath) {
                ContinueResearchingView(viewModel: projects, findPaper: openSearch)
                    .modifier(TabChrome(title: "Projects", user: user))
            }
            .tag(ResearchTab.projects)
            .tabItem {
                Label("Projects", systemImage: "folder")
            }
        }
        // ProfileView (opened from the badge) reads AuthManager for log out.
        .environmentObject(auth)
        .environment(projects)
        .task { await projects.loadIfNeeded() }
        .onChange(of: tab) { _, destination in
            if destination != .search { Task { await projects.retry() } }
        }
    }

    private func openSearch() {
        searchPath = NavigationPath()
        focusSearch = true
        tab = .search
    }
}

/// Matches the Home page chrome: inline serif title and the profile badge.
struct TabChrome: ViewModifier {
    let title: String
    let user: AuthUser

    func body(content: Content) -> some View {
        content
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(title)
                        .font(.system(.title2, design: .serif, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        ProfileView(user: user)
                    } label: {
                        InitialsBadge(name: user.displayName)
                    }
                    .accessibilityLabel("Open profile")
                }
            }
    }
}

private struct SearchTabView: View {
    @Binding var focusSearch: Bool
    let user: AuthUser
    let searchService: (any PaperSearchService)?
    let projectService: any ProjectService

    var body: some View {
        Group {
            if let searchService {
                DiscoverView(
                    service: searchService,
                    focusSearch: $focusSearch,
                    ownerId: user.id,
                    projectService: projectService
                ) {
                    DiscoverSearchPrompt()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color(uiColor: .systemGroupedBackground))
                }
            } else {
                MissingAPIKeyView()
                    .background(Color(uiColor: .systemGroupedBackground))
            }
        }
        .modifier(TabChrome(title: "Search", user: user))
    }
}
