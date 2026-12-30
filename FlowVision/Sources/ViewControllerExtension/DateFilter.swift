//
//  DateFilter.swift
//  FlowVision
//

import Foundation
import Cocoa

// 与界面语言一致，而不是与地区设置一致
// Follows the language of the app rather than the region of the Mac
private var appLocale: Locale {
    return Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")
}

private class DateChoiceView: NSStackView {
    let kind = NSPopUpButton()
    let from = NSDatePicker()
    let to = NSDatePicker()
    let subfolders = NSButton(checkboxWithTitle: NSLocalizedString("Include Subfolders", comment: "包含子目录"), target: nil, action: nil)
    private let toRow = NSStackView()
    private static let units: [Calendar.Component?] = [.day, .month, .year, nil]

    init(filter: MediaDateFilter?, includeSubfolders: Bool) {
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 10

        kind.addItems(withTitles: [
            NSLocalizedString("One Day", comment: "某一天"),
            NSLocalizedString("Whole Month", comment: "整月"),
            NSLocalizedString("Whole Year", comment: "整年"),
            NSLocalizedString("From … to …", comment: "从…到…"),
        ])
        kind.target = self
        kind.action = #selector(kindChanged)
        for picker in [from, to] {
            picker.datePickerStyle = .textFieldAndStepper
            picker.datePickerElements = .yearMonthDay
            picker.locale = appLocale
            picker.dateValue = Date()
        }
        if case let .period(start, end)? = filter {
            let index = Self.units.firstIndex { unit in unit.map { MediaDateFilter.whole($0, of: start) == filter } ?? true } ?? 0
            kind.selectItem(at: index)
            from.dateValue = start
            to.dateValue = Calendar.current.date(byAdding: .day, value: -1, to: end) ?? start
        }
        subfolders.state = includeSubfolders ? .on : .off

        addArrangedSubview(kind)
        addArrangedSubview(from)
        toRow.addArrangedSubview(NSTextField(labelWithString: NSLocalizedString("up to and including", comment: "到（包含）")))
        toRow.addArrangedSubview(to)
        // 占位不变，切换时窗口不跳动
        // Keeps its place, so the window does not jump
        addArrangedSubview(toRow)
        addArrangedSubview(subfolders)
        kindChanged()
        frame.size = fittingSize
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var filter: MediaDateFilter {
        if let unit = Self.units[kind.indexOfSelectedItem] { return .whole(unit, of: from.dateValue) }
        return .days(from: from.dateValue, to: to.dateValue)
    }

    @objc private func kindChanged() {
        toRow.alphaValue = Self.units[kind.indexOfSelectedItem] == nil ? 1 : 0
        to.isEnabled = Self.units[kind.indexOfSelectedItem] == nil
    }
}

private class DateScanStop: NSObject {
    private let lock = NSLock()
    private var stopped = false

    var isStopped: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopped
    }

    @objc func stop() {
        lock.lock()
        stopped = true
        lock.unlock()
    }
}

extension ViewController {

    var dateFilterTitle: String? {
        return publicVar.dateFilter?.title(locale: appLocale)
    }

    // nil表示不按日期筛选
    // nil stops filtering by date
    func setDateFilter(_ filter: MediaDateFilter?, includeSubfolders: Bool? = nil) {
        publicVar.dateFilter = filter
        if let includeSubfolders = includeSubfolders, includeSubfolders != publicVar.isRecursiveMode {
            publicVar.isRecursiveMode = includeSubfolders
            publicVar.isRecursiveForDate = includeSubfolders
        }
        endRecursiveForDate()
        publicVar.updateToolbar()
        coreAreaView.showInfo(dateFilterTitle ?? NSLocalizedString("Show All", comment: "显示全部"), timeOut: 1.0, cannotBeCleard: true)
        refreshCollectionView(needLoadThumbPriority: true)
    }

    // 子目录若是为日期筛选而打开，也随之关闭
    // Subfolders that were only included for the date filter are left out again with it
    func endRecursiveForDate() {
        guard publicVar.dateFilter == nil, publicVar.isRecursiveForDate else { return }
        publicVar.isRecursiveForDate = false
        publicVar.isRecursiveMode = false
    }

