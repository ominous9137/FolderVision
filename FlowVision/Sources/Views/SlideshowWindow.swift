//
//  SlideshowWindow.swift
//  FlowVision
//

import Foundation
import Cocoa
import AVFoundation

struct SlideshowItem: Equatable {
    let url: URL
    let isVideo: Bool
}

// 播放顺序；播完最后一项后从头开始
// The order of the slides. After the last one it starts again
struct SlideOrder {
    private(set) var order: [Int]
    private(set) var position: Int
    private(set) var isShuffled: Bool

    var current: Int { return order[position] }
    var next: Int { return order[(position + 1) % order.count] }

    // 随机播放时，已选中的照片也最先显示
    // A photo that was already chosen comes first, also when shuffled
    init(count: Int, start: Int?, isShuffled: Bool) {
        self.isShuffled = isShuffled
        order = Self.makeOrder(count: count, first: start, isShuffled: isShuffled)
        position = isShuffled ? 0 : (start ?? 0)
    }

    mutating func move(_ step: Int) {
        position = ((position + step) % order.count + order.count) % order.count
    }

    mutating func toggleShuffle() {
        self = SlideOrder(count: order.count, start: current, isShuffled: !isShuffled)
    }

    private static func makeOrder(count: Int, first: Int?, isShuffled: Bool) -> [Int] {
        guard isShuffled else { return Array(0..<count) }
        guard let first = first else { return (0..<count).shuffled() }
        return [first] + (0..<count).filter { $0 != first }.shuffled()
    }
}

// 覆盖整个屏幕的独立窗口，因此浏览窗口（目录树、分屏）保持原样
// A window of its own over the whole screen, so the browser window with its folder tree and panes stays as it was
final class SlideshowWindow: NSWindow, NSWindowDelegate {
    static let secondsKey = "slideshowSeconds"
    static let shuffleKey = "slideshowShuffle"
    static let secondsChoices = [3, 5, 8, 15, 30]
    private static var current: SlideshowWindow?

    private let items: [SlideshowItem]
    private let onClose: (SlideshowItem) -> Void
    private(set) var order: SlideOrder
    private(set) var isPlaying = true
    // 每张照片的秒数
    // Seconds per photo
    var seconds: Double

    private let stage = NSView()
    private let controls = NSStackView()
    private let playButton = NSButton()
    private let shuffleButton = NSButton()
    private var slide: CALayer?
    private(set) var player: AVPlayer?
    private var playerObservers: [Any] = []
    private var isLoaded = false
    private var slideTimer: Timer?
    private var controlsTimer: Timer?
    private var load = 0
    private var preloaded: (index: Int, image: CGImage?)?
    private var activity: NSObjectProtocol?
    private var isClosing = false

    var currentItem: SlideshowItem { return items[order.current] }
    var isShowingControls: Bool { return !controls.isHidden }

    override var canBecomeKey: Bool { return true }
    override var canBecomeMain: Bool { return false }

    static func start(items: [SlideshowItem], at start: Int?, on screen: NSScreen, onClose: @escaping (SlideshowItem) -> Void) {
        guard current == nil, !items.isEmpty else { return }
        let window = SlideshowWindow(items: items, at: start, on: screen, onClose: onClose)
        current = window
        window.begin()
    }

    init(items: [SlideshowItem], at start: Int?, on screen: NSScreen, onClose: @escaping (SlideshowItem) -> Void) {
        self.items = items
        self.onClose = onClose
        let defaults = UserDefaults.standard
        order = SlideOrder(count: items.count, start: start, isShuffled: defaults.bool(forKey: Self.shuffleKey))
        let saved = defaults.integer(forKey: Self.secondsKey)
        seconds = Double(Self.secondsChoices.contains(saved) ? saved : 5)
        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)

