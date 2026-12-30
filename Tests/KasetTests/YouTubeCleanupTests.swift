import Foundation
import Testing
@testable import Kaset

@Suite("YouTube cleanup parsers")
struct YouTubeCleanupParserTests {
    private static func historyVideo(_ id: String, channelId: String, title: String = "Video") -> JSON {
        [
            "videoRenderer": [
                "videoId": .string(id),
                "title": ["runs": [["text": .string(title)]]],
                "ownerText": ["runs": [[
                    "text": .string("Channel"),
                    "navigationEndpoint": ["browseEndpoint": ["browseId": .string(channelId)]],
                ]]],
                "lengthText": ["simpleText": "10:00"],
            ],
        ]
    }

    private static func section(_ header: String?, items: [JSON]) -> JSON {
        var payload: [String: JSON] = ["contents": .array(items)]
        if let header {
            payload["header"] = ["itemSectionHeaderRenderer": ["title": ["runs": [["text": .string(header)]]]]]
        }
        return ["itemSectionRenderer": .object(payload)]
    }

    private static func continuation(_ token: String) -> JSON {
        [
            "continuationItemRenderer": [
                "continuationEndpoint": ["continuationCommand": ["token": .string(token)]],
            ],
        ]
    }

    private static let initialHistory: JSON = [
        "contents": [
            "twoColumnBrowseResultsRenderer": [
                "tabs": [[
                    "tabRenderer": [
                        "content": [
                            "sectionListRenderer": [
                                "contents": [
                                    Self.section("Today", items: [Self.historyVideo("v1", channelId: "UC-a")]),
                                    Self.section("Yesterday", items: [Self.historyVideo("v2", channelId: "UC-b")]),
                                    Self.continuation("history-token"),
                                ],
                            ],
                        ],
                    ],
                ]],
            ],
        ],
    ]

    @Test("History page carries day labels from section headers and the next token")
    func historyPage() {
        let page = YouTubeHistoryParser.page(Self.initialHistory)
        #expect(page.entries.map(\.video.videoId) == ["v1", "v2"])
        #expect(page.entries.map(\.dayLabel) == ["Today", "Yesterday"])
        #expect(page.entries.first?.video.channelId == "UC-a")
        #expect(page.entries.last?.video.channelId == "UC-b")
        #expect(page.next == "history-token")
    }

    @Test("History continuation keeps the last seen header and updates on new headers")
    func historyContinuation() {
        let json: JSON = [
            "onResponseReceivedActions": [[
                "appendContinuationItemsAction": [
                    "continuationItems": [
                        Self.section(nil, items: [Self.historyVideo("v3", channelId: "UC-a")]),
                        Self.section("Monday", items: [Self.historyVideo("v4", channelId: "UC-a")]),
                    ],
                ],
            ]],
        ]
        let page = YouTubeHistoryParser.page(json)
        #expect(page.entries.map(\.video.videoId) == ["v3", "v4"])
        #expect(page.entries.map(\.dayLabel) == [nil, "Monday"])
        #expect(page.next == nil)
    }

    @Test("History parser reads shorts lockups with their channel id")
    func historyShorts() {
        let json: JSON = [
            "onResponseReceivedActions": [[
                "appendContinuationItemsAction": [
                    "continuationItems": [
                        Self.section("Today", items: [[
                            "shortsLockupViewModel": [
                                "entityId": "shorts-shelf-item-abc123",
                                "overlayMetadata": ["primaryText": ["content": "Short title"]],
                                "onTap": ["innertubeCommand": ["reelWatchEndpoint": ["videoId": "abc123"]]],
                                "rendererContext": ["commandContext": ["onTap": ["innertubeCommand": [
                                    "browseEndpoint": ["browseId": "UC-short"],
                                ]]]],
                            ],
                        ]]),
                    ],
                ],
            ]],
        ]
        let page = YouTubeHistoryParser.page(json)
        #expect(page.entries.count == 1)
        #expect(page.entries.first?.video.videoId == "abc123")
        #expect(page.entries.first?.video.isShort == true)
        #expect(page.entries.first?.video.channelId == "UC-short")
    }

