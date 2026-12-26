import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum StripMode: Sendable, Equatable {
    case overwrite
    case saveCopy
    case saveToFolder(URL)
}

public struct StripResult: Sendable, Equatable {
    public let outputURL: URL
    public let fellBackToJPEG: Bool
}

public enum MetadataStripError: LocalizedError {
    case unreadableImage
    case unsupportedOverwriteFormat(String)
    case destinationCreationFailed
    case writeFailed
    case videoExportFailed(String)

    public var errorDescription: String? {
        switch self {
        case .unreadableImage:
            return "Could not decode image data."
        case .unsupportedOverwriteFormat(let format):
            return "\(format) cannot be overwritten directly. Use Save Copy to export as JPEG."
        case .destinationCreationFailed:
            return "Could not create output image file."
        case .writeFailed:
            return "Failed to write cleaned file."
        case .videoExportFailed(let reason):
            return "Video cleaning failed: \(reason)"
        }
    }
}

public enum MetadataStripper {
    public static func strip(url: URL, kind: MediaKind, mode: StripMode) async throws -> StripResult {
        switch kind {
        case .image:
            return try stripImage(url: url, mode: mode)
        case .video:
            return try await stripVideo(url: url, mode: mode)
        }
    }

    // MARK: - Image Stripping

    private static func stripImage(url: URL, mode: StripMode) throws -> StripResult {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let rawCGImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw MetadataStripError.unreadableImage
        }

