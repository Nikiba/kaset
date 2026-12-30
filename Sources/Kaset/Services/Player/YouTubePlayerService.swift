import AppKit
import Foundation
import Observation

@MainActor
@Observable
final class YouTubePlayerService {
    static var shared: YouTubePlayerService?

    enum SurfaceLocation: Equatable {
        case none
        case inline
        case floating
    }

    private struct PendingSkip {
        let completion: CheckedContinuation<Void, Never>
        let task: Task<Void, Never>
    }

    private(set) var surfaceLocation = SurfaceLocation.none
    private(set) var popInRequest: YouTubeVideo?
    private(set) var skipNavigationRequest: YouTubeVideo?
    private(set) var upNext: [YouTubeVideo] = []
    private(set) var queue: [YouTubeVideo] = []
    var activeInlineVideo: YouTubeVideo?
    var activeInlineVideoId: String? {
        self.activeInlineVideo?.videoId
    }

    var watchRequest: WatchRequest?

    struct WatchRequest: Equatable {
        let video: YouTubeVideo
        let startAt: Double?
    }

    var windowFullscreenPhase = YouTubeVideoWindowFullscreenPhase.windowed
    let playback: YouTubeVideoPlayback
    let options: YouTubeVideoOptions

    var volume: Double = 1 {
        didSet {
            if oldValue != self.volume {
                self.controller.setVolume(self.volume)
            }
        }
    }

    var playbackRate: Double = 1 {
        didSet {
            if oldValue != self.playbackRate {
                self.controller.setPlaybackRate(self.playbackRate)
            }
        }
    }

    @ObservationIgnored var youtubeClient: (any YouTubeClientProtocol)? {
        didSet { self.options.client = self.youtubeClient }
    }

    @ObservationIgnored var playbackWillStart: (() -> Void)?
    @ObservationIgnored weak var playbackSession: PlaybackSessionStore?
    @ObservationIgnored private var history: [YouTubeVideo] = []
    @ObservationIgnored private(set) var usesCookieFreeDataStore = false
    @ObservationIgnored private var pauseInPlaceOnDisappear = false
    @ObservationIgnored private var lookup: PendingSkip?
    @ObservationIgnored private var qualityRecoveryTask: Task<Void, Never>?
    @ObservationIgnored private var qualityGuardTask: Task<Void, Never>?
    @ObservationIgnored private let qualityRecoveryInitialDelay: Duration
    @ObservationIgnored private let qualityRecoveryReloadDelay: Duration
    @ObservationIgnored private let qualityGuardTick: Duration
    @ObservationIgnored private let qualityGuardIntervals: [String: Duration]
    @ObservationIgnored private let controller: any YouTubeWatchPlaybackControlling
    @ObservationIgnored private let shouldPopOutOnNavigateAway: @MainActor () -> Bool
    @ObservationIgnored private let logger = DiagnosticsLogger.player

    init(
        webKitManager: WebKitManager = .shared,
        playbackController: (any YouTubeWatchPlaybackControlling)? = nil,
        shouldPopOutOnNavigateAway: @escaping @MainActor () -> Bool = { SettingsManager.shared.popOutVideoOnNavigateAway },
        playbackLoadingTimeout: Duration = .seconds(15),
        qualityRecoveryInitialDelay: Duration = .milliseconds(1200),
        qualityRecoveryReloadDelay: Duration = .milliseconds(2500),
        qualityGuardTick: Duration = .seconds(15),
        qualityGuardIntervals: [String: Duration] = ["hd1080": .seconds(300), "hd1440": .seconds(120), "hd2160": .seconds(60)]
    ) {
        let controller = playbackController ?? YouTubeWatchWebView.shared
        self.controller = controller
        self.qualityRecoveryInitialDelay = qualityRecoveryInitialDelay
        self.qualityRecoveryReloadDelay = qualityRecoveryReloadDelay
        self.qualityGuardTick = qualityGuardTick
        self.qualityGuardIntervals = qualityGuardIntervals
        self.options = YouTubeVideoOptions(controller: controller)
        self.playback = YouTubeVideoPlayback(controller: controller, options: self.options, loadingTimeout: playbackLoadingTimeout)
        self.shouldPopOutOnNavigateAway = shouldPopOutOnNavigateAway
        self.playback.willStart = { [weak self] in self?.playbackWillStart?() }
        self.playback.onVideoChange = { [weak self] in self?.cancelLookup() }
        self.playback.prepare = { [weak self, weak webKitManager] in
            guard let self, let webKitManager else { return }
            if self.playbackSession?.usesCookieFreeDataStore == true {
                self.usesCookieFreeDataStore = true
            }
            controller.prepare(webKitManager: webKitManager, playerService: self, usesCookieFreeDataStore: self.usesCookieFreeDataStore)
        }
    }

