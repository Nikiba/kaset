import AppKit
import Testing
@testable import Kaset

struct YouTubePlaybackKeyCommandsTests {
    @Test("Space maps to play pause and F maps to full view without modifiers")
    func commandMapping() {
        #expect(YouTubePlaybackKeyCommands.command(
            keyCode: YouTubePlaybackKeyCommands.spaceKeyCode,
            modifiers: [],
            isRepeat: false
        ) == .togglePlayPause)
        #expect(YouTubePlaybackKeyCommands.command(
            keyCode: YouTubePlaybackKeyCommands.fullViewKeyCode,
            modifiers: [],
            isRepeat: false
        ) == .toggleFullView)
    }

    @Test("Arrow keys map to volume and five-second seek commands including repeats")
    func arrowKeys() {
        #expect(YouTubePlaybackKeyCommands.command(
            keyCode: YouTubePlaybackKeyCommands.upArrowKeyCode,
            modifiers: [],
            isRepeat: true
        ) == .volumeUp)
        #expect(YouTubePlaybackKeyCommands.command(
            keyCode: YouTubePlaybackKeyCommands.downArrowKeyCode,
            modifiers: [],
            isRepeat: false
        ) == .volumeDown)
        #expect(YouTubePlaybackKeyCommands.command(
            keyCode: YouTubePlaybackKeyCommands.leftArrowKeyCode,
            modifiers: [],
            isRepeat: true
        ) == .seekBackward)
        #expect(YouTubePlaybackKeyCommands.command(
            keyCode: YouTubePlaybackKeyCommands.rightArrowKeyCode,
            modifiers: [],
            isRepeat: false
        ) == .seekForward)
        #expect(YouTubePlaybackKeyCommands.command(
            keyCode: YouTubePlaybackKeyCommands.rightArrowKeyCode,
            modifiers: .command,
            isRepeat: false
        ) == nil)
    }

    @Test("Modified, repeated, or unrelated keys are ignored")
    func rejectedKeys() {
        #expect(YouTubePlaybackKeyCommands.command(
            keyCode: YouTubePlaybackKeyCommands.spaceKeyCode,
            modifiers: .command,
            isRepeat: false
        ) == nil)
        #expect(YouTubePlaybackKeyCommands.command(
            keyCode: YouTubePlaybackKeyCommands.fullViewKeyCode,
            modifiers: .command,
            isRepeat: false
        ) == nil)
        #expect(YouTubePlaybackKeyCommands.command(
            keyCode: YouTubePlaybackKeyCommands.spaceKeyCode,
            modifiers: [],
            isRepeat: true
        ) == nil)
        #expect(YouTubePlaybackKeyCommands.command(
            keyCode: 0,
            modifiers: [],
            isRepeat: false
        ) == nil)
    }

    @Test("Caps Lock, numeric pad, and function flags do not block playback shortcuts")
    func ignoredHardwareModifiers() {
        #expect(YouTubePlaybackKeyCommands.command(
            keyCode: YouTubePlaybackKeyCommands.spaceKeyCode,
            modifiers: [.capsLock, .numericPad],
            isRepeat: false
        ) == .togglePlayPause)
        #expect(YouTubePlaybackKeyCommands.command(
            keyCode: YouTubePlaybackKeyCommands.rightArrowKeyCode,
            modifiers: [.function, .numericPad],
            isRepeat: false
        ) == .seekForward)
    }
}

struct YouTubeWatchSurfaceLocationTests {
    @Test("A watch surface attaches only while the player is in its own location")
    func surfaceLocationGating() {
        #expect(YouTubeWatchSurfaceView.allowsAttachment(requiredLocation: .inline, currentLocation: .inline))
        #expect(!YouTubeWatchSurfaceView.allowsAttachment(requiredLocation: .inline, currentLocation: .floating))
        #expect(YouTubeWatchSurfaceView.allowsAttachment(requiredLocation: .floating, currentLocation: .floating))
        #expect(!YouTubeWatchSurfaceView.allowsAttachment(requiredLocation: .floating, currentLocation: .inline))
        #expect(!YouTubeWatchSurfaceView.allowsAttachment(requiredLocation: .floating, currentLocation: .none))
        #expect(YouTubeWatchSurfaceView.allowsAttachment(requiredLocation: nil, currentLocation: .floating))
    }
}
