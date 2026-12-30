import Foundation

struct YouTubeChannelDetail: Hashable {
    let channel: YouTubeChannel
    let videos: [YouTubeVideo]
    var tabs: [YouTubeChannelTab] = []
    var continuation: String?
    var bannerURL: URL?
    var videoCountText: String?
    var links: [YouTubeChannelLink] = []
    var isSubscribed = false
}
