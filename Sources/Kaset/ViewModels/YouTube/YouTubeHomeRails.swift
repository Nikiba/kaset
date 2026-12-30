import Foundation

@MainActor
enum YouTubeHomeRails {
    static let topicCap = 8
    static let batchSize = 2
    private static let guestDestinations: [YouTubeDestination] = [.news, .sports, .gaming, .learning]
    private static let continueMetadataFetchLimit = 8

    private struct VideoMetadata {
        let viewCountText: String?
        let publishedText: String?
        let channel: YouTubeChannel?
    }

    private static var metadataCache: [String: VideoMetadata] = [:]

    static func continueWatching(_ client: any YouTubeClientProtocol, forceRefresh: Bool) async throws -> YouTubeHomeSection? {
        let history = try await client.getFeed(.history, forceRefresh: forceRefresh).items
        let resumable = Array(YouTubeFeedParser.unique(history.filter { video in
            video.watchedPercent.map((1 ... 95).contains) == true && !video.isShort && !video.isLive
        }).prefix(20))
        guard !resumable.isEmpty else { return nil }
        let enriched = await self.enrichContinueWatching(resumable, client: client)
        return YouTubeHomeSection(
            id: "continue-watching",
            title: String(localized: "Continue Watching", comment: "YouTube home rail of partially-watched videos"),
            videos: enriched,
            kind: .continueWatching
        )
    }

    private static func needsMetadata(_ video: YouTubeVideo) -> Bool {
        let view = video.viewCountText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let date = video.publishedText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return view.isEmpty || date.isEmpty
    }

    private static func applying(_ metadata: VideoMetadata?, to video: YouTubeVideo) -> YouTubeVideo {
        guard let metadata else { return video }
        var video = video
        if video.viewCountText?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true {
            video.viewCountText = metadata.viewCountText
        }
        if video.publishedText?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true {
            video.publishedText = metadata.publishedText
        }
        if video.channelId?.isEmpty ?? true, let channel = metadata.channel {
            video.channelId = channel.channelId
            if video.channelName?.isEmpty ?? true {
                video.channelName = channel.name
            }
        }
        return video
    }

    private static func enrichContinueWatching(
        _ videos: [YouTubeVideo],
        client: any YouTubeClientProtocol
    ) async -> [YouTubeVideo] {
        var result = videos.map { self.applying(self.metadataCache[$0.videoId], to: $0) }
        let pending = result.indices.filter { index in
            self.metadataCache[result[index].videoId] == nil && self.needsMetadata(result[index])
        }.prefix(self.continueMetadataFetchLimit)
        guard !pending.isEmpty else { return result }
        let pendingPairs = pending.map { (index: $0, videoId: result[$0].videoId) }
        let fetched = await self.concurrently(pendingPairs) { pair -> (Int, VideoMetadata?) in
            guard let data = try? await client.getWatchNext(videoId: pair.videoId) else { return (pair.index, nil) }
            let metadata = VideoMetadata(
                viewCountText: data.viewCountText,
                publishedText: data.publishedText,
                channel: data.channel
            )
            return (pair.index, metadata)
        }
        for (index, metadata) in fetched {
            guard let metadata else { continue }
            self.metadataCache[result[index].videoId] = metadata
            result[index] = self.applying(metadata, to: result[index])
        }
        return result
    }

    static func topics(
        _ client: any YouTubeClientProtocol, _ chips: [YouTubeHomeChip], forceRefresh: Bool
    ) async -> (sections: [YouTubeHomeSection], failed: [YouTubeHomeChip]) {
        let outcomes = await self.concurrently(chips) { chip in
            do {
                let videos = try await client.getHomeTopicFeed(continuation: chip.continuation, forceRefresh: forceRefresh).items
                return Result<YouTubeHomeSection?, Error>.success(
                    videos.isEmpty ? nil : YouTubeHomeSection(id: "topic-\(chip.title)", title: chip.title, videos: videos, kind: .topic)
                )
            } catch {
                return .failure(error)
            }
        }
        var result: (sections: [YouTubeHomeSection], failed: [YouTubeHomeChip]) = ([], [])
        for (chip, outcome) in zip(chips, outcomes) {
            switch outcome {
            case let .success(section): result.sections += [section].compactMap(\.self)
            case .failure: result.failed.append(chip)
            }
        }
        return result
    }

    static func guestFallback(_ client: any YouTubeClientProtocol) async -> [YouTubeHomeSection] {
        let sections = await self.concurrently(self.guestDestinations) { destination -> YouTubeHomeSection? in
            let videos = await (try? client.getFeed(.destination(destination), forceRefresh: false).items.prefix(20)) ?? []
            guard !videos.isEmpty else { return nil }
            return YouTubeHomeSection(id: "guest-\(destination.rawValue)", title: destination.displayName, videos: Array(videos), kind: .shelf)
        }
        return sections.compactMap(\.self)
    }

    private static func concurrently<Input: Sendable, Output: Sendable>(
        _ inputs: [Input], _ transform: @escaping @Sendable @MainActor (Input) async -> Output
    ) async -> [Output] {
        await withTaskGroup(of: (Int, Output).self, returning: [Output].self) { group in
            for (index, input) in inputs.enumerated() {
                group.addTask { await (index, transform(input)) }
            }
            var outputs: [(Int, Output)] = []
            for await output in group {
                outputs.append(output)
            }
            return outputs.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }
}
