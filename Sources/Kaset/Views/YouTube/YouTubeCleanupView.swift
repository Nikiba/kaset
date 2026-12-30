import SwiftUI

struct YouTubeCleanupView: View {
    enum SortKey {
        case name
        case lastWatched
        case lastLiked
        case watched
    }

    let model: YouTubeCleanupViewModel

    @State private var sortKey: SortKey = .lastWatched
    @State private var sortAscending = false

    var body: some View {
        Group {
            switch self.model.phase {
            case .idle, .loading:
                LoadingView()
            case let .failed(error):
                ErrorView(error: error) {
                    Task { await self.model.retry() }
                }
            case .ready:
                self.content
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle(Text("Cleanup", comment: "YouTube cleanup title"))
        .task {
            await self.model.load()
        }
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                self.statusBar
                self.headerRow
                Divider()
                    .opacity(0.3)
                if self.model.activities.isEmpty {
                    YouTubeEmptyState(
                        title: String(localized: "No subscriptions"),
                        systemImage: "broom"
                    )
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(self.sortedActivities) { activity in
                            self.row(activity)
                        }
                    }
                }
            }
            .padding(.vertical, 20)
            .detailScrollContentInset()
        }
        .topFade(style: .themeOnly)
    }

    @ViewBuilder
    private var statusBar: some View {
        if self.model.progress.isScanning {
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                Text("Scanning history…", comment: "YouTube cleanup scan in progress")
                    .font(.system(size: 12))
                    .foregroundStyle(.artworkSecondary)
                Spacer(minLength: 0)
                Button(String(localized: "Cancel")) {
                    self.model.cancelScan()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        if let error = self.model.actionError {
            Text(error)
                .font(.system(size: 11))
                .foregroundStyle(.red)
        }
    }

    private var headerRow: some View {
        HStack(spacing: 12) {
            self.headerButton(String(localized: "Channels"), key: .name)
                .frame(maxWidth: .infinity, alignment: .leading)
            self.headerButton(String(localized: "Last watched"), key: .lastWatched)
                .frame(width: 150, alignment: .leading)
            self.headerButton(String(localized: "Last liked"), key: .lastLiked)
                .frame(width: 150, alignment: .leading)
            self.headerButton(String(localized: "Watched"), key: .watched)
                .frame(width: 90, alignment: .trailing)
            Color.clear
                .frame(width: 110, height: 1)
        }
    }

    private func headerButton(_ title: String, key: SortKey) -> some View {
        Button {
            if self.sortKey == key {
                self.sortAscending.toggle()
            } else {
                self.sortKey = key
                self.sortAscending = key == .name
            }
        } label: {
            HStack(spacing: 3) {
                Text(title)
                if self.sortKey == key {
                    Image(systemName: self.sortAscending ? "chevron.up" : "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                }
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.artworkSecondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func row(_ activity: YouTubeCleanupChannelActivity) -> some View {
        HStack(spacing: 12) {
            NavigationLink(value: YouTubeRoute.channel(channelId: activity.channel.channelId)) {
                HStack(spacing: 10) {
                    YouTubeChannelAvatar(url: activity.channel.thumbnailURL, size: 32)
                    Text(activity.channel.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.artworkPrimary)
                        .lineLimit(1)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, alignment: .leading)

            self.dateCell(activity.lastWatchedAt, fallback: String(localized: "Never"))
                .frame(width: 150, alignment: .leading)

            self.likeCell(activity)
                .frame(width: 150, alignment: .leading)

            Text("\(activity.watchedCount)")
                .font(.system(size: 12))
                .foregroundStyle(.artworkPrimary)
                .monospacedDigit()
                .frame(width: 90, alignment: .trailing)

            Button(String(localized: "Unsubscribe")) {
                Task { await self.model.unsubscribe(activity.channel.channelId) }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(self.model.pendingUnsubscribeIds.contains(activity.channel.channelId))
            .frame(width: 110, alignment: .trailing)
        }
        .padding(.vertical, 6)
        .accessibilityIdentifier(AccessibilityID.YouTubeContent.cleanupRow(activity.channel.channelId))
    }

    @ViewBuilder
    private func dateCell(_ date: Date?, fallback: String) -> some View {
        if let date {
            Text(date.formatted(date: .abbreviated, time: .omitted))
                .font(.system(size: 12))
                .foregroundStyle(.artworkSecondary)
                .lineLimit(1)
        } else {
            Text(fallback)
                .font(.system(size: 12))
                .foregroundStyle(.artworkTertiary)
        }
    }

    @ViewBuilder
    private func likeCell(_ activity: YouTubeCleanupChannelActivity) -> some View {
        if let date = activity.lastLikedAt {
            self.dateCell(date, fallback: "")
        } else if let ordinal = activity.lastLikeOrdinal {
            Text("#\(ordinal)")
                .font(.system(size: 12))
                .foregroundStyle(.artworkSecondary)
                .monospacedDigit()
        } else {
            Text(verbatim: "—")
                .font(.system(size: 12))
                .foregroundStyle(.artworkTertiary)
        }
    }

    private var sortedActivities: [YouTubeCleanupChannelActivity] {
        self.model.activities.sorted { lhs, rhs in
            let result = self.compare(lhs, rhs)
            if result == 0 {
                return lhs.channel.name.localizedStandardCompare(rhs.channel.name) == .orderedAscending
            }
            return self.sortAscending ? result < 0 : result > 0
        }
    }

    private func compare(_ lhs: YouTubeCleanupChannelActivity, _ rhs: YouTubeCleanupChannelActivity) -> Int {
        switch self.sortKey {
        case .name:
            let order = lhs.channel.name.localizedStandardCompare(rhs.channel.name)
            return order == .orderedAscending ? -1 : (order == .orderedDescending ? 1 : 0)
        case .lastWatched:
            return self.compareDates(lhs.lastWatchedAt, rhs.lastWatchedAt)
        case .lastLiked:
            let dateOrder = self.compareDates(lhs.lastLikedAt, rhs.lastLikedAt)
            if dateOrder != 0 { return dateOrder }
            return (lhs.lastLikeOrdinal ?? .max) - (rhs.lastLikeOrdinal ?? .max)
        case .watched:
            return lhs.watchedCount - rhs.watchedCount
        }
    }

    private func compareDates(_ lhs: Date?, _ rhs: Date?) -> Int {
        let l = lhs ?? .distantPast
        let r = rhs ?? .distantPast
        if l == r { return 0 }
        return l < r ? -1 : 1
    }
}

extension AccessibilityID.YouTubeContent {
    static func cleanupRow(_ channelId: String) -> String {
        "youtubeContent.cleanupRow.\(channelId)"
    }
}
