
// Run with: python3 Tests/run_folder_contents_regression.py

var failures = 0
func expect<T: Equatable>(_ actual: T, _ expected: T, _ what: String) {
    if actual != expected {
        failures += 1
        print("FAILED \(what)\n  expected \(expected)\n  actual   \(actual)")
    }
}

let base = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("contents")
let manager = FileManager.default
func file(_ path: String) {
    let url = base.appendingPathComponent(path)
    try! manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! Data("x".utf8).write(to: url)
}
func count(_ paths: String..., timeLimit: TimeInterval = 30) -> FolderContents {
    return FolderContents.count(in: paths.map { URL(string: base.appendingPathComponent($0).absoluteString)! }, timeLimit: timeLimit) { $0.pathExtension == "jpg" }
}

file("mixed/a.jpg")
file("mixed/b.pdf")
file("mixed/deep/er/c.txt")
file("mixed/deep/.hidden")
file("mixed/Bundle.app/Contents/Info.plist")
expect(count("mixed"), FolderContents(files: 5, otherFiles: 4), "subfolders, hidden files and packages count")
expect(count("mixed/"), FolderContents(files: 5, otherFiles: 4), "trailing slash")

file("system/.DS_Store")
try! manager.createDirectory(at: base.appendingPathComponent("system/empty"), withIntermediateDirectories: true)
expect(count("system").isKnownEmpty, true, "only system files and empty folders")

file("documents/é ü.pdf")
expect(count("documents"), FolderContents(files: 1, otherFiles: 1), "only other files")
expect(count("mixed", "documents"), FolderContents(files: 6, otherFiles: 5), "several folders")
expect(count("mixed/b.pdf").isKnownEmpty, true, "a file is not a folder")

try! manager.createSymbolicLink(at: base.appendingPathComponent("link"), withDestinationURL: base.appendingPathComponent("mixed"))
expect(count("link").isKnownEmpty, true, "a link is not followed")
expect(count("link/").isKnownEmpty, true, "a link with a slash is not followed")

expect(count("missing").isKnownEmpty, false, "unreadable is not empty")
expect(count("mixed", timeLimit: -1).isKnownEmpty, false, "out of time is not empty")

let locked = base.appendingPathComponent("locked")
file("locked/inside/secret.pdf")
try! manager.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.appendingPathComponent("inside").path)
expect(count("locked").isKnownEmpty, false, "a folder that cannot be read is not empty")
try! manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.appendingPathComponent("inside").path)

print(failures == 0 ? "Folder contents: all checks passed" : "\(failures) checks failed")
exit(failures == 0 ? 0 : 1)