    var currentVideo: YouTubeVideo? {
        self.playback.video
    }

    var isPlaying: Bool {
        self.playback.isPlaying
    }

    var isPlaybackLoading: Bool {
        self.playback.phase == .loading
    }

    var progress: Double {
        self.playback.progress
    }

    var duration: Double {
        self.playback.duration
    }

    var bufferedEnd: Double {
        self.playback.bufferedEnd
    }

    var isShowingAd: Bool {
        self.playback.isShowingAd
    }

    var watchActivity: UUID? {
        self.playback.watchActivity
    }

    var watchConclusion: UUID? {
        self.playback.watchConclusion
    }

    var lastVideoEnd: YouTubeVideoEnd? {
        self.playback.lastVideoEnd
    }

    var isWindowFullscreen: Bool {
        self.windowFullscreenPhase.blocksWindowedControls
    }

    func play(video: YouTubeVideo, usesCookieFreeDataStore: Bool = false, startAt: Double? = nil) {
        self.beginIntent()
        self.qualityRecoveryTask?.cancel()
        let usesCookieFreeDataStore = usesCookieFreeDataStore || self.playbackSession?.usesCookieFreeDataStore == true
        let startAt = startAt.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        let reusesDocument = startAt == nil && self.currentVideo?.videoId == video.videoId
            && usesCookieFreeDataStore == self.usesCookieFreeDataStore
            && (self.playback.phase == .loading || self.playback.phase == .live)
        self.logger.info("YouTubePlayer: play video")
        self.upNext = []
        self.surfaceLocation = .inline
        guard !reusesDocument else {
            self.playback.resume(issuedAt: YouTubeIntentClock.nowMilliseconds)
            self.scheduleQualityGuard()
            return
        }
        self.usesCookieFreeDataStore = usesCookieFreeDataStore
        self.playbackWillStart?()
        if let current = self.currentVideo, current.videoId != video.videoId {
            self.remember(current)
        }
        self.playback.start(video, at: startAt)
        self.scheduleQualityGuard()
    }

    func reloadCurrentVideoForAuthDataStoreChange(usesCookieFreeDataStore: Bool, preservingIntent: Bool = false) {
        self.usesCookieFreeDataStore = usesCookieFreeDataStore
        guard self.currentVideo != nil else { return }
        if !preservingIntent {
            self.beginIntent()
        }
        self.playback.switchIdentity()
    }

    func reloadCurrentVideoForIdentitySwitch() {
        self.reloadCurrentVideoForAuthDataStoreChange(usesCookieFreeDataStore: self.usesCookieFreeDataStore)
    }

    func playPause() {
        self.beginIntent()
        self.playback.toggle(issuedAt: YouTubeIntentClock.nowMilliseconds)
        self.scheduleQualityGuard()
    }

    func resume() {
        self.beginIntent()
        self.playback.resume(issuedAt: YouTubeIntentClock.nowMilliseconds)
        self.scheduleQualityGuard()
    }

    func pause() {
        self.beginIntent()
        self.qualityRecoveryTask?.cancel()
        self.playback.pause()
    }

    func stop() {
        self.beginIntent()
        self.qualityRecoveryTask?.cancel()
        self.qualityGuardTask?.cancel()
        self.qualityGuardTask = nil
        self.logger.info("YouTubePlayer: stop")
        self.playback.clear()
        self.surfaceLocation = .none
        self.activeInlineVideo = nil
        self.popInRequest = nil
        self.skipNavigationRequest = nil
        self.upNext = []
        self.queue = []
        self.history = []
        self.pauseInPlaceOnDisappear = false
        self.controller.tearDown()
    }

    func skipForward() async {
        self.beginIntent()
        await self.performSkipForward()
    }

    func skipBackward() {
        self.beginIntent()
        self.performSkipBackward()
    }

    func seek(to time: Double) {
        guard !self.playback.isShowingAd else { return }
        self.beginIntent()
        self.playback.seek(to: time)
    }

    func seekForward(by seconds: Double = 30) {
        guard !self.playback.isShowingAd, seconds.isFinite, seconds > 0 else { return }
        self.beginIntent()
        self.playback.seekRelative(by: seconds)
    }

    func seekBackward(by seconds: Double = 30) {
        guard !self.playback.isShowingAd, seconds.isFinite, seconds > 0 else { return }
        self.beginIntent()
        self.playback.seekRelative(by: -seconds)
    }

    func changeVolume(by delta: Double) {
        guard self.currentVideo != nil, delta.isFinite else { return }
        let next = min(max(self.volume + delta, 0), 1)
        guard next != self.volume else { return }
        self.volume = next
    }

