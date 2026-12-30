import SwiftUI

struct YouTubePlayerBar: View {
    private static let fullVideoDetailsWidth: CGFloat = 294
    private static let compactVideoDetailsWidth: CGFloat = 141
    private static let optionButtonSlotWidth: CGFloat = 28 + 6
    private static let baseHiddenVideoDetailsBreakpoint: CGFloat = 648
    private static let hiddenDetailsLeadingInset: CGFloat = 16

    @Environment(AuthService.self) private var authService
    @Environment(YouTubePlayerService.self) private var youtubePlayer

    private let isDetachedWindow: Bool
    private let onVolumeOverlayChange: ((Bool) -> Void)?

    @Namespace private var playerNamespace

    @State private var settings = SettingsManager.shared
    @State private var showsVolumeOverlay = false
    @State private var chapterPreviewMarker: PlayerBarProgressMarker?
    @State private var seekPreviewTime: TimeInterval?
    @State private var storyboardSheet: StoryboardSheet?

    init(isDetachedWindow: Bool, onVolumeOverlayChange: ((Bool) -> Void)? = nil) {
        self.isDetachedWindow = isDetachedWindow
        self.onVolumeOverlayChange = onVolumeOverlayChange
    }

    var body: some View {
        CompatGlassContainer(spacing: 0) {
            GeometryReader { proxy in
                self.barContent(width: proxy.size.width)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .deepColorText()
            .compatGlass(in: .capsule)
            .compatGlassID("youtubePlayerBar", in: self.playerNamespace)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .background(alignment: .bottom) {
            PlayerBarUnderlay()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .overlay(alignment: .topLeading) {
            self.seekPreviewOverlay
        }
        .task(id: self.youtubePlayer.currentVideo?.videoId) {
            self.storyboardSheet = nil
            self.seekPreviewTime = nil
            guard let videoId = self.youtubePlayer.currentVideo?.videoId else { return }
            let sheet = await self.youtubePlayer.options.storyboard(for: videoId)
            guard !Task.isCancelled, self.youtubePlayer.currentVideo?.videoId == videoId else { return }
            self.storyboardSheet = sheet
            if let firstSheet = sheet?.sheetURLs.first {
                await ImageCache.shared.prefetch(urls: [firstSheet])
            }
        }
        .onChange(of: self.currentSeekIdentity) { _, _ in
            self.chapterPreviewMarker = nil
            self.seekPreviewTime = nil
        }
        .onChange(of: self.canSeek) { _, _ in
            self.chapterPreviewMarker = nil
        }
        .onChange(of: self.showsVolumeOverlay) { _, isPresented in self.onVolumeOverlayChange?(isPresented) }
    }

    private func barContent(width: CGFloat) -> some View {
        let usesCompactDetails = width <= PlayerBarLayout.compactDetailsBreakpoint
        let hidesDetails = width <= self.hiddenVideoDetailsBreakpoint
        return HStack(spacing: 10) {
            if !hidesDetails {
                YouTubePlayerBarVideoDetails(
                    usesCompactDetails: usesCompactDetails,
                    chapterPreviewMarker: self.chapterPreviewMarker,
                    showsLike: self.hasPersonalAccount && self.isVisible(.like),
                    showsDislike: self.hasPersonalAccount && self.isVisible(.dislike)
                ) {
                    self.customizationMenu
                }
                .frame(width: usesCompactDetails ? Self.compactVideoDetailsWidth : Self.fullVideoDetailsWidth, height: 52)
            }

            self.progressSection
                .padding(.leading, hidesDetails ? Self.hiddenDetailsLeadingInset : 0)
                .frame(maxWidth: .infinity)
                .frame(height: 52)

            self.optionsSection
                .frame(width: PlayerBarLayout.playbackOptionsWidth(visibleCount: self.visibleOptionCount), height: 52)
        }
    }

    @ViewBuilder
    private var seekPreviewOverlay: some View {
        if self.canSeek, let time = self.seekPreviewTime, self.youtubePlayer.duration > 0 {
            GeometryReader { proxy in
                self.seekPreview(at: time, sheet: self.storyboardSheet, proxy: proxy)
            }
            .allowsHitTesting(false)
            .transition(.opacity)
        }
    }

    private func seekPreview(at time: TimeInterval, sheet: StoryboardSheet?, proxy: GeometryProxy) -> some View {
        let outerWidth = proxy.size.width
        let contentWidth = max(0, outerWidth - 32)
        let usesCompact = contentWidth <= PlayerBarLayout.compactDetailsBreakpoint
        let hides = contentWidth <= self.hiddenVideoDetailsBreakpoint
        let detailsWidth: CGFloat = hides ? 0 : (usesCompact ? Self.compactVideoDetailsWidth : Self.fullVideoDetailsWidth)
        let hasOptions = self.visibleOptionCount > 0
        let optionsWidth = PlayerBarLayout.playbackOptionsWidth(visibleCount: self.visibleOptionCount)
        let spacingTotal = 10 * CGFloat((hides ? 0 : 1) + (hasOptions ? 1 : 0))
        let leadingInset: CGFloat = hides ? Self.hiddenDetailsLeadingInset : 0
        let sectionWidth = max(1, contentWidth - detailsWidth - optionsWidth - spacingTotal)
        let laneWidth = max(1, sectionWidth - leadingInset)
        let laneOrigin = 16 + (hides ? 0 : detailsWidth + 10) + leadingInset
        let fraction = min(max(time / self.youtubePlayer.duration, 0), 1)
        let halfWidth: CGFloat = 84
        let lower = 16 + halfWidth
        let upper = max(lower, outerWidth - 16 - halfWidth)
        let centerX = min(max(laneOrigin + CGFloat(fraction) * laneWidth, lower), upper)
        return YouTubeSeekPreviewView(
            time: time,
            frame: sheet?.frame(at: fraction),
            fallbackURL: self.youtubePlayer.currentVideo?.thumbnailURL
        )
            .position(x: centerX, y: -73)
    }

    private var progressSection: some View {
        ZStack(alignment: .top) {
            Group {
                if self.youtubePlayer.isShowingAd {
                    PlayerBarAdIndicator()
                } else {
                    YouTubePlayerBarTimelineLane(
                        markers: self.canSeek ? YouTubeChapterProgress.markers(chapters: self.youtubePlayer.options.chapters, duration: self.youtubePlayer.duration) : [],
                        segments: self.canSeek ? YouTubeChapterProgress.segments(chapters: self.youtubePlayer.options.chapters, duration: self.youtubePlayer.duration) : [],
                        isLive: self.isLive,
                        canSeek: self.canSeek,
                        onMarkerPreviewChange: { self.chapterPreviewMarker = $0 },
                        onHoverTimeChange: { self.seekPreviewTime = $0 }
                    )
                }
            }
            .padding(.top, 18)
            .zIndex(1)

            YouTubePlayerBarTransportControls(
                hiddenControls: self.settings.hiddenYouTubePlayerBarControls,
                isLive: self.isLive,
                canSeek: self.canSeek,
                playerNamespace: self.playerNamespace,
                showsVolumeOverlay: self.$showsVolumeOverlay
            )
            .contextMenu {
                self.customizationMenu
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var optionsSection: some View {
        if self.visibleOptionCount > 0 {
            YouTubePlayerBarOptionButtons(
                showsWatchLater: self.hasPersonalAccount && self.isVisible(.watchLater),
                showsFloatOnTop: self.showsFloatOnTopControl
            )
            .contextMenu {
                self.customizationMenu
            }
        } else {
            Color.clear
                .accessibilityHidden(true)
        }
    }

    private var customizationMenu: some View {
        PlayerBarCustomizationMenu(hiddenControls: self.$settings.hiddenYouTubePlayerBarControls) { control in
            if control == .volume {
                self.showsVolumeOverlay = false
            }
        }
    }

    private var currentSeekIdentity: String {
        self.youtubePlayer.currentVideo?.videoId ?? "none"
    }

    private var isLive: Bool {
        self.youtubePlayer.currentVideo?.isLive == true
    }

    private var canSeek: Bool {
        self.youtubePlayer.duration > 0 && !self.youtubePlayer.isShowingAd && !self.isLive
    }

    private var hasPersonalAccount: Bool {
        self.authService.hasPersonalAccount
    }

    private func isVisible(_ control: YouTubePlayerBarControl) -> Bool {
        !self.settings.hiddenYouTubePlayerBarControls.contains(control)
    }

    private var visibleOptionCount: Int {
        Self.visibleOptionCount(
            hiddenControls: self.settings.hiddenYouTubePlayerBarControls,
            showsFloatOnTopControl: self.showsFloatOnTopControl,
            showsWatchLaterControl: self.hasPersonalAccount
        )
    }

    private var showsFloatOnTopControl: Bool {
        Self.shouldShowFloatOnTopControl(
            isDetachedWindow: self.isDetachedWindow,
            surfaceLocation: self.youtubePlayer.surfaceLocation,
            isFullscreenOrTransitioning: self.youtubePlayer.isWindowFullscreen
        )
    }

    private var hiddenVideoDetailsBreakpoint: CGFloat {
        Self.hiddenVideoDetailsBreakpoint(showsFloatOnTopControl: self.showsFloatOnTopControl)
    }
}

extension YouTubePlayerBar {
    static func shouldShowFloatOnTopControl(
        isDetachedWindow: Bool,
        surfaceLocation: YouTubePlayerService.SurfaceLocation,
        isFullscreenOrTransitioning: Bool
    ) -> Bool {
        isDetachedWindow && YouTubeVideoWindowLevelPolicy.canToggleFloatOnTop(
            isFloating: surfaceLocation == .floating,
            isFullscreenOrTransitioning: isFullscreenOrTransitioning
        )
    }

    static func hiddenVideoDetailsBreakpoint(showsFloatOnTopControl: Bool) -> CGFloat {
        self.baseHiddenVideoDetailsBreakpoint
            + (showsFloatOnTopControl ? self.optionButtonSlotWidth : 0)
    }

    static func visibleOptionCount(
        hiddenControls: Set<YouTubePlayerBarControl>,
        showsFloatOnTopControl: Bool,
        showsWatchLaterControl: Bool
    ) -> Int {
        let visibleOptions = YouTubePlayerBarControl.options.count { control in
            !hiddenControls.contains(control) && (control != .watchLater || showsWatchLaterControl)
        }
        return visibleOptions + (showsFloatOnTopControl ? 1 : 0)
    }
}

extension AccessibilityID.YouTubeContent {
    static let watchPlayPause = "youtubeContent.watchPlayPause"
    static let watchLikeButton = "youtubeContent.watchLikeButton"
    static let watchDislikeButton = "youtubeContent.watchDislikeButton"
    static let watchLaterButton = "youtubeContent.watchLaterButton"
    static let watchPictureInPicture = "youtubeContent.watchPictureInPicture"
    static let watchFullView = "youtubeContent.watchFullView"
    static let captionsButton = "youtubeContent.captionsButton"
    static let qualityButton = "youtubeContent.qualityButton"
    static let audioTrackMenu = "youtubeContent.audioTrackMenu"
    static let playbackSpeedButton = "youtubeContent.playbackSpeedButton"
}
