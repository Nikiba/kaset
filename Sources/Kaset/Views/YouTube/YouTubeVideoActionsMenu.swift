import AppKit
import SwiftUI

struct YouTubeVideoActionsMenu: View {
    let video: YouTubeVideo
    var onFeedback: ((YouTubeFeedbackAction) -> Void)?

    @State private var isPresented = false

    var body: some View {
        Button {
            self.isPresented.toggle()
        } label: {
            Image(systemName: "ellipsis")
                .rotationEffect(.degrees(90))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.artworkSecondary)
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help(Text("More"))
        .accessibilityLabel(Text("More"))
        .popover(isPresented: self.$isPresented, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                YouTubeVideoActionsContent(video: self.video, onFeedback: self.onFeedback)
            }
            .buttonStyle(YouTubePopoverActionButtonStyle())
            .padding(6)
            .frame(width: 250, alignment: .leading)
        }
    }
}

private struct YouTubePopoverActionButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13))
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(.artworkPrimary.opacity(configuration.isPressed ? 0.12 : 0))
            )
            .contentShape(Rectangle())
    }
}

struct YouTubeVideoActionsContent: View {
    let video: YouTubeVideo
    var onFeedback: ((YouTubeFeedbackAction) -> Void)?

    @Environment(YouTubePlayerService.self) private var youtubePlayer: YouTubePlayerService?
    @Environment(YouTubeViewModelStore.self) private var youtubeStore: YouTubeViewModelStore?
    @Environment(AuthService.self) private var authService: AuthService?

    var body: some View {
        if let youtubePlayer {
            Button {
                if youtubePlayer.currentVideo == nil, let youtubeStore {
                    youtubeStore.navigationPath.append(YouTubeRoute.watch(self.video))
                } else {
                    youtubePlayer.enqueue(self.video)
                }
            } label: {
                Label(String(localized: "Add to Queue"), systemImage: "text.append")
            }
        }

        if self.authService?.hasPersonalAccount == true, let youtubeStore {
            Button {
                Task {
                    try? await youtubeStore.client.setWatchLater(true, videoId: self.video.videoId)
                }
            } label: {
                Label(String(localized: "Watch Later"), systemImage: "clock")
            }

            YouTubePlaylistPickerMenu(video: self.video)
        }

        Button {
            ShareContextMenu.showSharePicker(for: self.watchURL)
        } label: {
            Label(String(localized: "Share"), systemImage: "square.and.arrow.up")
        }

        Button {
            CopyLinkSharingPickerDelegate.copy(self.watchURL, to: .general)
        } label: {
            Label(String(localized: "Copy Link"), systemImage: "link")
        }

        if let onFeedback {
            ForEach(self.video.feedbackActions, id: \.kind) { action in
                Button {
                    onFeedback(action)
                } label: {
                    Label(action.title, systemImage: action.systemImage)
                }
            }
        }
    }

    private var watchURL: URL {
        URL(string: "https://www.youtube.com/watch?v=\(self.video.videoId)") ?? URL(string: "https://www.youtube.com")!
    }
}

private struct YouTubePlaylistPickerMenu: View {
    let video: YouTubeVideo

    @Environment(YouTubeViewModelStore.self) private var youtubeStore: YouTubeViewModelStore?
    @State private var playlists: [YouTubePlaylist]?

    var body: some View {
        Menu {
            if let playlists {
                if playlists.isEmpty {
                    Button(String(localized: "No playlists")) {}
                        .disabled(true)
                } else {
                    ForEach(playlists) { playlist in
                        Button(playlist.title) {
                            Task {
                                try? await self.youtubeStore?.client.addVideoToPlaylist(
                                    playlistId: playlist.playlistId,
                                    videoId: self.video.videoId
                                )
                            }
                        }
                    }
                }
            } else {
                Button(String(localized: "Loading...")) {}
                    .disabled(true)
            }
        } label: {
            Label(String(localized: "Add to Playlist"), systemImage: "text.badge.plus")
        }
        .task {
            await self.loadPlaylists()
        }
    }

    private func loadPlaylists() async {
        guard self.playlists == nil, let client = self.youtubeStore?.client else { return }
        self.playlists = (try? await client.getUserPlaylists()) ?? []
    }
}
