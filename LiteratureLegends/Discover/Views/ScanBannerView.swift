//
//  ScanBannerView.swift
//  LiteratureLegends · Discover
//
//  Home shortcuts use native navigation and share a two-line label.
//

import SwiftUI

struct ScanBannerView: View {
    let searchService: (any PaperSearchService)?
    var ownerId: String?
    var projectService: (any ProjectService)?

    var body: some View {
        NavigationLink {
            ScanPaperView(searchService: searchService, ownerId: ownerId, projectService: projectService)
        } label: {
            ResearchActionRow(title: "Scan a paper", detail: "Identify a paper from its first page.", icon: "viewfinder")
        }
        .buttonStyle(.plain)
    }
}

struct ResearchActionRow: View {
    let title: String
    let detail: String
    let icon: String

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
        }
        .padding(16)
        .contentShape(Rectangle())
    }
}
