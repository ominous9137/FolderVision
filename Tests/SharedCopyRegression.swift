
import CoreGraphics
import CoreVideo

// MARK: - Tests, appended to the production code by run_shared_copy_regression.py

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

func attempt<T>(_ name: String, _ action: () throws -> T) -> T? {
    do { return try action() } catch {
        checks += 1
        failures += 1
        print("FAIL \(name): \(error)")
        return nil
    }
}

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
let everything = Set(PersonalData.allCases)
var number = 0

func shared(_ url: URL, _ erase: Set<PersonalData>, isVideo: Bool = false) throws -> URL {
    number += 1
    return try SharedCopy.create(from: url, isVideo: isVideo, remove: erase, number: number, in: folder.appendingPathComponent("shared"))
}

func picture(alpha: Bool = false) -> CGImage {
    let info: CGImageAlphaInfo = alpha ? .premultipliedLast : .noneSkipLast
    let context = CGContext(data: nil, width: 120, height: 80, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: info.rawValue)!
    context.setFillColor(CGColor(red: 0.8, green: 0.3, blue: 0.1, alpha: alpha ? 0.5 : 1))
    context.fill(CGRect(x: 0, y: 0, width: 70, height: 50))
    return context.makeImage()!
}

let personal: [CFString: Any] = [
    kCGImagePropertyOrientation: 6,
    kCGImagePropertyGPSDictionary: [
        kCGImagePropertyGPSLatitude: 50.5, kCGImagePropertyGPSLatitudeRef: "N", kCGImagePropertyGPSLongitude: 4.25, kCGImagePropertyGPSLongitudeRef: "E",
        kCGImagePropertyGPSDateStamp: "2024:07:12",
    ] as [CFString: Any],
    kCGImagePropertyExifDictionary: [
        kCGImagePropertyExifDateTimeOriginal: "2024:07:12 10:11:12", kCGImagePropertyExifFNumber: 2.8, kCGImagePropertyExifISOSpeedRatings: [100],
        kCGImagePropertyExifUserComment: "Bij JANSSENS", kCGImagePropertyExifBodySerialNumber: "SN12345",
    ] as [CFString: Any],
    kCGImagePropertyTIFFDictionary: [
        kCGImagePropertyTIFFMake: "Test", kCGImagePropertyTIFFModel: "Testcamera", kCGImagePropertyTIFFArtist: "JANSSENS",
    ] as [CFString: Any],
    kCGImagePropertyIPTCDictionary: [kCGImagePropertyIPTCCity: "Testdorp"] as [CFString: Any],
]

func write(_ name: String, _ type: String, image: CGImage = picture(), properties: [CFString: Any] = personal) -> URL {
    let url = folder.appendingPathComponent(name)
    let destination = CGImageDestinationCreateWithURL(url as CFURL, type as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, image, properties as CFDictionary)
    precondition(CGImageDestinationFinalize(destination), "Cannot write \(name)")
    return url
}

func properties(_ url: URL) -> [CFString: Any] {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return [:] }
    return CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
}

func value(_ url: URL, _ dictionary: CFString, _ key: CFString) -> String {
    guard let found = (properties(url)[dictionary] as? [CFString: Any])?[key] else { return "" }
    return "\(found)"
}

func holds(_ url: URL, _ text: String) -> Bool {
    return (try? Data(contentsOf: url))?.range(of: Data(text.utf8)) != nil
}

func pixels(_ url: URL) -> Data {
    let source = CGImageSourceCreateWithURL(url as CFURL, nil)!
    return CGImageSourceCreateImageAtIndex(source, 0, nil)!.dataProvider!.data! as Data
}

let secrets = ["JANSSENS", "Testdorp", "SN12345", "2024:07:12", "Testcamera"]

// The test photos must really hold the data, otherwise the checks below prove nothing
let jpeg = write("IMG_20240712.jpg", "public.jpeg")
let png = write("foto.png", "public.png", image: picture(alpha: true))
let heic = write("foto.heic", "public.heic")
let tiff = write("foto.tiff", "public.tiff")
for source in [jpeg, png, heic, tiff] {
    let name = source.lastPathComponent
    expect(value(source, kCGImagePropertyExifDictionary, kCGImagePropertyExifDateTimeOriginal), "2024:07:12 10:11:12", "\(name) has a date")
    expect(value(source, kCGImagePropertyGPSDictionary, kCGImagePropertyGPSLatitude).hasPrefix("50.5"), true, "\(name) has a location")
}

