import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
@Observable
public final class MetaStripViewModel {
    public var items: [MediaFileItem] = []
    public var isImporting: Bool = false
    public var isBatchProcessing: Bool = false
    public var bannerMessage: String?

    public init() {}

    public var totalCount: Int { items.count }
    public var aiCount: Int { items.filter { $0.report.hasAIMetadata }.count }
    public var gpsCount: Int { items.filter { $0.report.hasLocationMetadata }.count }
    public var allFromPhotos: Bool { !items.isEmpty && items.allSatisfy { $0.isFromApplePhotos } }
    public var canOverwriteAny: Bool { items.contains { !$0.isFromApplePhotos && $0.canOverwriteInOriginalFormat } }

    public func addURLs(_ rawURLs: [URL], source: MediaSource = .finder) {
        let expanded = expandSupportedFiles(from: rawURLs)
        let existingPaths = Set(items.map { $0.url.standardizedFileURL.path })
        let newURLs = expanded.filter { !existingPaths.contains($0.standardizedFileURL.path) }

        guard !newURLs.isEmpty else {
            if !rawURLs.isEmpty && expanded.isEmpty {
                bannerMessage = "No supported photo or video files found."
            }
            return
        }

        bannerMessage = nil
        isImporting = true

        if source == .applePhotos {
            Task {
                await PhotosLibrarySaver.requestAccessIfNeeded()
            }
        }

        Task {
            var loaded: [MediaFileItem] = []
            for url in newURLs {
                if let item = await MetadataInspector.inspect(url: url, source: source) {
                    loaded.append(item)
                }
            }
            self.items.append(contentsOf: loaded)
            self.isImporting = false
        }
    }

