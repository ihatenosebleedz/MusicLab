import SwiftUI
import MusicLabCore

public struct QueueView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.accentOption) private var accentOption
    @State private var selectedFilter: QueueFilter = .all
    
    public enum QueueFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case active = "Active"
        case completed = "Completed"
        case failed = "Failed"
        
        public var id: String { rawValue }
    }
    
    public init() {}
    
    private var filteredJobs: [Job] {
        switch selectedFilter {
        case .all:
            return appState.jobs
        case .active:
            return appState.jobs.filter { $0.state.isActive }
        case .completed:
            return appState.jobs.filter { $0.state == .completed }
        case .failed:
            return appState.jobs.filter { $0.state == .failed }
        }
    }
    
    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Segmented filter picker
                Picker("Filter", selection: $selectedFilter) {
                    ForEach(QueueFilter.allCases) { filter in
                        Text(filter.rawValue).tag(filter)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.vertical, Spacing.sm)
                
                if appState.isLoadingJobs && filteredJobs.isEmpty {
                    List {
                        ForEach(0..<4, id: \.self) { _ in
                            SkeletonJobRow()
                        }
                    }
                    .listStyle(.insetGrouped)
                    .scrollDisabled(true)
                } else if filteredJobs.isEmpty {
                    if !appState.isServerOnline {
                        EmptyStateView(
                            iconName: "server.rack",
                            title: "Not Connected",
                            message: "Connect to your server to see your download queue.",
                            actionTitle: "Configure Connection",
                            action: {
                                appState.selectedTab = .settings
                            }
                        )
                    } else {
                        EmptyStateView(
                            iconName: "arrow.down.circle",
                            title: "No Jobs in the Queue",
                            message: selectedFilter == .all
                                ? "Nothing queued. Search for music to import."
                                : "No jobs matching filter '\(selectedFilter.rawValue)'."
                        )
                    }
                } else {
                    List {
                        if !appState.isServerOnline {
                            Section {
                                BackendUnavailableCard(
                                    serverUrl: appState.serverConfig.backendUrl.isEmpty ? "your server" : appState.serverConfig.backendUrl,
                                    onSettingsTapped: { appState.selectedTab = .settings }
                                )
                                .listRowInsets(EdgeInsets())
                                .listRowBackground(Color.clear)
                            }
                        }

                        ForEach(filteredJobs) { job in
                            let meta = appState.displayMetadata(for: job)
                            NavigationLink(destination: JobDetailView(job: job)) {
                                VStack(alignment: .leading, spacing: Spacing.sm) {
                                    HStack(alignment: .center, spacing: Spacing.md) {
                                        CatalogArtworkView(
                                            artworkUrl: meta.artworkUrl,
                                            fallbackIcon: job.iconName,
                                            size: 46,
                                            cornerRadius: CornerRadius.sm
                                        )

                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(meta.title)
                                                .font(.headline)
                                                .foregroundStyle(Theme.textPrimary)
                                                .lineLimit(1)
                                            
                                            HStack(spacing: Spacing.xs) {
                                                if let artistName = meta.artistName {
                                                    Text(artistName)
                                                        .lineLimit(1)
                                                    Text("•")
                                                }
                                                Text(job.type.capitalized)
                                            }
                                            .font(.caption)
                                            .foregroundStyle(Theme.textSecondary)
                                        }
                                        
                                        Spacer()
                                        
                                        StatusBadgeView(state: job.state)
                                    }
                                    
                                    // Progress stage ladder for active and failed jobs
                                    if job.state.isActive || job.state == .failed {
                                        StageLadderView(job: job)
                                            .padding(.top, 2)
                                    }

                                    if job.state.isActive && (job.progressPercent != nil || job.speedText != nil) {
                                        DownloadProgressView(job: job)
                                            .padding(.top, 2)
                                    } else if job.state == .failed {
                                        Text(job.error?.message ?? job.progressHint ?? "Download failed")
                                            .font(.caption)
                                            .foregroundStyle(Theme.error)
                                            .lineLimit(2)
                                    } else if let hint = job.progressHint {
                                        Text(hint)
                                            .font(.caption)
                                            .foregroundStyle(accentOption.color)
                                    }
                                }
                                .padding(.vertical, Spacing.xs)
                            }
                            .task(id: job.id) {
                                await appState.resolveMetadataIfNeeded(for: job)
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                if job.state.isActive {
                                    Button(role: .destructive) {
                                        appState.cancelJob(id: job.id)
                                    } label: {
                                        Label("Cancel", systemImage: "xmark.circle")
                                    }
                                } else {
                                    Button(role: .destructive) {
                                        appState.dismissJob(id: job.id)
                                    } label: {
                                        Label("Dismiss", systemImage: "trash")
                                    }

                                    if job.state == .failed {
                                        Button {
                                            appState.retryJob(id: job.id)
                                        } label: {
                                            Label("Retry", systemImage: "arrow.clockwise")
                                        }
                                        .tint(accentOption.color)
                                    }
                                }
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                    .refreshable {
                        await appState.refreshJobsFromBackend()
                    }
                }
            }
            .background(Theme.background)
            .navigationTitle("Download Queue")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        appState.clearCompletedJobs()
                    } label: {
                        Text("Clear Done")
                            .font(.subheadline)
                    }
                    .disabled(appState.jobs.filter { $0.state == .completed || $0.state == .cancelled }.isEmpty)
                }
            }
        }
    }
}
