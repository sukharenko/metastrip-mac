import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import MetaStrip

final class MetadataEngineTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MetaStripTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    func testJPEGInspectAndStripCopyAndOverwrite() async throws {
        let jpegURL = tempDir.appendingPathComponent("sample.jpg")
        try writeSyntheticImage(
            to: jpegURL,
            uti: UTType.jpeg.identifier,
            width: 80,
            height: 60,
            properties: [
                kCGImagePropertyTIFFDictionary: [
                    kCGImagePropertyTIFFMake: "Apple",
                    kCGImagePropertyTIFFModel: "iPhone 16 Pro",
                    kCGImagePropertyTIFFSoftware: "Midjourney v6.1"
                ],
                kCGImagePropertyGPSDictionary: [
                    kCGImagePropertyGPSLatitude: 37.7749,
                    kCGImagePropertyGPSLatitudeRef: "N",
                    kCGImagePropertyGPSLongitude: 122.4194,
                    kCGImagePropertyGPSLongitudeRef: "W"
                ]
            ]
        )

        let rawInspected = await MetadataInspector.inspect(url: jpegURL)
        let inspected = try XCTUnwrap(rawInspected)
        XCTAssertEqual(inspected.kind, .image)
        XCTAssertEqual(inspected.formatLabel, "JPEG")
        XCTAssertEqual(inspected.dimensionsLabel, "80 × 60")
        XCTAssertEqual(inspected.aspectRatioLabel, "4:3")
        XCTAssertTrue(inspected.colorInfoLabel?.contains("RGB") == true)
        XCTAssertTrue(inspected.report.hasAIMetadata)
        XCTAssertTrue(inspected.report.aiSummary?.contains("Midjourney") == true)
        XCTAssertTrue(inspected.report.hasLocationMetadata)
        XCTAssertEqual(inspected.report.cameraSummary, "Apple iPhone 16 Pro")

        // 1. Save Copy (-clean)
        let copyResult = try await MetadataStripper.strip(url: jpegURL, kind: .image, mode: .saveCopy)
        XCTAssertEqual(copyResult.outputURL.lastPathComponent, "sample-clean.jpg")
        XCTAssertFalse(copyResult.fellBackToJPEG)

        let rawCleanedCopy = await MetadataInspector.inspect(url: copyResult.outputURL)
        let cleanedCopy = try XCTUnwrap(rawCleanedCopy)
        XCTAssertFalse(cleanedCopy.report.hasAIMetadata)
        XCTAssertFalse(cleanedCopy.report.hasLocationMetadata)
        XCTAssertNil(cleanedCopy.report.cameraSummary)
        XCTAssertNil(cleanedCopy.report.softwareSummary)

        // 2. Collision-safe second copy (-clean-2)
        let copyResult2 = try await MetadataStripper.strip(url: jpegURL, kind: .image, mode: .saveCopy)
        XCTAssertEqual(copyResult2.outputURL.lastPathComponent, "sample-clean-2.jpg")

