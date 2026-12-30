//
//  SharedCopy.swift
//  FlowVision
//

import Foundation
import AVFoundation
import ImageIO

// 分享前可以清除的个人信息
// Personal data that can be erased before sharing
enum PersonalData: String, CaseIterable {
    case location, date, camera, text

    var tags: [(dictionary: CFString, key: CFString)] {
        func all(_ dictionary: CFString, _ keys: [CFString]) -> [(dictionary: CFString, key: CFString)] {
            return keys.map { (dictionary, $0) }
        }
        switch self {
        case .location:
            return all(kCGImagePropertyGPSDictionary, [
                kCGImagePropertyGPSLatitude, kCGImagePropertyGPSLatitudeRef, kCGImagePropertyGPSLongitude, kCGImagePropertyGPSLongitudeRef,
                kCGImagePropertyGPSAltitude, kCGImagePropertyGPSAltitudeRef,
            ])
        case .date:
            return all(kCGImagePropertyExifDictionary, [
                kCGImagePropertyExifDateTimeOriginal, kCGImagePropertyExifDateTimeDigitized,
                kCGImagePropertyExifOffsetTime, kCGImagePropertyExifOffsetTimeOriginal, kCGImagePropertyExifOffsetTimeDigitized,
                kCGImagePropertyExifSubsecTime, kCGImagePropertyExifSubsecTimeOriginal, kCGImagePropertyExifSubsecTimeDigitized,
            ]) + all(kCGImagePropertyTIFFDictionary, [kCGImagePropertyTIFFDateTime])
        case .camera:
            return all(kCGImagePropertyExifDictionary, [
                kCGImagePropertyExifLensMake, kCGImagePropertyExifLensModel, kCGImagePropertyExifISOSpeedRatings,
                kCGImagePropertyExifFNumber, kCGImagePropertyExifExposureTime, kCGImagePropertyExifExposureBiasValue,
                kCGImagePropertyExifFocalLength, kCGImagePropertyExifFocalLenIn35mmFilm, kCGImagePropertyExifWhiteBalance,
            ]) + all(kCGImagePropertyTIFFDictionary, [kCGImagePropertyTIFFMake, kCGImagePropertyTIFFModel])
        case .text:
            return all(kCGImagePropertyTIFFDictionary, [kCGImagePropertyTIFFImageDescription, kCGImagePropertyTIFFArtist, kCGImagePropertyTIFFCopyright])
        }
    }
}

struct SharedCopyError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

// 副本从没有任何信息开始，再写回要保留的部分，因此未知的数据块不会泄露。原文件保持不变。
// A copy starts without any data, and what may stay is written back. Nothing can leak from a block we do not know.
// The original is never changed.
enum SharedCopy {

    static func create(from source: URL, isVideo: Bool, remove: Set<PersonalData>, number: Int, in folder: URL) throws -> URL {
        // 文件名里常有日期
        // A file name often holds a date
        let base = remove.contains(.date) ? (isVideo ? "video-\(number)" : "photo-\(number)") : source.deletingPathExtension().lastPathComponent
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // 不同类型转换后可能同名，因此每个文件单独一个目录
        // Files of different types can end up with the same name, so each gets its own folder
        let own = folder.appendingPathComponent(String(number))
        try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
        do {
            if isVideo { return try copyVideo(source, to: own.appendingPathComponent(base)) }
            let target = try copyPhoto(source, to: own.appendingPathComponent(base), keep: PersonalData.allCases.filter { !remove.contains($0) })
            try check(target, remove: remove)
            return target
        } catch {
            try? FileManager.default.removeItem(at: own)
            throw error
        }
    }

    // MARK: - 照片
    // MARK: - Photos

