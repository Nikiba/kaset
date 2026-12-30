import Foundation
import Observation

@MainActor
@Observable
final class YouTubeCleanupViewModel {
    enum Phase {
        case idle
        case loading
        case ready
        case failed(LoadingError)
    }

    struct ScanProgress: Equatable {
        var isScanning = false
        var historyPages = 0
        var likedPages = 0
        var scannedVideos = 0
        var historyDone = false
        var likesDone = false
    }

    private let client: any YouTubeClientProtocol
    private let store: any YouTubeCleanupSnapshotStoring
    private let accountIdentity: (() -> String?)?
    private let now: () -> Date
    private let calendar: Calendar

    private(set) var phase: Phase = .idle
    private(set) var channels: [YouTubeChannel] = []
    private(set) var activities: [YouTubeCleanupChannelActivity] = []
    private(set) var progress = ScanProgress()
    private(set) var pendingUnsubscribeIds: Set<String> = []
    private(set) var actionError: String?

    @ObservationIgnored private var snapshot = YouTubeCleanupSnapshot()
    @ObservationIgnored private var scanTask: Task<Void, Never>?
    @ObservationIgnored private var scanGeneration = UUID()

    init(
        client: any YouTubeClientProtocol,
        store: any YouTubeCleanupSnapshotStoring,
        accountIdentity: (() -> String?)? = nil,
        now: @escaping () -> Date = Date.init,
        calendar: Calendar = .current
    ) {
        self.client = client
        self.store = store
        self.accountIdentity = accountIdentity
        self.now = now
        self.calendar = calendar
    }

    func load() async {
        guard case .idle = self.phase else { return }
        self.phase = .loading
        self.loadSnapshot()
        do {
            self.channels = try await self.fetchSubscribedChannels()
            self.rebuildActivities()
            self.phase = .ready
            self.startScan()
        } catch {
            self.phase = .failed(LoadingError(from: error))
        }
    }

    func retry() async {
        self.scanTask?.cancel()
        self.scanTask = nil
        self.progress.isScanning = false
        self.phase = .idle
        await self.load()
    }

    func startScan() {
        guard self.scanTask == nil, case .ready = self.phase else { return }
        let generation = UUID()
        self.scanGeneration = generation
        self.actionError = nil
        self.progress.isScanning = true
        self.scanTask = Task { [weak self] in
            await self?.runScan(generation: generation)
            guard let self, self.scanGeneration == generation else { return }
            self.scanTask = nil
            self.progress.isScanning = false
        }
    }

    func cancelScan() {
        self.scanGeneration = UUID()
        self.scanTask?.cancel()
        self.scanTask = nil
        self.progress.isScanning = false
    }

    func unsubscribe(_ channelId: String) async {
        guard !self.pendingUnsubscribeIds.contains(channelId),
              let index = self.channels.firstIndex(where: { $0.channelId == channelId })
        else { return }
        let channel = self.channels.remove(at: index)
        self.pendingUnsubscribeIds.insert(channelId)
        self.actionError = nil
        self.rebuildActivities()
        do {
            try await self.client.setSubscribed(false, channelId: channelId)
            self.pendingUnsubscribeIds.remove(channelId)
        } catch {
            self.pendingUnsubscribeIds.remove(channelId)
            if !self.channels.contains(where: { $0.channelId == channelId }) {
                self.channels.insert(channel, at: min(index, self.channels.count))
            }
            self.rebuildActivities()
            self.actionError = LoadingError(from: error).message
        }
    }

    func dismissActionError() {
        self.actionError = nil
    }

    private func loadSnapshot() {
        let identity = self.accountIdentity?()
        var snapshot = self.store.load() ?? YouTubeCleanupSnapshot()
        if let identity, let stored = snapshot.accountIdentity, stored != identity {
            snapshot = YouTubeCleanupSnapshot()
        }
        snapshot.accountIdentity = identity
        self.snapshot = snapshot
    }

