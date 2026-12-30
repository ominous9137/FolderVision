//
//  MediaDate.swift
//  FlowVision
//

import Foundation
import AVFoundation
import ImageIO

// 按拍摄日期筛选
// Filter by the date a photo or video was taken
enum MediaDateFilter: Equatable {
    // 往年的同一天
    // The same day in earlier years
    case sameDay(month: Int, day: Int, before: Int)
    // 不含结束时刻
    // The end itself is not included
    case period(start: Date, end: Date)

    static func onThisDay(_ today: Date = Date(), calendar: Calendar = .current) -> MediaDateFilter {
        let parts = calendar.dateComponents([.year, .month, .day], from: today)
        return .sameDay(month: parts.month!, day: parts.day!, before: parts.year!)
    }

    static func whole(_ unit: Calendar.Component, of date: Date, calendar: Calendar = .current) -> MediaDateFilter {
        let interval = calendar.dateInterval(of: unit, for: date)!
        return .period(start: interval.start, end: interval.end)
    }

    // 两端都包含，先后顺序无所谓
    // Both days are included, in either order
    static func days(from: Date, to: Date, calendar: Calendar = .current) -> MediaDateFilter {
        let first = calendar.dateInterval(of: .day, for: min(from, to))!
        let last = calendar.dateInterval(of: .day, for: max(from, to))!
        return .period(start: first.start, end: last.end)
    }

    var isOnThisDay: Bool {
        if case .sameDay = self { return true }
        return false
    }

    func contains(_ date: Date, calendar: Calendar = .current) -> Bool {
        switch self {
        case let .sameDay(month, day, before):
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            return parts.month == month && parts.day == day && parts.year! < before
        case let .period(start, end):
            return date >= start && date < end
        }
    }

    func title(locale: Locale, calendar: Calendar = .current) -> String {
        func text(_ date: Date, _ template: String) -> String {
            let formatter = DateFormatter()
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            formatter.locale = locale
            formatter.setLocalizedDateFormatFromTemplate(template)
            return formatter.string(from: date)
        }
        switch self {
        case let .sameDay(month, day, _):
            // 闰年，保证2月29日存在
            // A leap year, so that 29 February exists
            return text(calendar.date(from: DateComponents(year: 2024, month: month, day: day, hour: 12))!, "dMMMM")
        case let .period(start, end):
            for (unit, template) in [(Calendar.Component.year, "yyyy"), (.month, "MMMMyyyy"), (.day, "dMMMyyyy")]
            where calendar.dateInterval(of: unit, for: start) == DateInterval(start: start, end: end) {
                return text(start, template)
            }
            return text(start, "dMMMyyyy") + " – " + text(calendar.date(byAdding: .day, value: -1, to: end)!, "dMMMyyyy")
        }
    }
}

// 读取拍摄日期，并在文件不变时记住结果
// Reads the date taken and remembers it until the file changes
final class MediaDateReader {
    static let shared = MediaDateReader()

    private struct Known {
        let modified: Date
        let size: Int
        let date: Date
    }

    private let lock = NSLock()
    private var known: [String: Known] = [:]

    // 文件的修改日期和大小
    // The modification date and size of the file
    private func state(of url: URL) -> (modified: Date, size: Int, oldest: Date) {
        // 新建URL，避免使用旧URL中缓存的属性
        // A new URL, because an existing one can hold outdated values
        let values = try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey, .fileSizeKey])
        let modified = values?.contentModificationDate ?? .distantPast
        return (modified, values?.fileSize ?? 0, min(modified, values?.creationDate ?? modified))
    }

    func knownDate(of url: URL) -> Date? {
        let state = state(of: url)
        lock.lock()
        defer { lock.unlock() }
        guard let found = known[url.path], found.modified == state.modified, found.size == state.size else { return nil }
        return found.date
    }

    // 没有拍摄日期时使用文件日期
    // Without a date taken the date of the file counts
    func read(_ url: URL, isVideo: Bool, videoFallback: (URL) -> Date? = { _ in nil }) {
        let state = state(of: url)
        let taken = isVideo ? (Self.videoDate(url) ?? videoFallback(url)) : Self.photoDate(url)
        lock.lock()
        known[url.path] = Known(modified: state.modified, size: state.size, date: taken ?? state.oldest)
        lock.unlock()
    }

    // 文件仍在iCloud中：不下载，也不记住
    // Still in iCloud: neither downloaded nor remembered
    func fileDate(of url: URL) -> Date {
        return state(of: url).oldest
    }

    static func photoDate(_ url: URL) -> Date? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return nil }
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        let texts = [exif?[kCGImagePropertyExifDateTimeOriginal], exif?[kCGImagePropertyExifDateTimeDigitized], tiff?[kCGImagePropertyTIFFDateTime]]
        return texts.lazy.compactMap { ($0 as? String).flatMap(formatter.date(from:)) }.first
    }

    static func videoDate(_ url: URL) -> Date? {
        return AVURLAsset(url: url).creationDate?.dateValue
    }

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter
    }()
}