    private static func copyPhoto(_ source: URL, to base: URL, keep: [PersonalData]) throws -> URL {
        let data = try Data(contentsOf: source, options: .mappedIfSafe)
        guard let original = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(original) > 0 else { throw SharedCopyError("Not a readable photo") }
        let index = CGImageSourceGetPrimaryImageIndex(original)
        let properties = CGImageSourceCopyPropertiesAtIndex(original, index, nil) as? [CFString: Any] ?? [:]
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1

        if data.starts(with: [0xFF, 0xD8]) {
            let target = base.appendingPathExtension("jpg")
            try writeBack(strippedJPEG(data), original: original, index: index, keep: keep, orientation: orientation, to: target)
            return target
        }
        if data.starts(with: [0x89, 0x50, 0x4E, 0x47]) {
            let target = base.appendingPathExtension("png")
            let stripped = try strippedPNG(data)
            // 动画PNG写回信息时会丢失动画
            // Writing data back would lose the animation
            try writeBack(stripped.data, original: original, index: index, keep: stripped.isAnimated ? [] : keep, orientation: stripped.isAnimated ? 1 : orientation, to: target)
            return target
        }

        let type = CGImageSourceGetType(original) as String? ?? ""
        if ["com.compuserve.gif", "org.webmproject.webp"].contains(type), CGImageSourceGetCount(original) > 1 {
            throw SharedCopyError("Animations cannot be cleaned")
        }
        // 其他格式无法把信息和画面分开，因此转换
        // In other formats the data cannot be separated from the picture, so they are converted
        guard let image = CGImageSourceCreateImageAtIndex(original, index, [kCGImageSourceShouldCache: false] as CFDictionary) else { throw SharedCopyError("Not a readable photo") }
        let hasAlpha = ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        let target = base.appendingPathExtension(hasAlpha ? "png" : "jpg")
        guard let destination = CGImageDestinationCreateWithURL(target as CFURL, (hasAlpha ? "public.png" : "public.jpeg") as CFString, 1, nil) else { throw SharedCopyError("Cannot write the copy") }
        var kept: [CFString: Any] = [kCGImagePropertyOrientation: orientation, kCGImageDestinationLossyCompressionQuality: 0.95]
        for tag in keep.flatMap({ $0.tags }) {
            guard let value = (properties[tag.dictionary] as? [CFString: Any])?[tag.key] else { continue }
            var group = kept[tag.dictionary] as? [CFString: Any] ?? [:]
            group[tag.key] = value
            kept[tag.dictionary] = group
        }
        CGImageDestinationAddImage(destination, image, kept as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw SharedCopyError("Cannot write the copy") }
        return target
    }

    // 画面按原样拷贝，不重新压缩
    // The picture itself is copied as it is, without compressing it again
    private static func writeBack(_ clean: Data, original: CGImageSource, index: Int, keep: [PersonalData], orientation: Int, to target: URL) throws {
        let wanted = CGImageMetadataCreateMutable()
        var hasContent = false
        if let metadata = CGImageSourceCopyMetadataAtIndex(original, index, nil) {
            for item in keep.flatMap({ $0.tags }) {
                guard let tag = CGImageMetadataCopyTagMatchingImageProperty(metadata, item.dictionary, item.key),
                      let prefix = CGImageMetadataTagCopyPrefix(tag), let namespace = CGImageMetadataTagCopyNamespace(tag),
                      let name = CGImageMetadataTagCopyName(tag) else { continue }
                CGImageMetadataRegisterNamespaceForPrefix(wanted, namespace, prefix, nil)
                if CGImageMetadataSetTagWithPath(wanted, nil, "\(prefix):\(name)" as CFString, tag) { hasContent = true }
            }
        }
        // 没有方向值，竖拍的照片会横过来
        // Without this value a photo taken upright would lie on its side
        if orientation > 1 {
            hasContent = CGImageMetadataSetValueMatchingImageProperty(wanted, kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFOrientation, orientation as CFNumber) || hasContent
        }
        guard hasContent else {
            try clean.write(to: target)
            return
        }
        guard let source = CGImageSourceCreateWithData(clean as CFData, nil), let type = CGImageSourceGetType(source),
              let destination = CGImageDestinationCreateWithURL(target as CFURL, type, 1, nil) else { throw SharedCopyError("Cannot write the copy") }
        // PNG只以XMP保存这些信息；其中也只有要保留的部分
        // A PNG holds this data as XMP only, which then contains nothing but what may stay
        let options: [CFString: Any] = [
            kCGImageDestinationMetadata: wanted,
            kCGImageDestinationMergeMetadata: false,
            kCGImageMetadataShouldExcludeXMP: type as String != "public.png",
        ]
        guard CGImageDestinationCopyImageSource(destination, source, options as CFDictionary, nil) else { throw SharedCopyError("Cannot write the copy") }
    }

