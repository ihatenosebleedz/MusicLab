import SwiftUI
import MusicLabCore

public struct QueueView: View {
    @EnvironmentObject private var appState: AppState
    @State private var selectedFilter: QueueFilter = .all
    
    public enum QueueFilter: String, CaseIterable, Identifiable {
        case all = "all"
        case active = "active"
        case completed = "completed"
        case failed = "failed"
        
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
                Picker("filter", selection: $selectedFilter) {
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
                            title: "not connected",
                            message: "connect to your server to see your download queue.",
                            actionTitle: "configure connection",
                            action: {
                                appState.selectedTab = .settings
                            }
                        )
                    } else {
                        EmptyStateView(
                            iconName: "arrow.down.circle",
                            title: "no jobs in the queue",
                            message: selectedFilter == .all
                                ? "nothing queued. search for music to import."
                                : "no jobs matching filter '\(selectedFilter.rawValue)'."
                        )
                    }
                } else {
                    List {
                        ForEach(filteredJobs) { job in
                            NavigationLink(destination: JobDetailView(job: job)) {
                                VStack(alignment: .leading, spacing: Spacing.sm) {
                                    HStack(alignment: .top) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(job.name)
                                                .font(.headline)
                                                .foregroundStyle(Theme.textPrimary)
                                                .lineLimit(1)
                                            
                                            Text(job.type)
                                                .font(.system(size: 10, weight: .bold))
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
                                    } else if let hint = job.progressHint {
                                        Text(hint)
                                            .font(.caption)
                                            .foregroundStyle(Theme.accent)
                                    }
                                    
                                    if job.state == .completed {
                                        HStack(spacing: Spacing.xs) {
                                            Image(systemName: "checkmark.shield.fill")
                                                .foregroundStyle(Theme.success)
                                                .font(.caption)
                                            Text("verified in Navidrome")
                                                .font(.caption)
                                                .foregroundStyle(Theme.textSecondary)
                                        }
                                    }
                                }
                                .padding(.vertical, Spacing.xs)
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                if job.state.isActive {
                                    Button(role: .destructive) {
                                        appState.cancelJob(id: job.id)
                                    } label: {
                                        Label("cancel", systemImage: "xmark.circle")
                                    }
                                } else if job.state == .failed {
                                    Button {
                                        appState.retryJob(id: job.id)
                                    } label: {
                                        Label("retry", systemImage: "arrow.clockwise")
                                    }
                                    .tint(Theme.accent)
                                }
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .background(Theme.background)
            .navigationTitle("download queue")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        appState.clearCompletedJobs()
                    } label: {
                        Text("clear done")
                            .font(.subheadline)
                    }
                    .disabled(appState.jobs.filter { $0.state == .completed || $0.state == .cancelled }.isEmpty)
                }
            }
        }
    }
}