        let props = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]) ?? [:]
        let orientationRaw = (props[kCGImagePropertyOrientation] as? UInt32) ?? 1
        let orientedImage = bakeOrientationIfNeeded(rawCGImage, orientationRaw: orientationRaw)

        let sourceUTI = (CGImageSourceGetType(source) as String?) ?? UTType.jpeg.identifier
        let canWriteOriginal = MetadataInspector.writableImageUTIs.contains(sourceUTI)

        let targetUTI: String
        let fellBackToJPEG: Bool
        if canWriteOriginal {
            targetUTI = sourceUTI
            fellBackToJPEG = false
        } else {
            if mode == .overwrite {
                let ext = url.pathExtension.uppercased()
                throw MetadataStripError.unsupportedOverwriteFormat(ext.isEmpty ? "This format" : ext)
            }
            targetUTI = UTType.jpeg.identifier
            fellBackToJPEG = true
        }

        let targetExt = fellBackToJPEG ? "jpg" : url.pathExtension
        let finalURL: URL
        let writeURL: URL

        switch mode {
        case .overwrite:
            finalURL = url
            writeURL = makeTempURL(nextTo: url, extension: targetExt)
        case .saveCopy:
            finalURL = makeCleanCopyURL(for: url, in: url.deletingLastPathComponent(), extension: targetExt)
            writeURL = finalURL
        case .saveToFolder(let folderURL):
            finalURL = makeCleanCopyURL(for: url, in: folderURL, extension: targetExt)
            writeURL = finalURL
        }

        guard let destination = CGImageDestinationCreateWithURL(writeURL as CFURL, targetUTI as CFString, 1, nil) else {
            throw MetadataStripError.destinationCreationFailed
        }

        // Write ONLY pixel data + quality (no EXIF, TIFF, GPS, IPTC, XMP, C2PA, or PNG text chunks).
        var imageOptions: [CFString: Any] = [:]
        if isLossyUTI(targetUTI) {
            imageOptions[kCGImageDestinationLossyCompressionQuality] = 0.95
        }
        CGImageDestinationAddImage(destination, orientedImage, imageOptions as CFDictionary)

        guard CGImageDestinationFinalize(destination) else {
            if mode == .overwrite {
                try? FileManager.default.removeItem(at: writeURL)
            }
            throw MetadataStripError.writeFailed
        }

        if mode == .overwrite {
            _ = try FileManager.default.replaceItemAt(finalURL, withItemAt: writeURL)
        }

        return StripResult(outputURL: finalURL, fellBackToJPEG: fellBackToJPEG)
    }

    /// Bakes EXIF orientation into pixel coordinates so the cleaned image displays upright with ZERO EXIF tags.
    private static func bakeOrientationIfNeeded(_ image: CGImage, orientationRaw: UInt32) -> CGImage {
        guard orientationRaw != 1,
              let orientation = CGImagePropertyOrientation(rawValue: orientationRaw) else {
            return image
        }

        let width = image.width
        let height = image.height
        let swapAxes: Bool = switch orientation {
        case .left, .leftMirrored, .right, .rightMirrored: true
        default: false
        }

        let outW = swapAxes ? height : width
        let outH = swapAxes ? width : height
        let colorSpace = image.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue

        guard let ctx = CGContext(
            data: nil,
            width: outW,
            height: outH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return image
        }

        let w = CGFloat(width)
        let h = CGFloat(height)
        switch orientation {
        case .up:
            break
        case .upMirrored:
            ctx.translateBy(x: w, y: 0)
            ctx.scaleBy(x: -1, y: 1)
        case .down:
            ctx.translateBy(x: w, y: h)
            ctx.rotate(by: .pi)
        case .downMirrored:
            ctx.translateBy(x: 0, y: h)
            ctx.scaleBy(x: 1, y: -1)
        case .leftMirrored:
            ctx.translateBy(x: h, y: w)
            ctx.rotate(by: -.pi / 2)
            ctx.scaleBy(x: -1, y: 1)
        case .right:
            ctx.translateBy(x: 0, y: w)
            ctx.rotate(by: -.pi / 2)
        case .rightMirrored:
            ctx.rotate(by: .pi / 2)
            ctx.scaleBy(x: -1, y: 1)
        case .left:
            ctx.translateBy(x: h, y: 0)
            ctx.rotate(by: .pi / 2)
        }

        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage() ?? image
    }

    // MARK: - Video Stripping (Lossless Passthrough Remux)

    private static func stripVideo(url: URL, mode: StripMode) async throws -> StripResult {
        let ext = url.pathExtension.lowercased()
        let fileType: AVFileType = switch ext {
        case "mov": .mov
        case "m4v": .m4v
        default: .mp4
        }

        let finalURL: URL
        let writeURL: URL
        switch mode {
        case .overwrite:
            finalURL = url
            writeURL = makeTempURL(nextTo: url, extension: ext.isEmpty ? "mp4" : ext)
        case .saveCopy:
            finalURL = makeCleanCopyURL(for: url, in: url.deletingLastPathComponent(), extension: ext.isEmpty ? "mp4" : ext)
            writeURL = finalURL
        case .saveToFolder(let folderURL):
            finalURL = makeCleanCopyURL(for: url, in: folderURL, extension: ext.isEmpty ? "mp4" : ext)
            writeURL = finalURL
        }

        try? FileManager.default.removeItem(at: writeURL)

        let asset = AVURLAsset(url: url)
        do {
            try await remuxVideoWithoutMetadata(asset: asset, outputURL: writeURL, fileType: fileType)
        } catch {
            try? FileManager.default.removeItem(at: writeURL)
            throw MetadataStripError.videoExportFailed(error.localizedDescription)
        }

        if mode == .overwrite {
            _ = try FileManager.default.replaceItemAt(finalURL, withItemAt: writeURL)
        }

        return StripResult(outputURL: finalURL, fellBackToJPEG: false)
    }

    /// Remuxes compressed video & audio tracks into a brand-new container with zero container/track metadata.
    private static func remuxVideoWithoutMetadata(asset: AVURLAsset, outputURL: URL, fileType: AVFileType) async throws {
        let reader = try AVAssetReader(asset: asset)
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: fileType)
        writer.metadata = []
        writer.shouldOptimizeForNetworkUse = true

        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let selectedTracks = videoTracks + audioTracks

        guard !selectedTracks.isEmpty else {
            throw MetadataStripError.videoExportFailed("No audio or video tracks found.")
        }

        struct TrackPipe {
            let output: AVAssetReaderTrackOutput
            let input: AVAssetWriterInput
        }

        var pipes: [TrackPipe] = []
        for track in selectedTracks {
            let formatDescriptions = try await track.load(.formatDescriptions)
            let mediaType = track.mediaType

            let readerOutput = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            readerOutput.alwaysCopiesSampleData = false
            guard reader.canAdd(readerOutput) else { continue }
            reader.add(readerOutput)

            let writerInput = AVAssetWriterInput(
                mediaType: mediaType,
                outputSettings: nil,
                sourceFormatHint: formatDescriptions.first
            )
            writerInput.expectsMediaDataInRealTime = false
            writerInput.metadata = []
            if mediaType == .video {
                writerInput.transform = try await track.load(.preferredTransform)
            }
            guard writer.canAdd(writerInput) else { continue }
            writer.add(writerInput)

            pipes.append(TrackPipe(output: readerOutput, input: writerInput))
        }

        guard !pipes.isEmpty else {
            throw MetadataStripError.videoExportFailed("Could not configure passthrough tracks.")
        }

        guard reader.startReading() else {
            throw reader.error ?? MetadataStripError.videoExportFailed("Reader failed to start.")
        }
        guard writer.startWriting() else {
            throw writer.error ?? MetadataStripError.videoExportFailed("Writer failed to start.")
        }
        writer.startSession(atSourceTime: .zero)

        for pipe in pipes {
            while let sampleBuffer = pipe.output.copyNextSampleBuffer() {
                while !pipe.input.isReadyForMoreMediaData {
                    try await Task.sleep(nanoseconds: 5_000_000)
                }
                if !pipe.input.append(sampleBuffer) {
                    throw writer.error ?? MetadataStripError.videoExportFailed("Failed appending sample buffer.")
                }
            }
            pipe.input.markAsFinished()
        }

        await writer.finishWriting()
        if writer.status != .completed {
            throw writer.error ?? MetadataStripError.videoExportFailed("Writer ended with status \(writer.status.rawValue).")
        }
    }

    // MARK: - Path Helpers

    public static func makeCleanCopyURL(for url: URL, in directory: URL? = nil, extension targetExt: String) -> URL {
        let dir = directory ?? url.deletingLastPathComponent()
        let stem = url.deletingPathExtension().lastPathComponent
        let ext = targetExt.isEmpty ? "jpg" : targetExt
        let fm = FileManager.default

        let first = dir.appendingPathComponent("\(stem)-clean.\(ext)")
        if !fm.fileExists(atPath: first.path) {
            return first
        }
        var counter = 2
        while true {
            let candidate = dir.appendingPathComponent("\(stem)-clean-\(counter).\(ext)")
            if !fm.fileExists(atPath: candidate.path) {
                return candidate
            }
            counter += 1
        }
    }

    private static func makeTempURL(nextTo url: URL, extension ext: String) -> URL {
        let dir = url.deletingLastPathComponent()
        let name = ".metastrip-\(UUID().uuidString).\(ext.isEmpty ? "tmp" : ext)"
        return dir.appendingPathComponent(name)
    }

    private static func isLossyUTI(_ uti: String) -> Bool {
        uti == UTType.jpeg.identifier || uti == UTType.heic.identifier || uti == UTType.heif.identifier || uti == "public.avif"
    }
}
