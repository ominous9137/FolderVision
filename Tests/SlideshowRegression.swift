
// MARK: - Tests, appended to the production code by run_slideshow_regression.py

setvbuf(stdout, nil, _IONBF, 0)
var checks = 0
var failures = 0
func expect<T: Equatable>(_ actual: T, _ expected: T, _ name: String) {
    checks += 1
    if actual != expected {
        failures += 1
        print("FAIL \(name): \(actual) instead of \(expected)")
    }
}
func wait(_ limit: Double, until condition: () -> Bool = { false }) {
    let end = Date(timeIntervalSinceNow: limit)
    while Date() < end && !condition() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)) }
}

// Order
var plain = SlideOrder(count: 3, start: nil, isShuffled: false)
expect(plain.current, 0, "starts at the first photo")
plain.move(-1)
expect(plain.current, 2, "back from the first is the last")
plain.move(1)
expect(plain.current, 0, "after the last it starts again")
expect(SlideOrder(count: 3, start: 1, isShuffled: false).current, 1, "starts at the chosen photo")
var shuffled = SlideOrder(count: 20, start: 7, isShuffled: true)
expect(shuffled.current, 7, "the chosen photo is first when shuffled")
expect(shuffled.order.sorted(), Array(0..<20), "every photo comes once")
shuffled.move(3)
let kept = shuffled.current
shuffled.toggleShuffle()
expect(shuffled.current, kept, "shuffle off keeps the photo")
expect(shuffled.order, Array(0..<20), "shuffle off restores the order")
var single = SlideOrder(count: 1, start: nil, isShuffled: true)
single.move(1)
expect(single.current, 0, "one photo")

// Window
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
func makePicture(_ name: String, _ color: NSColor) -> SlideshowItem {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 400, pixelsHigh: 300, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    color.setFill()
    NSRect(x: 0, y: 0, width: 400, height: 300).fill()
    NSGraphicsContext.restoreGraphicsState()
    let url = folder.appendingPathComponent(name)
    try! bitmap.representation(using: .png, properties: [:])!.write(to: url)
    return SlideshowItem(url: url, isVideo: false)
}
let damaged = SlideshowItem(url: folder.appendingPathComponent("damaged.jpg"), isVideo: false)
try Data("no picture".utf8).write(to: damaged.url)
let damagedVideo = SlideshowItem(url: folder.appendingPathComponent("damaged.mp4"), isVideo: true)
try Data("no video".utf8).write(to: damagedVideo.url)
let items = [makePicture("1.png", .red), damaged, damagedVideo, makePicture("2.png", .green)]

let app = NSApplication.shared
app.setActivationPolicy(.regular)
app.activate(ignoringOtherApps: true)
UserDefaults.standard.removeObject(forKey: SlideshowWindow.shuffleKey)
guard let screen = NSScreen.main else { fatalError("no screen") }
var last: SlideshowItem?
func makeWindow(at start: Int?) -> SlideshowWindow {
    let window = SlideshowWindow(items: items, at: start, on: screen) { last = $0 }
    window.seconds = 1
    window.begin()
    return window
}
func key(_ window: NSWindow, _ characters: String, _ code: UInt16) {
    window.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!)
}

let window = makeWindow(at: nil)
expect(window.frame, screen.frame, "covers the whole screen")
expect(window.level > NSWindow.Level.mainMenu, true, "covers the menu bar")
expect(window.isVisible, true, "visible")
expect(window.isShowingControls, false, "no controls at the start")
for expected in [damaged, damagedVideo, items[3], items[0]] {
    let before = window.currentItem
    wait(15) { window.currentItem != before }
    expect(window.currentItem, expected, "goes on by itself")
}
window.togglePlaying()
wait(2)
expect(window.currentItem, items[0], "stays while paused")
expect(window.isShowingControls, true, "controls stay visible while paused")
key(window, " ", 49)
expect(window.isPlaying, true, "space goes on")
key(window, "\u{F702}", 123)
expect(window.currentItem, items[3], "left arrow goes back")

// 预览图写入日志，以便在没有屏幕的情况下查看
// A small picture of the window goes to the log, to look at without a screen
wait(1.5)
window.togglePlaying()
wait(1)
if let content = window.contentView, let layer = content.layer {
    let scale = 480 / content.bounds.width
    let context = CGContext(data: nil, width: 480, height: Int(content.bounds.height * scale), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.scaleBy(x: scale, y: scale)
    layer.render(in: context)
    let picture = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .jpeg, properties: [.compressionFactor: 0.7])!
    print("PICTURE \(picture.base64EncodedString())")
}

let shown = window.currentItem
key(window, "\u{1b}", 53)
expect(window.isVisible, false, "escape closes it")
expect(last, shown, "reports the last photo")
let chosen = makeWindow(at: 3)
expect(chosen.currentItem, items[3], "starts at the open photo")
chosen.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
expect(chosen.isVisible, false, "stops when another app comes to the front")

print(failures == 0 ? "All \(checks) checks passed" : "\(failures) of \(checks) checks failed")
exit(failures == 0 ? 0 : 1)
