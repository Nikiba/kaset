import SwiftUI

struct YouTubeHomeView: View {
    let viewModel: YouTubeHomeViewModel

    var body: some View {
        Group {
            switch self.viewModel.loadingState {
            case .idle, .loading:
                self.loadingGrid
            case let .error(error):
                ErrorView(
                    title: error.title,
                    message: error.message,
                    isRetryable: error.isRetryable
                ) {
                    Task {
                        await self.viewModel.refresh()
                    }
                }
            case .loaded, .loadingMore:
                if self.viewModel.sections.isEmpty,
                   self.viewModel.videos.isEmpty,
                   !self.viewModel.hasMoreVideos,
                   !self.viewModel.hasMoreTopicRails,
                   !self.viewModel.isLoadingTopicRails
                {
                    YouTubeEmptyState(
                        title: String(localized: "No recommendations yet"),
                        systemImage: "play.rectangle",
                        description: Text("Watch some videos to build your feed.", comment: "Empty YouTube home feed description")
                    )
                } else {
                    self.feedContent
                }
            }
        }
        .overlay(alignment: .top) {
            YouTubeFeedbackToastOverlay(viewModel: self.viewModel)
        }
        .navigationTitle(Text("Home", comment: "YouTube home feed title"))
        .accessibilityIdentifier(AccessibilityID.YouTubeContent.homeGrid)
        .task(id: ObjectIdentifier(self.viewModel)) {
            await self.viewModel.load()
        }
    }

    private var feedContent: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                self.chipBar

