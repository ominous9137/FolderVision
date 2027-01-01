//
//  FolderContents.swift
//  FlowVision
//
//  Counts what is inside folders before they are deleted, hidden files and packages included.
//  Foundation only, so it can be compiled and tested without the app (see Tests/FolderContentsRegression.swift).
//

import Foundation

struct FolderContents: Equatable {

    var files = 0
    // 既不是照片也不是视频的文件
    // Files that are neither a photo nor a video
    var otherFiles = 0
    // 超时或有无法读取的内容时为false，此时数量只是下限
    // False when time ran out or something could not be read; the numbers are then a minimum
    var isComplete = true

    var isKnownEmpty: Bool { return files == 0 && isComplete }

    // 系统自动生成的文件，不算内容
    // Made by the system, these do not count as contents
    private static let ignoredNames: Set<String> = [".DS_Store", ".localized", "Icon\r"]

    // 普通文件和符号链接会被忽略：删除链接不会影响其目标
    // Plain files and symbolic links are skipped: deleting a link leaves its target alone
    static func count(in urls: [URL], timeLimit: TimeInterval = 1, isMedia: (URL) -> Bool) -> FolderContents {
        var result = FolderContents()
        let deadline = Date().addingTimeInterval(timeLimit)
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey]

        for url in urls {
            // 去掉末尾的斜杠，否则链接会被当作其目标目录
            // Without the trailing slash, which would make a link look like the folder it points to
            let folder = URL(fileURLWithPath: url.path, isDirectory: false)
            guard let values = try? folder.resourceValues(forKeys: Set(keys)) else {
                result.isComplete = false
                continue
            }
            guard values.isDirectory == true, values.isSymbolicLink != true else { continue }

            var hadError = false
            let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in
                hadError = true
                return true
            })
            guard let enumerator = enumerator else {
                result.isComplete = false
                continue
            }
            for case let item as URL in enumerator {
                if Date() > deadline {
                    result.isComplete = false
                    return result
                }
                if (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true { continue }
                if ignoredNames.contains(item.lastPathComponent) { continue }
                result.files += 1
                if !isMedia(item) { result.otherFiles += 1 }
            }
            if hadError { result.isComplete = false }
        }
        return result
    }
}
