
// MARK: - Tests, appended to the production code by run_update_regression.py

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
func isRefused<T>(_ action: () throws -> T) -> Bool {
    do { _ = try action(); return false } catch { return true }
}

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
let repository = "example/FolderVision"
func json(_ version: String, digest: String? = "sha256:00", host: String = "https://github.com/example/FolderVision") -> Data {
    var asset = ["name": "FolderVision-mac-\(version).zip", "browser_download_url": "\(host)/releases/download/\(version)/FolderVision-mac-\(version).zip"]
    asset["digest"] = digest
    return try! JSONSerialization.data(withJSONObject: ["tag_name": version, "assets": [asset]])
}

let release = try UpdateRelease(json: json("2026.12.30-12"), repository: repository)
expect(release.version, "2026.12.30-12", "version")
expect(release.isNewer(than: "2026.12.30-10"), true, "newer build of the same day")
expect(release.isNewer(than: "2026.12.31-9"), true, "the number decides, not the date")
expect(release.isNewer(than: "2026.12.30-12"), false, "same version")
expect(release.isNewer(than: "2027.1.2-13"), false, "older version")
expect(release.isNewer(than: nil), true, "an app without a version")
expect(isRefused { try UpdateRelease(json: json("2026.12.30-12", digest: nil), repository: repository) }, true, "no checksum")
expect(isRefused { try UpdateRelease(json: json("2026.12.30-12", host: "https://example.com/example/FolderVision"), repository: repository) }, true, "other website")
expect(isRefused { try UpdateRelease(json: json("latest"), repository: repository) }, true, "unknown kind of version")
expect(isRefused { try UpdateRelease(json: Data("{}".utf8), repository: repository) }, true, "unexpected answer")

func makeApp(_ app: URL, version: String) throws {
    let contents = app.appendingPathComponent("Contents")
    try FileManager.default.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
    try FileManager.default.copyItem(atPath: "/usr/bin/true", toPath: contents.appendingPathComponent("MacOS/FolderVision").path)
    let info: NSDictionary = ["CFBundleIdentifier": "foldervision.test", "CFBundleExecutable": "FolderVision", "CFBundlePackageType": "APPL", UpdateEngine.versionKey: version]
    try info.write(to: contents.appendingPathComponent("Info.plist"))
    try UpdateEngine.run("/usr/bin/codesign", ["--force", "--sign", "-", app.path])
}
func version(of app: URL) -> String? {
    return NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?[UpdateEngine.versionKey] as? String
}
func pack(_ name: String, change: (URL) throws -> Void = { _ in }) throws -> (archive: URL, release: UpdateRelease) {
    let package = folder.appendingPathComponent("\(name)/FolderVision")
    let app = package.appendingPathComponent("FolderVision.app")
    try makeApp(app, version: "2026.12.30-12")
    try change(app)
    let archive = folder.appendingPathComponent("\(name).zip")
    try UpdateEngine.run("/usr/bin/ditto", ["-c", "-k", "--norsrc", "--noextattr", "--keepParent", package.path, archive.path])
    let hash = SHA256.hash(data: try Data(contentsOf: archive)).map { String(format: "%02x", $0) }.joined()
    return (archive, try UpdateRelease(json: json("2026.12.30-12", digest: "sha256:" + hash), repository: repository))
}
func work(_ name: String) throws -> URL {
    let url = folder.appendingPathComponent("work-\(name)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

let installed = folder.appendingPathComponent("Apps/FolderVision.app")
try makeApp(installed, version: "2026.12.30-10")
let good = try pack("good")
let place = try work("good")
let new = try UpdateEngine.unpack(good.archive, of: good.release, bundleIdentifier: "foldervision.test", in: place)
try UpdateEngine.replace(installed, with: new, keepingOldIn: place)
expect(version(of: installed), "2026.12.30-12", "the new version is in place")
expect(version(of: place.appendingPathComponent("old.app")), "2026.12.30-10", "the old version is set aside")
expect(isRefused { try UpdateEngine.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", installed.path]) }, false, "the installed app is intact")

expect(isRefused { try UpdateEngine.replace(installed, with: folder.appendingPathComponent("missing.app"), keepingOldIn: work("missing")) }, true, "nothing to install")
expect(version(of: installed), "2026.12.30-12", "a failed update leaves the app in place")

let folderA = try work("checksum")
expect(isRefused { try UpdateEngine.unpack(good.archive, of: release, bundleIdentifier: "foldervision.test", in: folderA) }, true, "wrong checksum")
let folderB = try work("identifier")
expect(isRefused { try UpdateEngine.unpack(good.archive, of: good.release, bundleIdentifier: "foldervision.mac", in: folderB) }, true, "another app")
let changed = try pack("changed") { app in
    let info = NSMutableDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))!
    info["Extra"] = "changed after signing"
    try info.write(to: app.appendingPathComponent("Contents/Info.plist"))
}
let folderC = try work("changed")
expect(isRefused { try UpdateEngine.unpack(changed.archive, of: changed.release, bundleIdentifier: "foldervision.test", in: folderC) }, true, "changed after signing")

print(failures == 0 ? "All \(checks) checks passed" : "\(failures) of \(checks) checks failed")
exit(failures == 0 ? 0 : 1)
