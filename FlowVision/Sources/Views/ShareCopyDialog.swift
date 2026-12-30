//
//  ShareCopyDialog.swift
//  FlowVision
//

import Foundation
import Cocoa

// 选择分享前要清除哪些信息
// Choose which data to erase before sharing
private class ShareOptionsView: NSStackView {
    private var boxes: [(data: PersonalData, button: NSButton)] = []
    private let allBox = NSButton(checkboxWithTitle: NSLocalizedString("Erase Everything", comment: "全部清除"), target: nil, action: nil)
    private let note = NSTextField(wrappingLabelWithString: "")
    private let notes: String

    var chosen: Set<PersonalData> {
        return Set(boxes.filter { $0.button.state == .on }.map { $0.data })
    }

    init(chosen: Set<PersonalData>, hasVideo: Bool, isConverted: Bool) {
        var lines = [NSLocalizedString("share-note-copy", comment: "分享的是副本，原文件不变。评级和其他信息也会清除。")]
        if hasVideo { lines.append(NSLocalizedString("share-note-video", comment: "视频的信息总是全部清除。")) }
        if isConverted { lines.append(NSLocalizedString("share-note-converted", comment: "HEIC、RAW等格式以JPG分享。")) }
        notes = lines.joined(separator: "\n")
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 8

        allBox.target = self
        allBox.action = #selector(allChanged)
        allBox.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        addArrangedSubview(allBox)
        let titles: [PersonalData: String] = [
            .location: NSLocalizedString("Location", comment: "位置"),
            .date: NSLocalizedString("Date and Time", comment: "日期和时间"),
            .camera: NSLocalizedString("Camera and Settings", comment: "相机和参数"),
            .text: NSLocalizedString("Description, Author and Copyright", comment: "描述、作者和版权"),
        ]
        for data in PersonalData.allCases {
            let button = NSButton(checkboxWithTitle: titles[data] ?? "", target: self, action: #selector(boxChanged))
            button.state = chosen.contains(data) ? .on : .off
            boxes.append((data, button))
            addArrangedSubview(button)
        }
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        note.textColor = .secondaryLabelColor
        note.preferredMaxLayoutWidth = 320
        // 固定高度，切换选项时窗口不跳动
        // A fixed height, so the window does not jump when the choice changes
        note.stringValue = notes + "\n" + NSLocalizedString("share-note-name", comment: "副本使用中性文件名，因为文件名里常有日期。")
        note.widthAnchor.constraint(equalToConstant: 320).isActive = true
        note.heightAnchor.constraint(equalToConstant: ceil(note.intrinsicContentSize.height) + 4).isActive = true
        addArrangedSubview(note)
        boxChanged()
        frame.size = fittingSize
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func allChanged() {
        let state: NSControl.StateValue = allBox.state == .off ? .off : .on
        boxes.forEach { $0.button.state = state }
        boxChanged()
    }

    @objc private func boxChanged() {
        allBox.state = chosen.count == boxes.count ? .on : .off
        if chosen.isEmpty {
            note.stringValue = NSLocalizedString("share-note-original", comment: "文件按原样分享，包含全部信息。")
        } else {
            note.stringValue = chosen.contains(.date) ? notes + "\n" + NSLocalizedString("share-note-name", comment: "副本使用中性文件名，因为文件名里常有日期。") : notes
        }
    }
}

extension ViewController {

    private static let shareEraseKey = "shareErase"

    private static var sharedCopiesFolder: URL {
        return FileManager.default.temporaryDirectory.appendingPathComponent("FolderVisionShared")
    }

    // 先选择要清除的信息，再显示系统的分享菜单
    // Ask what to erase first, then show the share menu of macOS
    func shareFiles(_ urls: [URL], relativeTo rect: NSRect, of view: NSView) {
        guard !urls.isEmpty else { return }
        // 替身指向的文件才是要分享的内容
        // An alias stands for the file it points to
        let files = urls.map { url -> URL in
            guard (try? url.resourceValues(forKeys: [.isAliasFileKey]))?.isAliasFile == true else { return url }
            return (try? URL(resolvingAliasFileAt: url)) ?? url
        }
        func isVideo(_ url: URL) -> Bool { globalVar.HandledVideoExtensions.contains(url.pathExtension.lowercased()) }
        func isPhoto(_ url: URL) -> Bool { globalVar.HandledImageAndRawExtensions.contains(url.pathExtension.lowercased()) }

        guard files.contains(where: { isVideo($0) || isPhoto($0) }) else {
            NSSharingServicePicker(items: urls).show(relativeTo: rect, of: view, preferredEdge: .maxX)
            return
        }

        let stored = UserDefaults.standard.stringArray(forKey: Self.shareEraseKey)?.compactMap(PersonalData.init(rawValue:))
        let untouched: Set<String> = ["jpg", "jpeg", "jpe", "jfif", "png"]
        let options = ShareOptionsView(chosen: Set(stored ?? [.location]), hasVideo: files.contains(where: isVideo),
                                       isConverted: files.contains { isPhoto($0) && !untouched.contains($0.pathExtension.lowercased()) })
        let alert = NSAlert()
        alert.messageText = NSLocalizedString("What do you want to erase before sharing?", comment: "分享前要清除哪些信息？")
        alert.icon = NSImage(named: NSImage.infoName)
        alert.accessoryView = options
        alert.addButton(withTitle: NSLocalizedString("Share...", comment: "共享..."))
        alert.addButton(withTitle: NSLocalizedString("Cancel", comment: "取消"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let erase = options.chosen
        UserDefaults.standard.set(erase.map { $0.rawValue }.sorted(), forKey: Self.shareEraseKey)
        guard !erase.isEmpty else {
            NSSharingServicePicker(items: urls).show(relativeTo: rect, of: view, preferredEdge: .maxX)
            return
        }

        // 预先记下类型，后台不再访问界面数据
        // The kinds are determined here, so the background does not touch shared state
        let jobs = files.map { (url: $0, isVideo: isVideo($0), isPhoto: isPhoto($0)) }
        let folder = Self.sharedCopiesFolder.appendingPathComponent(UUID().uuidString)
        coreAreaView.showInfo(NSLocalizedString("Erasing data...", comment: "正在清除信息..."), timeOut: 600, cannotBeCleard: true)
        DispatchQueue.global(qos: .userInitiated).async { [weak self, weak view] in
            Self.removeOldSharedCopies()
            var copies: [URL] = []
            var failed: [String] = []
            for (offset, job) in jobs.enumerated() {
                autoreleasepool {
                    do {
                        guard job.isVideo || job.isPhoto else { throw SharedCopyError("Not a photo or video") }
                        copies.append(try SharedCopy.create(from: job.url, isVideo: job.isVideo, remove: erase, number: offset + 1, in: folder))
                    } catch {
                        log("Not shared: \(error)", level: .warn)
                        failed.append(job.url.lastPathComponent)
                    }
                }
            }
            DispatchQueue.main.async {
                self?.coreAreaView.hideInfo(force: true)
                if !failed.isEmpty {
                    let names = failed.prefix(10).joined(separator: "\n") + (failed.count > 10 ? "\n…" : "")
                    showInformation(title: NSLocalizedString("share-failed", comment: "以下文件未分享，因为无法清除其信息"), message: names)
                }
                guard !copies.isEmpty, let view = view, view.window != nil else { return }
                NSSharingServicePicker(items: copies).show(relativeTo: rect, of: view, preferredEdge: .maxX)
            }
        }
    }

    // 分享目标可能稍后才读取副本，因此保留一天
    // The receiving app may read a copy later, so they are kept for a day
    private static func removeOldSharedCopies() {
        let folders = (try? FileManager.default.contentsOfDirectory(at: sharedCopiesFolder, includingPropertiesForKeys: [.creationDateKey])) ?? []
        for folder in folders {
            let created = (try? folder.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast
            if created < Date(timeIntervalSinceNow: -86400) { try? FileManager.default.removeItem(at: folder) }
        }
    }
}
