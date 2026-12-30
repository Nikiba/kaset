import Foundation
import Observation

@MainActor
@Observable
final class YouTubeChannelViewModel {
    let client: any YouTubeClientProtocol
    let channelId: String

    private(set) var loadingState: LoadingState = .idle
    private(set) var detail: YouTubeChannelDetail?
    private(set) var selectedTab: YouTubeChannelTab?
    private(set) var tabContent = YouTubeChannelTabContent()
    private(set) var tabLoadingState: LoadingState = .idle
    private(set) var isSubscribed = false
    private(set) var isTogglingSubscription = false

    @ObservationIgnored private var tabCache: [String: YouTubeChannelTabContent] = [:]
    @ObservationIgnored private var loadTask: Task<Void, Never>?

    init(channelId: String, client: any YouTubeClientProtocol) {
        self.channelId = channelId
        self.client = client
    }

    func load() async {
        guard self.loadingState != .loaded, self.loadingState != .loading else { return }
        self.loadingState = .loading
        do {
            async let detailRequest = self.client.getChannel(channelId: self.channelId)
            async let subscriptionsRequest: [YouTubeChannel]? = try? await self.client.getSubscribedChannels()
            let detail = try await detailRequest
            let subscriptions = await subscriptionsRequest
            self.detail = detail
            if let subscriptions, !subscriptions.isEmpty {
                self.isSubscribed = subscriptions.contains { $0.channelId == detail.channel.channelId }
            } else {
                self.isSubscribed = detail.isSubscribed
            }
            self.loadingState = .loaded
            let defaultTab = detail.tabs.first(where: { $0.kind == .videos }) ?? detail.tabs.first
            if let defaultTab {
                await self.loadTab(defaultTab)
            } else {
                self.tabContent = YouTubeChannelTabContent(videos: detail.videos, continuation: detail.continuation)
                self.tabLoadingState = .loaded
            }
        } catch {
            self.loadingState = .error(LoadingError(from: error))
        }
    }

    func refresh() async {
        self.loadTask?.cancel()
        self.loadTask = nil
        self.loadingState = .idle
        self.detail = nil
        self.selectedTab = nil
        self.tabContent = YouTubeChannelTabContent()
        self.tabLoadingState = .idle
        self.tabCache = [:]
        await self.load()
    }

    func selectTab(_ tab: YouTubeChannelTab) async {
        if self.selectedTab?.id == tab.id {
            if case .error = self.tabLoadingState {} else { return }
        }
        await self.loadTab(tab)
    }

    func retrySelectedTab() async {
        guard let tab = self.selectedTab else { return }
        self.tabCache[tab.id] = nil
        await self.loadTab(tab)
    }

    private func loadTab(_ tab: YouTubeChannelTab) async {
        self.selectedTab = tab
        if let cached = self.tabCache[tab.id] {
            self.tabContent = cached
            self.tabLoadingState = .loaded
            return
        }
        self.tabContent = YouTubeChannelTabContent()
        self.tabLoadingState = .loading
        guard let params = tab.params else {
            if let detail = self.detail, tab.kind == .home {
                self.tabContent = YouTubeChannelTabContent(videos: detail.videos, continuation: detail.continuation)
                self.tabLoadingState = .loaded
            } else {
                self.tabLoadingState = .loaded
            }
            return
        }
        do {
            let content = try await self.client.getChannelTab(channelId: self.channelId, params: params)
            guard self.selectedTab?.id == tab.id else { return }
            self.tabContent = content
            self.tabCache[tab.id] = content
            self.tabLoadingState = .loaded
        } catch {
            guard self.selectedTab?.id == tab.id else { return }
            self.tabLoadingState = .error(LoadingError(from: error))
        }
    }

    func loadMoreTabContent() async {
        guard self.tabLoadingState == .loaded, let continuation = self.tabContent.continuation, !continuation.isEmpty,
              let tab = self.selectedTab else { return }
        self.tabLoadingState = .loadingMore
        do {
            let page = try await self.client.getChannelTabContinuation(continuation: continuation)
            guard self.selectedTab?.id == tab.id else { return }
            self.tabContent.merge(page)
            self.tabCache[tab.id] = self.tabContent
            self.tabLoadingState = .loaded
        } catch {
            guard self.selectedTab?.id == tab.id else { return }
            self.tabContent.continuation = nil
            self.tabLoadingState = .loaded
        }
    }

    func toggleSubscribed() async {
        guard !self.isTogglingSubscription else { return }
        let previous = self.isSubscribed
        let next = !previous
        self.isSubscribed = next
        self.isTogglingSubscription = true
        defer { self.isTogglingSubscription = false }
        do {
            try await self.client.setSubscribed(next, channelId: self.detail?.channel.channelId ?? self.channelId)
        } catch {
            self.isSubscribed = previous
        }
    }
}
