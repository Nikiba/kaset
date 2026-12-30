import Foundation

enum YouTubeChannelParser {
    static func detail(_ json: JSON, channelId: String) -> YouTubeChannelDetail? {
        let metadata = json["metadata"]["channelMetadataRenderer"]
        guard let name = metadata["title"].string else { return nil }
        let header = json["header"]["pageHeaderRenderer"]["content"]["pageHeaderViewModel"]
        let metaInfo = self.headerMetadata(header)
        let handle = metaInfo.handle ?? metadata["vanityChannelUrl"].string?.split(separator: "/").last.flatMap {
            $0.hasPrefix("@") ? String($0) : nil
        }
        let description = metadata["description"].string?.trimmingCharacters(in: .whitespacesAndNewlines)
        let preview = header["description"]["descriptionPreviewViewModel"]["description"]["content"].string?.trimmingCharacters(in: .whitespacesAndNewlines)
        let avatar = YouTubeItemParser.bestURL(header["image"]["decoratedAvatarViewModel"]["avatar"]["avatarViewModel"]["image"]["sources"].array)
            ?? YouTubeItemParser.thumbnail(metadata["avatar"])
        let channel = YouTubeChannel(
            channelId: metadata["externalId"].string ?? channelId,
            name: name,
            handle: handle,
            subscriberCountText: metaInfo.subscriberCountText,
            descriptionSnippet: (description?.isEmpty == false ? description : preview),
            thumbnailURL: avatar
        )
        let tabs = self.tabs(json)
        let contentRoot = self.selectedTabContent(json) ?? json["contents"]
        let collected = YouTubeFeedParser.collect(contentRoot)
        let videos = collected.page.items.isEmpty ? collected.shorts : collected.page.items
        let links = self.links(header)
        let banner = YouTubeItemParser.bestURL(header["banner"]["imageBannerViewModel"]["image"]["sources"].array)
        let subscribed = header["actions"].all("buttonViewModel").contains { button in
            let title = YouTubeItemParser.text(button["title"])?.trimmingCharacters(in: .whitespacesAndNewlines)
            return title == String(localized: "Subscribed") || title?.localizedCaseInsensitiveCompare("Subscribed") == .orderedSame
        }
        return YouTubeChannelDetail(
            channel: channel,
            videos: videos,
            tabs: tabs,
            continuation: collected.next,
            bannerURL: banner,
            videoCountText: metaInfo.videoCountText,
            links: links,
            isSubscribed: subscribed
        )
    }

    static func tabContent(_ json: JSON) -> YouTubeChannelTabContent {
        let contents = json["contents"]
        let root = self.selectedTabContent(json)
            ?? (contents.exists && !contents.object.isEmpty ? contents : json)
        return self.content(from: root)
    }

    static func tabContinuation(_ json: JSON) -> YouTubeChannelTabContent {
        let items = json.all("continuationItems").flatMap(\.array)
        let root: JSON = items.isEmpty ? json : .array(items)
        return self.content(from: root)
    }

    private struct HeaderMetadata {
        let handle: String?
        let subscriberCountText: String?
        let videoCountText: String?
    }

    private static func headerMetadata(_ header: JSON) -> HeaderMetadata {
        let rows = header["metadata"]["contentMetadataViewModel"]["metadataRows"].array
        var handle: String?
        var stats: [String] = []
        for row in rows {
            for part in row["metadataParts"].array {
                let content = YouTubeItemParser.text(part["text"])?.trimmingCharacters(in: .whitespacesAndNewlines)
                if handle == nil, let content, content.hasPrefix("@") {
                    handle = content
                }
                for piece in self.metadataPieces(part) {
                    stats.append(piece)
                }
            }
        }
        return HeaderMetadata(
            handle: handle,
            subscriberCountText: stats.first,
            videoCountText: stats.count > 1 ? stats[1] : nil
        )
    }

    private static func metadataPieces(_ part: JSON) -> [String] {
        let label = part["accessibilityLabel"].string?.trimmingCharacters(in: .whitespacesAndNewlines)
        let content = YouTubeItemParser.text(part["text"])?.trimmingCharacters(in: .whitespacesAndNewlines)
        let raw = (label?.isEmpty == false ? label : content) ?? ""
        guard !raw.isEmpty, !raw.hasPrefix("@") else { return [] }
        return raw.split(whereSeparator: { $0 == "," || $0 == ";" }).compactMap { piece in
            let trimmed = String(piece).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("@") else { return nil }
            return trimmed
        }
    }

