import Foundation

enum YouTubeFeedParser {
    struct Collected {
        var videos: [YouTubeVideo] = []
        var shorts: [YouTubeVideo] = []
        var next: String?

        var page: Page<YouTubeVideo> {
            Page(items: YouTubeFeedParser.unique(self.videos), next: self.next)
        }
    }

    static func collect(_ json: JSON) -> Collected {
        var collected = Collected()
        self.collect(json, into: &collected)
        return collected
    }

    static func continuation(_ json: JSON) -> Collected {
        var collected = Collected()
        for action in json["onResponseReceivedActions"].array {
            let append = action["appendContinuationItemsAction"]["continuationItems"]
            let items = append.exists ? append : action["reloadContinuationItemsCommand"]["continuationItems"]
            self.collect(items, into: &collected)
        }
        if collected.videos.isEmpty, collected.next == nil {
            self.collect(json, into: &collected)
        }
        return collected
    }

    static func homeBundle(_ json: JSON) -> YouTubeHomeBundle {
        let collected = self.collect(json)
        let grid = json["contents"]["twoColumnBrowseResultsRenderer"]["tabs"].array
            .lazy.map { $0["tabRenderer"]["content"]["richGridRenderer"] }.first(where: \.exists) ?? .null
        return YouTubeHomeBundle(
            feed: collected.page,
            shorts: self.unique(collected.shorts),
            chips: self.chips(grid["header"]["feedFilterChipBarRenderer"]["contents"].array),
            shelves: self.shelves(grid["contents"].array)
        )
    }

    static func search(_ json: JSON) -> YouTubeSearchResponse {
        let primary = json["contents"]["twoColumnSearchResultsRenderer"]["primaryContents"]["sectionListRenderer"]["contents"]
        let commands = json["onResponseReceivedCommands"].exists ? json["onResponseReceivedCommands"] : json["onResponseReceivedActions"]
        let sections = primary.array + commands.array.flatMap { $0["appendContinuationItemsAction"]["continuationItems"].array }
        var response = YouTubeSearchResponse()
        for section in sections {
            if section["itemSectionRenderer"]["contents"].exists {
                section["itemSectionRenderer"]["contents"].array.forEach { self.appendSearchItem($0, to: &response) }
            } else if response.next == nil {
                response.next = self.token(section["continuationItemRenderer"])
            }
        }
        return response
    }

    static func channel(_ json: JSON, channelId: String) -> YouTubeChannelDetail? {
        YouTubeChannelParser.detail(json, channelId: channelId)
    }

    static func playlist(_ json: JSON, playlistId: String) -> YouTubePlaylistDetail {
        let videos = self.collect(json["contents"]).page.items
        let header = json["header"]
        let title = json["microformat"]["microformatDataRenderer"]["title"].string
            ?? header.all("dynamicTextViewModel").lazy.compactMap { $0["text"]["content"].string }.first
        let playlist = YouTubePlaylist(
            playlistId: playlistId,
            title: title ?? playlistId,
            videoCountText: YouTubeItemParser.firstString(in: header, keys: ["content", "simpleText"]) {
                $0.localizedCaseInsensitiveContains("video")
            },
            thumbnailURL: videos.first?.thumbnailURL,
            firstVideoId: videos.first?.videoId
        )
        return YouTubePlaylistDetail(playlist: playlist, videos: videos)
    }

    static func subscribedChannels(_ json: JSON) -> [YouTubeChannel] {
        let section = json.first("guideSubscriptionsSectionRenderer") ?? .null
        let channels = section.all("guideEntryRenderer").compactMap { entry -> YouTubeChannel? in
            guard let browseId = entry["navigationEndpoint"]["browseEndpoint"]["browseId"].string, browseId.hasPrefix("UC"),
                  let name = YouTubeItemParser.text(entry["formattedTitle"])
            else { return nil }
            return YouTubeChannel(channelId: browseId, name: name, thumbnailURL: YouTubeItemParser.thumbnail(entry["thumbnail"]))
        }
        var seen = Set<String>()
        return channels.filter { seen.insert($0.channelId).inserted }
    }

    static func subscribedChannelsPage(_ json: JSON) -> Page<YouTubeChannel> {
        var channels: [YouTubeChannel] = []
        var seen = Set<String>()
        self.collectChannels(json, into: &channels, seen: &seen)
        let next = json.all("continuationCommand").lazy.compactMap { $0["token"].string }.first
            ?? json.all("reloadContinuationData").lazy.compactMap { $0["continuation"].string }.first
        return Page(items: channels, next: next)
    }

    private static func collectChannels(_ node: JSON, into channels: inout [YouTubeChannel], seen: inout Set<String>) {
        switch node {
        case let .object(object):
            for key in ["channelRenderer", "gridChannelRenderer", "channelListItemRenderer"] {
                if let channel = object[key].flatMap(self.channel(from:)) {
                    if seen.insert(channel.channelId).inserted { channels.append(channel) }
                }
            }
            if let lockup = object["lockupViewModel"], let channel = self.channelLockup(lockup) {
                if seen.insert(channel.channelId).inserted { channels.append(channel) }
            }
            for key in object.keys.sorted() {
                if let child = object[key] { self.collectChannels(child, into: &channels, seen: &seen) }
            }
        case let .array(array):
            array.forEach { self.collectChannels($0, into: &channels, seen: &seen) }
        default:
            break
        }
    }

