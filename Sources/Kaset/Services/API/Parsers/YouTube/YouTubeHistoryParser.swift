import Foundation

struct YouTubeHistoryEntry: Sendable, Equatable {
    let video: YouTubeVideo
    let dayLabel: String?
}

struct YouTubeHistoryPage: Sendable, Equatable {
    var entries: [YouTubeHistoryEntry] = []
    var next: String?

    init(entries: [YouTubeHistoryEntry] = [], next: String? = nil) {
        self.entries = entries
        self.next = next
    }
}

enum YouTubeHistoryParser {
    static func page(_ json: JSON) -> YouTubeHistoryPage {
        var entries: [YouTubeHistoryEntry] = []
        var next: String?
        var currentLabel: String?

        for item in self.items(in: json) {
            if let token = self.continuationToken(item) {
                if next == nil { next = token }
                continue
            }
            if item["itemSectionRenderer"].exists {
                let section = item["itemSectionRenderer"]
                if let title = self.headerTitle(section["header"]) {
                    currentLabel = title
                }
                for content in section["contents"].array {
                    if let token = self.continuationToken(content), next == nil {
                        next = token
                        continue
                    }
                    self.append(contents: content, label: currentLabel, into: &entries)
                }
                continue
            }
            if item["richSectionRenderer"].exists {
                let shelf = item["richSectionRenderer"]["content"]["richShelfRenderer"]
                if let title = YouTubeItemParser.text(shelf["title"]) {
                    currentLabel = title
                }
                for content in shelf["contents"].array {
                    self.append(contents: content, label: currentLabel, into: &entries)
                }
                continue
            }
            self.append(contents: item, label: currentLabel, into: &entries)
        }

        return YouTubeHistoryPage(entries: entries, next: next)
    }

    private static func items(in json: JSON) -> [JSON] {
        for tab in json["contents"]["twoColumnBrowseResultsRenderer"]["tabs"].array {
            let contents = tab["tabRenderer"]["content"]["sectionListRenderer"]["contents"]
            if contents.exists {
                return contents.array
            }
        }
        if json["contents"]["sectionListRenderer"]["contents"].exists {
            return json["contents"]["sectionListRenderer"]["contents"].array
        }
        if json["contents"]["singleColumnBrowseResultsRenderer"]["tabs"].exists {
            for tab in json["contents"]["singleColumnBrowseResultsRenderer"]["tabs"].array {
                let contents = tab["tabRenderer"]["content"]["sectionListRenderer"]["contents"]
                if contents.exists { return contents.array }
            }
        }

        var continuationItems: [JSON] = []
        for action in json["onResponseReceivedActions"].array {
            continuationItems += action["appendContinuationItemsAction"]["continuationItems"].array
            continuationItems += action["reloadContinuationItemsCommand"]["continuationItems"].array
        }
        for endpoint in json["onResponseReceivedEndpoints"].array {
            continuationItems += endpoint["appendContinuationItemsAction"]["continuationItems"].array
            continuationItems += endpoint["reloadContinuationItemsCommand"]["continuationItems"].array
        }
        if !continuationItems.isEmpty {
            return continuationItems
        }
        if json["continuationContents"]["sectionListContinuation"]["contents"].exists {
            return json["continuationContents"]["sectionListContinuation"]["contents"].array
        }
        if json["continuationContents"]["richGridContinuation"]["contents"].exists {
            return json["continuationContents"]["richGridContinuation"]["contents"].array
        }
        return []
    }

    private static func continuationToken(_ node: JSON) -> String? {
        if node["continuationItemRenderer"].exists {
            let renderer = node["continuationItemRenderer"]
            return renderer.first("continuationCommand")?["token"].string
        }
        return nil
    }

    private static func headerTitle(_ header: JSON) -> String? {
        guard header.exists else { return nil }
        for key in ["itemSectionHeaderRenderer", "itemSectionHeaderViewModel"] {
            if header[key].exists, let title = YouTubeItemParser.text(header[key]["title"]) {
                return title
            }
        }
        if let title = header.first("title"), let text = YouTubeItemParser.text(title), !text.isEmpty {
            return text
        }
        return nil
    }

    private static func append(contents node: JSON, label: String?, into entries: inout [YouTubeHistoryEntry]) {
        guard node.exists else { return }
        if node["shortsLockupViewModel"].exists {
            if let video = self.shortsVideo(node["shortsLockupViewModel"]) {
                entries.append(YouTubeHistoryEntry(video: video, dayLabel: label))
            }
            return
        }
        if node["reelShelfRenderer"].exists {
            for item in node["reelShelfRenderer"]["items"].array {
                self.append(contents: item, label: label, into: &entries)
            }
            return
        }
        if let video = YouTubeItemParser.video(node) {
            entries.append(YouTubeHistoryEntry(video: video, dayLabel: label))
            return
        }
        if node["richItemRenderer"].exists {
            self.append(contents: node["richItemRenderer"]["content"], label: label, into: &entries)
            return
        }
        if node["itemSectionRenderer"].exists {
            for item in node["itemSectionRenderer"]["contents"].array {
                self.append(contents: item, label: label, into: &entries)
            }
            return
        }
        if node["content"].exists {
            self.append(contents: node["content"], label: label, into: &entries)
        }
    }

    private static func shortsVideo(_ lockup: JSON) -> YouTubeVideo? {
        guard var video = YouTubeItemParser.short(lockup) else { return nil }
        if video.channelId == nil {
            video.channelId = lockup.all("browseEndpoint")
                .lazy.compactMap { $0["browseId"].string }
                .first { $0.hasPrefix("UC") }
        }
        if video.channelName == nil {
            let rows = lockup["metadata"]["lockupMetadataViewModel"]["metadata"]["contentMetadataViewModel"]["metadataRows"].array
            video.channelName = rows.first?["metadataParts"].array
                .lazy.compactMap { $0["text"]["content"].string }
                .first
        }
        return video
    }
}

