import SwiftUI

struct VideoCard: View {
    let video: YouTubeVideo
    var onFeedback: ((YouTubeFeedbackAction) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            NavigationLink(value: YouTubeRoute.watch(self.video)) {
                VideoThumbnailView(video: self.video)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.interactiveCard)
            .accessibilityLabel(self.accessibilityText)

            HStack(alignment: .top, spacing: 4) {
                VStack(alignment: .leading, spacing: 3) {
                    NavigationLink(value: YouTubeRoute.watch(self.video)) {
                        Text(self.video.title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.artworkPrimary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    self.channelLine

                    if let metaText = self.metaText {
                        Text(metaText)
                            .font(.system(size: 11))
                            .foregroundStyle(.artworkTertiary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                YouTubeVideoActionsMenu(video: self.video, onFeedback: self.onFeedback)
            }
            .padding(.horizontal, 2)
        }
        .contextMenu {
            YouTubeVideoActionsContent(video: self.video, onFeedback: self.onFeedback)
        }
    }

    @ViewBuilder
    private var channelLine: some View {
        if let channelName = self.video.channelName {
            if let channelId = self.video.channelId, !channelId.isEmpty {
                VideoCardChannelLink(channelId: channelId, name: channelName)
            } else {
                Text(channelName)
                    .font(.system(size: 11))
                    .foregroundStyle(.artworkSecondary)
                    .lineLimit(1)
            }
        }
    }

    private var metaText: String? {
        let parts = [self.video.viewCountText, self.video.publishedText].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var accessibilityText: String {
        var parts = [self.video.title]
        if let channelName = self.video.channelName {
            parts.append(channelName)
        }
        if let metaText = self.metaText {
            parts.append(metaText)
        }
        if let percent = self.video.watchedPercent {
            parts.append(String(
                localized: "Watched \(percent)%",
                comment: "Accessibility label for a partially-watched video card"
            ))
        }
        return parts.joined(separator: ", ")
    }
}

private struct VideoCardChannelLink: View {
    let channelId: String
    let name: String

    @State private var isHovering = false

    var body: some View {
        NavigationLink(value: YouTubeRoute.channel(channelId: self.channelId)) {
            Text(self.name)
                .font(.system(size: 11))
                .foregroundStyle(self.isHovering ? AnyShapeStyle(.artworkPrimary) : AnyShapeStyle(.artworkSecondary))
                .underline(self.isHovering)
                .lineLimit(1)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { self.isHovering = $0 }
        .help(self.name)
    }
}

struct VideoThumbnailView: View {
    let video: YouTubeVideo
    var targetSize = CGSize(width: 320, height: 180)

    var body: some View {
        CachedAsyncImage(
            url: self.video.thumbnailURL,
            targetSize: self.targetSize
        ) { image in
            image
                .resizable()
                .scaledToFill()
        } placeholder: {
            Rectangle()
                .fill(.quaternary)
                .overlay {
                    Image(systemName: "play.rectangle")
                        .font(.system(size: 24))
                        .foregroundStyle(.artworkTertiary)
                }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .overlay(alignment: .bottom) {
            if let percent = self.video.watchedPercent {
                self.watchedProgressBar(percent: percent)
            }
        }
        .clipShape(.rect(cornerRadius: 8))
        .overlay(alignment: .bottomTrailing) {
            self.badge
        }
    }

    @ViewBuilder
    private func watchedProgressBar(percent: Int) -> some View {
        let fraction = CGFloat(min(max(percent, 0), 100)) / 100
        ZStack(alignment: .leading) {
            Rectangle()
                .fill(.white.opacity(0.3))
            Rectangle()
                .fill(.red)
                .scaleEffect(x: fraction, anchor: .leading)
        }
        .frame(height: 3)
        .accessibilityElement()
        .accessibilityLabel(Text(
            "Watched \(percent)%",
            comment: "Accessibility label describing how much of a video has been watched"
        ))
    }

    @ViewBuilder
    private var badge: some View {
        if self.video.isLive {
            Text("LIVE", comment: "Badge on live stream thumbnails")
                .font(.system(size: 10, weight: .bold))
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(.red.opacity(0.9), in: .rect(cornerRadius: 4))
                .foregroundStyle(.white)
                .padding(6)
        } else if let lengthText = self.video.lengthText {
            Text(lengthText)
                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(.black.opacity(0.75), in: .rect(cornerRadius: 4))
                .foregroundStyle(.white)
                .padding(6)
        }
    }
}

#Preview {
    VideoCard(
        video: YouTubeVideo(
            videoId: "preview",
            title: "A Very Interesting Video About Swift Concurrency and Other Things",
            channelName: "Apple Developer",
            lengthText: "28:01",
            viewCountText: "29K views",
            publishedText: "1 year ago",
            watchedPercent: 65
        )
    )
    .frame(width: 320)
    .padding()
}
