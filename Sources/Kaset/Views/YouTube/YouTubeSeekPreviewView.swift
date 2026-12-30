import AppKit
import SwiftUI

struct YouTubeSeekPreviewView: View {
    let time: TimeInterval
    let frame: StoryboardSheet.Frame?
    let fallbackURL: URL?

    @State private var image: NSImage?

    private struct LoadRequest: Equatable {
        let frame: StoryboardSheet.Frame?
        let fallbackURL: URL?
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Color.black.opacity(0.82)
                        .overlay {
                            Image(systemName: "photo")
                                .font(.system(size: 18))
                                .foregroundStyle(.white.opacity(0.55))
                        }
                }
            }
            .frame(width: 168, height: 94)
            .clipped()

            Text(self.time.playbackClock)
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
                .background(Color.black.opacity(0.82))
        }
        .frame(width: 168)
        .clipShape(.rect(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(0.45), radius: 10, y: 4)
        .task(id: LoadRequest(frame: self.frame, fallbackURL: self.fallbackURL)) {
            self.image = await Self.loadImage(for: self.frame, fallbackURL: self.fallbackURL)
        }
        .accessibilityHidden(true)
    }

    private static func loadImage(for frame: StoryboardSheet.Frame?, fallbackURL: URL?) async -> NSImage? {
        if let frame, let cropped = await Self.croppedImage(for: frame) {
            return cropped
        }
        guard let fallbackURL else { return nil }
        return await ImageCache.shared.image(for: fallbackURL, targetSize: CGSize(width: 336, height: 188))
    }

    private static func croppedImage(for frame: StoryboardSheet.Frame) async -> NSImage? {
        guard let sheet = await ImageCache.shared.image(for: frame.url),
              let sheetCG = sheet.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let rect = frame.rect(width: sheetCG.width, height: sheetCG.height),
              let cropped = sheetCG.cropping(to: rect)
        else { return nil }
        return NSImage(cgImage: cropped, size: NSSize(width: rect.width, height: rect.height))
    }
}
