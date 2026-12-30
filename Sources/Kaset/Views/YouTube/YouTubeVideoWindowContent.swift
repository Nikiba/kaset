import AppKit
import SwiftUI

struct YouTubeVideoWindowContent: View {
    @MainActor
    private final class UserActivity {
        var lastActivity = ContinuousClock.now
        var lastPointerLocation: CGPoint?
        var isPointerInside = false
    }

    private static let tabKeyCode: UInt16 = 48

    @Environment(YouTubePlayerService.self) private var youtubePlayer
    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverEnabled

    @State private var settings = SettingsManager.shared
    @State private var activity = UserActivity()
    @State private var isRecentlyActive = true
    @State private var isPointerOverControls = false
    @State private var isVolumeOverlayPresented = false
    @State private var isMenuOpen = false
    @State private var isKeyboardNavigating = false

    private static let dragStripHeight: CGFloat = 36

    var body: some View {
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .bottom) {
                YouTubeWatchSurfaceView(requiredLocation: .floating)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                if self.showsWindowChrome {
                    YouTubePlayerBar(
                        isDetachedWindow: true,
                        onVolumeOverlayChange: { isPresented in
                            self.isVolumeOverlayPresented = isPresented
                        }
                    )
                    .onHover { hovering in
                        self.isPointerOverControls = hovering
                    }
                    .onDisappear {
                        self.isPointerOverControls = false
                    }
                    .transition(.opacity)
                }
            }

            WindowDragHandle()
                .frame(maxWidth: .infinity)
                .frame(height: Self.dragStripHeight)
                .overlay(alignment: .top) {
                    if self.showsWindowChrome {
                        Capsule()
                            .fill(.white.opacity(0.35))
                            .frame(width: 36, height: 5)
                            .padding(.top, 7)
                            .transition(.opacity)
                            .allowsHitTesting(false)
                    }
                }
        }
        .background(.black)
        .background {
            YouTubeKeyActivityMonitor { event in
                self.handleKeyDown(event)
            }
        }
        .ignoresSafeArea()
        .environment(\.usesLegacyMacOS15UI, self.settings.useLegacyMacOS15UI)
        .onContinuousHover(perform: self.handleHover)
        .task(id: self.isRecentlyActive) {
            await self.hideWhenIdle()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSMenu.didBeginTrackingNotification)) { _ in
            self.isMenuOpen = self.isPointerOverControls
        }
        .onReceive(NotificationCenter.default.publisher(for: NSMenu.didEndTrackingNotification)) { _ in
            self.isMenuOpen = false
        }
        .onChange(of: self.isMenuOpen) { _, isOpen in
            self.registerActivityAfterPopupCloses(isOpen)
        }
        .onChange(of: self.isVolumeOverlayPresented) { _, isPresented in
            self.registerActivityAfterPopupCloses(isPresented)
        }
        .onChange(of: self.showsWindowChrome) { _, shows in
            YouTubeVideoWindowController.shared.setWindowChromeVisible(shows)
            if !shows, self.activity.isPointerInside, NSApp.isActive {
                NSCursor.setHiddenUntilMouseMoves(true)
            }
        }
        .onAppear {
            self.registerActivity()
            YouTubeVideoWindowController.shared.setWindowChromeVisible(self.showsWindowChrome)
        }
        .animation(.easeInOut(duration: 0.18), value: self.showsWindowChrome)
    }

    private var showsWindowChrome: Bool {
        YouTubeInlineControlsVisibility.shouldShow(
            isPlaying: self.youtubePlayer.isPlaying,
            isRecentlyActive: self.isRecentlyActive,
            isPointerOverControls: self.isPointerOverControls,
            isControlPopupOpen: self.isVolumeOverlayPresented || self.isMenuOpen,
            isAssistiveNavigationActive: self.isVoiceOverEnabled || self.isKeyboardNavigating
        )
    }

    private func handleHover(_ phase: HoverPhase) {
        switch phase {
        case let .active(location):
            self.activity.isPointerInside = true
            guard location != self.activity.lastPointerLocation else { return }
            self.activity.lastPointerLocation = location
            self.isKeyboardNavigating = false
            self.registerActivity()
        case .ended:
            self.activity.isPointerInside = false
            self.activity.lastPointerLocation = nil
            self.isRecentlyActive = false
        }
    }

    private func handleKeyDown(_ event: NSEvent) -> Bool {
        if event.keyCode == Self.tabKeyCode, NSApp.isFullKeyboardAccessEnabled {
            self.isKeyboardNavigating = true
        }
        self.registerActivity()
        guard let command = YouTubePlaybackKeyCommands.command(
            keyCode: event.keyCode,
            modifiers: event.modifierFlags,
            isRepeat: event.isARepeat
        ) else { return false }
        guard self.youtubePlayer.currentVideo != nil else { return false }
        switch command {
        case .togglePlayPause:
            self.youtubePlayer.playPause()
            return true
        case .toggleFullView:
            YouTubeVideoWindowController.shared.toggleFullView(for: self.youtubePlayer)
            return true
        case .volumeUp:
            self.youtubePlayer.changeVolume(by: 0.1)
            return true
        case .volumeDown:
            self.youtubePlayer.changeVolume(by: -0.1)
            return true
        case .seekForward:
            self.youtubePlayer.seekForward(by: 5)
            return true
        case .seekBackward:
            self.youtubePlayer.seekBackward(by: 5)
            return true
        }
    }

    private func registerActivityAfterPopupCloses(_ isOpen: Bool) {
        if !isOpen, self.activity.isPointerInside {
            self.registerActivity()
        }
    }

    private func registerActivity() {
        self.activity.lastActivity = .now
        if !self.isRecentlyActive {
            self.isRecentlyActive = true
        }
    }

    private func hideWhenIdle() async {
        guard self.isRecentlyActive else { return }
        while true {
            let deadline = self.activity.lastActivity + YouTubeInlineControlsVisibility.idleDelay
            guard await (try? Task.sleep(until: deadline, clock: .continuous)) != nil else { return }
            if ContinuousClock.now >= self.activity.lastActivity + YouTubeInlineControlsVisibility.idleDelay {
                break
            }
        }
        self.isRecentlyActive = false
    }
}
