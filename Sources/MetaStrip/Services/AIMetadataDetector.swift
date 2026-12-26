import Compression
import Foundation

/// Detects AI-generator metadata across PNG text chunks, C2PA/JUMBF manifests,
/// IPTC/XMP DigitalSourceType, and EXIF/QuickTime software/comment tags.
public enum AIMetadataDetector {
    private struct Signature {
        let pattern: String
        let label: String
    }

    private static let knownGenerators: [Signature] = [
        Signature(pattern: "openai", label: "OpenAI"),
        Signature(pattern: "chatgpt", label: "ChatGPT"),
        Signature(pattern: "dall-e", label: "DALL-E"),
        Signature(pattern: "dall·e", label: "DALL-E"),
        Signature(pattern: "sora", label: "OpenAI Sora"),
        Signature(pattern: "midjourney", label: "Midjourney"),
        Signature(pattern: "google ai", label: "Google AI"),
        Signature(pattern: "made with google ai", label: "Google AI"),
        Signature(pattern: "imagen", label: "Google Imagen"),
        Signature(pattern: "gemini", label: "Google Gemini"),
        Signature(pattern: "veo", label: "Google Veo"),
        Signature(pattern: "synthid", label: "Google SynthID"),
        Signature(pattern: "adobe firefly", label: "Adobe Firefly"),
        Signature(pattern: "firefly", label: "Adobe Firefly"),
        Signature(pattern: "comfyui", label: "ComfyUI"),
        Signature(pattern: "automatic1111", label: "Automatic1111"),
        Signature(pattern: "stable diffusion", label: "Stable Diffusion"),
        Signature(pattern: "stability ai", label: "Stability AI"),
        Signature(pattern: "invokeai", label: "InvokeAI"),
        Signature(pattern: "novelai", label: "NovelAI"),
        Signature(pattern: "swarmui", label: "SwarmUI"),
        Signature(pattern: "black forest labs", label: "Black Forest Labs (Flux)"),
        Signature(pattern: "ideogram", label: "Ideogram"),
        Signature(pattern: "recraft", label: "Recraft"),
        Signature(pattern: "leonardo.ai", label: "Leonardo.Ai"),
        Signature(pattern: "runway", label: "Runway"),
        Signature(pattern: "kling", label: "Kling AI"),
        Signature(pattern: "luma dream machine", label: "Luma Dream Machine"),
        Signature(pattern: "pika", label: "Pika"),
        Signature(pattern: "meta ai", label: "Meta AI"),
        Signature(pattern: "grok", label: "xAI Grok"),
        Signature(pattern: "bing image creator", label: "Bing Image Creator"),
        Signature(pattern: "microsoft designer", label: "Microsoft Designer"),
        Signature(pattern: "trainedalgorithmicmedia", label: "Trained Algorithmic Media (AI)"),
        Signature(pattern: "compositewithtrainedalgorithmicmedia", label: "AI Composite Media"),
        Signature(pattern: "algorithmicmedia", label: "Algorithmic Media (AI)"),
        Signature(pattern: "ai generated", label: "AI Generated"),
        Signature(pattern: "ai-generated", label: "AI Generated")
    ]

    /// Keys in PNG chunks / XMP / EXIF that almost exclusively hold AI generation parameters.
    private static let aiSpecificKeys: Set<String> = [
        "parameters",
        "prompt",
        "workflow",
        "invokeai_metadata",
        "sui_image_params",
        "sd-metadata",
        "digitalsourcetype",
        "c2pa"
    ]

    public static func matchKnownGenerator(in text: String) -> String? {
        let lowered = text.lowercased()
        for sig in knownGenerators {
            if lowered.contains(sig.pattern) {
                return sig.label
            }
        }
        return nil
    }

    public static func isAISpecificKey(_ key: String) -> Bool {
        let normalized = key.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if aiSpecificKeys.contains(normalized) {
            return true
        }
        if normalized.hasSuffix(":digitalsourcetype") || normalized.contains("digitalsourcetype") {
            return true
        }
        if normalized.contains("c2pa") || normalized.contains("ai_generative") {
            return true
        }
        return false
    }

    /// Scans raw file bytes for PNG text chunks (`tEXt`, `iTXt`, `zTXt`, `caBX`) and C2PA/JUMBF manifests.
    public static func scanBinaryMetadata(at url: URL) -> [MetadataTag] {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }

        let fileSize = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        guard fileSize > 12 else { return [] }

        var tags: [MetadataTag] = []

        // Read header + up to 2 MB for images, or first 512 KB + last 512 KB for large files (e.g. videos)
        let headSize = min(fileSize, 2 * 1024 * 1024)
        let headData = (try? handle.read(upToCount: headSize)) ?? Data()