    func toggleOnThisDay() {
        if publicVar.dateFilter?.isOnThisDay == true {
            setDateFilter(nil)
        } else {
            setDateFilter(.onThisDay(), includeSubfolders: true)
        }
    }

    func chooseDateFilter() {
        let choice = DateChoiceView(filter: publicVar.dateFilter, includeSubfolders: publicVar.isRecursiveMode)
        let alert = NSAlert()
        alert.messageText = NSLocalizedString("Which date are you looking for?", comment: "要查找哪个日期？")
        alert.icon = NSImage(named: NSImage.infoName)
        alert.accessoryView = choice
        alert.addButton(withTitle: NSLocalizedString("Search", comment: "搜索"))
        alert.addButton(withTitle: NSLocalizedString("Cancel", comment: "取消"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        setDateFilter(choice.filter, includeSubfolders: choice.subfolders.state == .on)
    }

    // 日期在后台并行读取；超过一秒时显示进度，可以停止
    // The dates are read in parallel in the background; after a second a panel shows the progress and can stop it
    func filterByDate(_ urls: [URL], _ filter: MediaDateFilter) -> [URL] {
        let reader = MediaDateReader.shared
        let photos = Set(globalVar.HandledImageAndRawExtensions)
        let videos = Set(globalVar.HandledVideoExtensions)
        let media = urls.filter { url in
            let ext = url.pathExtension.lowercased()
            guard photos.contains(ext) || videos.contains(ext) else { return false }
            return (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory != true
        }

        var dates = [Date?](repeating: nil, count: media.count)
        let lock = NSLock()
        let stop = DateScanStop()
        let done = DispatchSemaphore(value: 0)
        var count = 0

        DispatchQueue.global(qos: .userInitiated).async {
            let cloudScan = ICloudScanContext()
            for start in stride(from: 0, to: media.count, by: 64) where !stop.isStopped {
                let part = start..<min(start + 64, media.count)
                // 云端状态的检查不支持并行
                // Checking what is still in iCloud cannot run in parallel
                let inCloud = part.map { reader.knownDate(of: media[$0]) == nil && cloudScan.shouldSkipContentRead(at: media[$0]) }
                DispatchQueue.concurrentPerform(iterations: part.count) { offset in
                    autoreleasepool {
                        let url = media[start + offset]
                        var date = reader.knownDate(of: url)
                        if date == nil {
                            if inCloud[offset] {
                                date = reader.fileDate(of: url)
                            } else {
                                reader.read(url, isVideo: videos.contains(url.pathExtension.lowercased())) { getVideoResolutionAndDateFFmpeg(for: $0)?.2 }
                                date = reader.knownDate(of: url)
                            }
                        }
                        lock.lock()
                        dates[start + offset] = date
                        lock.unlock()
                    }
                }
                lock.lock()
                count = part.upperBound
                lock.unlock()
            }
            done.signal()
        }

        if done.wait(timeout: .now() + 1) == .timedOut {
            let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 100), styleMask: [.titled], backing: .buffered, defer: true)
            panel.title = NSLocalizedString("Reading dates...", comment: "正在读取日期...")
            panel.isReleasedWhenClosed = false
            let progress = NSProgressIndicator(frame: NSRect(x: 20, y: 60, width: 320, height: 20))
            progress.isIndeterminate = false
            progress.maxValue = Double(media.count)
            let button = NSButton(title: NSLocalizedString("Stop", comment: "停止"), target: stop, action: #selector(DateScanStop.stop))
            button.frame = NSRect(x: 130, y: 16, width: 100, height: 28)
            button.bezelStyle = .rounded
            button.keyEquivalent = "\u{1b}"
            panel.contentView?.addSubview(progress)
            panel.contentView?.addSubview(button)
            panel.center()
            let session = NSApp.beginModalSession(for: panel)
            while done.wait(timeout: .now() + 0.05) == .timedOut {
                lock.lock()
                progress.doubleValue = Double(count)
                lock.unlock()
                _ = NSApp.runModalSession(session)
            }
            NSApp.endModalSession(session)
            panel.orderOut(nil)
        }

        return zip(media, dates).filter { $0.1.map { filter.contains($0) } ?? false }.map { $0.0 }
    }
}
