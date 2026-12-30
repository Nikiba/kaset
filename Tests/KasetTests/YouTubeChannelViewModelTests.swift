import Foundation
import Testing
@testable import Kaset

@MainActor
struct YouTubeChannelViewModelTests {
    private func video(_ id: String) -> YouTubeVideo {
        MockYouTubeClient.makeVideo(videoId: id, title: "Video \(id)", channelName: "Test Channel", channelId: "UC-test")
    }

    private func detail() -> YouTubeChannelDetail {
        let channel = YouTubeChannel(
            channelId: "UC-test",
            name: "Test Channel",
            handle: "@test",
            subscriberCountText: "1 subscriber",
            descriptionSnippet: "Description",
            thumbnailURL: nil
        )
        return YouTubeChannelDetail(
            channel: channel,
            videos: [self.video("home-1")],
            tabs: [
                YouTubeChannelTab(title: "Home", params: "home-params", kind: .home, url: nil),
                YouTubeChannelTab(title: "Videos", params: "videos-params", kind: .videos, url: nil),
                YouTubeChannelTab(title: "Playlists", params: "playlists-params", kind: .playlists, url: nil),
            ],
            bannerURL: URL(string: "https://example.com/banner.jpg"),
            videoCountText: "3 videos",
            isSubscribed: false
        )
    }

    @Test("Channel load picks the Videos tab, pages all videos, and caches tabs")
    func loadsVideosTabAndPages() async {
        let client = MockYouTubeClient()
        client.channelDetail = self.detail()
        client.subscribedChannels = [YouTubeChannel(channelId: "UC-test", name: "Test Channel")]
        client.channelTabContent = YouTubeChannelTabContent(
            videos: [self.video("v1"), self.video("v2")],
            continuation: "page-2"
        )
        client.channelTabContinuationContent = YouTubeChannelTabContent(
            videos: [self.video("v2"), self.video("v3")],
            continuation: nil
        )
        let viewModel = YouTubeChannelViewModel(channelId: "UC-test", client: client)

        await viewModel.load()
        #expect(viewModel.detail?.channel.name == "Test Channel")
        #expect(viewModel.selectedTab?.title == "Videos")
        #expect(viewModel.tabContent.videos.map(\.videoId) == ["v1", "v2"])
        #expect(viewModel.tabContent.continuation == "page-2")
        #expect(viewModel.isSubscribed)
        #expect(client.calls("channelTab") == ["channelTab(UC-test,videos-params)"])

        await viewModel.loadMoreTabContent()
        #expect(viewModel.tabContent.videos.map(\.videoId) == ["v1", "v2", "v3"])
        #expect(viewModel.tabContent.continuation == nil)
        #expect(client.calls("channelTabContinuation") == ["channelTabContinuation(page-2)"])

        let tabs = viewModel.detail?.tabs ?? []
        await viewModel.selectTab(tabs[2])
        await viewModel.selectTab(tabs[1])
        #expect(viewModel.tabContent.videos.map(\.videoId) == ["v1", "v2", "v3"])
        #expect(client.calls("channelTab").count == 2)
    }

    @Test("Subscription toggles optimistically and reverts on failure")
    func togglesSubscription() async {
        let client = MockYouTubeClient()
        client.channelDetail = self.detail()
        let viewModel = YouTubeChannelViewModel(channelId: "UC-test", client: client)

        await viewModel.load()
        #expect(!viewModel.isSubscribed)
        await viewModel.toggleSubscribed()
        #expect(viewModel.isSubscribed)
        #expect(client.calls("subscribe") == ["subscribe(true,UC-test)"])

        client.errors["subscribe"] = URLError(.notConnectedToInternet)
        await viewModel.toggleSubscribed()
        #expect(viewModel.isSubscribed)
    }
}