    @Test("FEchannels page parses channels and continuation")
    func subscribedChannelsPage() {
        let json: JSON = [
            "contents": [
                "twoColumnBrowseResultsRenderer": [
                    "tabs": [[
                        "tabRenderer": [
                            "content": [
                                "sectionListRenderer": [
                                    "contents": [[
                                        "itemSectionRenderer": [
                                            "contents": [
                                                ["channelRenderer": [
                                                    "channelId": "UC-first",
                                                    "title": ["simpleText": "First"],
                                                    "thumbnail": ["thumbnails": [["url": "https://example.com/1.jpg", "width": 88]]],
                                                ]],
                                                ["gridChannelRenderer": [
                                                    "channelId": "UC-second",
                                                    "title": ["runs": [["text": "Second"]]],
                                                ]],
                                                Self.continuation("channels-token"),
                                            ],
                                        ],
                                    ]],
                                ],
                            ],
                        ],
                    ]],
                ],
            ],
        ]
        let page = YouTubeFeedParser.subscribedChannelsPage(json)
        #expect(page.items.map(\.channelId) == ["UC-first", "UC-second"])
        #expect(page.items.map(\.name) == ["First", "Second"])
        #expect(page.items.first?.thumbnailURL?.absoluteString == "https://example.com/1.jpg")
        #expect(page.next == "channels-token")
    }

    @Test("History day labels resolve to dates in English and Russian")
    func dayLabels() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        let reference = calendar.date(from: DateComponents(year: 2026, month: 3, day: 11, hour: 12)) ?? Date.distantPast

        func day(_ label: String) -> Date? {
            YouTubeHistoryDateParser.date(from: label, reference: reference, calendar: calendar)
        }

        func expected(_ year: Int, _ month: Int, _ day: Int) -> Date? {
            calendar.date(from: DateComponents(year: year, month: month, day: day))
        }

        #expect(day("Today") == expected(2026, 3, 11))
        #expect(day("Yesterday") == expected(2026, 3, 10))
        #expect(day("Monday") == expected(2026, 3, 9))
        #expect(day("Wednesday") == expected(2026, 3, 4))
        #expect(day("Вчера") == expected(2026, 3, 10))
        #expect(day("Сегодня") == expected(2026, 3, 11))
        #expect(day("четверг") == expected(2026, 3, 5))
        #expect(day("пн.") == expected(2026, 3, 9))
        #expect(day("Mar 5") == expected(2026, 3, 5))
        #expect(day("Mar 5, 2025") == expected(2025, 3, 5))
        #expect(day("5 мар.") == expected(2026, 3, 5))
        #expect(day("5 мар. 2025 г.") == expected(2025, 3, 5))
        #expect(day("5 января") == expected(2026, 1, 5))
        #expect(day("Неизвестно") == nil)
    }
}