// Everything erased
for source in [jpeg, png, heic, tiff] {
    let name = source.lastPathComponent
    guard let copy = attempt("erase everything in \(name)", { try shared(source, everything) }) else { continue }
    for secret in secrets { expect(holds(copy, secret), false, "\(secret) in the copy of \(name)") }
    expect(properties(copy)[kCGImagePropertyGPSDictionary] == nil, true, "no location in \(name)")
    expect(properties(copy)[kCGImagePropertyOrientation] as? Int, 6, "\(name) stays upright")
    expect(copy.lastPathComponent.hasPrefix("photo-"), true, "neutral name for \(name)")
    expect(properties(copy)[kCGImagePropertyPixelWidth] as? Int, 120, "\(name) keeps its size")
    expect(properties(copy)[kCGImagePropertyProfileName] as? String, "Display P3", "\(name) keeps its colors")
}

// JPEG and PNG are not compressed again
for source in [jpeg, png] {
    if let copy = attempt("copy", { try shared(source, everything) }) {
        expect(pixels(copy) == pixels(source), true, "\(source.lastPathComponent) keeps its picture")
        expect(copy.pathExtension, source.pathExtension, "\(source.lastPathComponent) keeps its type")
    }
}

// Only the location erased: the rest can still be read
for source in [jpeg, png, heic] {
    let name = source.lastPathComponent
    guard let copy = attempt("erase the location in \(name)", { try shared(source, [.location]) }) else { continue }
    expect(properties(copy)[kCGImagePropertyGPSDictionary] == nil, true, "location erased in \(name)")
    expect(value(copy, kCGImagePropertyExifDictionary, kCGImagePropertyExifDateTimeOriginal), "2024:07:12 10:11:12", "date kept in \(name)")
    expect(value(copy, kCGImagePropertyExifDictionary, kCGImagePropertyExifFNumber), "2.8", "aperture kept in \(name)")
    expect(value(copy, kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFModel), "Testcamera", "camera kept in \(name)")
    expect(value(copy, kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFArtist), "JANSSENS", "author kept in \(name)")
    expect(holds(copy, "SN12345"), false, "serial number erased in \(name)")
    expect(holds(copy, "Testdorp"), false, "city erased in \(name)")
    expect(properties(copy)[kCGImagePropertyOrientation] as? Int, 6, "\(name) stays upright")
    expect(copy.deletingPathExtension().lastPathComponent, source.deletingPathExtension().lastPathComponent, "\(name) keeps its name")
}

// Only the date erased: the location stays, without its own date
for source in [jpeg, heic] {
    let name = source.lastPathComponent
    guard let copy = attempt("erase the date in \(name)", { try shared(source, [.date]) }) else { continue }
    expect(value(copy, kCGImagePropertyGPSDictionary, kCGImagePropertyGPSLatitude).hasPrefix("50.5"), true, "location kept in \(name)")
    expect(value(copy, kCGImagePropertyGPSDictionary, kCGImagePropertyGPSLongitudeRef), "E", "east kept in \(name)")
    expect(holds(copy, "2024:07:12"), false, "date erased in \(name)")
}

// What cannot be cleaned is not shared
let damaged = folder.appendingPathComponent("damaged.jpg")
try Data(contentsOf: jpeg).prefix(700).write(to: damaged)
let animation = folder.appendingPathComponent("animation.gif")
let frames = CGImageDestinationCreateWithURL(animation as CFURL, "com.compuserve.gif" as CFString, 2, nil)!
for _ in 0..<2 { CGImageDestinationAddImage(frames, picture(), nil) }
precondition(CGImageDestinationFinalize(frames))
for source in [damaged, animation] {
    expect((try? shared(source, everything)) == nil, true, "\(source.lastPathComponent) is refused")
}

// MARK: Video

func makeVideo() -> URL {
    let url = folder.appendingPathComponent("film.mov")
    let writer = try! AVAssetWriter(outputURL: url, fileType: .mov)
    func item(_ identifier: AVMetadataIdentifier, _ value: String) -> AVMetadataItem {
        let item = AVMutableMetadataItem()
        item.identifier = identifier
        item.value = value as NSString
        item.dataType = kCMMetadataBaseDataType_UTF8 as String
        return item
    }
    writer.metadata = [
        item(.quickTimeMetadataLocationISO6709, "+50.5000+004.2500/"), item(.quickTimeMetadataCreationDate, "2024-07-12T10:11:12+0200"),
        item(.quickTimeMetadataModel, "Testcamera"), item(.quickTimeMetadataAuthor, "JANSSENS"),
    ]
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 160, AVVideoHeightKey: 96])
    input.transform = CGAffineTransform(rotationAngle: .pi / 2)
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 160, kCVPixelBufferHeightKey as String: 96,
    ])
    writer.add(input)
    precondition(writer.startWriting(), "Cannot make a video")
    writer.startSession(atSourceTime: .zero)
    for frame in 0..<30 {
        while !input.isReadyForMoreMediaData { usleep(1000) }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
        adaptor.append(buffer!, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30))
    }
    input.markAsFinished()
    let done = DispatchSemaphore(value: 0)
    writer.finishWriting { done.signal() }
    done.wait()
    precondition(writer.status == .completed, "Cannot make a video")
    return url
}

