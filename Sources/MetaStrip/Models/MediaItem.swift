import AppKit
import Foundation

public enum MediaKind: String, Sendable, Equatable {
    case image
    case video
}

public enum MediaSource: String, Sendable, Equatable {
    case finder
    case applePhotos
}

public enum MetadataCategory: String, Sendable, Equatable, CaseIterable {
    case aiGenerator = "AI Generator"
    case location = "Location"
    case camera = "Camera"
    case software = "Software"
    case dates = "Date & Time"
    case other = "Other"
}

public struct MetadataTag: Identifiable, Hashable, Sendable {
    public let id: String
    public let category: MetadataCategory
    public let source: String
    public let key: String
    public let value: String

    public init(category: MetadataCategory, source: String, key: String, value: String) {
        self.id = "\(source):\(key):\(value.prefix(80))"
        self.category = category
        self.source = source
        self.key = key
        self.value = value
    }
}

public struct GeoCoordinate: Equatable, Sendable {
    public let latitude: Double
    public let longitude: Double
    public let altitude: Double?

    public var formattedString: String {
        let latDir = latitude >= 0 ? "N" : "S"
        let lonDir = longitude >= 0 ? "E" : "W"
        let base = String(format: "%.4f° %@, %.4f° %@", abs(latitude), latDir, abs(longitude), lonDir)
        if let altitude {
            return "\(base) (\(Int(altitude.rounded()))m)"
        }
        return base
    }
}

public struct MediaMetadataReport: Equatable, Sendable {
    public let aiFindings: [MetadataTag]
    public let aiSummary: String?
    public let location: GeoCoordinate?
    public let locationSummary: String?
    public let cameraSummary: String?
    public let softwareSummary: String?
    public let capturedDate: String?
    public let allTags: [MetadataTag]

    public var hasAIMetadata: Bool { !aiFindings.isEmpty }
    public var hasLocationMetadata: Bool { location != nil || locationSummary != nil }
    public var hasAnyMetadata: Bool { !allTags.isEmpty || hasAIMetadata || hasLocationMetadata }

    public static let empty = MediaMetadataReport(
        aiFindings: [],
        aiSummary: nil,
        location: nil,
        locationSummary: nil,
        cameraSummary: nil,
        softwareSummary: nil,
        capturedDate: nil,
        allTags: []
    )
}

public enum ItemActionStatus: Equatable, Sendable {
    case idle
    case processing
    case overwritten
    case savedCopy(URL, fellBackToJPEG: Bool)
    case savedToPhotos
    case photosPermissionDenied
    case failed(String)
}

public struct MediaFileItem: Identifiable {
    public let id: UUID
    public let url: URL
    public let kind: MediaKind
    public let source: MediaSource
    public let formatLabel: String
    public let dimensionsLabel: String?
    public let aspectRatioLabel: String?
    public let colorInfoLabel: String?
    public let fileSizeBytes: Int64
    public let canOverwriteInOriginalFormat: Bool
    public let thumbnail: NSImage?
    public var report: MediaMetadataReport
    public var status: ItemActionStatus

    public init(
        id: UUID = UUID(),
        url: URL,
        kind: MediaKind,
        source: MediaSource = .finder,
        formatLabel: String,
        dimensionsLabel: String?,
        aspectRatioLabel: String? = nil,
        colorInfoLabel: String? = nil,
        fileSizeBytes: Int64,
        canOverwriteInOriginalFormat: Bool,
        thumbnail: NSImage?,
        report: MediaMetadataReport,
        status: ItemActionStatus = .idle
    ) {
        self.id = id
        self.url = url
        self.kind = kind
        self.source = source
        self.formatLabel = formatLabel
        self.dimensionsLabel = dimensionsLabel
        self.aspectRatioLabel = aspectRatioLabel
        self.colorInfoLabel = colorInfoLabel
        self.fileSizeBytes = fileSizeBytes
        self.canOverwriteInOriginalFormat = canOverwriteInOriginalFormat
        self.thumbnail = thumbnail
        self.report = report
        self.status = status
    }

    public var isFromApplePhotos: Bool {
        source == .applePhotos
    }

    public var fileName: String {
        url.lastPathComponent
    }

    public var formattedFileSize: String {
        ByteCountFormatter.string(fromByteCount: fileSizeBytes, countStyle: .file)
    }

    public var basicSpecItems: [String] {
        var parts = [formatLabel]
        if let dimensionsLabel {
            parts.append(dimensionsLabel)
        }
        if let aspectRatioLabel {
            parts.append(aspectRatioLabel)
        }
        if let colorInfoLabel {
            parts.append(colorInfoLabel)
        }
        parts.append(formattedFileSize)
        return parts
    }

    public var subtitle: String {
        basicSpecItems.joined(separator: " · ")
    }
}