    func selectPlaybackRate(_ rate: Double) {
        self.playbackRate = YouTubeWatchScripts.clampedPlaybackRate(rate)
        HapticService.toggle()
    }

    func selectQuality(_ level: String) {
        let wasActive = self.playback.phase != .idle
            && self.playback.video != nil
            && self.playback.intent.wantsPlayback
            && !self.playback.isShowingAd
        let progressBefore = self.playback.progress
        self.options.selectQuality(level)
        self.scheduleQualityGuard()
        self.qualityRecoveryTask?.cancel()
        guard wasActive else { return }
        self.qualityRecoveryTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: self.qualityRecoveryInitialDelay)
            guard !Task.isCancelled, self.playback.video != nil, !self.playback.isShowingAd,
                  !Self.isExplicitlyPaused(self.playback.intent) else { return }
            if !self.playback.isPlaying {
                self.logger.info("YouTubePlayer: quality switch stalled; resuming playback")
                self.playback.resume(issuedAt: YouTubeIntentClock.nowMilliseconds)
            }
            try? await Task.sleep(for: self.qualityRecoveryReloadDelay)
            guard !Task.isCancelled, self.playback.video != nil, !self.playback.isShowingAd,
                  !Self.isExplicitlyPaused(self.playback.intent) else { return }
            let resetToStart = progressBefore > 5 && self.playback.progress < max(1, progressBefore - 5)
            guard !self.playback.isPlaying || resetToStart else { return }
            self.logger.info("YouTubePlayer: quality switch did not recover; reloading video")
            self.playback.reloadForQualityChange(resumeAt: max(progressBefore, self.playback.progress))
        }
    }

    private static func isExplicitlyPaused(_ intent: YouTubePlaybackIntent) -> Bool {
        if case .pause(explicit: true) = intent { return true }
        return false
    }

    private func scheduleQualityGuard() {
        guard self.qualityGuardTask == nil else { return }
        self.qualityGuardTask = Task { [weak self] in
            var played: Duration = .zero
            var activeLevel: String?
            var activeVideo: String?
            while !Task.isCancelled {
                guard let self else { return }
                let tick = self.qualityGuardTick
                try? await Task.sleep(for: tick)
                guard !Task.isCancelled else { return }
                guard let videoId = self.playback.video?.videoId else {
                    activeLevel = nil
                    activeVideo = nil
                    played = .zero
                    continue
                }
                let level = self.options.preferredQuality ?? self.options.media.currentQuality
                if level != activeLevel || videoId != activeVideo {
                    activeLevel = level
                    activeVideo = videoId
                    played = .zero
                }
                guard let level, let limit = self.qualityGuardIntervals[level] else { continue }
                guard self.playback.isPlaying, !self.playback.isShowingAd,
                      !Self.isExplicitlyPaused(self.playback.intent) else { continue }
                played += tick
                guard played >= limit else { continue }
                played = .zero
                self.logger.info("YouTubePlayer: high-resolution memory guard recycling WebView (\(level))")
                self.playback.reloadForQualityChange(resumeAt: self.playback.progress)
            }
        }
    }

    func selectAudioTrack(id: String) {
        guard !self.playback.isShowingAd else { return }
        self.options.selectAudioTrack(id: id)
    }

    func showAirPlayPicker(at screenPoint: CGPoint? = nil) {
        self.controller.showAirPlayPicker(at: screenPoint)
    }

    func setUpNext(_ videos: [YouTubeVideo]) {
        self.upNext = videos.filter { $0.videoId != self.currentVideo?.videoId && !$0.isShort }
    }

    func enqueue(_ video: YouTubeVideo) {
        guard !video.isShort, self.currentVideo?.videoId != video.videoId,
              !self.queue.contains(where: { $0.videoId == video.videoId }) else { return }
        self.queue.append(video)
    }

    func removeFromQueue(_ videoId: String) {
        self.queue.removeAll { $0.videoId == videoId }
    }

    func clearQueue() {
        self.queue.removeAll()
    }

    func playFromQueue(_ video: YouTubeVideo) {
        guard self.queue.contains(where: { $0.videoId == video.videoId }) else { return }
        self.beginIntent()
        self.queue.removeAll { $0.videoId == video.videoId }
        self.advance(to: video)
    }

    @discardableResult
    func handleVideoEnded(videoId: String?, eventIssuedAt: Double?) -> Bool {
        let ended = self.playback.end(videoId: videoId, eventIssuedAt: eventIssuedAt)
        if ended, let next = self.queue.first {
            self.playFromQueue(next)
        }
        return ended
    }

    func popOutToWindow() {
        guard self.currentVideo != nil else { return }
        self.surfaceLocation = .floating
    }

    func dockInline() {
        guard self.currentVideo != nil else { return }
        self.surfaceLocation = .inline
    }

    func requestPopIn() {
        guard self.surfaceLocation == .floating else { return }
        self.popInRequest = self.currentVideo
    }

    func consumePopInRequest() {
        self.popInRequest = nil
    }

    func consumeSkipNavigationRequest() {
        self.skipNavigationRequest = nil
    }

    func prepareForSourceSwitch() {
        guard self.surfaceLocation == .inline, self.currentVideo != nil else { return }
        self.pauseForMusic()
        self.pauseInPlaceOnDisappear = true
    }

    func pauseForMusic() {
        self.beginIntent()
        if self.isPlaying || self.playback.intent.wantsPlayback {
            self.playback.pause()
        }
    }

    func inlineSurfaceWillDisappear(videoId: String) {
        guard self.activeInlineVideoId == videoId else { return }
        self.activeInlineVideo = nil
        let pausesInPlace = self.pauseInPlaceOnDisappear
        self.pauseInPlaceOnDisappear = false
        guard self.currentVideo?.videoId == videoId, self.surfaceLocation == .inline, !pausesInPlace else { return }
        if self.isPlaying, self.shouldPopOutOnNavigateAway() {
            self.popOutToWindow()
        } else {
            self.stop()
        }
    }
}