        isReleasedWhenClosed = false
        delegate = self
        // 位于菜单栏和程序坞之上
        // Above the menu bar and the Dock
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)
        collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        backgroundColor = .black
        appearance = NSAppearance(named: .darkAqua)
        acceptsMouseMovedEvents = true
        title = NSLocalizedString("Slideshow", comment: "幻灯片放映")
        setFrame(screen.frame, display: false)
        setupViews(notchHeight: screen.safeAreaInsets.top)
    }

    private func setupViews(notchHeight: CGFloat) {
        guard let content = contentView else { return }
        content.wantsLayer = true
        content.layer?.backgroundColor = NSColor.black.cgColor

        // 照片不会被摄像头刘海遮住
        // The camera notch does not cover a part of the photo
        stage.frame = NSRect(x: 0, y: 0, width: content.bounds.width, height: content.bounds.height - notchHeight)
        stage.wantsLayer = true
        content.addSubview(stage)

        let speed = NSPopUpButton()
        for choice in Self.secondsChoices {
            speed.addItem(withTitle: String(format: NSLocalizedString("slideshow-seconds", comment: "%d秒"), choice))
            speed.lastItem?.tag = choice
        }
        speed.selectItem(withTag: Int(seconds))
        speed.isBordered = false
        speed.refusesFirstResponder = true
        speed.target = self
        speed.action = #selector(chooseSeconds(_:))
        label(speed, NSLocalizedString("Time per Photo", comment: "每张照片的时间"))

        controls.orientation = .horizontal
        controls.spacing = 18
        controls.edgeInsets = NSEdgeInsets(top: 10, left: 22, bottom: 10, right: 22)
        controls.wantsLayer = true
        controls.layer?.backgroundColor = NSColor(white: 0.1, alpha: 0.8).cgColor
        controls.layer?.cornerRadius = 24
        controls.addArrangedSubview(button(NSButton(), "chevron.left", NSLocalizedString("slideshow-previous", comment: "上一张"), #selector(showPrevious)))
        controls.addArrangedSubview(button(playButton, "pause.fill", "", #selector(togglePlaying)))
        controls.addArrangedSubview(button(NSButton(), "chevron.right", NSLocalizedString("slideshow-next", comment: "下一张"), #selector(showNext)))
        controls.addArrangedSubview(speed)
        controls.addArrangedSubview(button(shuffleButton, "shuffle", NSLocalizedString("Shuffle", comment: "随机顺序"), #selector(toggleShuffle)))
        controls.addArrangedSubview(button(NSButton(), "xmark", NSLocalizedString("Stop Slideshow", comment: "停止幻灯片放映"), #selector(stop)))
        controls.translatesAutoresizingMaskIntoConstraints = false
        controls.isHidden = true
        content.addSubview(controls)
        NSLayoutConstraint.activate([
            controls.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            controls.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -32)
        ])
        updateButtons()
    }

    private func button(_ button: NSButton, _ symbol: String, _ title: String, _ action: Selector) -> NSButton {
        button.image = image(symbol)
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.contentTintColor = .white
        button.refusesFirstResponder = true
        button.target = self
        button.action = action
        label(button, title)
        button.widthAnchor.constraint(equalToConstant: 28).isActive = true
        button.heightAnchor.constraint(equalToConstant: 28).isActive = true
        return button
    }

    private func image(_ symbol: String) -> NSImage? {
        return NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 17, weight: .medium))
    }

    private func label(_ control: NSControl, _ title: String) {
        control.toolTip = title
        control.setAccessibilityLabel(title)
    }

    private func updateButtons() {
        playButton.image = image(isPlaying ? "pause.fill" : "play.fill")
        label(playButton, isPlaying ? NSLocalizedString("slideshow-pause", comment: "暂停") : NSLocalizedString("slideshow-play", comment: "继续播放"))
        shuffleButton.contentTintColor = order.isShuffled ? .systemYellow : .white
    }

    func begin() {
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleDisplaySleepDisabled], reason: "Slideshow")
        makeKeyAndOrderFront(nil)
        NSCursor.setHiddenUntilMouseMoves(true)
        show()
    }

    // MARK: - Slides

    private func show() {
        load += 1
        isLoaded = false
        slideTimer?.invalidate()
        stopVideo()
        let item = currentItem
        if item.isVideo {
            showVideo(item.url)
            return
        }
        let index = order.current
        if let ready = preloaded, ready.index == index {
            preloaded = nil
            showPhoto(ready.image)
            return
        }
        let load = self.load
        read(index) { [weak self] image in
            guard let self = self, self.load == load else { return }
            self.showPhoto(image)
        }
    }

    private func read(_ index: Int, completion: @escaping (CGImage?) -> Void) {
        let url = items[index].url
        let pixels = max(stage.bounds.width, stage.bounds.height) * (screen?.backingScaleFactor ?? 2)
        DispatchQueue.global(qos: .userInitiated).async {
            let image = Self.readPhoto(url, pixels: pixels)
            DispatchQueue.main.async { completion(image) }
        }
    }

    // 按屏幕大小读取，并按照片记录的方向旋转
    // Reads the photo at the size of the screen and turns it the way the camera was held
    static func readPhoto(_ url: URL, pixels: CGFloat) -> CGImage? {
        if let source = CGImageSourceCreateWithURL(url as CFURL, nil) {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: pixels
            ]
            if let image = CGImageSourceCreateThumbnailAtIndex(source, CGImageSourceGetPrimaryImageIndex(source), options as CFDictionary) { return image }
        }
        return NSImage(contentsOf: url)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    // 损坏的照片显示为黑色，不会中断放映
    // A damaged photo shows as black and does not hold up the rest
    private func showPhoto(_ image: CGImage?) {
        let layer = CALayer()
        layer.contents = image
        layer.contentsGravity = .resizeAspect
        present(layer)
        finishLoading()
    }

    private func finishLoading() {
        isLoaded = true
        scheduleNext()
        let next = order.next
        guard next != order.current, !items[next].isVideo, preloaded?.index != next else { return }
        read(next) { [weak self] image in
            guard let self = self, self.order.next == next else { return }
            self.preloaded = (next, image)
        }
    }

    // 照片显示后才开始计时；视频则播放到结束
    // The time starts once the photo is there. A video plays to its end
    private func scheduleNext() {
        slideTimer?.invalidate()
        guard isPlaying, isLoaded, items.count > 1, !isClosing else { return }
        let timer = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in self?.move(1) }
        RunLoop.main.add(timer, forMode: .common)
        slideTimer = timer
    }

    private func present(_ layer: CALayer) {
        layer.frame = stage.bounds
        layer.backgroundColor = NSColor.black.cgColor
        let old = slide
        slide = layer
        CATransaction.begin()
        CATransaction.setCompletionBlock { old?.removeFromSuperlayer() }
        stage.layer?.addSublayer(layer)
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = 0.7
        layer.add(fade, forKey: "fade")
        CATransaction.commit()
    }

    private func showVideo(_ url: URL) {
        let item = AVPlayerItem(url: url)
        let player = AVPlayer(playerItem: item)
        self.player = player
        let load = self.load
        let end = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            guard let self = self, self.load == load, self.items.count > 1 else { return }
            self.move(1)
        }
        let status = item.observe(\.status) { [weak self] item, _ in
            guard item.status == .failed else { return }
            DispatchQueue.main.async {
                guard let self = self, self.load == load else { return }
                self.finishLoading()
            }
        }
        playerObservers = [end, status]
        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resizeAspect
        present(layer)
        if isPlaying { player.play() }
    }

    private func stopVideo() {
        player?.pause()
        player = nil
        for observer in playerObservers {
            if let observation = observer as? NSKeyValueObservation {
                observation.invalidate()
            } else {
                NotificationCenter.default.removeObserver(observer)
            }
        }
        playerObservers = []
    }

    // MARK: - Controls

    func move(_ step: Int) {
        guard !isClosing else { return }
        order.move(step)
        show()
    }

    @objc private func showPrevious() { move(-1) }
    @objc private func showNext() { move(1) }

    @objc func togglePlaying() {
        isPlaying.toggle()
        if isPlaying {
            player?.play()
        } else {
            player?.pause()
        }
        scheduleNext()
        updateButtons()
        showControls()
    }

    @objc private func toggleShuffle() {
        order.toggleShuffle()
        preloaded = nil
        UserDefaults.standard.set(order.isShuffled, forKey: Self.shuffleKey)
        updateButtons()
        showControls()
    }

    @objc private func chooseSeconds(_ sender: NSPopUpButton) {
        seconds = Double(sender.selectedTag())
        UserDefaults.standard.set(sender.selectedTag(), forKey: Self.secondsKey)
        scheduleNext()
        showControls()
    }

    // 暂停时控制条保持可见
    // The controls stay visible while paused
    private func showControls() {
        controls.isHidden = false
        controlsTimer?.invalidate()
        guard isPlaying else { return }
        controlsTimer = Timer.scheduledTimer(withTimeInterval: 4, repeats: false) { [weak self] _ in
            guard let self = self else { return }
            self.controls.isHidden = true
            NSCursor.setHiddenUntilMouseMoves(true)
        }
    }

    override func mouseMoved(with event: NSEvent) { showControls() }
    override func mouseDown(with event: NSEvent) { showControls() }

    override func keyDown(with event: NSEvent) {
        switch event.specialKey {
        case .leftArrow, .upArrow: move(-1)
        case .rightArrow, .downArrow: move(1)
        default:
            if event.keyCode == 53 {
                stop()
            } else if event.charactersIgnoringModifiers == " " && !event.isARepeat {
                togglePlaying()
            }
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // 放映期间不执行浏览窗口的菜单快捷键，只保留关闭和退出
        // Menu shortcuts for the browser window do nothing during the slideshow; close and quit still work
        guard event.modifierFlags.contains(.command) else { return false }
        switch event.charactersIgnoringModifiers {
        case "q": return false
        case "w": stop(); return true
        default: return true
        }
    }

    // 切换到其他应用时停止，否则会挡住它们
    // Stops when another app comes to the front, because it would cover that app
    func windowDidResignKey(_ notification: Notification) { stop() }

    @objc func stop() {
        guard !isClosing else { return }
        isClosing = true
        load += 1
        slideTimer?.invalidate()
        controlsTimer?.invalidate()
        stopVideo()
        if let activity = activity { ProcessInfo.processInfo.endActivity(activity) }
        NSCursor.setHiddenUntilMouseMoves(false)
        orderOut(nil)
        Self.current = nil
        onClose(currentItem)
    }
}