    // 分享前再读一遍副本
    // Read what is really in the copy before it leaves the app
    private static func check(_ target: URL, remove: Set<PersonalData>) throws {
        guard let source = CGImageSourceCreateWithURL(target as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { throw SharedCopyError("The copy cannot be read") }
        for tag in remove.flatMap({ $0.tags }) where (properties[tag.dictionary] as? [CFString: Any])?[tag.key] != nil {
            throw SharedCopyError("\(tag.key) is still in the copy")
        }
        if remove.contains(.location) && properties[kCGImagePropertyGPSDictionary] != nil { throw SharedCopyError("The location is still in the copy") }
    }

    // 只保留画面和色彩配置；照片之后的内容（如预览图）也去掉
    // Keeps the picture and its color profile. What follows the photo, such as previews, goes as well
    static func strippedJPEG(_ data: Data) throws -> Data {
        let bytes = [UInt8](data)
        let damaged = SharedCopyError("Damaged JPEG")
        var output = Data([0xFF, 0xD8])
        output.reserveCapacity(bytes.count)
        var position = 2

        // 返回标记，并移到标记之后
        // Returns the marker and moves behind it
        func nextMarker() throws -> UInt8 {
            guard position < bytes.count, bytes[position] == 0xFF else { throw damaged }
            while position < bytes.count, bytes[position] == 0xFF { position += 1 }
            guard position < bytes.count, bytes[position] != 0, bytes[position] != 0xD8 else { throw damaged }
            position += 1
            return bytes[position - 1]
        }

        while true {
            let marker = try nextMarker()
            if marker == 0xD9 { break }
            guard position + 2 <= bytes.count else { throw damaged }
            let length = Int(bytes[position]) << 8 | Int(bytes[position + 1])
            guard length >= 2, position + length <= bytes.count else { throw damaged }
            let content = bytes[(position + 2)..<(position + length)]
            let isWanted: Bool
            switch marker {
            case 0xE0: isWanted = content.starts(with: Array("JFIF\0".utf8))
            case 0xE2: isWanted = content.starts(with: Array("ICC_PROFILE\0".utf8))
            case 0xEE: isWanted = content.starts(with: Array("Adobe".utf8))
            case 0xE1...0xEF, 0xFE: isWanted = false
            default: isWanted = true
            }
            if isWanted {
                output.append(contentsOf: [0xFF, marker])
                output.append(contentsOf: bytes[position..<(position + length)])
            }
            position += length
            if marker == 0xDA {
                let start = position
                while true {
                    while position < bytes.count, bytes[position] != 0xFF { position += 1 }
                    guard position + 1 < bytes.count else { throw damaged }
                    let next = bytes[position + 1]
                    if next == 0 || (0xD0...0xD7).contains(next) { position += 2 } else { break }
                }
                output.append(contentsOf: bytes[start..<position])
            }
        }
        output.append(contentsOf: [0xFF, 0xD9])
        return output
    }

    private static let pngBlocks: Set<String> = [
        "IHDR", "PLTE", "IDAT", "IEND", "tRNS", "gAMA", "cHRM", "sRGB", "iCCP", "cICP", "mDCV", "cLLI",
        "sBIT", "bKGD", "pHYs", "acTL", "fcTL", "fdAT",
    ]

    static func strippedPNG(_ data: Data) throws -> (data: Data, isAnimated: Bool) {
        let bytes = [UInt8](data)
        let damaged = SharedCopyError("Damaged PNG")
        guard bytes.count > 8 else { throw damaged }
        var output = Data(bytes[0..<8])
        var isAnimated = false
        var position = 8
        while true {
            guard position + 12 <= bytes.count else { throw damaged }
            let length = bytes[position..<(position + 4)].reduce(0) { $0 << 8 | Int($1) }
            guard position + 12 + length <= bytes.count else { throw damaged }
            let name = String(decoding: bytes[(position + 4)..<(position + 8)], as: UTF8.self)
            if name == "acTL" { isAnimated = true }
            if pngBlocks.contains(name) { output.append(contentsOf: bytes[position..<(position + 12 + length)]) }
            position += 12 + length
            if name == "IEND" { return (output, isAnimated) }
        }
    }

    // MARK: - 视频
    // MARK: - Videos

    // 只拷贝画面和声音轨道，不重新压缩；视频的信息总是全部清除
    // Copies only the picture and sound, without compressing them again. All data of a video is always erased
    private static func copyVideo(_ source: URL, to base: URL) throws -> URL {
        let asset = AVURLAsset(url: source)
        let composition = AVMutableComposition()
        guard let picture = asset.tracks(withMediaType: .video).first else { throw SharedCopyError("Not a readable video") }
        for track in [picture] + asset.tracks(withMediaType: .audio) {
            guard let copy = composition.addMutableTrack(withMediaType: track.mediaType, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw SharedCopyError("Cannot copy the video") }
            try copy.insertTimeRange(track.timeRange, of: track, at: track.timeRange.start)
            if track.mediaType == .video { copy.preferredTransform = track.preferredTransform }
        }
        // 某些声音格式只能放进MOV
        // Some kinds of sound only fit in a MOV
        var lastError: Error = SharedCopyError("Cannot copy the video")
        for (type, name) in [(AVFileType.mp4, "mp4"), (.mov, "mov")] {
            let target = base.appendingPathExtension(name)
            guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough),
                  session.supportedFileTypes.contains(type) else { continue }
            session.outputURL = target
            session.outputFileType = type
            session.metadata = []
            let done = DispatchSemaphore(value: 0)
            session.exportAsynchronously { done.signal() }
            done.wait()
            if session.status == .completed {
                try eraseTimes(in: target)
                return target
            }
            lastError = session.error ?? lastError
            try? FileManager.default.removeItem(at: target)
        }
        throw lastError
    }

