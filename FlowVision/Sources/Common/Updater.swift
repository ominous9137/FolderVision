//
//  Updater.swift
//  FlowVision
//

import Foundation
import Cocoa

// 仅在用户选择菜单项时连接GitHub，不会自动检查，也不发送任何信息
// Only contacts GitHub when the menu item is chosen. It never checks by itself and sends no data
final class Updater: NSObject {
    static let shared = Updater()

    private static let repository = "ominous9137/FolderVision"
    private static let releasePage = URL(string: "https://github.com/\(repository)/releases/latest")!

    private var isBusy = false
    private var task: URLSessionTask?
    private var observation: NSKeyValueObservation?
    private var panel: NSPanel?
    private let progress = NSProgressIndicator()

    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        return URLSession(configuration: configuration)
    }()

    private var ownVersion: String? {
        return Bundle.main.object(forInfoDictionaryKey: UpdateEngine.versionKey) as? String
    }

    func addMenuItem() {
        guard let menu = NSApp.mainMenu?.items.first?.submenu else { return }
        let item = NSMenuItem(title: NSLocalizedString("Check for Updates…", comment: "检查更新…"), action: #selector(check), keyEquivalent: "")
        item.target = self
        menu.insertItem(item, at: min(1, menu.items.count))
    }

    @objc private func check() {
        guard !isBusy else {
            panel?.makeKeyAndOrderFront(nil)
            return
        }
        isBusy = true
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(Self.repository)/releases/latest")!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        session.dataTask(with: request) { data, response, error in
            let result = Result<UpdateRelease, Error> {
                if let error = error { throw error }
                guard let data = data, (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError("GitHub does not answer") }
                return try UpdateRelease(json: data, repository: Self.repository)
            }
            DispatchQueue.main.async { self.offer(result) }
        }.resume()
    }

    private func offer(_ result: Result<UpdateRelease, Error>) {
        switch result {
        case .failure(let error):
            fail(error)
        case .success(let release) where !release.isNewer(than: ownVersion):
            isBusy = false
            showInformation(title: NSLocalizedString("You have the latest version", comment: "已是最新版本"), message: ownVersion ?? "")
        case .success(let release):
            let alert = NSAlert()
            alert.messageText = NSLocalizedString("A new version is available", comment: "有新版本")
            alert.informativeText = String(format: NSLocalizedString("update-offer", comment: "版本%@。安装后应用会重新启动。"), release.version)
            alert.icon = NSImage(named: NSImage.infoName)
            alert.addButton(withTitle: NSLocalizedString("Install and Restart", comment: "安装并重新启动"))
            alert.addButton(withTitle: NSLocalizedString("Later", comment: "以后"))
            guard alert.runModal() == .alertFirstButtonReturn else {
                isBusy = false
                return
            }
            download(release)
        }
    }

    private func download(_ release: UpdateRelease) {
        let current = Bundle.main.bundleURL
        // macOS从只读的临时位置运行刚下载的应用，此时无法替换
        // macOS runs a freshly downloaded app from a read-only place, where it cannot be replaced
        guard !current.path.contains("/AppTranslocation/"), FileManager.default.isWritableFile(atPath: current.deletingLastPathComponent().path) else {
            isBusy = false
            showInformation(title: NSLocalizedString("The update could not be installed", comment: "无法安装更新"),
                            message: NSLocalizedString("update-move", comment: "请先将FolderVision移到“应用程序”文件夹并从那里打开。"))
            return
        }
        let folder: URL
        do {
            folder = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: current, create: true)
        } catch {
            fail(error)
            return
        }

        showPanel()
        let task = session.downloadTask(with: release.download) { file, response, error in
            let result = Result<Void, Error> {
                if let error = error { throw error }
                guard let file = file, (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError("GitHub does not answer") }
                let new = try UpdateEngine.unpack(file, of: release, bundleIdentifier: Bundle.main.bundleIdentifier ?? "", in: folder)
                try UpdateEngine.replace(current, with: new, keepingOldIn: folder)
            }
            DispatchQueue.main.async {
                self.closePanel()
                switch result {
                case .success:
                    self.restart(current, removing: folder)
                case .failure(let error):
                    try? FileManager.default.removeItem(at: folder)
                    if (error as? URLError)?.code == .cancelled {
                        self.isBusy = false
                    } else {
                        self.fail(error)
                    }
                }
            }
        }
        observation = task.progress.observe(\.fractionCompleted) { [weak self] value, _ in
            let fraction = value.fractionCompleted
            DispatchQueue.main.async { self?.progress.doubleValue = fraction }
        }
        self.task = task
        task.resume()
    }

    // 等旧版本退出后再打开新版本，并清理旧版本
    // Waits until the old version has quit, opens the new one and removes the old one
    private func restart(_ app: URL, removing folder: URL) {
        let script = "while /bin/kill -0 \"$1\" 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open \"$2\"; /bin/rm -rf \"$3\""
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script, "sh", String(ProcessInfo.processInfo.processIdentifier), app.path, folder.path]
        do {
            try process.run()
            NSApp.terminate(nil)
        } catch {
            isBusy = false
            showInformation(title: NSLocalizedString("The update is installed", comment: "更新已安装"), message: NSLocalizedString("update-restart", comment: "请退出并重新打开FolderVision。"))
        }
    }

    private func fail(_ error: Error) {
        isBusy = false
        log("Update failed: \(error)", level: .warn)
        let alert = NSAlert()
        alert.messageText = NSLocalizedString("The update could not be installed", comment: "无法安装更新")
        alert.informativeText = (error as? UpdateError)?.description ?? error.localizedDescription
        alert.icon = NSImage(named: NSImage.cautionName)
        alert.addButton(withTitle: NSLocalizedString("OK", comment: "确定"))
        alert.addButton(withTitle: NSLocalizedString("Open Download Page", comment: "打开下载页面"))
        if alert.runModal() == .alertSecondButtonReturn { NSWorkspace.shared.open(Self.releasePage) }
    }

    private func showPanel() {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 100), styleMask: [.titled], backing: .buffered, defer: true)
        panel.title = NSLocalizedString("Downloading update...", comment: "正在下载更新...")
        panel.isReleasedWhenClosed = false
        progress.frame = NSRect(x: 20, y: 60, width: 320, height: 20)
        progress.isIndeterminate = false
        progress.maxValue = 1
        progress.doubleValue = 0
        let button = NSButton(title: NSLocalizedString("Cancel", comment: "取消"), target: self, action: #selector(cancel))
        button.frame = NSRect(x: 130, y: 16, width: 100, height: 28)
        button.bezelStyle = .rounded
        button.keyEquivalent = "\u{1b}"
        panel.contentView?.addSubview(progress)
        panel.contentView?.addSubview(button)
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        self.panel = panel
    }

    private func closePanel() {
        observation = nil
        task = nil
        panel?.orderOut(nil)
        panel = nil
    }

    @objc private func cancel() {
        task?.cancel()
    }
}
