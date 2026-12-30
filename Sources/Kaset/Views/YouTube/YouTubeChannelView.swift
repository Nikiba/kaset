import AppKit
import SwiftUI

struct YouTubeChannelView: View {
    @State private var viewModel: YouTubeChannelViewModel
    @State private var isDescriptionExpanded = false

    @Environment(AuthService.self) private var authService: AuthService?

    init(channelId: String, client: any YouTubeClientProtocol) {
        self._viewModel = State(initialValue: YouTubeChannelViewModel(channelId: channelId, client: client))
    }

    var body: some View {
        Group {
            switch self.viewModel.loadingState {
            case .idle, .loading:
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case let .error(error):
                ErrorView(
                    title: error.title,
                    message: error.message,
                    isRetryable: error.isRetryable
                ) {
                    Task { await self.viewModel.refresh() }
                }
            case .loaded, .loadingMore:
                if let detail = self.viewModel.detail {
                    self.content(detail)
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .navigationTitle(Text(self.viewModel.detail?.channel.name ?? ""))
        .task {
            await self.viewModel.load()
        }
    }

    private func content(_ detail: YouTubeChannelDetail) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                self.banner(detail)
                self.header(detail)
                if !detail.tabs.isEmpty {
                    self.tabBar(detail)
                }
                self.tabBody(detail)
            }
            .padding(.vertical, 20)
            .detailScrollContentInset()
        }
        .topFade(style: .themeOnly)
        .deepColorText()
        .deepColorPage(artwork: [detail.bannerURL, detail.channel.thumbnailURL, detail.videos.first?.thumbnailURL])
    }

    @ViewBuilder
    private func banner(_ detail: YouTubeChannelDetail) -> some View {
        if let bannerURL = detail.bannerURL {
            CachedAsyncImage(url: bannerURL, targetSize: CGSize(width: 1400, height: 240)) { image in
                image
                    .resizable()
                    .scaledToFill()
            } placeholder: {
                Rectangle()
                    .fill(.quaternary)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 170)
            .clipShape(.rect(cornerRadius: 12))
        }
    }

