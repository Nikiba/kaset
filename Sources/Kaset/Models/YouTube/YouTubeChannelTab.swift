import Foundation

struct YouTubeChannelTab: Identifiable, Hashable {
    enum Kind: String, Hashable {
        case home
        case videos
        case playlists
        case posts
        case unknown
    }

    let title: String
    let params: String?
    let kind: Kind
    let url: String?

    var id: String {
        "\(self.title)|\(self.params ?? "")"
    }
}

struct YouTubeChannelLink: Identifiable, Hashable {
    let title: String
    let url: URL

    var id: String {
        "\(self.title)|\(self.url.absoluteString)"
    }
}

struct YouTubeChannelPost: Identifiable, Hashable {
    let postId: String
    let authorName: String?
    let text: String?
    let publishedText: String?
    let likesText: String?
    let imageURLs: [URL]

    var id: String {
        self.postId
    }
}

struct YouTubeChannelTabContent: Hashable {
    var videos: [YouTubeVideo] = []
    var playlists: [YouTubePlaylist] = []
    var posts: [YouTubeChannelPost] = []
    var continuation: String?

    var isEmpty: Bool {
        self.videos.isEmpty && self.playlists.isEmpty && self.posts.isEmpty
    }

    mutating func merge(_ other: YouTubeChannelTabContent) {
        let knownVideos = Set(self.videos.map(\.videoId))
        self.videos += other.videos.filter { !knownVideos.contains($0.videoId) }
        let knownPlaylists = Set(self.playlists.map(\.playlistId))
        self.playlists += other.playlists.filter { !knownPlaylists.contains($0.playlistId) }
        let knownPosts = Set(self.posts.map(\.postId))
        self.posts += other.posts.filter { !knownPosts.contains($0.postId) }
        self.continuation = other.continuation
    }
}