                if self.viewModel.selectedChipTitle == nil {
                    ForEach(self.viewModel.sections) { section in
                        self.sectionRail(section)
                    }

                    if self.viewModel.hasMoreTopicRails || self.viewModel.isLoadingTopicRails {
                        LoadMoreFooter(
                            isLoading: self.viewModel.isLoadingTopicRails,
                            title: "Load more topics",
                            loadingTitle: "Loading topics...",
                            autoLoad: true,
                            autoLoadTrigger: self.viewModel.sections.count
                        ) {
                            await self.viewModel.loadMoreTopicRails()
                        }
                    }

                    if !self.viewModel.videos.isEmpty || self.viewModel.hasMoreVideos {
                        self.forYouGrid
                    }
                } else {
                    self.chipContent
                }
            }
            .padding(.vertical, 20)
        }
        .topFade(style: .themeOnly)
        .pullToRefresh {
            await self.viewModel.refresh()
        }
    }

    private var chipBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                self.chipButton(title: String(localized: "All"), selection: nil)
                ForEach(self.viewModel.chips) { chip in
                    self.chipButton(title: chip.title, selection: chip.title)
                }
            }
            .padding(.horizontal, DetailContentLayout.horizontalInset)
            .padding(.vertical, 4)
        }
    }

    private func chipButton(title: String, selection: String?) -> some View {
        let isSelected = self.viewModel.selectedChipTitle == selection
        return Button {
            Task {
                await self.viewModel.selectChip(selection)
            }
        } label: {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background {
                    Capsule()
                        .fill(isSelected ? AnyShapeStyle(.artworkSystemAccent) : AnyShapeStyle(.artwork(.surface, else: .secondary.opacity(0.15))))
                }
                .foregroundStyle(isSelected ? AnyShapeStyle(.artworkOnAccent) : AnyShapeStyle(.primary))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var chipContent: some View {
        switch self.viewModel.chipLoadingState {
        case .idle, .loading:
            self.chipLoadingGrid
        case let .error(error):
            ErrorView(
                title: error.title,
                message: error.message,
                isRetryable: error.isRetryable
            ) {
                Task {
                    await self.viewModel.selectChip(self.viewModel.selectedChipTitle, forceRefresh: true)
                }
            }
            .padding(.horizontal, DetailContentLayout.horizontalInset)
        case .loaded, .loadingMore:
            if self.viewModel.chipVideos.isEmpty {
                YouTubeEmptyState(
                    title: String(localized: "No videos in this category"),
                    systemImage: "play.rectangle",
                    description: Text("Try another category.")
                )
            } else {
                self.chipGrid
            }
        }
    }

    private var chipGrid: some View {
        LazyVGrid(columns: YouTubeVideoGrid.columns, spacing: 20) {
            ForEach(self.viewModel.chipVideos) { video in
                NavigationLink(value: YouTubeRoute.watch(video)) {
                    VideoCard(video: video)
                }
                .buttonStyle(.interactiveCard)
                .youtubeFeedbackContextMenu(for: video) { action in
                    self.sendFeedback(action, for: video)
                }
            }

            if self.viewModel.chipNext != nil {
                ProgressView()
                    .controlSize(.small)
                    .gridCellColumns(1)
                    .task(id: self.viewModel.chipNext) {
                        await self.viewModel.loadMoreChipVideos()
                    }
            }
        }
        .padding(.horizontal, DetailContentLayout.horizontalInset)
    }

    private var chipLoadingGrid: some View {
        LazyVGrid(columns: YouTubeVideoGrid.columns, spacing: 20) {
            ForEach(0 ..< 12, id: \.self) { _ in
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
        .padding(.horizontal, DetailContentLayout.horizontalInset)
        .disabled(true)
    }

    private func sectionRail(_ section: YouTubeHomeSection) -> some View {
        CarouselShelfSection(
            accessibilityLabel: section.title,
            items: section.videos,
            itemAlignment: .top,
            contentInset: DetailContentLayout.horizontalInset
        ) {
            Text(section.title)
                .font(.title2)
                .fontWeight(.bold)
        } itemContent: { video in
            NavigationLink(value: YouTubeRoute.watch(video)) {
                VideoCard(video: video)
                    .frame(width: 284)
            }
            .buttonStyle(.interactiveCard)
            .youtubeFeedbackContextMenu(for: video) { action in
                self.sendFeedback(action, for: video)
            }
        }
    }

    private var forYouGrid: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !self.viewModel.sections.isEmpty, !self.viewModel.videos.isEmpty {
                Text("For you", comment: "YouTube home recommendation grid heading")
                    .font(.title2)
                    .fontWeight(.bold)
                    .padding(.horizontal, DetailContentLayout.horizontalInset)
            }

            LazyVGrid(columns: YouTubeVideoGrid.columns, spacing: 20) {
                ForEach(self.viewModel.videos) { video in
                    NavigationLink(value: YouTubeRoute.watch(video)) {
                        VideoCard(video: video)
                    }
                    .buttonStyle(.interactiveCard)
                    .youtubeFeedbackContextMenu(for: video) { action in
                        self.sendFeedback(action, for: video)
                    }
                }

                if let next = self.viewModel.next {
                    ProgressView()
                        .controlSize(.small)
                        .gridCellColumns(1)
                        .task(id: next) {
                            await self.viewModel.loadMore()
                        }
                }
            }
            .padding(.horizontal, DetailContentLayout.horizontalInset)
        }
        .task(id: self.firstThumbnailBatchKey) {
            let urls = self.viewModel.videos.prefix(12).compactMap(\.thumbnailURL)
            guard !urls.isEmpty else { return }
            await ImageCache.shared.prefetch(
                urls: Array(urls),
                targetSize: CGSize(width: 320, height: 180)
            )
        }
    }

    private func sendFeedback(_ action: YouTubeFeedbackAction, for video: YouTubeVideo) {
        Task {
            await self.viewModel.sendFeedback(action, for: video)
        }
    }

    private var firstThumbnailBatchKey: String {
        self.viewModel.videos.prefix(12).map(\.videoId).joined(separator: ",")
    }

    private var loadingGrid: some View {
        ScrollView {
            LazyVGrid(columns: YouTubeVideoGrid.columns, spacing: 20) {
                ForEach(0 ..< 12, id: \.self) { _ in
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
            .padding(.vertical, 20)
            .detailScrollContentInset()
        }
        .disabled(true)
    }
}

extension AccessibilityID.YouTubeContent {
    static let homeGrid = "youtubeContent.homeGrid"
}