        // 1. PNG chunk parser (tEXt, iTXt, zTXt, caBX)
        if isPNG(headData) {
            // For PNG, scan the entire file if <= 25 MB (some ComfyUI workflows are after IDAT)
            let pngData: Data
            if fileSize <= 25 * 1024 * 1024 && fileSize > headSize {
                try? handle.seek(toOffset: 0)
                pngData = (try? handle.readToEnd()) ?? headData
            } else {
                pngData = headData
            }
            tags.append(contentsOf: parsePNGChunks(pngData))
        }

        // 2. C2PA / JUMBF manifest detection (JPEG APP11, PNG caBX, WebP C2PA, HEIC/AVIF/MP4/MOV jumb)
        var scanRegions = [headData]
        if fileSize > headSize {
            let tailSize = min(fileSize - headSize, 512 * 1024)
            try? handle.seek(toOffset: UInt64(fileSize - tailSize))
            if let tailData = try? handle.read(upToCount: tailSize) {
                scanRegions.append(tailData)
            }
        }

        if let c2paTag = detectC2PA(in: scanRegions) {
            tags.append(c2paTag)
        }

        return tags
    }

    private static func isPNG(_ data: Data) -> Bool {
        let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        guard data.count >= 8 else { return false }
        return data.prefix(8).elementsEqual(signature)
    }

    private static func parsePNGChunks(_ data: Data) -> [MetadataTag] {
        var tags: [MetadataTag] = []
        var offset = 8
        let total = data.count

        while offset + 12 <= total {
            let length = Int(readUInt32BE(data, at: offset))
            let typeData = data.subdata(in: (offset + 4)..<(offset + 8))
            let chunkType = String(data: typeData, encoding: .ascii) ?? ""
            let payloadStart = offset + 8
            let payloadEnd = payloadStart + length

            guard length >= 0, payloadEnd + 4 <= total else { break }

            switch chunkType {
            case "tEXt":
                let payload = data.subdata(in: payloadStart..<payloadEnd)
                if let (key, value) = parsePNGtEXt(payload) {
                    tags.append(classifyPNGTag(key: key, value: value))
                }
            case "iTXt":
                let payload = data.subdata(in: payloadStart..<payloadEnd)
                if let (key, value) = parsePNGiTXt(payload) {
                    tags.append(classifyPNGTag(key: key, value: value))
                }
            case "zTXt":
                let payload = data.subdata(in: payloadStart..<payloadEnd)
                if let (key, value) = parsePNGzTXt(payload) {
                    tags.append(classifyPNGTag(key: key, value: value))
                }
            case "caBX":
                tags.append(MetadataTag(
                    category: .aiGenerator,
                    source: "C2PA",
                    key: "PNG caBX",
                    value: "C2PA Content Credentials manifest present"
                ))
            default:
                break
            }

            if chunkType == "IEND" { break }
            offset = payloadEnd + 4
        }

        return tags
    }

    private static func classifyPNGTag(key: String, value: String) -> MetadataTag {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let preview = trimmed.count > 260 ? String(trimmed.prefix(260)) + "…" : trimmed

        if isAISpecificKey(key) || matchKnownGenerator(in: trimmed) != nil || looksLikeStableDiffusionParameters(trimmed) {
            return MetadataTag(category: .aiGenerator, source: "PNG", key: key, value: preview)
        }
        if key.lowercased().contains("software") || key.lowercased().contains("creator") {
            return MetadataTag(category: .software, source: "PNG", key: key, value: preview)
        }
        return MetadataTag(category: .other, source: "PNG", key: key, value: preview)
    }

    private static func looksLikeStableDiffusionParameters(_ text: String) -> Bool {
        let lowered = text.lowercased()
        return (lowered.contains("steps:") && lowered.contains("sampler:"))
            || (lowered.contains("cfg scale:") && lowered.contains("seed:"))
            || (lowered.contains("\"class_type\"") && lowered.contains("\"inputs\""))
    }

    private static func parsePNGtEXt(_ payload: Data) -> (String, String)? {
        guard let nulIdx = payload.firstIndex(of: 0) else { return nil }
        let keyData = payload[payload.startIndex..<nulIdx]
        let valStart = payload.index(after: nulIdx)
        let valData = payload[valStart..<payload.endIndex]
        guard let key = String(data: keyData, encoding: .isoLatin1), !key.isEmpty else { return nil }
        let value = String(data: valData, encoding: .utf8) ?? String(data: valData, encoding: .isoLatin1) ?? ""
        return (key, value)
    }

    private static func parsePNGzTXt(_ payload: Data) -> (String, String)? {
        guard let nulIdx = payload.firstIndex(of: 0) else { return nil }
        let keyData = payload[payload.startIndex..<nulIdx]
        let compMethodIdx = payload.index(after: nulIdx)
        guard compMethodIdx < payload.endIndex, payload[compMethodIdx] == 0 else { return nil }
        let compStart = payload.index(after: compMethodIdx)
        guard compStart < payload.endIndex else { return nil }
        guard let key = String(data: keyData, encoding: .isoLatin1), !key.isEmpty else { return nil }
        let compressed = Data(payload[compStart..<payload.endIndex])
        guard let decompressed = inflateZlib(compressed),
              let value = String(data: decompressed, encoding: .utf8) ?? String(data: decompressed, encoding: .isoLatin1) else {
            return (key, "(compressed PNG text chunk)")
        }
        return (key, value)
    }

    private static func parsePNGiTXt(_ payload: Data) -> (String, String)? {
        guard let nul1 = payload.firstIndex(of: 0) else { return nil }
        let keyData = payload[payload.startIndex..<nul1]
        guard let key = String(data: keyData, encoding: .isoLatin1), !key.isEmpty else { return nil }

        let flagIdx = payload.index(after: nul1)
        let methodIdx = payload.index(flagIdx, offsetBy: 1, limitedBy: payload.endIndex)
        guard let methodIdx, methodIdx < payload.endIndex else { return nil }
        let isCompressed = payload[flagIdx] == 1

        let langStart = payload.index(after: methodIdx)
        guard langStart < payload.endIndex,
              let nul2 = payload[langStart..<payload.endIndex].firstIndex(of: 0) else { return nil }
        let transStart = payload.index(after: nul2)
        guard transStart < payload.endIndex,
              let nul3 = payload[transStart..<payload.endIndex].firstIndex(of: 0) else { return nil }
        let textStart = payload.index(after: nul3)
        guard textStart <= payload.endIndex else { return nil }

        let rawText = Data(payload[textStart..<payload.endIndex])
        if isCompressed {
            if let decompressed = inflateZlib(rawText),
               let value = String(data: decompressed, encoding: .utf8) {
                return (key, value)
            }
            return (key, "(compressed iTXt chunk)")
        } else {
            let value = String(data: rawText, encoding: .utf8) ?? String(data: rawText, encoding: .isoLatin1) ?? ""
            return (key, value)
        }
    }

    private static func inflateZlib(_ data: Data) -> Data? {
        // Zlib stream has 2-byte header; strip it for raw COMPRESSION_ZLIB (RFC 1951 deflate)
        guard data.count > 2 else { return nil }
        let rawDeflate = data.dropFirst(2)
        let bufferSize = min(max(data.count * 8, 4096), 4 * 1024 * 1024)
        let destination = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer { destination.deallocate() }

        let decodedCount = rawDeflate.withUnsafeBytes { srcPtr -> Int in
            guard let base = srcPtr.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return 0 }
            return compression_decode_buffer(destination, bufferSize, base, rawDeflate.count, nil, COMPRESSION_ZLIB)
        }
        guard decodedCount > 0 else { return nil }
        return Data(bytes: destination, count: decodedCount)
    }

    private static func detectC2PA(in regions: [Data]) -> MetadataTag? {
        let c2paMarkers = [
            Data("c2pa".utf8),
            Data("c2pa.actions".utf8),
            Data("trainedAlgorithmicMedia".utf8)
        ]

        for region in regions {
            for marker in c2paMarkers {
                if let range = region.range(of: marker) {
                    // Extract a small readable window around the marker to identify the generator
                    let windowStart = max(region.startIndex, range.lowerBound - 512)
                    let windowEnd = min(region.endIndex, range.upperBound + 2048)
                    let slice = region[windowStart..<windowEnd]
                    let ascii = extractPrintableASCII(from: slice)
                    if let matched = matchKnownGenerator(in: ascii) {
                        return MetadataTag(
                            category: .aiGenerator,
                            source: "C2PA",
                            key: "Content Credentials",
                            value: "\(matched) (C2PA manifest)"
                        )
                    }
                    return MetadataTag(
                        category: .aiGenerator,
                        source: "C2PA",
                        key: "Content Credentials",
                        value: "C2PA / JUMBF provenance manifest detected"
                    )
                }
            }
        }
        return nil
    }

    private static func extractPrintableASCII(from data: Data) -> String {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(data.count)
        for byte in data {
            if byte >= 32 && byte <= 126 {
                bytes.append(byte)
            } else {
                bytes.append(32)
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func readUInt32BE(_ data: Data, at offset: Int) -> UInt32 {
        let b0 = UInt32(data[offset]) << 24
        let b1 = UInt32(data[offset + 1]) << 16
        let b2 = UInt32(data[offset + 2]) << 8
        let b3 = UInt32(data[offset + 3])
        return b0 | b1 | b2 | b3
    }
}
