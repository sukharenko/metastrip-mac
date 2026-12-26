import AppKit
import SwiftUI
import UniformTypeIdentifiers

public struct DroppedMediaBatch: Sendable {
    public let urls: [URL]
    public let source: MediaSource
}

/// Native AppKit NSDraggingDestination bridge that supports both Finder file URLs
/// and Apple Photos NSFilePromiseReceiver drags, reliably detecting when items come from Apple Photos.
struct MediaDropReceiverView: NSViewRepresentable {
    @Binding var isTargeted: Bool
    let onDropBatch: (DroppedMediaBatch) -> Void

    func makeNSView(context: Context) -> DropReceiverNSView {
        let view = DropReceiverNSView()
        view.onTargetedChange = { targeted in
            DispatchQueue.main.async {
                self.isTargeted = targeted
            }
        }
        view.onDropBatch = { batch in
            DispatchQueue.main.async {
                self.onDropBatch(batch)
            }
        }
        return view
    }

    func updateNSView(_ nsView: DropReceiverNSView, context: Context) {
        nsView.onDropBatch = { batch in
            DispatchQueue.main.async {
                self.onDropBatch(batch)
            }
        }
    }
}

final class DropReceiverNSView: NSView {
    var onTargetedChange: ((Bool) -> Void)?
    var onDropBatch: ((DroppedMediaBatch) -> Void)?

    private static let photosAssetType = NSPasteboard.PasteboardType("com.apple.photos.object-reference.asset")
    private static let promisedFileURLType = NSPasteboard.PasteboardType("com.apple.pasteboard.promised-file-url")

    private lazy var promiseQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "com.sukharenko.metastrip.file-promises"
        q.qualityOfService = .userInitiated
        return q
    }()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        var types: [NSPasteboard.PasteboardType] = [
            .fileURL,
            Self.photosAssetType,
            Self.promisedFileURLType
        ]
        types.append(contentsOf: NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) })
        registerForDraggedTypes(types)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Never intercept mouse clicks or scrolling — only handle drags.
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard canAccept(sender.draggingPasteboard) else { return [] }
        onTargetedChange?(true)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        canAccept(sender.draggingPasteboard) ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onTargetedChange?(false)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        onTargetedChange?(false)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onTargetedChange?(false)
        let pb = sender.draggingPasteboard
        let isPhotos = Self.pasteboardLooksLikeApplePhotos(pb)

        // 1. Handle NSFilePromiseReceiver (standard path for Apple Photos drags)
        if let receivers = pb.readObjects(forClasses: [NSFilePromiseReceiver.self], options: nil) as? [NSFilePromiseReceiver],
           !receivers.isEmpty {
            let stagingDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("MetaStrip-PhotosDrop-\(UUID().uuidString)", isDirectory: true)
            try? FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)

            let source: MediaSource = .applePhotos
            Self.receivePromisedFilesOffMainActor(
                receivers: receivers,
                stagingDir: stagingDir,
                queue: promiseQueue
            ) { [weak self] urls in
                guard !urls.isEmpty else { return }
                Task { @MainActor [weak self] in
                    self?.onDropBatch?(DroppedMediaBatch(urls: urls, source: source))
                }
            }
            return true
        }

        // 2. Standard Finder / file URLs (also detects temporary paths exported by Apple Photos)
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: options) as? [URL], !urls.isEmpty {
            let detectedFromPhotos = isPhotos || urls.contains(where: { Self.urlLooksLikeApplePhotos($0) })
            onDropBatch?(DroppedMediaBatch(urls: urls, source: detectedFromPhotos ? .applePhotos : .finder))
            return true
        }

        return false
    }

    private func canAccept(_ pb: NSPasteboard) -> Bool {
        let types = pb.types ?? []
        if types.contains(.fileURL) || types.contains(Self.photosAssetType) || types.contains(Self.promisedFileURLType) {
            return true
        }
        return pb.canReadObject(forClasses: [NSFilePromiseReceiver.self, NSURL.self], options: nil)
    }

    /// Runs outside @MainActor so Swift 6 does not insert a main-queue isolation assertion
    /// inside NSFilePromiseReceiver's background completion handler.
    nonisolated private static func receivePromisedFilesOffMainActor(
        receivers: [NSFilePromiseReceiver],
        stagingDir: URL,
        queue: OperationQueue,
        completion: @escaping @Sendable ([URL]) -> Void
    ) {
        let group = DispatchGroup()
        let collector = URLCollector()

        for receiver in receivers {
            group.enter()
            receiver.receivePromisedFiles(atDestination: stagingDir, options: [:], operationQueue: queue) { url, error in
                if error == nil {
                    collector.append(url)
                }
                group.leave()
            }
        }

        group.notify(queue: .global(qos: .userInitiated)) {
            completion(collector.snapshot())
        }
    }

    static func pasteboardLooksLikeApplePhotos(_ pb: NSPasteboard) -> Bool {
        let types = pb.types ?? []
        if types.contains(photosAssetType) {
            return true
        }
        if types.contains(where: { $0.rawValue.localizedCaseInsensitiveContains("com.apple.photos") }) {
            return true
        }
        if let items = pb.pasteboardItems {
            for item in items {
                if item.types.contains(where: { $0.rawValue.localizedCaseInsensitiveContains("com.apple.photos") }) {
                    return true
                }
            }
        }
        return false
    }

    static func urlLooksLikeApplePhotos(_ url: URL) -> Bool {
        let path = url.path.lowercased()
        return path.contains("com.apple.photos")
            || path.contains(".photoslibrary")
            || path.contains("/photolibraryd/")
            || path.contains("nsfilepromise")
    }
}

private final class URLCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [URL] = []

    func append(_ url: URL) {
        lock.lock()
        urls.append(url)
        lock.unlock()
    }

    func snapshot() -> [URL] {
        lock.lock()
        defer { lock.unlock() }
        return urls
    }
}