    public func presentOpenPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.image, .movie]
        panel.prompt = "Add"
        panel.message = "Choose photos, videos, or folders to inspect and strip metadata."

        if panel.runModal() == .OK {
            addURLs(panel.urls)
        }
    }

    public func removeItem(id: UUID) {
        items.removeAll { $0.id == id }
    }

    public func clearList() {
        items.removeAll()
        bannerMessage = nil
    }

    public func stripItem(id: UUID, mode: StripMode) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        let item = items[idx]
        items[idx].status = .processing

        Task {
            do {
                let result = try await MetadataStripper.strip(url: item.url, kind: item.kind, mode: mode)
                guard let updatedIdx = self.items.firstIndex(where: { $0.id == id }) else { return }
                switch mode {
                case .overwrite:
                    if let refreshed = await MetadataInspector.inspect(url: result.outputURL) {
                        var updated = refreshed
                        updated.status = .overwritten
                        self.items[updatedIdx] = updated
                    } else {
                        self.items[updatedIdx].report = .empty
                        self.items[updatedIdx].status = .overwritten
                    }
                case .saveCopy, .saveToFolder:
                    self.items[updatedIdx].status = .savedCopy(result.outputURL, fellBackToJPEG: result.fellBackToJPEG)
                }
            } catch PhotosLibraryError.permissionDenied {
                if let updatedIdx = self.items.firstIndex(where: { $0.id == id }) {
                    self.items[updatedIdx].status = .photosPermissionDenied
                }
            } catch {
                if let updatedIdx = self.items.firstIndex(where: { $0.id == id }) {
                    self.items[updatedIdx].status = .failed(error.localizedDescription)
                }
            }
        }
    }

    public func saveItemBackToPhotos(id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        let item = items[idx]
        items[idx].status = .processing

        Task {
            let tempDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("MetaStrip-PhotosExport-\(UUID().uuidString)", isDirectory: true)
            try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tempDir) }

            do {
                let result = try await MetadataStripper.strip(url: item.url, kind: item.kind, mode: .saveToFolder(tempDir))
                try await PhotosLibrarySaver.saveNewAsset(from: result.outputURL, kind: item.kind)
                if let updatedIdx = self.items.firstIndex(where: { $0.id == id }) {
                    self.items[updatedIdx].status = .savedToPhotos
                }
            } catch PhotosLibraryError.permissionDenied {
                if let updatedIdx = self.items.firstIndex(where: { $0.id == id }) {
                    self.items[updatedIdx].status = .photosPermissionDenied
                }
            } catch {
                if let updatedIdx = self.items.firstIndex(where: { $0.id == id }) {
                    self.items[updatedIdx].status = .failed(error.localizedDescription)
                }
            }
        }
    }

    public func saveItemToChosenFolder(id: UUID) {
        guard let folderURL = chooseDestinationFolder() else { return }
        stripItem(id: id, mode: .saveToFolder(folderURL))
    }

    public func saveAllBackToPhotos() {
        guard !items.isEmpty, !isBatchProcessing else { return }
        isBatchProcessing = true
        bannerMessage = nil

        let targetIDs = items.map(\.id)
        Task {
            var successCount = 0
            var failCount = 0
            let tempDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("MetaStrip-PhotosExport-\(UUID().uuidString)", isDirectory: true)
            try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tempDir) }

            for id in targetIDs {
                guard let idx = self.items.firstIndex(where: { $0.id == id }) else { continue }
                let item = self.items[idx]
                self.items[idx].status = .processing
                do {
                    let result = try await MetadataStripper.strip(url: item.url, kind: item.kind, mode: .saveToFolder(tempDir))
                    try await PhotosLibrarySaver.saveNewAsset(from: result.outputURL, kind: item.kind)
                    if let updatedIdx = self.items.firstIndex(where: { $0.id == id }) {
                        self.items[updatedIdx].status = .savedToPhotos
                    }
                    successCount += 1
                } catch {
                    if let updatedIdx = self.items.firstIndex(where: { $0.id == id }) {
                        self.items[updatedIdx].status = .failed(error.localizedDescription)
                    }
                    failCount += 1
                }
            }

            self.isBatchProcessing = false
            if failCount > 0 {
                self.bannerMessage = "Saved \(successCount) to Apple Photos, \(failCount) failed."
            } else if successCount > 0 {
                self.bannerMessage = "Saved \(successCount) clean cop\(successCount == 1 ? "y" : "ies") back to Apple Photos."
            }
        }
    }

    public func saveAllToChosenFolder() {
        guard !items.isEmpty, !isBatchProcessing else { return }
        guard let folderURL = chooseDestinationFolder() else { return }
        stripAll(mode: .saveToFolder(folderURL))
    }

    private func chooseDestinationFolder() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Save Here"
        panel.message = "Choose a folder to save cleaned copies."
        return panel.runModal() == .OK ? panel.url : nil
    }

    public func stripAll(mode: StripMode) {
        guard !items.isEmpty, !isBatchProcessing else { return }
        isBatchProcessing = true
        bannerMessage = nil

        let targetIDs = items.map(\.id)
        Task {
            var successCount = 0
            var failCount = 0

            for id in targetIDs {
                guard let idx = self.items.firstIndex(where: { $0.id == id }) else { continue }
                let item = self.items[idx]
                if case .overwrite = mode {
                    if item.isFromApplePhotos {
                        self.items[idx].status = .failed("Dropped from Apple Photos — use Save to Photos or Save to Folder")
                        failCount += 1
                        continue
                    }
                    if !item.canOverwriteInOriginalFormat {
                        self.items[idx].status = .failed("Read-only format — use Save Copy (.jpg)")
                        failCount += 1
                        continue
                    }
                }
                self.items[idx].status = .processing
                do {
                    let effectiveMode: StripMode
                    if case .saveCopy = mode, item.isFromApplePhotos {
                        // Photos items live in a temp staging folder; save to Desktop if mixed batch
                        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
                            ?? item.url.deletingLastPathComponent()
                        effectiveMode = .saveToFolder(desktop)
                    } else {
                        effectiveMode = mode
                    }
                    let result = try await MetadataStripper.strip(url: item.url, kind: item.kind, mode: effectiveMode)
                    guard let updatedIdx = self.items.firstIndex(where: { $0.id == id }) else { continue }
                    switch effectiveMode {
                    case .overwrite:
                        if let refreshed = await MetadataInspector.inspect(url: result.outputURL, source: item.source) {
                            var updated = refreshed
                            updated.status = .overwritten
                            self.items[updatedIdx] = updated
                        } else {
                            self.items[updatedIdx].report = .empty
                            self.items[updatedIdx].status = .overwritten
                        }
                    case .saveCopy, .saveToFolder:
                        self.items[updatedIdx].status = .savedCopy(result.outputURL, fellBackToJPEG: result.fellBackToJPEG)
                    }
                    successCount += 1
                } catch {
                    if let updatedIdx = self.items.firstIndex(where: { $0.id == id }) {
                        self.items[updatedIdx].status = .failed(error.localizedDescription)
                    }
                    failCount += 1
                }
            }

            self.isBatchProcessing = false
            if failCount > 0 {
                self.bannerMessage = "Cleaned \(successCount) file\(successCount == 1 ? "" : "s"), \(failCount) skipped or failed."
            } else if successCount > 0 {
                switch mode {
                case .overwrite:
                    self.bannerMessage = "Overwrote \(successCount) cleaned file\(successCount == 1 ? "" : "s")."
                case .saveCopy, .saveToFolder:
                    self.bannerMessage = "Saved \(successCount) clean cop\(successCount == 1 ? "y" : "ies")."
                }
            }
        }
    }

    public func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    public func openInMaps(_ coord: GeoCoordinate) {
        let urlString = String(format: "https://maps.apple.com/?ll=%.6f,%.6f&q=Photo%%20Location", coord.latitude, coord.longitude)
        if let url = URL(string: urlString) {
            NSWorkspace.shared.open(url)
        }
    }

    private func expandSupportedFiles(from urls: [URL]) -> [URL] {
        var result: [URL] = []
        let fm = FileManager.default
        for url in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                if let enumerator = fm.enumerator(
                    at: url,
                    includingPropertiesForKeys: [.isRegularFileKey],
                    options: [.skipsHiddenFiles]
                ) {
                    for case let fileURL as URL in enumerator {
                        if MetadataInspector.isSupportedFile(fileURL) {
                            result.append(fileURL)
                        }
                    }
                }
            } else if MetadataInspector.isSupportedFile(url) {
                result.append(url)
            }
        }
        return result
    }
}
