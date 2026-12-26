import AppKit
import AVFoundation
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum MetadataInspector {
    public static let writableImageUTIs: Set<String> = {
        let ids = (CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? []
        return Set(ids)
    }()

    public static let supportedVideoExtensions: Set<String> = [
        "mp4", "mov", "m4v"
    ]

    public static func isSupportedFile(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if supportedVideoExtensions.contains(ext) {
            return true
        }
        if let utType = UTType(filenameExtension: ext) {
            if utType.conforms(to: .image) || utType.conforms(to: .movie) {
                return true
            }
        }
        // Fallback: ask ImageIO if it can read it
        if CGImageSourceCreateWithURL(url as CFURL, nil) != nil {
            return true
        }
        return false
    }

    public static func inspect(url: URL, source: MediaSource = .finder) async -> MediaFileItem? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let ext = url.pathExtension.lowercased()
        let utType = UTType(filenameExtension: ext)

        let isVideo = supportedVideoExtensions.contains(ext) || (utType?.conforms(to: .movie) == true)
        if isVideo {
            return await inspectVideo(url: url, source: source)
        } else {
            return inspectImage(url: url, source: source)
        }
    }

    // MARK: - Image Inspection

    private static func inspectImage(url: URL, source mediaSource: MediaSource) -> MediaFileItem? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetCount(source) > 0 else {
            return nil
        }

        let sourceUTI = (CGImageSourceGetType(source) as String?) ?? UTType(filenameExtension: url.pathExtension)?.identifier ?? "public.image"
        let formatLabel = formatName(forUTI: sourceUTI, fallbackExt: url.pathExtension)
        let canOverwrite = writableImageUTIs.contains(sourceUTI)
        let fileSize = fileSizeBytes(for: url)

        let props = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]) ?? [:]
        let rawWidth = props[kCGImagePropertyPixelWidth] as? Int
        let rawHeight = props[kCGImagePropertyPixelHeight] as? Int
        let orientationRaw = (props[kCGImagePropertyOrientation] as? UInt32) ?? 1
        let swapsAxes = (5...8).contains(orientationRaw)

        let visualWidth = swapsAxes ? rawHeight : rawWidth
        let visualHeight = swapsAxes ? rawWidth : rawHeight

        let dimensionsLabel: String?
        let aspectRatioLabel: String?
        if let w = visualWidth, let h = visualHeight, w > 0, h > 0 {
            dimensionsLabel = "\(w) × \(h)"
            aspectRatioLabel = formatAspectRatio(width: w, height: h)
        } else {
            dimensionsLabel = nil
            aspectRatioLabel = nil
        }

        let colorInfoLabel = extractImageColorInfo(from: props)

        let thumbnail = makeImageThumbnail(source: source, maxPixelSize: 160)
        let report = buildImageReport(url: url, source: source, properties: props)

        return MediaFileItem(
            url: url,
            kind: .image,
            source: mediaSource,
            formatLabel: formatLabel,
            dimensionsLabel: dimensionsLabel,
            aspectRatioLabel: aspectRatioLabel,
            colorInfoLabel: colorInfoLabel,
            fileSizeBytes: fileSize,
            canOverwriteInOriginalFormat: canOverwrite,
            thumbnail: thumbnail,
            report: report
        )
    }

    private static func buildImageReport(url: URL, source: CGImageSource, properties: [CFString: Any]) -> MediaMetadataReport {
        var allTags: [MetadataTag] = []
        var aiFindings: [MetadataTag] = []
        var location: GeoCoordinate?
        var cameraParts: [String] = []
        var softwareValues: [String] = []
        var capturedDate: String?

        // 1. TIFF dictionary (Make, Model, Software, DateTime, Artist, Copyright)
        if let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            let make = stringValue(tiff[kCGImagePropertyTIFFMake])
            let model = stringValue(tiff[kCGImagePropertyTIFFModel])
            if let cam = combineCamera(make: make, model: model) {
                cameraParts.append(cam)
            }
            if let sw = stringValue(tiff[kCGImagePropertyTIFFSoftware]) {
                softwareValues.append(sw)
            }
            if let dt = stringValue(tiff[kCGImagePropertyTIFFDateTime]) {
                capturedDate = capturedDate ?? dt
            }
            appendDictionaryTags(tiff, source: "TIFF", into: &allTags, aiFindings: &aiFindings)
        }

        // 2. EXIF dictionary (Lens, Exposure, DateTimeOriginal, UserComment, etc.)
        if let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            if let lens = stringValue(exif[kCGImagePropertyExifLensModel]) {
                cameraParts.append(lens)
            } else if let focal = exif[kCGImagePropertyExifFocalLength] as? Double {
                var lensBits = ["\(Int(focal.rounded()))mm"]
                if let fnum = exif[kCGImagePropertyExifFNumber] as? Double {
                    lensBits.append(String(format: "f/%.1f", fnum))
                }
                cameraParts.append(lensBits.joined(separator: " "))
            }
            if let dt = stringValue(exif[kCGImagePropertyExifDateTimeOriginal]) {
                capturedDate = dt
            }
            appendDictionaryTags(exif, source: "EXIF", into: &allTags, aiFindings: &aiFindings)
        }

        // 3. GPS dictionary
        if let gps = properties[kCGImagePropertyGPSDictionary] as? [CFString: Any] {
            location = parseGPSCoordinate(gps)
            appendDictionaryTags(gps, source: "GPS", into: &allTags, aiFindings: &aiFindings)
        }

        // 4. IPTC dictionary
        if let iptc = properties[kCGImagePropertyIPTCDictionary] as? [CFString: Any] {
            if let sw = stringValue(iptc[kCGImagePropertyIPTCOriginatingProgram]) {
                softwareValues.append(sw)
            }
            appendDictionaryTags(iptc, source: "IPTC", into: &allTags, aiFindings: &aiFindings)
        }

        // 5. MakerApple / MakerNote presence
        if let makerApple = properties[kCGImagePropertyMakerAppleDictionary] as? [CFString: Any], !makerApple.isEmpty {
            allTags.append(MetadataTag(
                category: .camera,
                source: "MakerApple",
                key: "Apple MakerNote",
                value: "\(makerApple.count) internal camera tags"
            ))
        }

        // 6. XMP metadata via CGImageMetadata
        if let cgMeta = CGImageSourceCopyMetadataAtIndex(source, 0, nil),
           let rawTags = CGImageMetadataCopyTags(cgMeta) as? [CGImageMetadataTag] {
            for tag in rawTags {
                let prefix = (CGImageMetadataTagCopyPrefix(tag) as String?) ?? "xmp"
                let name = (CGImageMetadataTagCopyName(tag) as String?) ?? "tag"
                if ignoredTechnicalKeys.contains(name) { continue }
                let fullKey = "\(prefix):\(name)"
                guard let valueObj = CGImageMetadataTagCopyValue(tag),
                      let val = stringifyMetadataValue(valueObj), !val.isEmpty else {
                    continue
                }
                let category = classifyTag(key: fullKey, value: val, defaultSource: "XMP")
                let metaTag = MetadataTag(category: category, source: "XMP", key: fullKey, value: val)
                allTags.append(metaTag)
                if category == .aiGenerator {
                    aiFindings.append(metaTag)
                }
                if name.lowercased() == "creatortool" || name.lowercased() == "software" {
                    softwareValues.append(val)
                }
            }
        }

        // 7. Binary scan (PNG tEXt/iTXt/zTXt chunks + C2PA/JUMBF manifests)
        let binaryTags = AIMetadataDetector.scanBinaryMetadata(at: url)
        for tag in binaryTags {
            allTags.append(tag)
            if tag.category == .aiGenerator {
                aiFindings.append(tag)
            } else if tag.category == .software {
                softwareValues.append(tag.value)
            }
        }

        // Deduplicate tags preserving order
        allTags = deduplicate(allTags)
        aiFindings = deduplicate(aiFindings)

        let aiSummary = summarizeAI(aiFindings)
        let cameraSummary = cameraParts.isEmpty ? nil : cameraParts.joined(separator: " · ")
        let softwareSummary = softwareValues.first(where: { !$0.isEmpty })

        return MediaMetadataReport(
            aiFindings: aiFindings,
            aiSummary: aiSummary,
            location: location,
            locationSummary: location?.formattedString,
            cameraSummary: cameraSummary,
            softwareSummary: softwareSummary,
            capturedDate: capturedDate,
            allTags: allTags
        )
    }

    // MARK: - Video Inspection

    private static func inspectVideo(url: URL, source mediaSource: MediaSource) async -> MediaFileItem? {
        let asset = AVURLAsset(url: url)
        let formatLabel = url.pathExtension.uppercased()
        let fileSize = fileSizeBytes(for: url)

        var dimensionsLabel: String?
        var aspectRatioLabel: String?
        var colorInfoLabel: String?
        if let videoTrack = try? await asset.loadTracks(withMediaType: .video).first {
            let naturalSize = (try? await videoTrack.load(.naturalSize)) ?? .zero
            let transform = (try? await videoTrack.load(.preferredTransform)) ?? .identity
            let transformed = naturalSize.applying(transform)
            let w = Int(abs(transformed.width).rounded())
            let h = Int(abs(transformed.height).rounded())
            let duration = (try? await asset.load(.duration)) ?? .zero
            let seconds = CMTimeGetSeconds(duration)
            if w > 0 && h > 0 {
                aspectRatioLabel = formatAspectRatio(width: w, height: h)
                if seconds.isFinite && seconds > 0 {
                    dimensionsLabel = "\(w) × \(h) · \(formatDuration(seconds))"
                } else {
                    dimensionsLabel = "\(w) × \(h)"
                }
            }
            if let formatDescriptions = try? await videoTrack.load(.formatDescriptions),
               let desc = formatDescriptions.first {
                colorInfoLabel = extractVideoColorInfo(from: desc)
            }
        }

        let thumbnail = await makeVideoThumbnail(asset: asset)

        var allTags: [MetadataTag] = []
        var aiFindings: [MetadataTag] = []
        var location: GeoCoordinate?
        var locationSummary: String?
        var make: String?
        var model: String?
        var software: String?
        var capturedDate: String?

        let formats = (try? await asset.load(.availableMetadataFormats)) ?? []
        var allItems: [AVMetadataItem] = []
        if let common = try? await asset.load(.commonMetadata) {
            allItems.append(contentsOf: common)
        }
        for fmt in formats {
            if let items = try? await asset.loadMetadata(for: fmt) {
                allItems.append(contentsOf: items)
            }
        }

        for item in allItems {
            guard let rawVal = try? await item.load(.stringValue),
                  !rawVal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                continue
            }
            let val = rawVal.trimmingCharacters(in: .whitespacesAndNewlines)
            let keyName = item.identifier?.rawValue ?? item.commonKey?.rawValue ?? (item.key as? String) ?? "metadata"
            let shortKey = keyName.components(separatedBy: "/").last ?? keyName

            if shortKey.localizedCaseInsensitiveContains("location") {
                if let coord = parseISO6709(val) {
                    location = coord
                    locationSummary = coord.formattedString
                } else {
                    locationSummary = val
                }
            } else if shortKey.localizedCaseInsensitiveContains("make") {
                make = make ?? val
            } else if shortKey.localizedCaseInsensitiveContains("model") {
                model = model ?? val
            } else if shortKey.localizedCaseInsensitiveContains("software") || shortKey.localizedCaseInsensitiveContains("encoder") {
                software = software ?? val
            } else if shortKey.localizedCaseInsensitiveContains("creationdate") {
                capturedDate = capturedDate ?? val
            }

            let category = classifyTag(key: shortKey, value: val, defaultSource: "QuickTime")
            let tag = MetadataTag(category: category, source: "QuickTime", key: shortKey, value: val)
            allTags.append(tag)
            if category == .aiGenerator {
                aiFindings.append(tag)
            }
        }

        // Binary C2PA scan on MP4/MOV
        let binaryTags = AIMetadataDetector.scanBinaryMetadata(at: url)
        for tag in binaryTags {
            allTags.append(tag)
            if tag.category == .aiGenerator {
                aiFindings.append(tag)
            }
        }

        allTags = deduplicate(allTags)
        aiFindings = deduplicate(aiFindings)

        let report = MediaMetadataReport(
            aiFindings: aiFindings,
            aiSummary: summarizeAI(aiFindings),
            location: location,
            locationSummary: locationSummary,
            cameraSummary: combineCamera(make: make, model: model),
            softwareSummary: software,
            capturedDate: capturedDate,
            allTags: allTags
        )

        return MediaFileItem(
            url: url,
            kind: .video,
            source: mediaSource,
            formatLabel: formatLabel,
            dimensionsLabel: dimensionsLabel,
            aspectRatioLabel: aspectRatioLabel,
            colorInfoLabel: colorInfoLabel,
            fileSizeBytes: fileSize,
            canOverwriteInOriginalFormat: supportedVideoExtensions.contains(url.pathExtension.lowercased()),
            thumbnail: thumbnail,
            report: report
        )
    }

    // MARK: - Helpers

    /// Structural/technical image properties that carry no camera, location, software, or AI provenance.
    private static let ignoredTechnicalKeys: Set<String> = [
        "Orientation",
        "XResolution",
        "YResolution",
        "ResolutionUnit",
        "ColorSpace",
        "PixelXDimension",
        "PixelYDimension",
        "ExifVersion",
        "ComponentsConfiguration",
        "FlashPixVersion"
    ]

    private static func appendDictionaryTags(
        _ dict: [CFString: Any],
        source: String,
        into allTags: inout [MetadataTag],
        aiFindings: inout [MetadataTag]
    ) {
        for (rawKey, rawVal) in dict {
            let key = rawKey as String
            if ignoredTechnicalKeys.contains(key) { continue }
            guard let value = stringifyMetadataValue(rawVal), !value.isEmpty else { continue }
            let category = classifyTag(key: key, value: value, defaultSource: source)
            let tag = MetadataTag(category: category, source: source, key: key, value: value)
            allTags.append(tag)
            if category == .aiGenerator {
                aiFindings.append(tag)
            }
        }
    }

    private static func classifyTag(key: String, value: String, defaultSource: String) -> MetadataCategory {
        if AIMetadataDetector.isAISpecificKey(key) || AIMetadataDetector.matchKnownGenerator(in: value) != nil {
            return .aiGenerator
        }
        let lowerKey = key.lowercased()
        if defaultSource == "GPS" || lowerKey.contains("gps") || lowerKey.contains("location") || lowerKey.contains("latitude") || lowerKey.contains("longitude") {
            return .location
        }
        if lowerKey.contains("software") || lowerKey.contains("creatortool") || lowerKey.contains("encoder") || lowerKey.contains("originatingprogram") {
            return .software
        }
        if lowerKey.contains("make") || lowerKey.contains("model") || lowerKey.contains("lens") || lowerKey.contains("focal") || lowerKey.contains("fnumber") || lowerKey.contains("iso") || lowerKey.contains("exposure") {
            return .camera
        }
        if lowerKey.contains("date") || lowerKey.contains("time") {
            return .dates
        }
        return .other
    }

    private static func summarizeAI(_ findings: [MetadataTag]) -> String? {
        guard !findings.isEmpty else { return nil }
        var detectedNames: [String] = []
        for tag in findings {
            if let name = AIMetadataDetector.matchKnownGenerator(in: tag.value) ?? AIMetadataDetector.matchKnownGenerator(in: tag.key) {
                if !detectedNames.contains(name) {
                    detectedNames.append(name)
                }
            }
        }
        if !detectedNames.isEmpty {
            return detectedNames.prefix(2).joined(separator: " · ")
        }
        let sources = Array(Set(findings.map(\.source))).sorted().joined(separator: "/")
        return "AI Metadata (\(sources))"
    }

    private static func parseGPSCoordinate(_ gps: [CFString: Any]) -> GeoCoordinate? {
        guard var lat = gps[kCGImagePropertyGPSLatitude] as? Double,
              var lon = gps[kCGImagePropertyGPSLongitude] as? Double else {
            return nil
        }
        if let latRef = gps[kCGImagePropertyGPSLatitudeRef] as? String, latRef.uppercased() == "S" {
            lat = -abs(lat)
        }
        if let lonRef = gps[kCGImagePropertyGPSLongitudeRef] as? String, lonRef.uppercased() == "W" {
            lon = -abs(lon)
        }
        var alt = gps[kCGImagePropertyGPSAltitude] as? Double
        if let altRef = gps[kCGImagePropertyGPSAltitudeRef] as? Int, altRef == 1, let a = alt {
            alt = -abs(a)
        }
        return GeoCoordinate(latitude: lat, longitude: lon, altitude: alt)
    }

    /// Parses QuickTime ISO 6709 location strings like "+37.7749-122.4194+015.000/"
    private static func parseISO6709(_ raw: String) -> GeoCoordinate? {
        let trimmed = raw.trimmingCharacters(in: CharacterSet(charactersIn: "/ \n\t"))
        let pattern = #"^([+-]\d+(?:\.\d+)?)([+-]\d+(?:\.\d+)?)([+-]\d+(?:\.\d+)?)?$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
              let latRange = Range(match.range(at: 1), in: trimmed),
              let lonRange = Range(match.range(at: 2), in: trimmed),
              let lat = Double(trimmed[latRange]),
              let lon = Double(trimmed[lonRange]) else {
            return nil
        }
        var alt: Double?
        if match.numberOfRanges > 3, let altRange = Range(match.range(at: 3), in: trimmed) {
            alt = Double(trimmed[altRange])
        }
        return GeoCoordinate(latitude: lat, longitude: lon, altitude: alt)
    }

    private static func combineCamera(make: String?, model: String?) -> String? {
        switch (make, model) {
        case let (mk?, md?):
            if md.localizedCaseInsensitiveContains(mk) {
                return md
            }
            return "\(mk) \(md)"
        case let (mk?, nil):
            return mk
        case let (nil, md?):
            return md
        case (nil, nil):
            return nil
        }
    }

    private static func stringValue(_ value: Any?) -> String? {
        guard let str = value as? String else { return nil }
        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func stringifyMetadataValue(_ value: Any) -> String? {
        if let str = value as? String {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { return nil }
            return trimmed.count > 260 ? String(trimmed.prefix(260)) + "…" : trimmed
        }
        if let num = value as? NSNumber {
            return num.stringValue
        }
        if let arr = value as? [Any] {
            let joined = arr.compactMap { stringifyMetadataValue($0) }.joined(separator: ", ")
            return joined.isEmpty ? nil : (joined.count > 260 ? String(joined.prefix(260)) + "…" : joined)
        }
        return nil
    }

    private static func makeImageThumbnail(source: CGImageSource, maxPixelSize: Int) -> NSImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }

    private static func makeVideoThumbnail(asset: AVAsset) async -> NSImage? {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 160, height: 160)
        do {
            let (cgImage, _) = try await generator.image(at: .zero)
            return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        } catch {
            return nil
        }
    }

    private static func formatName(forUTI uti: String, fallbackExt: String) -> String {
        switch uti {
        case UTType.heic.identifier: return "HEIC"
        case UTType.heif.identifier: return "HEIF"
        case UTType.jpeg.identifier: return "JPEG"
        case UTType.png.identifier: return "PNG"
        case UTType.webP.identifier: return "WebP"
        case UTType.tiff.identifier: return "TIFF"
        case UTType.gif.identifier: return "GIF"
        case UTType.bmp.identifier: return "BMP"
        case "public.avif": return "AVIF"
        default:
            return fallbackExt.isEmpty ? "IMAGE" : fallbackExt.uppercased()
        }
    }

    private static func formatAspectRatio(width: Int, height: Int) -> String {
        guard width > 0, height > 0 else { return "" }
        let ratio = Double(width) / Double(height)

        let standardRatios: [(String, Double)] = [
            ("1:1", 1.0),
            ("4:3", 4.0 / 3.0),
            ("3:4", 3.0 / 4.0),
            ("3:2", 3.0 / 2.0),
            ("2:3", 2.0 / 3.0),
            ("16:9", 16.0 / 9.0),
            ("9:16", 9.0 / 16.0),
            ("16:10", 16.0 / 10.0),
            ("10:16", 10.0 / 16.0),
            ("5:4", 5.0 / 4.0),
            ("4:5", 4.0 / 5.0),
            ("21:9", 21.0 / 9.0),
            ("9:21", 9.0 / 21.0),
            ("2:1", 2.0),
            ("1:2", 0.5)
        ]

        for (label, target) in standardRatios {
            if abs(ratio - target) / target <= 0.015 {
                return label
            }
        }

        let divisor = gcd(width, height)
        let rw = width / divisor
        let rh = height / divisor
        if rw <= 24 && rh <= 24 {
            return "\(rw):\(rh)"
        }

        if ratio >= 1.0 {
            return String(format: "%.2f:1", ratio)
        } else {
            return String(format: "1:%.2f", 1.0 / ratio)
        }
    }

    private static func gcd(_ a: Int, _ b: Int) -> Int {
        var x = abs(a)
        var y = abs(b)
        while y != 0 {
            let t = x % y
            x = y
            y = t
        }
        return max(x, 1)
    }

    private static func extractImageColorInfo(from props: [CFString: Any]) -> String? {
        let rawModel = (props[kCGImagePropertyColorModel] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasAlpha = (props[kCGImagePropertyHasAlpha] as? Bool) == true
        let depth = props[kCGImagePropertyDepth] as? Int
        let rawProfile = (props[kCGImagePropertyProfileName] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

        var modelPart: String?
        if let rawModel, !rawModel.isEmpty {
            if rawModel == "RGB" && hasAlpha {
                modelPart = "RGBA"
            } else {
                modelPart = rawModel
            }
        }

        if let depth, depth > 8, let existing = modelPart {
            modelPart = "\(existing) \(depth)-bit"
        } else if let depth, depth > 8 {
            modelPart = "\(depth)-bit"
        }

        let profilePart = cleanColorProfileName(rawProfile)

        switch (modelPart, profilePart) {
        case let (m?, p?) where !p.localizedCaseInsensitiveContains(m):
            return "\(m) · \(p)"
        case let (m?, _):
            return m
        case let (nil, p?):
            return p
        case (nil, nil):
            return nil
        }
    }

    private static func cleanColorProfileName(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        let lowered = raw.lowercased()
        if lowered.contains("display p3") { return "Display P3" }
        if lowered.contains("srgb") { return "sRGB" }
        if lowered.contains("adobe rgb") { return "Adobe RGB" }
        if lowered.contains("prophoto") { return "ProPhoto RGB" }
        if lowered.contains("rec. 2020") || lowered.contains("rec2020") || lowered.contains("itur_2020") { return "Rec.2020" }
        if lowered.contains("generic cmyk") { return "Generic CMYK" }
        if lowered.contains("generic gray") { return "Gray" }
        return raw
    }

    private static func extractVideoColorInfo(from desc: CMFormatDescription) -> String? {
        let subType = CMFormatDescriptionGetMediaSubType(desc)
        let codec: String? = switch subType {
        case kCMVideoCodecType_H264: "H.264"
        case kCMVideoCodecType_HEVC: "HEVC"
        case kCMVideoCodecType_AppleProRes422, kCMVideoCodecType_AppleProRes422HQ,
             kCMVideoCodecType_AppleProRes422LT, kCMVideoCodecType_AppleProRes422Proxy,
             kCMVideoCodecType_AppleProRes4444, kCMVideoCodecType_AppleProRes4444XQ:
            "ProRes"
        case kCMVideoCodecType_AV1: "AV1"
        default: nil
        }

        var colorSpace: String?
        if let ext = CMFormatDescriptionGetExtensions(desc) as? [CFString: Any],
           let primaries = ext[kCMFormatDescriptionExtension_ColorPrimaries] as? String {
            if primaries.contains("2020") {
                colorSpace = "Rec.2020"
            } else if primaries.contains("P3") {
                colorSpace = "Display P3"
            } else if primaries.contains("709") {
                colorSpace = "Rec.709"
            } else if primaries.contains("601") {
                colorSpace = "Rec.601"
            }
        }

        let parts = [codec, colorSpace].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private static func formatDuration(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        let mins = total / 60
        let secs = total % 60
        return String(format: "%d:%02d", mins, secs)
    }

    private static func fileSizeBytes(for url: URL) -> Int64 {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attrs?[.size] as? NSNumber)?.int64Value ?? 0
    }

    private static func deduplicate(_ tags: [MetadataTag]) -> [MetadataTag] {
        var seen = Set<String>()
        var result: [MetadataTag] = []
        for tag in tags {
            if seen.insert(tag.id).inserted {
                result.append(tag)
            }
        }
        return result
    }
}