    private func header(_ detail: YouTubeChannelDetail) -> some View {
        let channel = detail.channel
        let meta = [channel.handle, channel.subscriberCountText, detail.videoCountText].compactMap { value -> String? in
            guard let value, !value.isEmpty else { return nil }
            return value
        }
        return HStack(alignment: .top, spacing: 16) {
            CachedAsyncImage(url: channel.thumbnailURL, targetSize: CGSize(width: 176, height: 176)) { image in
                image
                    .resizable()
                    .scaledToFill()
            } placeholder: {
                Circle()
                    .fill(.quaternary)
            }
            .frame(width: 88, height: 88)
            .clipShape(Circle())

            VStack(alignment: .leading, spacing: 6) {
                Text(channel.name)
                    .font(.title.bold())
                    .lineLimit(1)

                if !meta.isEmpty {
                    Text(meta.joined(separator: " · "))
                        .font(.callout)
                        .foregroundStyle(.artworkSecondary)
                        .lineLimit(1)
                }

                if let description = channel.descriptionSnippet, !description.isEmpty {
                    Text(description)
                        .font(.callout)
                        .foregroundStyle(.artworkSecondary)
                        .lineLimit(self.isDescriptionExpanded ? nil : 2)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(self.isDescriptionExpanded ? String(localized: "Show less") : String(localized: "Show more")) {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            self.isDescriptionExpanded.toggle()
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.artworkPrimary)
                }

                if !detail.links.isEmpty {
                    HStack(spacing: 14) {
                        ForEach(detail.links) { link in
                            Button {
                                NSWorkspace.shared.open(link.url)
                            } label: {
                                Label(link.title, systemImage: "link")
                                    .font(.callout.weight(.medium))
                                    .foregroundStyle(.artworkAccent)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.top, 2)
                }

                HStack(spacing: 8) {
                    if self.authService?.hasPersonalAccount == true {
                        YouTubeWatchSubscribeButton(isSubscribed: self.viewModel.isSubscribed) {
                            Task { await self.viewModel.toggleSubscribed() }
                        }
                        .disabled(self.viewModel.isTogglingSubscription)
                    }
                    if let postsTab = detail.tabs.first(where: { $0.kind == .posts }) {
                        Button {
                            Task { await self.viewModel.selectTab(postsTab) }
                        } label: {
                            Label(String(localized: "Community"), systemImage: "person.2")
                                .font(.system(size: 12, weight: .semibold))
                                .padding(.horizontal, 16)
                                .frame(height: 36)
                                .compatGlass(interactive: true, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func tabBar(_ detail: YouTubeChannelDetail) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 24) {
                ForEach(detail.tabs) { tab in
                    let isSelected = self.viewModel.selectedTab?.id == tab.id
                    Button {
                        Task { await self.viewModel.selectTab(tab) }
                    } label: {
                        VStack(spacing: 8) {
                            Text(tab.title)
                                .font(.system(size: 14, weight: isSelected ? .semibold : .regular))
                                .foregroundStyle(isSelected ? AnyShapeStyle(.artworkPrimary) : AnyShapeStyle(.artworkSecondary))
                            Rectangle()
                                .fill(isSelected ? AnyShapeStyle(.artworkPrimary) : AnyShapeStyle(.clear))
                                .frame(height: 2)
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private func tabBody(_ detail: YouTubeChannelDetail) -> some View {
        let tab = self.viewModel.selectedTab
        switch self.viewModel.tabLoadingState {
        case .idle, .loading:
            self.channelSkeletonGrid
        case let .error(error):
            ErrorView(title: error.title, message: error.message, isRetryable: error.isRetryable) {
                Task { await self.viewModel.retrySelectedTab() }
            }
        case .loaded, .loadingMore:
            if tab?.kind == .playlists {
                self.playlistsContent
            } else if tab?.kind == .posts {
                self.postsContent
            } else {
                self.videosContent
            }
        }
    }

    @ViewBuilder
    private var videosContent: some View {
        let content = self.viewModel.tabContent
        if content.videos.isEmpty {
            if let continuation = content.continuation {
                self.loadMoreFooter(continuation)
            } else {
                YouTubeEmptyState(title: String(localized: "No videos"), systemImage: "play.rectangle")
            }
        } else {
            LazyVGrid(columns: YouTubeVideoGrid.columns, spacing: 20) {
                ForEach(content.videos) { video in
                    VideoCard(video: video)
                }
                if let continuation = content.continuation {
                    self.loadMoreFooter(continuation)
                        .gridCellColumns(1)
                }
            }
        }
    }

    @ViewBuilder
    private var playlistsContent: some View {
        let content = self.viewModel.tabContent
        if content.playlists.isEmpty {
            if let continuation = content.continuation {
                self.loadMoreFooter(continuation)
            } else {
                YouTubeEmptyState(title: String(localized: "No playlists"), systemImage: "rectangle.stack")
            }
        } else {
            LazyVGrid(columns: YouTubeVideoGrid.columns, spacing: 20) {
                ForEach(content.playlists) { playlist in
                    ChannelPlaylistCard(playlist: playlist)
                }
                if let continuation = content.continuation {
                    self.loadMoreFooter(continuation)
                        .gridCellColumns(1)
                }
            }
        }
    }

    @ViewBuilder
    private var postsContent: some View {
        let content = self.viewModel.tabContent
        if content.posts.isEmpty {
            if let continuation = content.continuation {
                self.loadMoreFooter(continuation)
            } else {
                YouTubeEmptyState(title: String(localized: "No posts yet"), systemImage: "text.bubble")
            }
        } else {
            LazyVStack(alignment: .leading, spacing: 14) {
                ForEach(content.posts) { post in
                    ChannelPostCard(post: post, avatarURL: self.viewModel.detail?.channel.thumbnailURL)
                }
                if let continuation = content.continuation {
                    self.loadMoreFooter(continuation)
                }
            }
        }
    }

    private func loadMoreFooter(_ token: String) -> some View {
        VStack(spacing: 6) {
            ProgressView()
                .controlSize(.small)
            Button(String(localized: "Load More")) {
                Task { await self.viewModel.loadMoreTabContent() }
            }
            .buttonStyle(.plain)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.artworkAccent)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .task(id: token) {
            await self.viewModel.loadMoreTabContent()
        }
    }

    private var channelSkeletonGrid: some View {
        LazyVGrid(columns: YouTubeVideoGrid.columns, spacing: 20) {
            ForEach(0 ..< 10, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 8) {
                    SkeletonView.rectangle(cornerRadius: 8)
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .frame(maxWidth: .infinity)
                    SkeletonView.rectangle(cornerRadius: 4)
                        .frame(width: 220, height: 12)
                    SkeletonView.rectangle(cornerRadius: 4)
                        .frame(width: 140, height: 10)
                }
            }
        }
        .disabled(true)
    }
}

private struct ChannelPlaylistCard: View {
    let playlist: YouTubePlaylist

    var body: some View {
        NavigationLink(value: YouTubeRoute.playlist(playlistId: self.playlist.playlistId)) {
            VStack(alignment: .leading, spacing: 8) {
                CachedAsyncImage(url: self.playlist.thumbnailURL, targetSize: CGSize(width: 480, height: 270)) { image in
                    image
                        .resizable()
                        .scaledToFill()
                } placeholder: {
                    Rectangle()
                        .fill(.quaternary)
                        .overlay {
                            Image(systemName: "rectangle.stack")
                                .font(.system(size: 24))
                                .foregroundStyle(.artworkTertiary)
                        }
                }
                .aspectRatio(16 / 9, contentMode: .fit)
                .clipShape(.rect(cornerRadius: 8))
                .overlay(alignment: .bottomTrailing) {
                    if let count = self.playlist.videoCountText, !count.isEmpty {
                        Text(count)
                            .font(.system(size: 10, weight: .semibold).monospacedDigit())
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(.black.opacity(0.75), in: .rect(cornerRadius: 4))
                            .foregroundStyle(.white)
                            .padding(6)
                    }
                }

                Text(self.playlist.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.artworkPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.interactiveCard)
    }
}

private struct ChannelPostCard: View {
    let post: YouTubeChannelPost
    let avatarURL: URL?

    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                CachedAsyncImage(url: self.avatarURL, targetSize: CGSize(width: 64, height: 64)) { image in
                    image
                        .resizable()
                        .scaledToFill()
                } placeholder: {
                    Circle()
                        .fill(.quaternary)
                }
                .frame(width: 32, height: 32)
                .clipShape(Circle())

                VStack(alignment: .leading, spacing: 1) {
                    Text(self.post.authorName ?? "")
                        .font(.system(size: 13, weight: .semibold))
                    if let published = self.post.publishedText, !published.isEmpty {
                        Text(published)
                            .font(.system(size: 11))
                            .foregroundStyle(.artworkTertiary)
                    }
                }
            }

            if let text = self.post.text, !text.isEmpty {
                Text(text)
                    .font(.system(size: 13))
                    .foregroundStyle(.artworkPrimary)
                    .lineLimit(self.isExpanded ? nil : 8)
                    .fixedSize(horizontal: false, vertical: true)
                if text.count > 280 {
                    Button(self.isExpanded ? String(localized: "Show less") : String(localized: "Show more")) {
                        self.isExpanded.toggle()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.artworkAccent)
                }
            }

            if !self.post.imageURLs.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(self.post.imageURLs.prefix(4), id: \.self) { url in
                            CachedAsyncImage(url: url, targetSize: CGSize(width: 640, height: 360)) { image in
                                image
                                    .resizable()
                                    .scaledToFill()
                            } placeholder: {
                                Rectangle()
                                    .fill(.quaternary)
                            }
                            .frame(width: 280, height: 158)
                            .clipShape(.rect(cornerRadius: 8))
                        }
                    }
                }
            }

            if let likes = self.post.likesText, !likes.isEmpty {
                HStack(spacing: 4) {
                    Image(systemName: "heart")
                    Text(likes)
                }
                .font(.system(size: 11))
                .foregroundStyle(.artworkSecondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.artwork(.surface, else: .secondary.opacity(0.08)), in: .rect(cornerRadius: 12))
    }
}