@Suite("YouTube cleanup snapshot")
struct YouTubeCleanupSnapshotTests {
    private var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return calendar
    }

    private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        self.utcCalendar.date(from: DateComponents(year: year, month: month, day: day)) ?? Date.distantPast
    }

    private func video(_ id: String, channelId: String, channelName: String = "Channel") -> YouTubeVideo {
        MockYouTubeClient.makeVideo(videoId: id, title: "Video \(id)", channelName: channelName, channelId: channelId)
    }

    @Test("History merge dedupes rewatch, keeps the latest date and counts unique videos per channel")
    func historyMerge() {
        var snapshot = YouTubeCleanupSnapshot()
        let reference = self.day(2026, 3, 11)
        let calendar = self.utcCalendar

        snapshot.apply(
            history: [
                YouTubeHistoryEntry(video: self.video("v1", channelId: "UC-a"), dayLabel: "Today"),
                YouTubeHistoryEntry(video: self.video("v2", channelId: "UC-a"), dayLabel: "Yesterday"),
                YouTubeHistoryEntry(video: self.video("v3", channelId: "UC-b"), dayLabel: "Yesterday"),
            ],
            reference: reference,
            calendar: calendar
        )
        snapshot.apply(
            history: [
                YouTubeHistoryEntry(video: self.video("v1", channelId: "UC-a"), dayLabel: "Mar 1"),
            ],
            reference: reference,
            calendar: calendar
        )

        #expect(snapshot.videos.count == 3)
        #expect(snapshot.videos["v1"]?.lastWatchedDate == self.day(2026, 3, 11))
        #expect(snapshot.videos["v2"]?.lastWatchedDate == self.day(2026, 3, 10))
        #expect(snapshot.isKnownInHistory("v1"))
        #expect(!snapshot.isKnownInHistory("unknown"))

        let activities = YouTubeCleanupAggregator.activities(
            channels: [
                YouTubeChannel(channelId: "UC-a", name: "Channel A"),
                YouTubeChannel(channelId: "UC-b", name: "Channel B"),
                YouTubeChannel(channelId: "UC-c", name: "Channel C"),
            ],
            snapshot: snapshot
        )
        #expect(activities.map(\.watchedCount) == [2, 1, 0])
        #expect(activities[0].lastWatchedAt == self.day(2026, 3, 11))
        #expect(activities[1].lastWatchedAt == self.day(2026, 3, 10))
        #expect(activities[2].lastWatchedAt == nil)
    }

    @Test("Likes keep playlist order, mark the newest like per channel, and never inflate watched counts")
    func likesMerge() {
        var snapshot = YouTubeCleanupSnapshot()
        let reference = self.day(2026, 3, 11)
        let calendar = self.utcCalendar
        snapshot.apply(
            history: [YouTubeHistoryEntry(video: self.video("watched", channelId: "UC-a"), dayLabel: "Today")],
            reference: reference,
            calendar: calendar
        )

        let newIDs = snapshot.apply(liked: [
            self.video("like-1", channelId: "UC-a"),
            self.video("like-2", channelId: "UC-b"),
            self.video("watched", channelId: "UC-a"),
        ])
        #expect(newIDs == ["like-1", "like-2", "watched"])
        #expect(snapshot.likedOrder == ["like-1", "like-2", "watched"])

        let activities = YouTubeCleanupAggregator.activities(
            channels: [
                YouTubeChannel(channelId: "UC-a", name: "Channel A"),
                YouTubeChannel(channelId: "UC-b", name: "Channel B"),
            ],
            snapshot: snapshot
        )
        #expect(activities[0].watchedCount == 1)
        #expect(activities[0].lastLikeOrdinal == 1)
        #expect(activities[0].lastLikeVideoId == "like-1")
        #expect(activities[0].lastLikedAt == nil)
        #expect(activities[1].watchedCount == 0)
        #expect(activities[1].lastLikeOrdinal == 2)
    }

    @Test("Snapshot file store round-trips")
    func fileStoreRoundTrip() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cleanup-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("cleanup.json")
        let store = YouTubeCleanupSnapshotFileStore(url: url)

        var snapshot = YouTubeCleanupSnapshot()
        snapshot.accountIdentity = "account-1"
        snapshot.historyComplete = true
        snapshot.likedOrder = ["a", "b"]
        snapshot.videos["a"] = YouTubeCleanupVideoRecord(channelId: "UC-a", channelName: "A", inHistory: true)
        store.save(snapshot)
        #expect(store.load() == snapshot)
    }
}

final class CleanupMemoryStore: YouTubeCleanupSnapshotStoring {
    var snapshot: YouTubeCleanupSnapshot?
    var saveCount = 0

    func load() -> YouTubeCleanupSnapshot? {
        self.snapshot
    }

    func save(_ snapshot: YouTubeCleanupSnapshot) {
        self.snapshot = snapshot
        self.saveCount += 1
    }
}