extension YouTubePlayerService {
    func handleRemoteTogglePlayPause(issuedAtMilliseconds: Double) {
        guard self.admitRemote(issuedAtMilliseconds) else { return }
        self.playback.toggle(issuedAt: issuedAtMilliseconds)
    }

    func handleRemoteResume(issuedAtMilliseconds: Double) {
        guard self.admitRemote(issuedAtMilliseconds) else { return }
        self.playback.resume(issuedAt: issuedAtMilliseconds)
    }

    func handleRemotePause(issuedAtMilliseconds: Double) {
        guard self.admitRemote(issuedAtMilliseconds) else { return }
        self.playback.pause()
    }

    func handleRemoteSeek(to time: Double, issuedAtMilliseconds: Double) {
        guard !self.playback.isShowingAd, self.admitRemote(issuedAtMilliseconds) else { return }
        self.playback.seek(to: time)
    }

    func handleRemoteSkipForward(issuedAtMilliseconds: Double) async {
        guard self.admitRemote(issuedAtMilliseconds) else { return }
        await self.performSkipForward()
    }

    func handleRemoteSkipBackward(issuedAtMilliseconds: Double) {
        guard self.admitRemote(issuedAtMilliseconds) else { return }
        self.performSkipBackward()
    }

    private func admitRemote(_ issuedAtMilliseconds: Double) -> Bool {
        guard self.playback.clock.admit(remoteAt: issuedAtMilliseconds) else { return false }
        self.cancelLookup()
        return true
    }

    func beginIntent() {
        self.playback.clock.beginLocal()
        self.cancelLookup()
    }

    private func cancelLookup() {
        self.lookup?.task.cancel()
        self.lookup?.completion.resume()
        self.lookup = nil
    }

    private func performSkipForward() async {
        guard let videoId = self.currentVideo?.videoId else { return }
        if let queued = self.queue.first {
            self.playFromQueue(queued)
            return
        }
        if let next = self.upNext.first {
            self.advance(to: next)
            return
        }
        await withCheckedContinuation { completion in
            let task = Task {
                guard !Task.isCancelled else { return }
                let next = try? await self.youtubeClient?.getWatchNext(videoId: videoId).related.first { !$0.isShort }
                guard !Task.isCancelled else { return }
                self.lookup = nil
                defer { completion.resume() }
                guard let next, self.currentVideo?.videoId == videoId else { return }
                self.advance(to: next)
            }
            self.lookup = PendingSkip(completion: completion, task: task)
        }
    }

    private func performSkipBackward() {
        if let previous = self.history.popLast() {
            self.advance(to: previous, recordingHistory: false)
        } else {
            self.playback.seek(to: 0)
        }
    }

    private func advance(to video: YouTubeVideo, recordingHistory: Bool = true) {
        self.logger.info("YouTubePlayer: advancing to another video")
        if recordingHistory, let current = self.currentVideo {
            self.remember(current)
        }
        self.upNext.removeAll { $0.videoId == video.videoId }
        self.playbackWillStart?()
        self.playback.conclude()
        self.playback.start(video, at: nil)
        if self.surfaceLocation == .inline {
            self.skipNavigationRequest = video
        }
    }

    private func remember(_ video: YouTubeVideo) {
        self.history.append(video)
        if self.history.count > 50 {
            self.history.removeFirst()
        }
    }
}
