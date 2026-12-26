import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Bindable var viewModel: MetaStripViewModel
    @State private var isDropTargeted = false

    var body: some View {
        ZStack {
            ambientBackground

            if viewModel.items.isEmpty {
                emptyDropZoneView
            } else {
                fileListView
            }

            if isDropTargeted && !viewModel.items.isEmpty {
                dragOverlayView
            }
        }
        .frame(minWidth: 680, minHeight: 480)
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers: providers)
        }
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Button {
                    viewModel.presentOpenPanel()
                } label: {
                    Label("Add Files", systemImage: "plus")
                }
                .help("Add photos or videos (⌘O)")
            }
        }
        .adaptiveBottomBar {
            if !viewModel.items.isEmpty {
                bottomActionBar
            }
        }
    }

    // MARK: - Ambient Background

    private var ambientBackground: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            LinearGradient(
                colors: [
                    Color.cyan.opacity(0.06),
                    Color.indigo.opacity(0.05),
                    Color.clear
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
        .ignoresSafeArea()
    }

    // MARK: - Empty Drop Zone

    private var emptyDropZoneView: some View {
        VStack(spacing: 22) {
            VStack(spacing: 16) {
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [Color.cyan.opacity(0.22), Color.indigo.opacity(0.22)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 76, height: 76)

                    Image(systemName: isDropTargeted ? "arrow.down.doc.fill" : "photo.stack")
                        .font(.system(size: 32, weight: .medium))
                        .foregroundStyle(isDropTargeted ? Color.accentColor : Color.primary.opacity(0.85))
                        .symbolEffect(.bounce, value: isDropTargeted)
                }

                VStack(spacing: 6) {
                    Text(isDropTargeted ? "Drop to Inspect Metadata" : "Drop Photos or Videos Here")
                        .font(.title2.weight(.semibold))

                    Text("Inspect EXIF, GPS location, camera info & AI generator tags — then strip them cleanly.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                }

                HStack(spacing: 6) {
                    ForEach(["HEIC", "JPEG", "PNG", "WebP", "TIFF", "RAW", "MP4", "MOV"], id: \.self) { fmt in
                        Text(fmt)
                            .font(.system(.caption2, design: .monospaced).weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(.quaternary.opacity(0.6), in: Capsule())
                    }
                }

                Button("Choose Files…") {
                    viewModel.presentOpenPanel()
                }
                .adaptiveGlassButton(prominent: true, tint: .accentColor)
                .padding(.top, 4)
            }
            .padding(.horizontal, 44)
            .padding(.vertical, 40)
            .frame(maxWidth: 540)
            .adaptiveGlassCard(cornerRadius: 28, interactive: true)
            .overlay(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .strokeBorder(
                        isDropTargeted ? Color.accentColor.opacity(0.75) : Color.clear,
                        style: StrokeStyle(lineWidth: 2, dash: [8, 6])
                    )
            )
            .scaleEffect(isDropTargeted ? 1.02 : 1.0)
            .animation(.spring(response: 0.28, dampingFraction: 0.8), value: isDropTargeted)

            if let message = viewModel.bannerMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(32)
    }

    // MARK: - File List

    private var fileListView: some View {
        VStack(spacing: 0) {
            if let message = viewModel.bannerMessage {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(.secondary)
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        viewModel.bannerMessage = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 8)
            }

            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(viewModel.items) { item in
                        MediaItemRowView(
                            item: item,
                            onOverwrite: { viewModel.stripItem(id: item.id, mode: .overwrite) },
                            onSaveCopy: { viewModel.stripItem(id: item.id, mode: .saveCopy) },
                            onRemove: { viewModel.removeItem(id: item.id) },
                            onReveal: { viewModel.revealInFinder($0) },
                            onOpenMaps: { viewModel.openInMaps($0) }
                        )
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 20)
            }
        }
    }

    // MARK: - Drag Overlay when List is Populated

    private var dragOverlayView: some View {
        ZStack {
            Color.black.opacity(0.18)
                .ignoresSafeArea()

            VStack(spacing: 10) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 38))
                    .foregroundStyle(Color.accentColor)
                Text("Drop to Add Files")
                    .font(.headline)
            }
            .padding(.horizontal, 36)
            .padding(.vertical, 26)
            .adaptiveGlassCard(cornerRadius: 22)
        }
        .transition(.opacity)
    }

    // MARK: - Bottom Liquid Glass Action Bar

    private var bottomActionBar: some View {
        AdaptiveGlassGroup(spacing: 12) {
            HStack(spacing: 12) {
                Button("Clear List") {
                    viewModel.clearList()
                }
                .adaptiveGlassButton(prominent: false)
                .disabled(viewModel.isBatchProcessing)

                Spacer()

                summaryPillsView

                Spacer()

                Button("Overwrite All") {
                    viewModel.stripAll(mode: .overwrite)
                }
                .adaptiveGlassButton(prominent: false)
                .disabled(viewModel.isBatchProcessing || !viewModel.canOverwriteAny)
                .help("Strip metadata and overwrite all supported files in place")

                Button("Save Copies") {
                    viewModel.stripAll(mode: .saveCopy)
                }
                .adaptiveGlassButton(prominent: true, tint: .accentColor)
                .disabled(viewModel.isBatchProcessing)
                .help("Strip metadata and save '-clean' copies next to each file")
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
    }

    private var summaryPillsView: some View {
        HStack(spacing: 8) {
            Text("\(viewModel.totalCount) file\(viewModel.totalCount == 1 ? "" : "s")")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)

            if viewModel.aiCount > 0 {
                Label("\(viewModel.aiCount) AI", systemImage: "sparkles")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)
            }

            if viewModel.gpsCount > 0 {
                Label("\(viewModel.gpsCount) GPS", systemImage: "location.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.pink)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .adaptiveGlassCapsule()
    }

    // MARK: - Drop Handling

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        let validProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !validProviders.isEmpty else { return false }

        Task {
            var droppedURLs: [URL] = []
            for provider in validProviders {
                if let url = await loadFileURL(from: provider) {
                    droppedURLs.append(url)
                }
            }
            if !droppedURLs.isEmpty {
                await MainActor.run {
                    viewModel.addURLs(droppedURLs)
                }
            }
        }
        return true
    }

    private func loadFileURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                if let data = item as? Data,
                   let url = URL(dataRepresentation: data, relativeTo: nil) {
                    continuation.resume(returning: url)
                } else if let url = item as? URL {
                    continuation.resume(returning: url)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}