    private func fetchSubscribedChannels() async throws -> [YouTubeChannel] {
        var channels: [YouTubeChannel] = []
        var seen = Set<String>()
        var continuation: String?
        var seenTokens = Set<String>()
        for _ in 0 ..< 200 {
            let page = try await self.client.getSubscribedChannelsPage(continuation: continuation)
            for channel in page.items where seen.insert(channel.channelId).inserted {
                channels.append(channel)
            }
            guard let next = page.next, !next.isEmpty, seenTokens.insert(next).inserted else { break }
            continuation = next
        }
        if channels.isEmpty {
            channels = try await self.client.getSubscribedChannels()
        }
        return channels
    }

    private func runScan(generation: UUID) async {
        do {
            try await self.scanHistory(generation: generation)
            try Task.checkCancellation()
            try await self.scanLikes(generation: generation)
        } catch is CancellationError {
            self.save()
        } catch {
            guard self.scanGeneration == generation else { return }
            self.save()
            self.actionError = LoadingError(from: error).message
            DiagnosticsLogger.api.error("Cleanup scan failed: \(error.localizedDescription)")
        }
        self.progress.isScanning = false
    }

    private func scanHistory(generation: UUID) async throws {
        let reference = self.now()
        let incremental = self.snapshot.historyComplete
        var continuation: String?
        var seenTokens = Set<String>()
        var pages = 0
        var reachedEnd = true
        var carriedLabel: String?

        while true {
            try Task.checkCancellation()
            let page = try await self.client.getHistoryPage(continuation: continuation)
            guard self.scanGeneration == generation else { throw CancellationError() }
            pages += 1
            var resolved: [YouTubeHistoryEntry] = []
            for entry in page.entries {
                let label = entry.dayLabel ?? carriedLabel
                if let label = entry.dayLabel { carriedLabel = label }
                resolved.append(YouTubeHistoryEntry(video: entry.video, dayLabel: label))
            }
            let knownBefore = !resolved.isEmpty
                && resolved.allSatisfy { self.snapshot.isKnownInHistory($0.video.videoId) }
            self.snapshot.apply(history: resolved, reference: reference, calendar: self.calendar)
            self.progress.historyPages = pages
            self.progress.scannedVideos += page.entries.count
            self.rebuildActivities()
            self.save()
            if incremental, knownBefore {
                reachedEnd = false
                break
            }
            guard let next = page.next, !next.isEmpty, seenTokens.insert(next).inserted else { break }
            continuation = next
        }

        if reachedEnd {
            self.snapshot.historyComplete = true
            self.progress.historyDone = true
            self.save()
        }
    }

    private func scanLikes(generation: UUID) async throws {
        let incremental = self.snapshot.likesComplete
        var continuation: String?
        var seenTokens = Set<String>()
        var pages = 0
        var reachedEnd = true

        while true {
            try Task.checkCancellation()
            let page = try await self.client.getPlaylistPage(playlistId: "LL", continuation: continuation)
            guard self.scanGeneration == generation else { throw CancellationError() }
            pages += 1
            let known = Set(self.snapshot.likedOrder)
            let knownBefore = !page.items.isEmpty && page.items.allSatisfy { known.contains($0.videoId) }
            if !knownBefore {
                self.snapshot.apply(liked: page.items)
            }
            self.progress.likedPages = pages
            self.rebuildActivities()
            self.save()
            if incremental, knownBefore {
                reachedEnd = false
                break
            }
            guard let next = page.next, !next.isEmpty, seenTokens.insert(next).inserted else { break }
            continuation = next
        }

        if reachedEnd {
            self.snapshot.likesComplete = true
            self.progress.likesDone = true
            self.save()
        }
    }

    private func rebuildActivities() {
        self.activities = YouTubeCleanupAggregator.activities(channels: self.channels, snapshot: self.snapshot)
    }

    private func save() {
        self.snapshot.updatedAt = self.now()
        self.store.save(self.snapshot)
    }
}