    private static func channel(from renderer: JSON) -> YouTubeChannel? {
        if let channel = YouTubeItemParser.channel(renderer) {
            return channel
        }
        guard let channelId = renderer["channelId"].string ?? renderer["navigationEndpoint"]["browseEndpoint"]["browseId"].string,
              channelId.hasPrefix("UC"),
              let name = YouTubeItemParser.text(renderer["title"])
        else { return nil }
        return YouTubeChannel(channelId: channelId, name: name, thumbnailURL: YouTubeItemParser.thumbnail(renderer["thumbnail"]))
    }

    private static func channelLockup(_ lockup: JSON) -> YouTubeChannel? {
        guard let contentType = lockup["contentType"].string, contentType.contains("CHANNEL") else { return nil }
        let metadata = lockup["metadata"]["lockupMetadataViewModel"]
        guard let name = metadata["title"]["content"].string, !name.isEmpty,
              let channelId = lockup.all("browseEndpoint").lazy.compactMap({ $0["browseId"].string }).first(where: { $0.hasPrefix("UC") })
        else { return nil }
        let thumbnail = YouTubeItemParser.bestURL(
            lockup["contentImage"]["thumbnailViewModel"]["image"]["sources"].array
        )
        return YouTubeChannel(channelId: channelId, name: name, thumbnailURL: thumbnail)
    }

    static func playlists(_ json: JSON) -> [YouTubePlaylist] {
        var seen = Set<String>()
        return self.lockups(json).compactMap(YouTubeItemParser.playlist).filter { seen.insert($0.playlistId).inserted }
    }

    static func token(_ continuationItem: JSON) -> String? {
        continuationItem["continuationEndpoint"]["continuationCommand"]["token"].string
    }

    static func unique(_ videos: [YouTubeVideo]) -> [YouTubeVideo] {
        var seen = Set<String>()
        return videos.filter { seen.insert($0.videoId).inserted }
    }

    private static func collect(_ json: JSON, into collected: inout Collected) {
        if json["shortsLockupViewModel"].exists {
            YouTubeItemParser.short(json["shortsLockupViewModel"]).map { collected.shorts.append($0) }
        } else if let video = YouTubeItemParser.video(json) {
            if video.isShort {
                collected.shorts.append(video)
            } else {
                collected.videos.append(video)
            }
        } else if collected.next == nil, json["continuationItemRenderer"].exists {
            collected.next = self.token(json["continuationItemRenderer"])
        } else {
            let children = json.object.isEmpty ? json.array : json.object.filter { $0.key != "engagementPanels" && $0.key != "playerOverlays" }.map(\.value)
            children.forEach { self.collect($0, into: &collected) }
        }
    }

    private static func lockups(_ json: JSON) -> [JSON] {
        if json["lockupViewModel"].exists {
            return [json["lockupViewModel"]]
        }
        let children = json.object.isEmpty ? json.array : Array(json.object.values)
        return children.flatMap(self.lockups)
    }

    private static func chips(_ entries: [JSON]) -> [YouTubeHomeChip] {
        var seen = Set<String>()
        return entries.compactMap { entry in
            let chip = entry["chipCloudChipRenderer"]
            guard chip["isSelected"].bool != true,
                  let title = YouTubeItemParser.text(chip["text"]),
                  let token = chip["navigationEndpoint"]["continuationCommand"]["token"].string, !token.isEmpty,
                  seen.insert(title).inserted
            else { return nil }
            return YouTubeHomeChip(title: title, continuation: token)
        }
    }

    private static func shelves(_ entries: [JSON]) -> [YouTubeHomeSection] {
        let shelves = entries.map { $0["richSectionRenderer"]["content"]["richShelfRenderer"] }.compactMap { shelf -> (String, [YouTubeVideo])? in
            guard let title = YouTubeItemParser.text(shelf["title"]) else { return nil }
            let videos = self.collect(shelf["contents"]).page.items
            return videos.isEmpty ? nil : (title, videos)
        }
        return shelves.enumerated().map { index, shelf in
            YouTubeHomeSection(id: "shelf-\(index + 1)-\(shelf.0)", title: shelf.0, videos: shelf.1, kind: .shelf)
        }
    }

    private static func appendSearchItem(_ item: JSON, to response: inout YouTubeSearchResponse) {
        if let video = YouTubeItemParser.video(item) {
            response.videos.append(video)
        } else if let channel = YouTubeItemParser.channel(item["channelRenderer"]) {
            response.channels.append(channel)
        } else if let playlist = YouTubeItemParser.playlist(item["lockupViewModel"]) {
            response.playlists.append(playlist)
        }
    }
}