    // 系统会写入创建副本的时间等信息，这里原地清除，不移动任何内容
    // macOS writes the time of the copy into it. That is erased as well, without moving anything
    static func eraseTimes(in url: URL) throws {
        let file = try FileHandle(forUpdating: url)
        defer { try? file.close() }
        try eraseTimes(in: file, from: 0, until: file.seekToEnd())
    }

    private static func eraseTimes(in file: FileHandle, from: UInt64, until: UInt64) throws {
        let damaged = SharedCopyError("Damaged video")
        func read(_ count: Int) throws -> [UInt8] {
            guard let data = try file.read(upToCount: count), data.count == count else { throw damaged }
            return [UInt8](data)
        }
        func number(_ bytes: ArraySlice<UInt8>) -> UInt64 { bytes.reduce(0) { $0 << 8 | UInt64($1) } }

        var start = from
        while start + 8 <= until {
            try file.seek(toOffset: start)
            let head = try read(8)
            var size = number(head[0..<4])
            var headSize: UInt64 = 8
            if size == 1 {
                size = number(try read(8)[0..<8])
                headSize = 16
            }
            if size == 0 { size = until - start }
            guard size >= headSize, size <= until - start else { throw damaged }
            switch String(decoding: head[4..<8], as: UTF8.self) {
            case "moov", "trak", "mdia":
                try eraseTimes(in: file, from: start + headSize, until: start + size)
            case "mvhd", "tkhd", "mdhd":
                try file.seek(toOffset: start + headSize)
                let isLong = try read(1)[0] == 1
                try file.seek(toOffset: start + headSize + 4)
                try file.write(contentsOf: Data(count: isLong ? 16 : 8))
            case "meta", "udta":
                try file.seek(toOffset: start + 4)
                try file.write(contentsOf: Data("free".utf8))
                try file.seek(toOffset: start + headSize)
                try file.write(contentsOf: Data(count: Int(size - headSize)))
            default:
                break
            }
            start += size
        }
    }
}