let film = makeVideo()
let filmed = ISO8601DateFormatter().date(from: "2024-07-12T10:11:12+02:00")!
expect(holds(film, "+50.5000+004.2500/"), true, "the video has a location")
expect(MediaDateReader.videoDate(film), filmed, "date of a video")
if let copy = attempt("erase a video", { try shared(film, everything, isVideo: true) }) {
    let asset = AVURLAsset(url: copy)
    for secret in ["+50.5", "2024-07-12", "Testcamera", "JANSSENS"] { expect(holds(copy, secret), false, "\(secret) in the video") }
    expect(asset.metadata.count, 0, "no data in the video")
    expect(asset.isPlayable, true, "the copy plays")
    expect(abs(asset.duration.seconds - 1) < 0.1, true, "the video keeps its length")
    let track = asset.tracks(withMediaType: .video).first
    expect(track?.preferredTransform.b, 1, "the video stays upright")
    if let track = track, let reader = try? AVAssetReader(asset: asset) {
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(output)
        reader.startReading()
        var count = 0
        while output.copyNextSampleBuffer() != nil { count += 1 }
        expect(count, 30, "all pictures of the video can be read")
    }
    // Times are counted from 1904 in a video; zero means that there is none
    let bytes = [UInt8](try! Data(contentsOf: copy))
    for name in ["mvhd", "tkhd", "mdhd"] {
        let position = bytes.indices.dropLast(20).first { bytes[$0..<($0 + 4)].elementsEqual(name.utf8) }
        expect(position.map { Array(bytes[($0 + 8)..<($0 + 16)]) }, [UInt8](repeating: 0, count: 8), "no time in \(name)")
    }
}

// MARK: Dates

var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(identifier: "Europe/Brussels")!
let dutch = Locale(identifier: "nl")
func day(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
    return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
}

let today = MediaDateFilter.onThisDay(day(2026, 12, 30), calendar: calendar)
expect(today.contains(day(2025, 12, 30, 0), calendar: calendar), true, "a year ago")
expect(today.contains(day(2023, 12, 30, 23), calendar: calendar), true, "three years ago")
expect(today.contains(day(2026, 12, 30), calendar: calendar), false, "today itself")
expect(today.contains(day(2025, 12, 29), calendar: calendar), false, "the day before")
expect(today.title(locale: dutch, calendar: calendar), "30 december", "title of today")

let july = MediaDateFilter.whole(.month, of: day(2024, 7, 12), calendar: calendar)
expect(july.contains(day(2024, 7, 31, 23), calendar: calendar), true, "end of the month")
expect(july.contains(day(2024, 8, 1, 0), calendar: calendar), false, "next month")
expect(july.title(locale: dutch, calendar: calendar), "juli 2024", "title of a month")
expect(MediaDateFilter.whole(.year, of: day(2024, 7, 12), calendar: calendar).title(locale: dutch, calendar: calendar), "2024", "title of a year")
expect(MediaDateFilter.whole(.day, of: day(2024, 7, 12), calendar: calendar).title(locale: dutch, calendar: calendar), "12 jul 2024", "title of a day")
let days = MediaDateFilter.days(from: day(2024, 8, 1), to: day(2024, 7, 12), calendar: calendar)
expect(days.contains(day(2024, 8, 1, 23), calendar: calendar) && days.contains(day(2024, 7, 12, 0), calendar: calendar), true, "both ends count")
expect(days.contains(day(2024, 8, 2, 0), calendar: calendar), false, "after the period")
expect(days.title(locale: dutch, calendar: calendar), "12 jul 2024 – 1 aug 2024", "title of a period")

let taken = DateFormatter()
taken.locale = Locale(identifier: "en_US_POSIX")
taken.dateFormat = "yyyy-MM-dd HH:mm:ss"
let reader = MediaDateReader()
for photo in [jpeg, png, heic, tiff] {
    expect(reader.knownDate(of: photo) == nil, true, "nothing known before reading")
    reader.read(photo, isVideo: false)
    expect(reader.knownDate(of: photo), taken.date(from: "2024-07-12 10:11:12"), "date of \(photo.lastPathComponent)")
}
let plain = write("zonder.jpg", "public.jpeg", properties: [:])
let old = day(2020, 5, 6)
try FileManager.default.setAttributes([.modificationDate: old, .creationDate: old], ofItemAtPath: plain.path)
reader.read(plain, isVideo: false)
expect(reader.knownDate(of: plain), old, "without a date taken the file date counts")
try FileManager.default.setAttributes([.modificationDate: day(2021, 5, 6)], ofItemAtPath: plain.path)
expect(reader.knownDate(of: plain) == nil, true, "a changed file is read again")

print(failures == 0 ? "All \(checks) checks passed" : "\(failures) of \(checks) checks failed")
exit(failures == 0 ? 0 : 1)