enum YouTubeHistoryDateParser {
    private static let weekdayNames: [String: Int] = [
        "sunday": 1, "sun": 1,
        "monday": 2, "mon": 2,
        "tuesday": 3, "tue": 3, "tues": 3,
        "wednesday": 4, "wed": 4,
        "thursday": 5, "thu": 5, "thur": 5, "thurs": 5,
        "friday": 6, "fri": 6,
        "saturday": 7, "sat": 7,
        "воскресенье": 1, "воскрес": 1, "вс": 1,
        "понедельник": 2, "пн": 2,
        "вторник": 3, "вт": 3,
        "среда": 4, "ср": 4,
        "четверг": 5, "чт": 5,
        "пятница": 6, "пт": 6,
        "суббота": 7, "сб": 7,
    ]

    private static let monthDayFormats: [(format: String, locale: String)] = [
        ("MMM d, yyyy", "en_US_POSIX"),
        ("MMM d yyyy", "en_US_POSIX"),
        ("MMMM d, yyyy", "en_US_POSIX"),
        ("MMMM d yyyy", "en_US_POSIX"),
        ("MMM d", "en_US_POSIX"),
        ("MMMM d", "en_US_POSIX"),
        ("d MMM yyyy", "ru_RU"),
        ("d MMMM yyyy", "ru_RU"),
        ("d MMM", "ru_RU"),
        ("d MMMM", "ru_RU"),
    ]

    static func date(from label: String, reference: Date, calendar: Calendar) -> Date? {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let normalized = self.normalized(trimmed)
        let today = calendar.startOfDay(for: reference)

        if normalized == "today" || normalized == "сегодня" {
            return today
        }
        if normalized == "yesterday" || normalized == "вчера" {
            return calendar.date(byAdding: .day, value: -1, to: today)
        }
        if let weekday = weekdayNames[normalized] {
            let todayWeekday = calendar.component(.weekday, from: today)
            let diff = (todayWeekday - weekday + 7) % 7
            let back = diff == 0 ? 7 : diff
            return calendar.date(byAdding: .day, value: -back, to: today)
        }
        return self.monthDayDate(trimmed, today: today, calendar: calendar)
    }

    private static func normalized(_ label: String) -> String {
        var text = label.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasSuffix(" г.") {
            text.removeLast(3)
        } else if text.hasSuffix(" г") {
            text.removeLast(2)
        }
        while text.hasSuffix(".") || text.hasSuffix(" ") {
            text.removeLast()
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let ruMonths: [String: Int] = [
        "январь": 1, "января": 1, "янв": 1,
        "февраль": 2, "февраля": 2, "фев": 2,
        "март": 3, "марта": 3, "мар": 3,
        "апрель": 4, "апреля": 4, "апр": 4,
        "май": 5, "мая": 5,
        "июнь": 6, "июня": 6, "июн": 6,
        "июль": 7, "июля": 7, "июл": 7,
        "август": 8, "августа": 8, "авг": 8,
        "сентябрь": 9, "сентября": 9, "сен": 9, "сент": 9,
        "октябрь": 10, "октября": 10, "окт": 10,
        "ноябрь": 11, "ноября": 11, "ноя": 11,
        "декабрь": 12, "декабря": 12, "дек": 12,
    ]

    private static func russianDate(_ label: String, today: Date, calendar: Calendar) -> Date? {
        let separators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".,"))
        let tokens = label.lowercased().components(separatedBy: separators).filter { !$0.isEmpty }
        guard tokens.count >= 2, let day = Int(tokens[0]), (1 ... 31).contains(day),
              let month = self.ruMonths[tokens[1]]
        else { return nil }
        if tokens.count >= 3, let year = Int(tokens[2]) {
            return calendar.date(from: DateComponents(year: year, month: month, day: day))
        }
        let referenceYear = calendar.component(.year, from: today)
        for year in stride(from: referenceYear, through: referenceYear - 8, by: -1) {
            guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day)) else { continue }
            if date <= today {
                return date
            }
        }
        return nil
    }

    private static func monthDayDate(_ label: String, today: Date, calendar: Calendar) -> Date? {
        if let russian = self.russianDate(label, today: today, calendar: calendar) {
            return russian
        }
        var candidates = [label]
        let stripped = self.normalized(label)
        if stripped != label.lowercased() {
            candidates.append(stripped)
        }
        if let range = label.range(of: " г.") ?? label.range(of: " г") {
            let withoutYear = String(label[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            candidates.append(withoutYear)
            if withoutYear != stripped { candidates.append(stripped) }
        }

        for candidate in candidates {
            for (format, localeIdentifier) in self.monthDayFormats {
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: localeIdentifier)
                formatter.calendar = calendar
                formatter.timeZone = calendar.timeZone
                formatter.dateFormat = format
                guard let parsed = formatter.date(from: candidate) else { continue }
                let parts = calendar.dateComponents([.year, .month, .day], from: parsed)
                guard let month = parts.month, let day = parts.day else { continue }
                if format.contains("yyyy"), let year = parts.year {
                    return calendar.date(from: DateComponents(year: year, month: month, day: day))
                }
                let referenceYear = calendar.component(.year, from: today)
                for year in stride(from: referenceYear, through: referenceYear - 8, by: -1) {
                    guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day)) else { continue }
                    if date <= today {
                        return date
                    }
                }
            }
        }
        return nil
    }
}
