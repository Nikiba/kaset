import SwiftUI

private struct YouTubePlayerBarInsetModifier: ViewModifier {
    let isHidden: Bool

    @Environment(YouTubePlayerService.self) private var youtubePlayer: YouTubePlayerService?

    func body(content: Content) -> some View {
        content.playerBarSafeArea {
            if !self.isHidden, self.youtubePlayer?.currentVideo != nil {
                YouTubePlayerBar(isDetachedWindow: false)
            }
        }
    }
}

extension View {
    func youtubePlayerBarInset(isHidden: Bool = false) -> some View {
        self.modifier(YouTubePlayerBarInsetModifier(isHidden: isHidden))
    }

    func youtubePagePlayerBarInset(keepsBar: Bool = false) -> some View {
        self.modifier(YouTubePagePlayerBarInsetModifier(keepsBar: keepsBar))
    }

    func youtubeInlineVideoControls(isEnabled: Bool) -> some View {
        self.modifier(YouTubeInlineVideoControlsModifier(isEnabled: isEnabled))
    }
}

private struct YouTubePagePlayerBarInsetModifier: ViewModifier {
    let keepsBar: Bool

    @State private var settings = SettingsManager.shared

    func body(content: Content) -> some View {
        content.youtubePlayerBarInset(
            isHidden: !self.keepsBar && self.settings.showYouTubeControlsOnVideo
        )
    }
}
