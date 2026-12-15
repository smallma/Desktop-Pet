import Foundation

enum NewsPolicy {
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Taipei")!
        return calendar
    }
    static func date(_ value: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: value) { return date }
        formatter.formatOptions.insert(.withFractionalSeconds)
        return formatter.date(from: value)
    }
    static func isToday(_ date: Date?, now: Date) -> Bool {
        guard let date, date <= now else { return false }
        return calendar.isDate(date, inSameDayAs: now)
    }
    static func endOfDay(_ now: Date) -> Date {
        calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))!
    }
    static func dayKey(_ now: Date) -> String {
        ISO8601DateFormatter().string(from: calendar.startOfDay(for: now))
    }
    static func headlines(_ data: Data, now: Date) -> [String] {
        let feed = NewsFeedParser()
        let parser = XMLParser(data: data)
        parser.delegate = feed
        guard parser.parse() else { return [] }
        return feed.items.filter { isToday($0.date, now: now) }.map(\.title)
    }
}

private final class NewsFeedParser: NSObject, XMLParserDelegate {
    var items: [(title: String, date: Date?)] = []
    private var inItem = false
    private var element = "", title = "", published = ""
    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        element = name
        if name == "item" { inItem = true; title = ""; published = "" }
    }
    private func append(_ value: String) {
        guard inItem else { return }
        if element == "title" { title += value }
        if element == "pubDate" { published += value }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) { append(string) }
    func parser(_ parser: XMLParser, foundCDATA data: Data) { append(String(decoding: data, as: UTF8.self)) }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if name == "item" {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
            if !title.isEmpty { items.append((title, formatter.date(from: published.trimmingCharacters(in: .whitespacesAndNewlines)))) }
            inItem = false
        }
        element = ""
    }
}