        // 3. Overwrite in place
        let overwriteResult = try await MetadataStripper.strip(url: jpegURL, kind: .image, mode: .overwrite)
        XCTAssertEqual(overwriteResult.outputURL, jpegURL)
        let rawCleanedOriginal = await MetadataInspector.inspect(url: jpegURL)
        let cleanedOriginal = try XCTUnwrap(rawCleanedOriginal)
        XCTAssertFalse(cleanedOriginal.report.hasAIMetadata)
        XCTAssertFalse(cleanedOriginal.report.hasLocationMetadata)
        XCTAssertNil(cleanedOriginal.report.cameraSummary)
    }

    func testHEICStripsMetadataAndBakesOrientation() async throws {
        let heicURL = tempDir.appendingPathComponent("portrait.heic")
        try writeSyntheticImage(
            to: heicURL,
            uti: UTType.heic.identifier,
            width: 120,
            height: 60,
            properties: [
                kCGImagePropertyOrientation: 6, // .right (90° CW -> should become 60x120 baked)
                kCGImagePropertyTIFFDictionary: [
                    kCGImagePropertyTIFFMake: "Apple",
                    kCGImagePropertyTIFFModel: "iPhone 15"
                ]
            ]
        )

        let result = try await MetadataStripper.strip(url: heicURL, kind: .image, mode: .saveCopy)
        XCTAssertEqual(result.outputURL.pathExtension.lowercased(), "heic")
        let rawCleanedHEIC = await MetadataInspector.inspect(url: result.outputURL)
        let cleaned = try XCTUnwrap(rawCleanedHEIC)
        XCTAssertEqual(cleaned.dimensionsLabel, "60 × 120")
        XCTAssertEqual(cleaned.aspectRatioLabel, "1:2")
        XCTAssertNil(cleaned.report.cameraSummary)
    }

    func testPNGStableDiffusionTextChunkDetectionAndStripping() async throws {
        let pngURL = tempDir.appendingPathComponent("sd_render.png")
        try writeSyntheticImage(to: pngURL, uti: UTType.png.identifier, width: 64, height: 64, properties: [:])
        try injectPNGtEXtChunk(
            into: pngURL,
            keyword: "parameters",
            text: "a glass prism, cinematic lighting\nSteps: 30, Sampler: DPM++ 2M, CFG scale: 7, Seed: 42"
        )

        let rawInspectedPNG = await MetadataInspector.inspect(url: pngURL)
        let inspected = try XCTUnwrap(rawInspectedPNG)
        XCTAssertTrue(inspected.report.hasAIMetadata)
        XCTAssertTrue(inspected.report.aiFindings.contains { $0.source == "PNG" && $0.key == "parameters" })

        let stripped = try await MetadataStripper.strip(url: pngURL, kind: .image, mode: .saveCopy)
        let rawCleaned = await MetadataInspector.inspect(url: stripped.outputURL)
        let cleaned = try XCTUnwrap(rawCleaned)
        XCTAssertFalse(cleaned.report.hasAIMetadata)
        XCTAssertTrue(cleaned.report.allTags.isEmpty, "Unexpected remaining tags: \(cleaned.report.allTags)")
    }

    func testVideoInspectAndLosslessMetadataStrip() async throws {
        let movURL = tempDir.appendingPathComponent("clip.mov")
        try await writeSyntheticVideoWithMetadata(to: movURL)

        let rawInspectedVideo = await MetadataInspector.inspect(url: movURL)
        let inspected = try XCTUnwrap(rawInspectedVideo)
        XCTAssertEqual(inspected.kind, .video)
        XCTAssertTrue(inspected.report.hasAIMetadata)
        XCTAssertTrue(inspected.report.hasLocationMetadata)

        let stripped = try await MetadataStripper.strip(url: movURL, kind: .video, mode: .saveCopy)
        XCTAssertEqual(stripped.outputURL.lastPathComponent, "clip-clean.mov")

        let rawCleaned = await MetadataInspector.inspect(url: stripped.outputURL)
        let cleaned = try XCTUnwrap(rawCleaned)
        XCTAssertFalse(cleaned.report.hasAIMetadata)
        XCTAssertFalse(cleaned.report.hasLocationMetadata)
        XCTAssertTrue(cleaned.report.allTags.isEmpty, "Unexpected remaining tags: \(cleaned.report.allTags)")
    }

    func testSaveToCustomFolderAndPhotosDetection() async throws {
        let jpegURL = tempDir.appendingPathComponent("from_photos.jpg")
        let exportFolder = tempDir.appendingPathComponent("Exports", isDirectory: true)
        try FileManager.default.createDirectory(at: exportFolder, withIntermediateDirectories: true)

        try writeSyntheticImage(
            to: jpegURL,
            uti: UTType.jpeg.identifier,
            width: 100,
            height: 100,
            properties: [
                kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFSoftware: "Google Imagen"]
            ]
        )

        let rawItem = await MetadataInspector.inspect(url: jpegURL, source: .applePhotos)
        let item = try XCTUnwrap(rawItem)
        XCTAssertTrue(item.isFromApplePhotos)
        XCTAssertEqual(item.aspectRatioLabel, "1:1")
        XCTAssertTrue(item.report.hasAIMetadata)

        let result = try await MetadataStripper.strip(url: jpegURL, kind: .image, mode: .saveToFolder(exportFolder))
        XCTAssertEqual(result.outputURL.deletingLastPathComponent().standardizedFileURL, exportFolder.standardizedFileURL)
        XCTAssertEqual(result.outputURL.lastPathComponent, "from_photos-clean.jpg")

        let rawCleaned = await MetadataInspector.inspect(url: result.outputURL)
        let cleaned = try XCTUnwrap(rawCleaned)
        XCTAssertFalse(cleaned.report.hasAIMetadata)

        XCTAssertTrue(DropReceiverNSView.urlLooksLikeApplePhotos(URL(fileURLWithPath: "/var/folders/xx/com.apple.Photos/IMG_0001.heic")))
        XCTAssertFalse(DropReceiverNSView.urlLooksLikeApplePhotos(URL(fileURLWithPath: "/Users/test/Desktop/IMG_0001.heic")))
    }

    // MARK: - Test Fixture Helpers

    private func writeSyntheticImage(
        to url: URL,
        uti: String,
        width: Int,
        height: Int,
        properties: [CFString: Any]
    ) throws {
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = try XCTUnwrap(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(CGColor(colorSpace: cs, components: [0.2, 0.5, 0.8, 1.0])!)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let cgImage = try XCTUnwrap(ctx.makeImage())

        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, uti as CFString, 1, nil))
        CGImageDestinationAddImage(dest, cgImage, properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
    }

    private func injectPNGtEXtChunk(into url: URL, keyword: String, text: String) throws {
        var data = try Data(contentsOf: url)
        let iendMarker = Data([0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44])
        guard let iendRange = data.range(of: iendMarker) else {
            XCTFail("PNG missing IEND")
            return
        }

        var payload = Data(keyword.utf8)
        payload.append(0)
        payload.append(Data(text.utf8))

        var chunk = Data()
        var lengthBE = UInt32(payload.count).bigEndian
        chunk.append(Data(bytes: &lengthBE, count: 4))
        chunk.append(Data("tEXt".utf8))
        chunk.append(payload)
        var dummyCRC: UInt32 = 0
        chunk.append(Data(bytes: &dummyCRC, count: 4))

        data.insert(contentsOf: chunk, at: iendRange.lowerBound)
        try data.write(to: url)
    }

    private func writeSyntheticVideoWithMetadata(to url: URL) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)

        let locItem = AVMutableMetadataItem()
        locItem.identifier = .quickTimeMetadataLocationISO6709
        locItem.value = "+37.7749-122.4194/" as NSString

        let swItem = AVMutableMetadataItem()
        swItem.identifier = .quickTimeMetadataSoftware
        swItem.value = "OpenAI Sora" as NSString

        writer.metadata = [locItem, swItem]

        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 64,
            AVVideoHeightKey: 64
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: 64,
                kCVPixelBufferHeightKey as String: 64
            ]
        )
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)

        var pixelBuffer: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, 64, 64, kCVPixelFormatType_32BGRA, nil, &pixelBuffer)
        let pb = try XCTUnwrap(pixelBuffer)

        for frame in 0..<5 {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            let pts = CMTime(value: CMTimeValue(frame), timescale: 30)
            XCTAssertTrue(adaptor.append(pb, withPresentationTime: pts))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
    }
}
