import AppKit
import Foundation
import Photos

public enum PhotosLibraryError: LocalizedError {
    case permissionDenied
    case saveFailed(String)

    public var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "Photos access is required to save back to Apple Photos."
        case .saveFailed(let reason):
            return "Could not save to Apple Photos: \(reason)"
        }
    }
}

/// Saves cleaned photos and videos back to Apple Photos as brand-new assets (never overwriting originals).
public enum PhotosLibrarySaver {
    /// Proactively requests Add-Only Photos permission when not yet determined.
    public static func requestAccessIfNeeded() async {
        let current = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        if current == .notDetermined {
            _ = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        }
    }

    public static func saveNewAsset(from fileURL: URL, kind: MediaKind) async throws {
        var status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        if status == .notDetermined {
            status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        }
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

    @MainActor
    public static func openPhotosPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Photos") {
            NSWorkspace.shared.open(url)
        }
    }
}
