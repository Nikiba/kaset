import AppKit

enum YouTubePlaybackKeyCommands {
    enum Command: Equatable {
        case togglePlayPause
        case toggleFullView
    }

    static let spaceKeyCode: UInt16 = 49
    static let fullViewKeyCode: UInt16 = 3

    static func command(
        keyCode: UInt16,
        modifiers: NSEvent.ModifierFlags,
        isRepeat: Bool
    ) -> Command? {
        guard !isRepeat else { return nil }
        let relevant = modifiers.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad])
        guard relevant.isEmpty else { return nil }
        switch keyCode {
        case Self.spaceKeyCode:
            return .togglePlayPause
        case Self.fullViewKeyCode:
            return .toggleFullView
        default:
            return nil
        }
    }
}
