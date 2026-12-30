//
//  Slideshow.swift
//  FlowVision
//

import Foundation
import Cocoa

extension ViewController {

    // 从打开或选中的照片开始，否则从第一张开始
    // Starts at the open or selected photo, and otherwise at the first one
    func startSlideshow() {
        guard let window = view.window, let screen = window.screen ?? NSScreen.main else { return }
        var items = slideshowFiles().map { SlideshowItem(url: $0.url, isVideo: $0.isVideo) }
        let first = publicVar.selectedUrls().first
        // 从访达打开的照片，其文件夹可能尚未读取
        // The folder of a photo that was opened from Finder may not have been read yet
        if publicVar.isInLargeView, let first = first, !items.contains(where: { $0.url == first }) {
            items = [SlideshowItem(url: first, isVideo: largeImageView.file.type == .video)]
        }
        guard !items.isEmpty else {
            coreAreaView.showInfo(NSLocalizedString("slideshow-empty", comment: "此文件夹中没有照片"), timeOut: 2, cannotBeCleard: false)
            return
        }
        stopAutoScroll()
        if publicVar.isInLargeView && largeImageView.file.type == .video { largeImageView.pauseVideo() }
        SlideshowWindow.start(items: items, at: items.firstIndex { $0.url == first }, on: screen) { [weak self] last in
            self?.showLastSlide(last.url)
        }
    }

    private func slideshowFiles() -> [(position: Int, url: URL, isVideo: Bool)] {
        fileDB.lock()
        defer { fileDB.unlock() }
        guard let files = fileDB.db[SortKeyDir(fileDB.curFolder)]?.files else { return [] }
        return (0..<files.count).compactMap { position in
            guard let file = files.elementSafe(atOffset: position)?.1, let url = URL(string: file.path) else { return nil }
            if file.type == .image { return (position, url, false) }
            guard file.type == .video, globalVar.useInternalPlayer,
                  globalVar.HandledNativeSupportedVideoExtensions.contains(url.pathExtension.lowercased()) else { return nil }
            return (position, url, true)
        }
    }

    // 回到浏览窗口时停留在最后显示的照片
    // Back in the browser window, the last shown photo is the open or selected one
    private func showLastSlide(_ url: URL) {
        guard let position = slideshowFiles().first(where: { $0.url == url })?.position,
              position < collectionView.numberOfItems(inSection: 0) else { return }
        if publicVar.isInLargeView {
            guard publicVar.openFromFinderPath == "", publicVar.selectedUrls().first != url else { return }
            // locateLargeImage从当前位置的下一项开始查找
            // locateLargeImage looks from the item after the current position
            currLargeImagePos = max(0, position - 1)
            locateLargeImage(direction: position == 0 ? -2 : 1)
        } else {
            let indexPath = IndexPath(item: position, section: 0)
            collectionView.deselectAll(nil)
            collectionView.scrollToItems(at: [indexPath], scrollPosition: .nearestHorizontalEdge)
            collectionView.delegate?.collectionView?(collectionView, shouldSelectItemsAt: [indexPath])
            collectionView.selectItems(at: [indexPath], scrollPosition: [])
            collectionView.delegate?.collectionView?(collectionView, didSelectItemsAt: [indexPath])
            setLoadThumbPriority(ifNeedVisable: true)
        }
    }
}