@MainActor
@Suite("YouTube cleanup view model", .serialized)
struct YouTubeCleanupViewModelTests {
    private var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return calendar
    }

    private var reference: Date {
        self.utcCalendar.date(from: DateComponents(year: 2026, month: 3, day: 11, hour: 12)) ?? Date.distantPast
    }

    private func video(_ id: String, channelId: String) -> YouTubeVideo {
        MockYouTubeClient.makeVideo(videoId: id, title: "Video \(id)", channelName: "Channel \(channelId)", channelId: channelId)
    }

    private func entry(_ id: String, channelId: String, label: String?) -> YouTubeHistoryEntry {
        YouTubeHistoryEntry(video: self.video(id, channelId: channelId), dayLabel: label)
    }

    private func makeModel(client: MockYouTubeClient, store: CleanupMemoryStore) -> YouTubeCleanupViewModel {
        let reference = self.reference
        return YouTubeCleanupViewModel(
            client: client,
            store: store,
            now: { reference },
            calendar: self.utcCalendar
        )
    }

    private func waitUntilIdle(_ model: YouTubeCleanupViewModel) async throws {
        for _ in 0 ..< 400 {
            if !model.progress.isScanning { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("Cleanup scan did not finish")
    }

    private func configure(_ client: MockYouTubeClient) {
        client.subscribedChannelPages[""] = Page(items: [
            YouTubeChannel(channelId: "UC-a", name: "Channel A"),
            YouTubeChannel(channelId: "UC-b", name: "Channel B"),
        ], next: nil)
        client.historyPages[""] = YouTubeHistoryPage(
            entries: [
                self.entry("v1", channelId: "UC-a", label: "Today"),
                self.entry("v2", channelId: "UC-b", label: "Yesterday"),
            ],
            next: "H2"
        )
        client.historyPages["H2"] = YouTubeHistoryPage(
            entries: [self.entry("v3", channelId: "UC-a", label: nil)],
            next: nil
        )
        client.playlistPages[""] = Page(items: [
            self.video("like-1", channelId: "UC-b"),
            self.video("v1", channelId: "UC-a"),
        ], next: nil)
    }

    @Test("Load fetches subscriptions, walks history and likes, and aggregates channels")
    func loadAndScan() async throws {
        let client = MockYouTubeClient()
        self.configure(client)
        let store = CleanupMemoryStore()
        let model = self.makeModel(client: client, store: store)

        await model.load()
        try await self.waitUntilIdle(model)

        #expect(model.channels.map(\.channelId) == ["UC-a", "UC-b"])
        let activityA = try #require(model.activities.first { $0.channel.channelId == "UC-a" })
        #expect(activityA.watchedCount == 2)
        #expect(activityA.lastWatchedAt == self.utcCalendar.date(from: DateComponents(year: 2026, month: 3, day: 11)))
        #expect(activityA.lastLikeOrdinal == 2)
        #expect(activityA.lastLikedAt == self.utcCalendar.date(from: DateComponents(year: 2026, month: 3, day: 11)))
        #expect(store.snapshot?.videos["v3"]?.lastWatchedDate == self.utcCalendar.date(from: DateComponents(year: 2026, month: 3, day: 10)))
        let activityB = try #require(model.activities.first { $0.channel.channelId == "UC-b" })
        #expect(activityB.watchedCount == 1)
        #expect(activityB.lastLikeOrdinal == 1)
        #expect(activityB.lastLikedAt == nil)
        #expect(model.progress.historyPages == 2)
        #expect(model.progress.likedPages == 1)
        #expect(client.calls("historyPage") == ["historyPage()", "historyPage(H2)"])
        #expect(client.calls("playlistPage") == ["playlistPage(LL,)"])
        #expect(store.snapshot?.historyComplete == true)
        #expect(store.snapshot?.likesComplete == true)
    }

    @Test("Incremental rescan stops once a history page is fully known")
    func incrementalRescanStopsEarly() async throws {
        let client = MockYouTubeClient()
        self.configure(client)
        let store = CleanupMemoryStore()
        let first = self.makeModel(client: client, store: store)
        await first.load()
        try await self.waitUntilIdle(first)

        let secondClient = MockYouTubeClient()
        secondClient.subscribedChannelPages[""] = Page(items: [
            YouTubeChannel(channelId: "UC-a", name: "Channel A"),
            YouTubeChannel(channelId: "UC-b", name: "Channel B"),
        ], next: nil)
        secondClient.historyPages[""] = YouTubeHistoryPage(
            entries: [
                self.entry("v9", channelId: "UC-a", label: "Today"),
                self.entry("v1", channelId: "UC-a", label: "Today"),
            ],
            next: "H2"
        )
        secondClient.historyPages["H2"] = YouTubeHistoryPage(
            entries: [self.entry("v3", channelId: "UC-a", label: "Mar 9")],
            next: "H3"
        )
        secondClient.historyPages["H3"] = YouTubeHistoryPage(
            entries: [self.entry("v-ignored", channelId: "UC-a", label: "Mar 1")],
            next: nil
        )
        let second = self.makeModel(client: secondClient, store: store)
        await second.load()
        try await self.waitUntilIdle(second)

        #expect(secondClient.calls("historyPage") == ["historyPage()", "historyPage(H2)"])
        #expect(secondClient.calls("playlistPage") == ["playlistPage(LL,)"])
        let activityA = try #require(second.activities.first { $0.channel.channelId == "UC-a" })
        #expect(activityA.watchedCount == 3)
        #expect(activityA.lastWatchedAt == self.utcCalendar.date(from: DateComponents(year: 2026, month: 3, day: 11)))
        #expect(store.snapshot?.historyComplete == true)
    }

    @Test("Unsubscribe removes the channel optimistically and restores it on failure")
    func unsubscribe() async throws {
        let client = MockYouTubeClient()
        self.configure(client)
        let store = CleanupMemoryStore()
        let model = self.makeModel(client: client, store: store)
        await model.load()
        try await self.waitUntilIdle(model)

        await model.unsubscribe("UC-b")
        #expect(model.channels.map(\.channelId) == ["UC-a"])
        #expect(!model.activities.contains { $0.channel.channelId == "UC-b" })
        #expect(client.calls("subscribe") == ["subscribe(false,UC-b)"])

        client.errors["subscribe"] = YTMusicError.apiError(message: "denied", code: 403)
        await model.unsubscribe("UC-a")
        #expect(model.channels.map(\.channelId) == ["UC-a"])
        #expect(model.actionError != nil)
    }

    @Test("Cancel keeps partial history, saves it, and leaves the history incomplete")
    func cancelScan() async throws {
        let client = MockYouTubeClient()
        client.subscribedChannelPages[""] = Page(items: [YouTubeChannel(channelId: "UC-a", name: "Channel A")], next: nil)
        client.historyPages[""] = YouTubeHistoryPage(entries: [self.entry("v1", channelId: "UC-a", label: "Today")], next: "H2")
        client.historyPages["H2"] = YouTubeHistoryPage(entries: [self.entry("v2", channelId: "UC-a", label: "Yesterday")], next: nil)
        client.gate = { call in
            if call == "historyPage(H2)" {
                try? await Task.sleep(for: .seconds(5))
            }
        }
        let store = CleanupMemoryStore()
        let model = self.makeModel(client: client, store: store)
        await model.load()
        for _ in 0 ..< 200 where store.saveCount == 0 {
            try await Task.sleep(for: .milliseconds(5))
        }
        model.cancelScan()
        try await Task.sleep(for: .milliseconds(30))
        try await self.waitUntilIdle(model)

        #expect(store.snapshot?.videos["v1"] != nil)
        #expect(store.snapshot?.videos["v2"] == nil)
        #expect(store.snapshot?.historyComplete == false)
        #expect(model.activities.first?.watchedCount == 1)
    }

    @Test("Snapshot from another account is discarded")
    func accountMismatchResetsSnapshot() async throws {
        let store = CleanupMemoryStore()
        var snapshot = YouTubeCleanupSnapshot()
        snapshot.accountIdentity = "old-account"
        snapshot.videos["old"] = YouTubeCleanupVideoRecord(channelId: "UC-a", inHistory: true)
        store.snapshot = snapshot

        let client = MockYouTubeClient()
        client.subscribedChannelPages[""] = Page(items: [YouTubeChannel(channelId: "UC-a", name: "Channel A")], next: nil)
        let model = YouTubeCleanupViewModel(
            client: client,
            store: store,
            accountIdentity: { "new-account" },
            now: { self.reference },
            calendar: self.utcCalendar
        )
        await model.load()
        try await self.waitUntilIdle(model)

        #expect(store.snapshot?.accountIdentity == "new-account")
        #expect(store.snapshot?.videos["old"] == nil)
    }
}
