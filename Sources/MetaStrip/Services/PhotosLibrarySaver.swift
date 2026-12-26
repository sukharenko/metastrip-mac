import Foundation
import Photos

public enum PhotosLibraryError: LocalizedError {
    case permissionDenied
    case saveFailed(String)

    public var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "Photos access denied. Enable Photos access for MetaStrip in System Settings → Privacy & Security → Photos."
        case .saveFailed(let reason):
            return "Could not save to Apple Photos: \(reason)"
        }
    }
}

/// Saves cleaned photos and videos back to Apple Photos as brand-new assets (never overwriting originals).
public enum PhotosLibrarySaver {
    public static func saveNewAsset(from fileURL: URL, kind: MediaKind) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw PhotosLibraryError.permissionDenied
        }

        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                let options = PHAssetResourceCreationOptions()
                options.shouldMoveFile = false
                options.originalFilename = fileURL.lastPathComponent
                let resourceType: PHAssetResourceType = (kind == .video) ? .video : .photo
                request.addResource(with: resourceType, fileURL: fileURL, options: options)
            }
        } catch {
            throw PhotosLibraryError.saveFailed(error.localizedDescription)
        }
    }
}