    private static func tabs(_ json: JSON) -> [YouTubeChannelTab] {
        var result: [YouTubeChannelTab] = []
        for raw in json["contents"]["twoColumnBrowseResultsRenderer"]["tabs"].array {
            let tab = raw["tabRenderer"]
            guard tab.exists, let title = YouTubeItemParser.text(tab["title"])?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !title.isEmpty,
                  let params = tab["endpoint"]["browseEndpoint"]["params"].string, !params.isEmpty
            else { continue }
            let url = tab["endpoint"]["commandMetadata"]["webCommandMetadata"]["url"].string
            result.append(YouTubeChannelTab(title: title, params: params, kind: self.kind(title: title, url: url), url: url))
        }
        return result
    }

    private static func kind(title _: String, url: String?) -> YouTubeChannelTab.Kind {
        let path = (url ?? "").lowercased()
        if path.hasSuffix("/videos") || path.contains("/videos?") || path.hasSuffix("/shorts") || path.hasSuffix("/streams") || path.hasSuffix("/live") {
            return .videos
        }
        if path.hasSuffix("/playlists") || path.contains("/playlists?") {
            return .playlists
        }
        if path.hasSuffix("/posts") || path.hasSuffix("/community") || path.hasSuffix("/backstage") {
            return .posts
        }
        if path.hasSuffix("/featured") || path.isEmpty || path.hasSuffix("/about") {
            return .home
        }
        return .unknown
    }

    private static func selectedTabContent(_ json: JSON) -> JSON? {
        let tabs = json["contents"]["twoColumnBrowseResultsRenderer"]["tabs"].array
        let renderers = tabs.map { $0["tabRenderer"] }.filter(\.exists)
        if let selected = renderers.first(where: { $0["selected"].bool == true && $0["content"].exists && !$0["content"].object.isEmpty }) {
            return selected["content"]
        }
        return renderers.first(where: { $0["content"].exists && !$0["content"].object.isEmpty })?["content"]
    }

    private static func content(from root: JSON) -> YouTubeChannelTabContent {
        let collected = YouTubeFeedParser.collect(root)
        let continuation = collected.next ?? self.continuationToken(in: root)
        return YouTubeChannelTabContent(
            videos: collected.page.items,
            playlists: YouTubeFeedParser.playlists(root),
            posts: self.posts(root),
            continuation: continuation
        )
    }

    private static func continuationToken(in json: JSON) -> String? {
        if let token = json["continuationItemRenderer"]["continuationEndpoint"]["continuationCommand"]["token"].string, !token.isEmpty {
            return token
        }
        let children = json.object.isEmpty ? json.array : Array(json.object.values)
        for child in children {
            if let token = self.continuationToken(in: child) {
                return token
            }
        }
        return nil
    }

    private static func links(_ header: JSON) -> [YouTubeChannelLink] {
        let attribution = header["attribution"]["attributionViewModel"]["text"]
        guard attribution.exists else { return [] }
        let text = attribution["content"].string ?? ""
        let utf16 = text as NSString
        var result: [YouTubeChannelLink] = []
        for run in attribution["commandRuns"].array {
            let command = run["onTap"]["innertubeCommand"]
            guard command.exists, let url = self.commandURL(command) else { continue }
            let start = max(0, min(run["startIndex"].int ?? 0, utf16.length))
            let length = max(0, min(run["length"].int ?? 0, utf16.length - start))
            let rawTitle = length > 0 ? utf16.substring(with: NSRange(location: start, length: length)) : ""
            let title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            result.append(YouTubeChannelLink(
                title: title.isEmpty ? (url.host ?? url.absoluteString) : title,
                url: url
            ))
        }
        return result
    }

    private static func commandURL(_ command: JSON) -> URL? {
        let candidates = [
            command["urlEndpoint"]["url"].string,
            command["commandMetadata"]["webCommandMetadata"]["url"].string,
        ].compactMap { $0 }
        for raw in candidates {
            guard let url = URL(string: raw), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { continue }
            if let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
               components.host?.contains("youtube.com") == true,
               components.path == "/redirect",
               let target = components.queryItems?.first(where: { $0.name == "q" })?.value,
               let resolved = URL(string: target)
            {
                return resolved
            }
            return url
        }
        return nil
    }

    private static func posts(_ json: JSON) -> [YouTubeChannelPost] {
        var seen = Set<String>()
        var result: [YouTubeChannelPost] = []
        for post in json.all("backstagePostRenderer") {
            guard let postId = post["postId"].string, seen.insert(postId).inserted else { continue }
            let attachments = post.all("backstageImageRenderer").compactMap {
                YouTubeItemParser.thumbnail($0["image"])
            }
            result.append(YouTubeChannelPost(
                postId: postId,
                authorName: post["authorText"].text,
                text: post["contentText"].text,
                publishedText: YouTubeItemParser.text(post["publishedTimeText"]),
                likesText: YouTubeItemParser.text(post["voteCount"]),
                imageURLs: attachments
            ))
        }
        return result
    }
}
