import SwiftUI

struct YouTubeQueuePopover: View {
    @Environment(YouTubePlayerService.self) private var youtubePlayer: YouTubePlayerService?

    var body: some View {
        let queue = self.youtubePlayer?.queue ?? []
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Queue")
                    .font(.system(size: 14, weight: .semibold))
                Spacer(minLength: 0)
                if !queue.isEmpty {
                    Button("Clear") {
                        self.youtubePlayer?.clearQueue()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(.artworkAccent)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            Divider()

            if queue.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "list.bullet")
                        .font(.system(size: 22))
                        .foregroundStyle(.secondary)
                    Text("No Queue")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.vertical, 24)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(queue) { video in
                            self.row(video)
                        }
                    }
                }
                .frame(height: min(CGFloat(queue.count) * 70, 340))
            }
        }
        .frame(width: 340)
        .frame(height: queue.isEmpty ? 130 : min(CGFloat(queue.count) * 70 + 43, 383))
        .accessibilityIdentifier("youtubeContent.queuePopover")
    }

    private func row(_ video: YouTubeVideo) -> some View {
        HStack(spacing: 8) {
            Button {
                self.youtubePlayer?.playFromQueue(video)
            } label: {
                HStack(spacing: 10) {
                    VideoThumbnailView(video: video, targetSize: CGSize(width: 160, height: 90))
                        .frame(width: 96)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(video.title)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        if let channel = video.channelName {
                            Text(channel)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                self.youtubePlayer?.removeFromQueue(video.videoId)
            } label: {
                Image(systemName: "minus.circle")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help(Text("Remove from Queue"))
            .accessibilityLabel(Text("Remove from Queue"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }
}
