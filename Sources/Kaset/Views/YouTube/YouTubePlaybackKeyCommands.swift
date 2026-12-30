import AppKit

enum YouTubePlaybackKeyCommands {
    enum Command: Equatable {
        case togglePlayPause
        case toggleFullView
        case volumeUp
        case volumeDown
        case seekBackward
        case seekForward
    }

    static let spaceKeyCode: UInt16 = 49
    static let fullViewKeyCode: UInt16 = 3
    static let leftArrowKeyCode: UInt16 = 123
    static let rightArrowKeyCode: UInt16 = 124
    static let downArrowKeyCode: UInt16 = 125
    static let upArrowKeyCode: UInt16 = 126

    static func command(
        keyCode: UInt16,
        modifiers: NSEvent.ModifierFlags,
        isRepeat: Bool
    ) -> Command? {
        let relevant = modifiers.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
        guard relevant.isEmpty else { return nil }
        switch keyCode {
        case Self.spaceKeyCode:
            return isRepeat ? nil : .togglePlayPause
        case Self.fullViewKeyCode:
            return isRepeat ? nil : .toggleFullView
        case Self.upArrowKeyCode:
            return .volumeUp
        case Self.downArrowKeyCode:
            return .volumeDown
        case Self.leftArrowKeyCode:
            return .seekBackward
        case Self.rightArrowKeyCode:
            return .seekForward
        default:
            return nil
        }
    }
}
