//
//  UpdateEngine.swift
//  FlowVision
//

import Foundation
import CryptoKit

struct UpdateError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

// GitHub上发布的一个版本
// A version published on GitHub
struct UpdateRelease: Equatable {
    let version: String
    let download: URL
    let sha256: String

    // 版本名为“日期-构建号”，构建号总是递增
    // A version is "date-number", and the number of a build always goes up
    static func number(of version: String) -> Int? {
        let parts = version.split(separator: "-")
        guard parts.count == 2, parts[0].split(separator: ".").count == 3, let number = Int(parts[1]), number > 0 else { return nil }
        return number
    }

    func isNewer(than version: String?) -> Bool {
        guard let own = Self.number(of: self.version) else { return false }
        return own > (version.flatMap(Self.number(of:)) ?? 0)
    }

    init(json: Data, repository: String) throws {
        struct Release: Decodable {
            struct Asset: Decodable {
                let name: String
                let digest: String?
                let browser_download_url: URL
            }
            let tag_name: String
            let assets: [Asset]
        }
        let release = try JSONDecoder().decode(Release.self, from: json)
        let name = "FolderVision-mac-\(release.tag_name).zip"
        guard Self.number(of: release.tag_name) != nil, let asset = release.assets.first(where: { $0.name == name }) else { throw UpdateError("No usable release") }
        guard let digest = asset.digest, digest.hasPrefix("sha256:") else { throw UpdateError("The release has no checksum") }
        guard asset.browser_download_url.absoluteString.lowercased().hasPrefix("https://github.com/\(repository)/releases/download/".lowercased()) else {
            throw UpdateError("Unexpected download address")
        }
        version = release.tag_name
        download = asset.browser_download_url
        sha256 = String(digest.dropFirst("sha256:".count)).lowercased()
    }
}

enum UpdateEngine {
    // 构建时写入Info.plist
    // Written into Info.plist when the app is built
    static let versionKey = "FolderVisionRelease"

    // 检查并解压下载的文件，返回其中的应用
    // Checks and unpacks the download and returns the app in it
    static func unpack(_ archive: URL, of release: UpdateRelease, bundleIdentifier: String, in folder: URL) throws -> URL {
        let hash = SHA256.hash(data: try Data(contentsOf: archive, options: .mappedIfSafe)).map { String(format: "%02x", $0) }.joined()
        guard hash == release.sha256 else { throw UpdateError("The download is damaged") }
        let unpacked = folder.appendingPathComponent("new")
        try run("/usr/bin/ditto", ["-x", "-k", archive.path, unpacked.path])
        let app = unpacked.appendingPathComponent("FolderVision/FolderVision.app")
        guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              info["CFBundleIdentifier"] as? String == bundleIdentifier, info[versionKey] as? String == release.version else { throw UpdateError("The download is not the expected app") }
        try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
        return app
    }

    // 两次改名；失败时放回旧版本
    // Two renames on the same disk. If the second one fails, the old version is put back
    static func replace(_ current: URL, with new: URL, keepingOldIn folder: URL) throws {
        let old = folder.appendingPathComponent("old.app")
        try FileManager.default.moveItem(at: current, to: old)
        do {
            try FileManager.default.moveItem(at: new, to: current)
        } catch {
            try FileManager.default.moveItem(at: old, to: current)
            throw error
        }
    }

    static func run(_ tool: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw UpdateError("\(tool) failed: \(process.terminationStatus)") }
    }
}
