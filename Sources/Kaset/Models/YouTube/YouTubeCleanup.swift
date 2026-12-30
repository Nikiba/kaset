import Foundation

struct YouTubeCleanupVideoRecord: Codable, Hashable, Sendable {
    var channelId: String
    var channelName: String?
    var title: String?
    var thumbnailURL: String?
    var inHistory = false
    var lastWatchedDate: Date?
    var lastWatchedLabel: String?
}

struct YouTubeCleanupSnapshot: Codable, Equatable, Sendable {
    static let currentVersion = 1

    var version = YouTubeCleanupSnapshot.currentVersion
    var accountIdentity: String?
    var updatedAt: Date?
    var videos: [String: YouTubeCleanupVideoRecord] = [:]
    var likedOrder: [String] = []
    var historyComplete = false
    var likesComplete = false

    init() {}

    private enum CodingKeys: String, CodingKey {
        case version, accountIdentity, updatedAt, videos, likedOrder, historyComplete, likesComplete
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.version = try container.decodeIfPresent(Int.self, forKey: .version) ?? Self.currentVersion
        self.accountIdentity = try container.decodeIfPresent(String.self, forKey: .accountIdentity)
        self.updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt)
        self.videos = try container.decodeIfPresent([String: YouTubeCleanupVideoRecord].self, forKey: .videos) ?? [:]
        self.likedOrder = try container.decodeIfPresent([String].self, forKey: .likedOrder) ?? []
        self.historyComplete = try container.decodeIfPresent(Bool.self, forKey: .historyComplete) ?? false
        self.likesComplete = try container.decodeIfPresent(Bool.self, forKey: .likesComplete) ?? false
    }

    var likedIDs: Set<String> {
        Set(self.likedOrder)
    }

    func isKnownInHistory(_ videoId: String) -> Bool {
        self.videos[videoId]?.inHistory == true
    }

    mutating func apply(history entries: [YouTubeHistoryEntry], reference: Date, calendar: Calendar) {
        for entry in entries {
            let video = entry.video
            guard let channelId = video.channelId, !channelId.isEmpty else { continue }
            var record = self.videos[video.videoId] ?? YouTubeCleanupVideoRecord(channelId: channelId)
            record.channelId = channelId
            if let name = video.channelName, !name.isEmpty { record.channelName = name }
            if !video.title.isEmpty { record.title = video.title }
            if let thumbnail = video.thumbnailURL?.absoluteString { record.thumbnailURL = thumbnail }
            record.inHistory = true
            if let label = entry.dayLabel {
                if let date = YouTubeHistoryDateParser.date(from: label, reference: reference, calendar: calendar) {
                    if record.lastWatchedDate == nil || date > (record.lastWatchedDate ?? .distantPast) {
                        record.lastWatchedDate = date
                        record.lastWatchedLabel = label
                    }
                } else if record.lastWatchedDate == nil {
                    record.lastWatchedLabel = label
                }
            }
            self.videos[video.videoId] = record
        }
    }

    @discardableResult
    mutating func apply(liked videos: [YouTubeVideo]) -> [String] {
        var known = self.likedIDs
        var newIDs: [String] = []
        for video in videos {
            guard let channelId = video.channelId, !channelId.isEmpty else { continue }
            var record = self.videos[video.videoId] ?? YouTubeCleanupVideoRecord(channelId: channelId)
            record.channelId = channelId
            if let name = video.channelName, !name.isEmpty { record.channelName = name }
            if !video.title.isEmpty { record.title = video.title }
            if let thumbnail = video.thumbnailURL?.absoluteString { record.thumbnailURL = thumbnail }
            self.videos[video.videoId] = record
            if known.insert(video.videoId).inserted {
                newIDs.append(video.videoId)
            }
        }
        if !newIDs.isEmpty {
            self.likedOrder.insert(contentsOf: newIDs, at: 0)
        }
        return newIDs
    }
}

struct YouTubeCleanupChannelActivity: Identifiable, Hashable, Sendable {
    let channel: YouTubeChannel
    let watchedCount: Int
    let lastWatchedAt: Date?
    let lastLikedAt: Date?
    let lastLikeOrdinal: Int?
    let lastLikeVideoId: String?

    var id: String {
        self.channel.channelId
    }
}

enum YouTubeCleanupAggregator {
    static func activities(
        channels: [YouTubeChannel],
        snapshot: YouTubeCleanupSnapshot
    ) -> [YouTubeCleanupChannelActivity] {
        struct WatchedStats {
            var count = 0
            var last: Date?
        }

        var watched: [String: WatchedStats] = [:]
        for record in snapshot.videos.values where record.inHistory {
            var stats = watched[record.channelId] ?? WatchedStats()
            stats.count += 1
            if let date = record.lastWatchedDate, date > (stats.last ?? .distantPast) {
                stats.last = date
            }
            watched[record.channelId] = stats
        }

        var likes: [String: (ordinal: Int, videoId: String)] = [:]
        for (index, videoId) in snapshot.likedOrder.enumerated() {
            guard let channelId = snapshot.videos[videoId]?.channelId else { continue }
            if likes[channelId] == nil {
                likes[channelId] = (index + 1, videoId)
            }
        }

        return channels.map { channel in
            let stats = watched[channel.channelId]
            let like = likes[channel.channelId]
            let likeDate = like.flatMap { snapshot.videos[$0.videoId]?.lastWatchedDate }
            return YouTubeCleanupChannelActivity(
                channel: channel,
                watchedCount: stats?.count ?? 0,
                lastWatchedAt: stats?.last,
                lastLikedAt: likeDate,
                lastLikeOrdinal: like?.ordinal,
                lastLikeVideoId: like?.videoId
            )
        }
    }
}
