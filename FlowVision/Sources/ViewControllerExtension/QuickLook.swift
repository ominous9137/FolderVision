//
//  QuickLook.swift
//  FlowVision
//
//  The macOS preview for files the app does not show itself, such as PDF, text and Office files.
//

import Foundation
import Cocoa
import Quartz

extension ViewController: QLPreviewPanelDataSource, QLPreviewPanelDelegate {

    var isQuickLookOpen: Bool {
        return QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared().isVisible
    }

    // 照片、视频和文件夹由应用自身打开，其余用快速查看
    // The app itself opens photos, videos and folders; anything else gets a preview
    func shouldQuickLook(_ indexPath: IndexPath) -> Bool {
        fileDB.lock()
        defer { fileDB.unlock() }
        guard let file = fileDB.db[SortKeyDir(fileDB.curFolder)]?.files.elementSafe(atOffset: indexPath.item)?.1 else { return false }
        return file.type == .other && (!file.isAlias || file.aliasActualType == .other)
    }

    func toggleQuickLook() {
        if isQuickLookOpen {
            QLPreviewPanel.shared().orderOut(nil)
        } else if !getSelectedURLs().isEmpty {
            QLPreviewPanel.shared().makeKeyAndOrderFront(nil)
        }
    }

    // 选择变化后更新预览
    // Follow the selection while the preview is open
    func updateQuickLook() {
        guard isQuickLookOpen else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.isQuickLookOpen, let panel = QLPreviewPanel.shared(), panel.dataSource === self else { return }
            let urls = self.getSelectedURLs()
            // 移动选择时会先清空再选中；保留上一个预览以免闪烁
            // Moving the selection clears it first; keep the last preview meanwhile
            guard !urls.isEmpty, urls != self.quickLookURLs else { return }
            self.quickLookURLs = urls
            panel.reloadData()
        }
    }

    // MARK: - QLPreviewPanelController

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool {
        return !publicVar.isInLargeView
    }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        quickLookURLs = getSelectedURLs()
        panel.dataSource = self
        panel.delegate = self
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = nil
        panel.delegate = nil
        quickLookURLs = []
    }

    // MARK: - QLPreviewPanelDataSource

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        return quickLookURLs.count
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        guard quickLookURLs.indices.contains(index) else { return nil }
        return quickLookURLs[index] as NSURL
    }

    // MARK: - QLPreviewPanelDelegate

    // 与访达一样，预览打开时方向键移动选择
    // As in Finder, the arrow keys move the selection while the preview is open
    func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        guard event.type == .keyDown, let key = event.specialKey,
              [.leftArrow, .rightArrow, .upArrow, .downArrow].contains(key),
              !collectionView.selectionIndexPaths.isEmpty else { return false }
        moveSelection(key)
        return true
    }

    func previewPanel(_ panel: QLPreviewPanel!, sourceFrameOnScreenFor item: QLPreviewItem!) -> NSRect {
        guard let url = item?.previewItemURL, let window = view.window else { return .zero }
        for case let cell as CustomCollectionViewItem in collectionView.visibleItems() where URL(string: cell.file.path) == url {
            let frame = cell.view.convert(cell.view.bounds, to: nil)
            return window.convertToScreen(frame)
        }
        return .zero
    }
}
